//! The highlighter's finer parts: escapes, interpolations, decorators,
//! directives, members, numbers, Rust's lifetimes, raw strings and macros,
//! the fallback for languages without a lexer, and linear time.
const std = @import("std");
const hl = @import("highlight.zig");
const types = @import("../types.zig");
const testing = std.testing;

const colors = hl.Colors.of(false);

const Lexed = struct {
    arena: std.heap.ArenaAllocator,
    src: []const u8,
    spans: []const types.Span,
    state: hl.State,

    fn deinit(l: *Lexed) void {
        l.arena.deinit();
    }

    /// The color of the span that is exactly `needle` (its `nth` match).
    fn colorOf(l: *const Lexed, needle: []const u8, nth: usize) ?types.Color {
        var from: usize = 0;
        var k: usize = 0;
        while (std.mem.indexOfPos(u8, l.src, from, needle)) |at| : (from = at + 1) {
            if (k < nth) {
                k += 1;
                continue;
            }
            for (l.spans) |sp| if (sp.start == at and sp.end == at + needle.len) return sp.color;
            return null;
        }
        return null;
    }

    /// Whether `needle` lies in no span (plain text).
    fn plain(l: *const Lexed, needle: []const u8) bool {
        const at = std.mem.indexOf(u8, l.src, needle).?;
        for (l.spans) |sp| if (sp.start < at + needle.len and sp.end > at) return false;
        return true;
    }
};

fn lex(lang: ?*const hl.Language, src: []const u8) !Lexed {
    var l: Lexed = .{ .arena = .init(testing.allocator), .src = src, .spans = &.{}, .state = .none };
    var out: std.ArrayList(types.Span) = .empty;
    l.state = hl.highlight(l.arena.allocator(), lang.?, src, .none, 0, colors, &out);
    l.spans = out.items;
    // Sorted, apart: painting assumes it.
    var end: u32 = 0;
    for (out.items) |sp| {
        try testing.expect(sp.start >= end and sp.end > sp.start);
        end = sp.end;
    }
    return l;
}

fn expectColor(l: *const Lexed, needle: []const u8, want: types.Color) !void {
    const got = l.colorOf(needle, 0) orelse {
        std.debug.print("no span for '{s}' in '{s}'\n", .{ needle, l.src });
        return error.TestExpectedEqual;
    };
    try testing.expectEqual(want, got);
}

test "escapes in strings have their own color, whole code points" {
    var l = try lex(hl.language("js"), "const s = \"a\\n\\u{1F600}\\x41\\é\";");
    defer l.deinit();
    try expectColor(&l, "\\n", colors.escapeColor());
    try expectColor(&l, "\\u{1F600}", colors.escapeColor());
    try expectColor(&l, "\\x41", colors.escapeColor());
    try expectColor(&l, "\\é", colors.escapeColor());
    try expectColor(&l, "\"a", colors.string);
    // Shell's single quotes have none; SQL has none.
    var sh = try lex(hl.language("sh"), "echo 'a\\nb'");
    defer sh.deinit();
    try expectColor(&sh, "'a\\nb'", colors.string);
}

test "interpolations: their marks, and the code between in the language" {
    var js = try lex(hl.language("ts"), "const m = `hi ${user.name()} and ${n + 1}`;");
    defer js.deinit();
    try expectColor(&js, "${", colors.escapeColor());
    try expectColor(&js, "name", colors.function);
    try expectColor(&js, "1", colors.number);
    try testing.expect(js.plain("user"));
    // Plain quotes don't interpolate in JavaScript.
    var q = try lex(hl.language("js"), "f(\"${x}\")");
    defer q.deinit();
    try expectColor(&q, "\"${x}\"", colors.string);
    var sh = try lex(hl.language("bash"), "echo \"home: $HOME, ${PATH}\"");
    defer sh.deinit();
    try expectColor(&sh, "$HOME", colors.key);
    try expectColor(&sh, "${", colors.escapeColor());
    var rb = try lex(hl.language("rb"), "puts \"n = #{n}\"");
    defer rb.deinit();
    try expectColor(&rb, "#{", colors.escapeColor());
    var py = try lex(hl.language("py"), "print(f\"{name!r} {{literal}} {x + 1}\", r\"\\d+\")");
    defer py.deinit();
    try expectColor(&py, "{", colors.escapeColor());
    try expectColor(&py, "1", colors.number);
    try expectColor(&py, "r\"\\d+\"", colors.string);
    var kt = try lex(hl.language("kt"), "val s = \"$name has ${items.size}\"");
    defer kt.deinit();
    try expectColor(&kt, "$name", colors.key);
    try expectColor(&kt, "size", colors.propertyColor());
}

