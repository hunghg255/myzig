//! TeX shown as text: myzig typesets no TeX, so math reads as its Unicode
//! likeness. Greek letters, operators, relations and arrows become their
//! characters; `x^2` and `a_{ij}` super- and subscripts where Unicode has
//! them all, else `x^(…)`; `\frac{a}{b}` becomes `a/b` (in parentheses
//! when either is more than a token); `\sqrt{x}` `√x`; `\mathbb{R}` `ℝ`;
//! `\text{…}`, `\mathrm{…}` and kin their text; spacing commands spaces;
//! `\left`, `\right` and sizes nothing; braces nothing. A command it does
//! not know stays as written.
const std = @import("std");

/// `src` as text, appended to `out`.
pub fn toUnicode(gpa: std.mem.Allocator, src: []const u8, out: *std.ArrayList(u8)) void {
    var t: T = .{ .gpa = gpa, .s = src, .out = out };
    t.seq(0, false);
}

const T = struct {
    gpa: std.mem.Allocator,
    s: []const u8,
    i: usize = 0,
    out: *std.ArrayList(u8),

    fn put(t: *T, s: []const u8) void {
        t.out.appendSlice(t.gpa, s) catch @panic("OOM");
    }

    /// Until the end, or the `}` closing a group (when `group`).
    fn seq(t: *T, depth: u32, group: bool) void {
        while (t.i < t.s.len) {
            if (group and t.s[t.i] == '}') {
                t.i += 1;
                return;
            }
            t.atom(depth);
        }
    }

    /// One token and what it takes.
    fn atom(t: *T, depth: u32) void {
        const c = t.s[t.i];
        switch (c) {
            '{' => {
                t.i += 1;
                if (depth >= 32) return t.raw();
                t.seq(depth + 1, true);
            },
            '}' => t.i += 1,
            '^', '_' => {
                t.i += 1;
                t.script(depth, c == '^');
            },
            '\\' => t.command(depth),
            '~' => {
                t.i += 1;
                t.put(" ");
            },
            '\'' => {
                t.i += 1;
                t.put("′");
            },
            else => {
                const n = std.unicode.utf8ByteSequenceLength(c) catch 1;
                const e = @min(t.s.len, t.i + n);
                t.put(t.s[t.i..e]);
                t.i = e;
            },
        }
    }

    /// The rest of a group nested too deep, as written.
    fn raw(t: *T) void {
        var level: usize = 1;
        const from = t.i;
        while (t.i < t.s.len and level > 0) : (t.i += 1) switch (t.s[t.i]) {
            '{' => level += 1,
            '}' => level -= 1,
            else => {},
        };
        t.put(t.s[from..t.i]);
    }

    /// The next argument (a group, a command or a character) as text.
    fn arg(t: *T, depth: u32) []u8 {
        const start = t.out.items.len;
        while (t.i < t.s.len and t.s[t.i] == ' ') t.i += 1;
        if (t.i < t.s.len) {
            if (depth >= 32) {
                t.raw();
            } else t.atom(depth + 1);
        }
        const s = t.gpa.dupe(u8, t.out.items[start..]) catch @panic("OOM");
        t.out.shrinkRetainingCapacity(start);
        return s;
    }

    fn script(t: *T, depth: u32, sup: bool) void {
        const a = t.arg(depth);
        defer t.gpa.free(a);
        if (scripted(t, a, sup)) return;
        t.put(if (sup) "^" else "_");
        t.wrapped(a, true);
    }

    /// `a`, in parentheses unless it is one token: in a script, a
    /// character or a number; elsewhere, without spaces or operators.
    fn wrapped(t: *T, a: []const u8, script_: bool) void {
        const digits = for (a) |ch| {
            if (!std.ascii.isDigit(ch)) break false;
        } else true;
        const one = (std.unicode.utf8CountCodepoints(a) catch a.len) <= 1 or digits or
            (!script_ and std.mem.indexOfAny(u8, a, " +-*/=<>,") == null);
        if (!one) t.put("(");
        t.put(a);
        if (!one) t.put(")");
    }

    /// `a` in super- or subscript characters, if each has one.
    fn scripted(t: *T, a: []const u8, sup: bool) bool {
        if (a.len == 0) return false;
        const view = std.unicode.Utf8View.init(a) catch return false;
        var it = view.iterator();
        while (it.nextCodepoint()) |cp| if (mapScript(cp, sup) == null) return false;
        it = view.iterator();
        while (it.nextCodepoint()) |cp| t.put(mapScript(cp, sup).?);
        return true;
    }

    fn command(t: *T, depth: u32) void {
        t.i += 1;
        if (t.i >= t.s.len) return t.put("\\");
        const from = t.i;
        if (std.ascii.isAlphabetic(t.s[t.i])) {
            while (t.i < t.s.len and std.ascii.isAlphabetic(t.s[t.i])) t.i += 1;
        } else t.i += 1;
        const name = t.s[from..t.i];
        if (symbol(name)) |s| return t.put(s);
        if (eql(name, "frac") or eql(name, "dfrac") or eql(name, "tfrac")) {
            const a = t.arg(depth);
            defer t.gpa.free(a);
            const b = t.arg(depth);
            defer t.gpa.free(b);
            t.wrapped(a, false);
            t.put("/");
            t.wrapped(b, false);
            return;
        }
        if (eql(name, "sqrt")) {
            var index: ?[]u8 = null;
            defer if (index) |x| t.gpa.free(x);
            if (t.i < t.s.len and t.s[t.i] == '[') if (std.mem.indexOfScalarPos(u8, t.s, t.i, ']')) |e| {
                index = t.gpa.dupe(u8, t.s[t.i + 1 .. e]) catch @panic("OOM");
                t.i = e + 1;
            };
            if (index) |x| if (!scripted(t, x, true)) {
                t.put(x);
            };
            const a = t.arg(depth);
            defer t.gpa.free(a);
            t.put("√");
            t.wrapped(a, false);
            return;
        }
        if (eql(name, "mathbb")) {
            const a = t.arg(depth);
            defer t.gpa.free(a);
            for (a) |ch| t.put(doubleStruck(ch) orelse &.{ch});
            return;
        }
        // Commands of text or style: their argument.
        for ([_][]const u8{ "text", "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal", "mathfrak", "operatorname", "textbf", "textit", "boldsymbol", "bm", "vec", "hat", "bar", "overline", "underline", "tilde", "dot", "ddot", "mbox" }) |w| {
            if (eql(name, w)) {
                const a = t.arg(depth);
                defer t.gpa.free(a);
                t.put(a);
                if (eql(name, "vec")) t.put("\u{20d7}");
                if (eql(name, "hat")) t.put("\u{302}");
                if (eql(name, "bar") or eql(name, "overline")) t.put("\u{305}");
                if (eql(name, "tilde")) t.put("\u{303}");
                if (eql(name, "dot")) t.put("\u{307}");
                if (eql(name, "ddot")) t.put("\u{308}");
                return;
            }
        }
        // Words as written: lim, sin, log and their kin.
        for ([_][]const u8{ "lim", "sin", "cos", "tan", "cot", "sec", "csc", "log", "ln", "exp", "max", "min", "sup", "inf", "det", "deg", "dim", "gcd", "arg", "ker", "Pr", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "mod", "bmod" }) |w| {
            if (eql(name, w)) return t.put(if (eql(w, "bmod")) "mod" else w);
        }
        // Nothing to show: sizes, \left and \right, styles.
        for ([_][]const u8{ "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "!" }) |w| {
            if (eql(name, w)) return;
        }
        t.put("\\");
        t.put(name);
    }
};

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

const Sym = struct { []const u8, []const u8 };

const symbols = [_]Sym{
    .{ "alpha", "α" },      .{ "beta", "β" },         .{ "gamma", "γ" },       .{ "delta", "δ" },        .{ "epsilon", "ϵ" },
    .{ "varepsilon", "ε" }, .{ "zeta", "ζ" },         .{ "eta", "η" },         .{ "theta", "θ" },        .{ "vartheta", "ϑ" },
    .{ "iota", "ι" },       .{ "kappa", "κ" },        .{ "lambda", "λ" },      .{ "mu", "μ" },           .{ "nu", "ν" },
    .{ "xi", "ξ" },         .{ "pi", "π" },           .{ "varpi", "ϖ" },       .{ "rho", "ρ" },          .{ "varrho", "ϱ" },
    .{ "sigma", "σ" },      .{ "varsigma", "ς" },     .{ "tau", "τ" },         .{ "upsilon", "υ" },      .{ "phi", "ϕ" },
    .{ "varphi", "φ" },     .{ "chi", "χ" },          .{ "psi", "ψ" },         .{ "omega", "ω" },        .{ "Gamma", "Γ" },
    .{ "Delta", "Δ" },      .{ "Theta", "Θ" },        .{ "Lambda", "Λ" },      .{ "Xi", "Ξ" },           .{ "Pi", "Π" },
    .{ "Sigma", "Σ" },      .{ "Upsilon", "Υ" },      .{ "Phi", "Φ" },         .{ "Psi", "Ψ" },          .{ "Omega", "Ω" },
    .{ "sum", "∑" },        .{ "prod", "∏" },         .{ "coprod", "∐" },      .{ "int", "∫" },          .{ "iint", "∬" },
    .{ "iiint", "∭" },      .{ "oint", "∮" },         .{ "partial", "∂" },     .{ "nabla", "∇" },        .{ "infty", "∞" },
    .{ "pm", "±" },         .{ "mp", "∓" },           .{ "times", "×" },       .{ "div", "÷" },          .{ "cdot", "·" },
    .{ "cdots", "⋯" },      .{ "ldots", "…" },        .{ "dots", "…" },        .{ "vdots", "⋮" },        .{ "ddots", "⋱" },
    .{ "le", "≤" },         .{ "leq", "≤" },          .{ "ge", "≥" },          .{ "geq", "≥" },          .{ "ne", "≠" },
    .{ "neq", "≠" },        .{ "ll", "≪" },           .{ "gg", "≫" },          .{ "approx", "≈" },       .{ "equiv", "≡" },
    .{ "sim", "∼" },        .{ "simeq", "≃" },        .{ "cong", "≅" },        .{ "propto", "∝" },       .{ "to", "→" },
    .{ "rightarrow", "→" }, .{ "leftarrow", "←" },    .{ "gets", "←" },        .{ "Rightarrow", "⇒" },   .{ "Leftarrow", "⇐" },
    .{ "leftrightarrow", "↔" }, .{ "Leftrightarrow", "⇔" }, .{ "iff", "⟺" }, .{ "implies", "⟹" }, .{ "mapsto", "↦" },
    .{ "uparrow", "↑" },    .{ "downarrow", "↓" },    .{ "longrightarrow", "⟶" }, .{ "in", "∈" },       .{ "notin", "∉" },
    .{ "ni", "∋" },         .{ "subset", "⊂" },       .{ "subseteq", "⊆" },    .{ "supset", "⊃" },       .{ "supseteq", "⊇" },
    .{ "cup", "∪" },        .{ "cap", "∩" },          .{ "bigcup", "⋃" },      .{ "bigcap", "⋂" },       .{ "setminus", "∖" },
    .{ "emptyset", "∅" },   .{ "varnothing", "∅" },   .{ "forall", "∀" },      .{ "exists", "∃" },       .{ "nexists", "∄" },
    .{ "neg", "¬" },        .{ "lnot", "¬" },         .{ "land", "∧" },        .{ "wedge", "∧" },        .{ "lor", "∨" },
    .{ "vee", "∨" },        .{ "oplus", "⊕" },        .{ "otimes", "⊗" },      .{ "circ", "∘" },         .{ "bullet", "∙" },
    .{ "star", "⋆" },       .{ "ast", "∗" },          .{ "langle", "⟨" },      .{ "rangle", "⟩" },       .{ "lfloor", "⌊" },
    .{ "rfloor", "⌋" },     .{ "lceil", "⌈" },        .{ "rceil", "⌉" },       .{ "mid", "∣" },          .{ "parallel", "∥" },
    .{ "perp", "⊥" },       .{ "angle", "∠" },        .{ "degree", "°" },      .{ "prime", "′" },        .{ "hbar", "ℏ" },
    .{ "ell", "ℓ" },        .{ "Re", "ℜ" },           .{ "Im", "ℑ" },          .{ "aleph", "ℵ" },        .{ "top", "⊤" },
    .{ "bot", "⊥" },        .{ "vdash", "⊢" },        .{ "models", "⊨" },      .{ "triangle", "△" },     .{ "square", "□" },
    .{ "checkmark", "✓" },  .{ "lvert", "|" },        .{ "rvert", "|" },       .{ "vert", "|" },         .{ "Vert", "‖" },
    .{ "{", "{" },          .{ "}", "}" },            .{ "$", "$" },           .{ "%", "%" },            .{ "&", "&" },
    .{ "#", "#" },          .{ "_", "_" },            .{ "|", "‖" },           .{ "\\", "\n" },          .{ ",", "\u{2009}" },
    .{ ":", "\u{205f}" },   .{ ";", " " },            .{ " ", " " },           .{ "quad", "  " },        .{ "qquad", "    " },
};

fn symbol(name: []const u8) ?[]const u8 {
    for (symbols) |s| if (eql(s[0], name)) return s[1];
    return null;
}

fn doubleStruck(c: u8) ?[]const u8 {
    return switch (c) {
        'N' => "ℕ",
        'Z' => "ℤ",
        'Q' => "ℚ",
        'R' => "ℝ",
        'C' => "ℂ",
        'P' => "ℙ",
        'H' => "ℍ",
        'E' => "𝔼",
        '1' => "𝟙",
        else => null,
    };
}

fn mapScript(cp: u21, sup: bool) ?[]const u8 {
    const sups = "0⁰1¹2²3³4⁴5⁵6⁶7⁷8⁸9⁹+⁺-⁻=⁼(⁽)⁾aᵃbᵇcᶜdᵈeᵉfᶠgᵍhʰiⁱjʲkᵏlˡmᵐnⁿoᵒpᵖrʳsˢtᵗuᵘvᵛwʷxˣyʸzᶻTᵀ′′*﹡";
    const subs = "0₀1₁2₂3₃4₄5₅6₆7₇8₈9₉+₊-₋=₌(₍)₎aₐeₑhₕiᵢjⱼkₖlₗmₘnₙoₒpₚrᵣsₛtₜuᵤvᵥxₓ";
    const table = if (sup) sups else subs;
    // A minus written as `−` maps as `-`.
    const key: u21 = if (cp == '−') '-' else cp;
    var it = (std.unicode.Utf8View.init(table) catch unreachable).iterator();
    while (it.nextCodepointSlice()) |k| {
        const v = it.nextCodepointSlice() orelse return null;
        if ((std.unicode.utf8Decode(k) catch 0) == key) return v;
    }
    return null;
}

fn expectText(src: []const u8, want: []const u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    toUnicode(std.testing.allocator, src, &out);
    try std.testing.expectEqualStrings(want, out.items);
}

test "TeX as text" {
    try expectText("e^{i\\pi} + 1 = 0", "e^(iπ) + 1 = 0");
    try expectText("x_1^2 + x_2^2 = r^2", "x₁² + x₂² = r²");
    try expectText("\\frac{a}{b}", "a/b");
    try expectText("\\frac{dy}{dx}", "dy/dx");
    try expectText("\\frac{n(n+1)}{2}", "(n(n+1))/2");
    try expectText("\\sum_{k=1}^{n} k", "∑ₖ₌₁ⁿ k");
    try expectText("\\sqrt{a^2 + b^2}", "√(a² + b²)");
    try expectText("\\sqrt[3]{x}", "³√x");
    try expectText("\\forall x \\in \\mathbb{R}, x^2 \\geq 0", "∀ x ∈ ℝ, x² ≥ 0");
    try expectText("\\text{if } x \\to \\infty", "if  x → ∞");
    try expectText("\\left( \\alpha \\right)", "( α )");
    try expectText("\\lim_{n \\to \\infty}", "lim_(n → ∞)");
    try expectText("\\int_0^\\infty e^{-x^2}\\,dx", "∫₀^∞ e^(-x²)\u{2009}dx");
    try expectText("\\notacommand{x}", "\\notacommandx");
    try expectText("a \\% b \\\\ c", "a % b \n c");
    try expectText("{{{", "");
    try expectText("x^", "x^");
    try expectText("\\", "\\");
}

test "deep nesting reads as written, without recursing on" {
    var buf: [4000]u8 = undefined;
    @memset(buf[0..2000], '{');
    @memset(buf[2000..], '}');
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    toUnicode(std.testing.allocator, &buf, &out);
    try std.testing.expect(out.items.len < buf.len);
    var nest: [2000]u8 = undefined;
    for (0..1000) |k| @memcpy(nest[k * 2 ..][0..2], "^{");
    out.clearRetainingCapacity();
    toUnicode(std.testing.allocator, &nest, &out);
}
