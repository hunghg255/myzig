//! Restarting inside a growing table, code block or list (`restart.zig`):
//! after every append, the blocks are those of the same text parsed
//! whole, and the work per row, line or item appended stays bounded.
const std = @import("std");
const doc = @import("document.zig");
const html = @import("html.zig");
const testing = std.testing;
const Document = doc.Document;

/// Every block as parsed: what it is, where, and its content.
fn signature(d: *Document, out: *std.ArrayList(u8)) void {
    const gpa = testing.allocator;
    out.print(gpa, "tail {d} cut {d}\n", .{ d.tail, d.cut }) catch unreachable;
    for (0..d.len()) |k| {
        const i: u32 = @intCast(k);
        const b = d.block(i).*;
        out.print(gpa, "{s} p{d} n{d} {d}-{d} o{} t{} l{d} #{d} {s} c{d} h{} [", .{ @tagName(b.kind), b.parent, b.next, b.start, b.end, b.open, b.tight, b.level, b.number, @tagName(b.task), b.columns, b.header }) catch unreachable;
        if (b.kind != .root) d.contentInto(i, out, gpa) catch unreachable;
        out.appendSlice(gpa, "]\n") catch unreachable;
    }
    for (d.defs.items) |df| out.print(gpa, "def {s} {s} {d}\n", .{ df.key, df.dest, df.at }) catch unreachable;
}

/// Appends `src` in the chunks `step` gives, checking after each that the
/// document is the prefix parsed whole.
fn expectStreamed(src: []const u8, ext: doc.Extensions, streaming: bool, steps: []const usize) !void {
    const gpa = testing.allocator;
    var d = Document.init(gpa, ext);
    defer d.deinit();
    d.setStreaming(streaming);
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    var want: std.ArrayList(u8) = .empty;
    defer want.deinit(gpa);
    var i: usize = 0;
    var k: usize = 0;
    while (i < src.len) : (k += 1) {
        const e = @min(src.len, i + steps[k % steps.len]);
        d.append(src[i..e]);
        i = e;
        var w = Document.init(gpa, ext);
        defer w.deinit();
        w.setStreaming(streaming);
        w.set(src[0..e]);
        got.clearRetainingCapacity();
        want.clearRetainingCapacity();
        signature(&d, &got);
        signature(&w, &want);
        if (!std.mem.eql(u8, got.items, want.items)) {
            std.debug.print("appended to {d} of:\n{s}\n", .{ e, src });
            try testing.expectEqualStrings(want.items, got.items);
        }
    }
    d.setStreaming(false);
    const whole = html.toHtml(gpa, src, ext);
    defer gpa.free(whole);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    html.render(&d, gpa, &out);
    try testing.expectEqualStrings(whole, out.items);
}

fn expectAllWays(src: []const u8) !void {
    for ([_]bool{ false, true }) |streaming| {
        for ([_][]const usize{ &.{1}, &.{3}, &.{ 7, 2, 11 } }) |steps| {
            try expectStreamed(src, .gfm, streaming, steps);
        }
    }
}

test "tables, code and lists streamed: after every append, as parsed whole" {
    const cases = [_][]const u8{
        "| a | b |\n|---|:-:|\n| 1 | 2 |\n| 3 | 4 |\n| 5 |\n| 6 | 7 | 8 |\n\nafter\n",
        "| a | b |\n|---|---|\n| 1 | 2 |\n> quote\n| x | y |\n|---|---|\n| z | w |\n",
        "para\n| a | b |\n|---|---|\n| 1 | 2 |\n- item\n",
        "| a |\n|---|\n| `x \\| y` |\n| **b |\n|\n\n| a |\n|---|\n",
        "```zig\nconst a = 1;\n\n  b\n```\nafter\n~~~\nx\n~~~~\n````\nopen\n```\n",
        "- a\n- b\n- c\n\n- d\n- e\n",
        "1. one\n2. two\n   - x\n   - y\n\n   more\n3. three\n10) other\n",
        "- a\n-\n- b\n---\n- c\n- d\n  lazy\nlazy too\n- e\n\n\n- f\n",
        "- [ref]\n- b\n- [x]: /url\n- c\n\n[ref]: /there\n",
        "- a\n- b\n  ```\n  code\n\n  ```\n- c\n  > q\n  > r\n- d\n\n  e\n",
        "* a\n* b\n+ c\n+ d\n1. e\n2. f\n1) g\n",
        "- a\n- b\n\n\n  c\n- d\n    indented\n- e\n\tf\n",
        "- a\n- b\nc\n===\n- d\n- e\n  f\n  ---\n- g\n  | h |\n  |---|\n  | i |\n",
        "- a\r\n- b\r\n- c\rd\r\n\r\n| a |\r\n|---|\r\n| b |\r\n",
        "    code\n- a\n- b\n\n      more code\n- c\n",
        "- a\n - b\n  - c\n   - d\n    - e\n- f\n",
        "- a\n- <div>\n  x\n\n- c\n- <!-- x\n\n  -->\n- d\n",
        "- a\n- b\n\n---\nx\n- c\n- d\n\n- -\n",
    };
    for (cases) |c| try expectAllWays(c);
}