test "a template literal goes on to the next line, its escapes and interpolations too" {
    var l = try lex(hl.language("js"), "const t = `a\n\\t${b}\nc`;");
    defer l.deinit();
    try expectColor(&l, "\\t", colors.escapeColor());
    try expectColor(&l, "${", colors.escapeColor());
    try testing.expectEqual(hl.State.none, l.state);
    var py = try lex(hl.language("py"), "s = f\"\"\"x\ny\"\"\"\nz = 1");
    defer py.deinit();
    try expectColor(&py, "1", colors.number);
}

test "decorators, annotations and directives" {
    var py = try lex(hl.language("python"), "@app.route(\"/\")\ndef index(): pass");
    defer py.deinit();
    try expectColor(&py, "@app.route", colors.attributeColor());
    try expectColor(&py, "index", colors.function);
    var java = try lex(hl.language("java"), "@Override public String toString() {}");
    defer java.deinit();
    try expectColor(&java, "@Override", colors.attributeColor());
    var c = try lex(hl.language("c"), "#include <stdio.h>\n  #define N 10\nint x = N; // #if not here");
    defer c.deinit();
    try expectColor(&c, "#include", colors.attributeColor());
    try expectColor(&c, "#define", colors.attributeColor());
    try expectColor(&c, "N", colors.type);
    try expectColor(&c, "10", colors.number);
    // Zig's @builtins stay functions.
    var z = try lex(hl.language("zig"), "const std = @import(\"std\");");
    defer z.deinit();
    try expectColor(&z, "@import", colors.function);
}

test "members after a dot; ranges and enum literals aren't" {
    var l = try lex(hl.language("ts"), "a.b.c(d[0].e, f.G);");
    defer l.deinit();
    try expectColor(&l, "b", colors.propertyColor());
    try expectColor(&l, "c", colors.function);
    try expectColor(&l, "e", colors.propertyColor());
    try expectColor(&l, "G", colors.propertyColor());
    try testing.expect(l.plain("a."));
    var z = try lex(hl.language("zig"), "const p: P = .{ .x = 1 }; for (0..10) |i| {}");
    defer z.deinit();
    try testing.expect(z.plain("x ="));
    try expectColor(&z, "0", colors.number);
    try expectColor(&z, "10", colors.number);
    // Paths in shell aren't members.
    var sh = try lex(hl.language("sh"), "./build.sh a.out");
    defer sh.deinit();
    try testing.expect(sh.plain("sh a"));
}

test "numbers: hex, binary, separators, exponents, suffixes" {
    var l = try lex(hl.language("rs"), "let a = 0xFF_u8 + 0b1010 + 1_000_000 + 1.5e-3 + 2E+10f32 + 7usize;");
    defer l.deinit();
    for ([_][]const u8{ "0xFF_u8", "0b1010", "1_000_000", "1.5e-3", "2E+10f32", "7usize" }) |n| try expectColor(&l, n, colors.number);
}

test "Rust: lifetimes, chars, raw strings over lines, byte strings, macros, attributes" {
    var l = try lex(hl.language("rust"),
        \\#[derive(Debug, Clone)]
        \\fn f<'a>(x: &'a str) -> char { 'x' }
        \\let r = r#"a "quoted" "#; let b = b"\x00";
        \\println!("{}", vec![1]);
        \\let long = r##"one
        \\two"## ;
    );
    defer l.deinit();
    try expectColor(&l, "#[derive(Debug, Clone)]", colors.attributeColor());
    try expectColor(&l, "'a", colors.attributeColor());
    try expectColor(&l, "'x'", colors.string);
    try expectColor(&l, "r#\"a \"quoted\" \"#", colors.string);
    try expectColor(&l, "\\x00", colors.escapeColor());
    try expectColor(&l, "println!", colors.function);
    try expectColor(&l, "vec!", colors.function);
    try testing.expectEqual(colors.function, l.colorOf("f", 1).?);
    try expectColor(&l, "two\"##", colors.string);
    try testing.expectEqual(hl.State.none, l.state);
    var open = try lex(hl.language("rust"), "let s = r#\"open");
    defer open.deinit();
    try testing.expectEqual(hl.State.raw1, open.state);
}

