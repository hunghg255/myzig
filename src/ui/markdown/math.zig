//! Math in Markdown, with OpenCode's delimiter rules
//! (`packages/ui/src/context/marked-parser.tsx`, as Rune reads them), so
//! prices and shell variables stay text: `$0.60 to $12.50`, `$5.00/$6.00`
//! and `$HOME/$USER` hold no math.
//!
//! - In a line: `$…$`, opened before a non-space and not after an ASCII
//!   letter or digit, closed after a non-space and not before an ASCII
//!   letter, digit or `_`; `$$…$$`; `\(…\)` and `\[…\]`. None spans lines.
//! - A display equation: `$$` or `\[` alone on a line, through `$$` or
//!   `\]` alone on one (a code block whose language is `math`, as a
//!   ```` ```math ```` fence is). Its TeX lines are not Markdown: `---`,
//!   `- x` or `> 0` stay in it. A blank line ends one never closed.
//!
//! Each search for a closer that fails remembers where it stopped, so a
//! line of openers is read once (`Seen`).
const std = @import("std");

/// Where searches for `\)` and `\]` stopped finding none: an opener at
/// `k` with `k + 2 <= paren` (or `bracket`) has none either.
pub const Seen = struct { paren: usize = 0, bracket: usize = 0 };

/// Math found at `s[i]`: its TeX `s[a..b]`, its end, and whether it is
/// display math (`$$` or `\[`).
pub const Found = struct { a: usize, b: usize, end: usize, display: bool };

/// The math at `s[i]`, a `$` or a `\` before `(` or `[`.
pub fn at(s: []const u8, i: usize, seen: *Seen) ?Found {
    if (s[i] == '$') {
        if (i + 1 < s.len and s[i + 1] == '$') return displayAt(s, i);
        return inlineAt(s, i);
    }
    if (s[i] != '\\' or i + 1 >= s.len) return null;
    const paren = s[i + 1] == '(';
    if (!paren and s[i + 1] != '[') return null;
    const slot = if (paren) &seen.paren else &seen.bracket;
    if (i + 2 <= slot.*) return null;
    const close: u8 = if (paren) ')' else ']';
    var j = i + 2;
    while (j < s.len) {
        switch (s[j]) {
            '\n' => break,
            '\\' => {
                if (j + 1 < s.len and s[j + 1] == close) {
                    if (std.mem.trim(u8, s[i + 2 .. j], " \t").len == 0) return null;
                    return .{ .a = i + 2, .b = j, .end = j + 2, .display = !paren };
                }
                if (j + 1 < s.len and s[j + 1] == '\n') break;
                j += 2;
            },
            else => j += 1,
        }
    }
    slot.* = @min(j, s.len);
    return null;
}

/// `$$…$$` on one line, its TeX not empty.
fn displayAt(s: []const u8, i: usize) ?Found {
    if (i + 4 >= s.len or s[i + 2] == '$') return null;
    var j = i + 2;
    while (j + 1 < s.len) {
        switch (s[j]) {
            '\n' => return null,
            '\\' => {
                if (s[j + 1] == '\n') return null;
                j += 2;
            },
            '$' => {
                if (s[j + 1] == '$') return if (j > i + 2) .{ .a = i + 2, .b = j, .end = j + 2, .display = true } else null;
                j += 1;
            },
            else => j += 1,
        }
    }
    return null;
}