/// A few lines of random block syntax: lists, tables, code, quotes,
/// blank lines, definitions, underlines.
fn randomDoc(r: std.Random, out: *std.ArrayList(u8)) void {
    const gpa = testing.allocator;
    const lines = [_][]const u8{
        "- item",      "1. first",     "2) second", "  - nested",   "   continued", "* star",
        "",            "",             "text",      "lazy line",    "---",          "===",
        "| a | b |",   "|---|---|",    "| 1 | 2 |", "| 3 |",        "```",          "```zig",
        "~~~",         "    indented", "> quote",   "> - in quote", "[x]: /url",    "[x] use",
        "- [ ] task",  "- [x] done",   "  ```",     "# head",       "\tTab",        "<div>",
        "  | c | d |", "  |---|---|",  "-",         "1.",           "  [y]: /y",    "+ plus",
    };
    const n = 4 + r.uintLessThan(usize, 24);
    for (0..n) |_| {
        out.appendSlice(gpa, lines[r.uintLessThan(usize, lines.len)]) catch unreachable;
        out.append(gpa, '\n') catch unreachable;
    }
    if (r.boolean()) _ = out.pop();
}

test "random block syntax streamed: after every append, as parsed whole" {
    var prng: std.Random.DefaultPrng = .init(0x6d64);
    const r = prng.random();
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(testing.allocator);
    for (0..800) |_| {
        src.clearRetainingCapacity();
        randomDoc(r, &src);
        const step = 1 + r.uintLessThan(usize, 9);
        try expectStreamed(src.items, .gfm, r.boolean(), &.{ step, 1 + step / 2 });
    }
}

/// Bytes the block parser read per piece appended, at most.
fn maxParsedPerPiece(head: []const u8, piece: []const u8, n: usize) !usize {
    const gpa = testing.allocator;
    var d = Document.init(gpa, .{});
    defer d.deinit();
    d.setStreaming(true);
    d.set(head);
    var worst: usize = 0;
    for (0..n) |_| {
        const before = d.stats.parsed_bytes;
        // A byte at a time, as tokens come.
        for (0..piece.len) |k| d.append(piece[k .. k + 1]);
        worst = @max(worst, (d.stats.parsed_bytes - before) / piece.len);
    }
    return worst;
}

test "a growing table, code block or list parses its last row, line or item again, not all of it" {
    // Per byte appended, the parser reads at most the row (line) being
    // written, the same at row 500 as at row 1; in a list, the item being
    // written and, until its first line is complete, the one before.
    const row = "| 12 | item **34** | 5.6 ms | ok |\n";
    try testing.expect(try maxParsedPerPiece("| # | Name | Time | Status |\n|---:|---|---:|:---:|\n", row, 500) <= row.len);
    const line = "    const value = compute(1, \"text\") + 2; // note\n";
    try testing.expect(try maxParsedPerPiece("```zig\n", line, 500) <= line.len);
    const item = "1. Step: the cache keeps each block.\n   - nested, a sentence.\n";
    try testing.expect(try maxParsedPerPiece("1. First.\n", item, 300) <= 2 * item.len);
}

test "setStream: a key kept while the text grows appends; a new key or other text parses again" {
    const gpa = testing.allocator;
    var d = Document.init(gpa, .{});
    defer d.deinit();
    const text = "# Title\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- one\n- two\n\nThe end.";
    var i: usize = 0;
    while (i < text.len) : (i += 4) d.setStream(text[0..@min(text.len, i + 4)], 7);
    const gen = d.generation;
    var whole = Document.parse(gpa, text, .{});
    defer whole.deinit();
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    var want: std.ArrayList(u8) = .empty;
    defer want.deinit(gpa);
    signature(&d, &got);
    signature(&whole, &want);
    try testing.expectEqualStrings(want.items, got.items);
    // The same text again: nothing parsed.
    const bytes = d.stats.parsed_bytes;
    d.setStream(text, 7);
    try testing.expectEqual(bytes, d.stats.parsed_bytes);
    try testing.expectEqual(gen, d.generation);
    // Edited under the same key, longer but its start differs: parsed
    // again whole, as the text is.
    const edited = "#" ++ text ++ " More.";
    d.setStream(edited, 7);
    try testing.expect(d.generation != gen);
    var w2 = Document.parse(gpa, edited, .{});
    defer w2.deinit();
    got.clearRetainingCapacity();
    want.clearRetainingCapacity();
    signature(&d, &got);
    signature(&w2, &want);
    try testing.expectEqualStrings(want.items, got.items);
    d.setStream("# Title\n\nOther text.", 7);
    try testing.expectEqual(@as(u32, 3), d.len());
    // A new key, the text replaced by a longer one: parsed again whole.
    const g2 = d.generation;
    d.setStream("Another reply, longer than the one before it was.", 8);
    try testing.expect(d.generation != g2);
    try testing.expectEqual(@as(u32, 2), d.len());
    // Shorter under the same key: parsed again whole.
    d.setStream("Another", 8);
    try testing.expectEqual(@as(u32, 2), d.len());
    try testing.expectEqual(@as(u32, 7), d.block(1).end);
}