test "a language without a lexer gets the fallback's; text gets none" {
    try testing.expect(hl.languageOrAuto("mojo") == &@import("highlight_langs.zig").auto);
    try testing.expect(hl.languageOrAuto("text") == null);
    try testing.expect(hl.languageOrAuto("") == null);
    try testing.expect(hl.languageOrAuto(" log ") == null);
    try testing.expect(hl.languageOrAuto("rust") == hl.language("rust"));
    const auto = hl.languageOrAuto("odin-ish");
    var l = try lex(auto,
        \\#include "x.h"
        \\// a comment
        \\fn main() { let s = "hi\n"; color = #ff8800; x-- }
        \\-- a SQL comment
        \\# a shell comment
        \\@decorator def g(): return None
        \\/* open
        \\still */ y = 'c'; z = `tpl`
    );
    defer l.deinit();
    try expectColor(&l, "#include", colors.attributeColor());
    try expectColor(&l, "// a comment", colors.comment);
    try expectColor(&l, "fn", colors.keyword);
    try expectColor(&l, "main", colors.function);
    try expectColor(&l, "\\n", colors.escapeColor());
    try expectColor(&l, "#ff8800", colors.number);
    try testing.expect(l.plain("x--"));
    try expectColor(&l, "-- a SQL comment", colors.comment);
    try expectColor(&l, "# a shell comment", colors.comment);
    try expectColor(&l, "@decorator", colors.attributeColor());
    try expectColor(&l, "g", colors.function);
    try expectColor(&l, "None", colors.number);
    try expectColor(&l, "still */", colors.comment);
    try expectColor(&l, "'c'", colors.string);
    try expectColor(&l, "`tpl`", colors.string);
}

test "a theme without the finer colors falls back to the coarser" {
    var c = colors;
    c.escape = null;
    c.attribute = null;
    c.property = null;
    try testing.expectEqual(c.string, c.escapeColor());
    try testing.expectEqual(c.type, c.attributeColor());
    try testing.expectEqual(c.key, c.propertyColor());
}

test "linear time: braces that never close, quotes that never close" {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(types.Span) = .empty;
    // Each a line of 200 KB; quadratic would take minutes.
    const n = 200_000;
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "py", "f\"{ " },
        .{ "js", "`${ " },
        .{ "rb", "\"#{ " },
        .{ "auto", "'a " },
        .{ "rust", "r#\"" },
        .{ "c", "/* " },
        .{ "auto", "#[ " },
    };
    for (cases) |cs| {
        const src = try a.alloc(u8, n);
        for (src, 0..) |*b, k| b.* = cs[1][k % cs[1].len];
        const lang = if (std.mem.eql(u8, cs[0], "auto")) hl.languageOrAuto("x") else hl.language(cs[0]);
        const t0 = std.Io.Clock.awake.now(testing.io);
        out.clearRetainingCapacity();
        _ = hl.highlight(a, lang.?, src, .none, 0, colors, &out);
        const ms = @divTrunc(t0.durationTo(std.Io.Clock.awake.now(testing.io)).nanoseconds, std.time.ns_per_ms);
        try testing.expect(ms < 2000);
    }
}

// `lineState`, which skips the spans and what words are, leaves the state
// `line` leaves, line after line, in every kind of code.
test "highlight: lineState leaves the states line leaves" {
    const langs = [_][]const u8{ "zig", "ts", "go", "py", "json", "sh", "c", "rs", "java", "kt", "rb", "php", "lua", "sql", "ps1", "yaml", "toml", "css", "hs", "ml", "ex", "clj", "nix", "jl", "hcl", "r", "pl", "nim", "html", "md", "diff", "tex" };
    const src =
        \\const a = "x /* not */ y"; // done
        \\/* a block
        \\   still in it */ let b = `tpl ${c}
        \\still \` going` + 'q';
        \\s = """triple
        \\inside ''' "" """ + f"{x}" + r"raw\" + b'y'
        \\x = r#"rust raw "# still"# + r##"two"##; 'a lifetime
        \\--[[ lua block ]] -- line {- haskell -} (* ml *) #| lisp |#
        \\@decorator def fn(x): return x # comment
        \\<div class="a"><!-- open
        \\--> <script>let s = "</script>";</script>
        \\\\ zig multiline "string
        \\$var ${braced} @attr #include <x> 0x1F 1e9 x--y
    ;
    for (langs) |name| {
        const lang = hl.language(name) orelse continue;
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const ar = arena.allocator();
        var out: std.ArrayList(types.Span) = .empty;
        var a: hl.State = .none;
        var b: hl.State = .none;
        var it = std.mem.splitScalar(u8, src, '\n');
        while (it.next()) |l| {
            out.clearRetainingCapacity();
            a = hl.line(ar, lang, l, a, 0, colors, &out);
            out.clearRetainingCapacity();
            b = hl.lineState(ar, lang, l, b, colors, &out);
            try testing.expectEqual(a, b);
        }
    }
}