/// `$…$` on one line, by OpenCode's rules (above).
fn inlineAt(s: []const u8, i: usize) ?Found {
    if (i > 0 and std.ascii.isAlphanumeric(s[i - 1])) return null;
    if (i + 1 >= s.len) return null;
    const first = s[i + 1];
    if (std.ascii.isWhitespace(first) or first == '$') return null;
    var j = i + 1;
    // Whether the TeX so far ends in a non-space (or an escaped character).
    var solid = false;
    while (j < s.len) {
        switch (s[j]) {
            '\n' => return null,
            '\\' => {
                if (j + 1 >= s.len or s[j + 1] == '\n') return null;
                solid = !std.ascii.isWhitespace(s[j + 1]);
                j += 2;
            },
            '$' => {
                const blocked = j + 1 < s.len and (std.ascii.isAlphanumeric(s[j + 1]) or s[j + 1] == '_');
                return if (solid and !blocked) .{ .a = i + 1, .b = j, .end = j + 1, .display = false } else null;
            },
            else => |c| {
                solid = !std.ascii.isWhitespace(c);
                j += 1;
            },
        }
    }
    return null;
}

/// The closer of a display equation `line[i..]` opens, alone on its line:
/// `$` for `$$`, `\` for `\[`; else 0.
pub fn fenceOpen(line: []const u8, i: usize) u8 {
    const s = std.mem.trimEnd(u8, line[i..], " \t\r");
    if (std.mem.eql(u8, s, "$$")) return '$';
    if (std.mem.eql(u8, s, "\\[")) return '\\';
    return 0;
}

/// Whether `line[i..]` alone closes a display equation opened by `c`.
pub fn fenceCloses(line: []const u8, i: usize, c: u8) bool {
    const s = std.mem.trimEnd(u8, line[i..], " \t\r");
    return std.mem.eql(u8, s, if (c == '$') "$$" else "\\]");
}

fn tex(s: []const u8) ?[]const u8 {
    var seen: Seen = .{};
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '$' or s[i] == '\\') if (at(s, i, &seen)) |f| return s[f.a..f.b];
    }
    return null;
}

test "OpenCode's dollar rules" {
    const t = std.testing;
    try t.expectEqualStrings("e^x", tex("computes $e^x$, where").?);
    try t.expectEqualStrings("z_i", tex("logits $z_i$.").?);
    try t.expectEqualStrings("\\frac{a}{b}", tex("is $$\\frac{a}{b}$$ here").?);
    try t.expectEqualStrings("\\sqrt{a}", tex("and \\(\\sqrt{a}\\)").?);
    try t.expectEqualStrings("x", tex("\\[x\\]").?);
    try t.expectEqualStrings("a \\$ b", tex("$a \\$ b$").?);
    // Prices, shell variables, spaces inside, words around: text.
    try t.expect(tex("costs $0.60 to $12.50 a month") == null);
    try t.expect(tex("$5.00/$6.00") == null);
    try t.expect(tex("$HOME/$USER") == null);
    try t.expect(tex("a$x$ b") == null);
    try t.expect(tex("$ x$ and $x $") == null);
    try t.expect(tex("$x$y") == null);
    try t.expect(tex("$x\ny$") == null);
    try t.expect(tex("$$$$ and \\(\\) and \\( \\)") == null);
}

test "display fences" {
    const t = std.testing;
    try t.expectEqual(@as(u8, '$'), fenceOpen("  $$  ", 2));
    try t.expectEqual(@as(u8, '\\'), fenceOpen("\\[", 0));
    try t.expectEqual(@as(u8, 0), fenceOpen("$$ x", 0));
    try t.expectEqual(@as(u8, 0), fenceOpen("$$$", 0));
    try t.expect(fenceCloses("$$\r", 0, '$'));
    try t.expect(fenceCloses("\\]", 0, '\\'));
    try t.expect(!fenceCloses("\\]", 0, '$'));
}

test "a line of openers is read once" {
    var buf: [3 * 4000]u8 = undefined;
    for (0..4000) |k| @memcpy(buf[k * 3 ..][0..3], "\\( ");
    var seen: Seen = .{};
    var i: usize = 0;
    var steps: usize = 0;
    while (i < buf.len) : (i += 1) if (buf[i] == '\\') {
        const before = seen.paren;
        try std.testing.expect(at(&buf, i, &seen) == null);
        if (seen.paren != before) steps += 1;
    };
    try std.testing.expectEqual(@as(usize, 1), steps);
}
