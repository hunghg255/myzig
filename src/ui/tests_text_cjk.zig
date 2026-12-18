//! Chinese, Japanese and Korean text: paragraphs and text areas wrap
//! between ideographs and kana by kinsoku (`linebreak.zig`), Korean and
//! Latin at spaces; an input method's composition shows inline in fields
//! and text areas, and its result replaces it. Whatever font the system
//! has for CJK (or none: the missing glyph's box), the breaks are the
//! same, so the tests check rules, not pixels.
const std = @import("std");
const ui = @import("ui.zig");
const text = @import("text.zig");
const types = @import("types.zig");
const linebreak = @import("linebreak.zig");
const tl = @import("textlayout.zig");
// Its own tests take myzig's layout.
const rows_mod = if (text.portable) @import("text_rows.zig") else struct {};
const utf8 = @import("utf8.zig");
const testing = std.testing;

const japanese = "「吾輩は猫である」。名前はまだ無い。どこで生れたかとんと見当がつかぬ。何でも薄暗いじめじめした所でニャーニャー泣いていた事だけは記憶している。";

fn firstCp(s: []const u8) u21 {
    if (s.len == 0) return 0;
    return utf8.decode(s[0..@min(s.len, utf8.seqLen(s[0]))]) catch 0;
}

fn lastCp(s: []const u8) u21 {
    if (s.len == 0) return 0;
    var j = s.len - 1;
    while (j > 0 and (s[j] & 0xc0) == 0x80) j -= 1;
    return utf8.decode(s[j..]) catch 0;
}

/// myzig's own layout (CoreText wraps on a Mac, by its own rules).
fn system() !text.TextSystem {
    if (!text.portable) return error.SkipZigTest;
    return text.TextSystem.init(testing.allocator);
}

/// Lines of a paragraph: every byte in one, none wider than `max`, none
/// starting with a closer or ending with an opener.
fn expectKinsoku(s: []const u8, cuts: []const [2]usize) !void {
    var at: usize = 0;
    for (cuts) |r| {
        try testing.expect(r[0] >= at);
        at = r[1];
        const line = s[r[0]..r[1]];
        if (r[0] > 0) try testing.expect(!linebreak.closes(firstCp(line)));
        if (r[1] < s.len) try testing.expect(!linebreak.opens(lastCp(line)));
    }
    try testing.expectEqual(s.len, at);
}

test "a Japanese paragraph wraps between characters, by kinsoku" {
    var ts = try system();
    defer ts.deinit();
    const style: types.TextStyle = .{ .size = 14 };
    const whole = ts.width(japanese, style);
    const max = whole / 6;
    const lines = ts.wrap(japanese, style, max);
    // Without spaces it still wraps, about six lines, each within the width.
    try testing.expect(lines.len >= 6);
    var cuts: [64][2]usize = undefined;
    for (lines, 0..) |l, k| {
        try testing.expect(l.width <= max + 0.5);
        cuts[k] = .{ l.start, l.end };
    }
    try expectKinsoku(japanese, cuts[0..lines.len]);
}

test "a mixed paragraph breaks at spaces in Latin and hangul, between ideographs" {
    var ts = try system();
    defer ts.deinit();
    const style: types.TextStyle = .{ .size = 14 };
    const s = "myzig는 데스크톱 앱 프레임워크입니다 和中文混排 and English words";
    const lines = ts.wrap(s, style, ts.width("프레임워크입니다", style) + 2);
    try testing.expect(lines.len >= 3);
    for (lines) |l| {
        const line = s[l.start..l.end];
        // A line breaks after a space or next to an ideograph; never
        // inside a Latin or Korean word.
        if (l.start > 0) {
            const before = s[l.start - 1];
            try testing.expect(before == ' ' or linebreak.before(s, l.start));
        }
        try testing.expect(line.len > 0);
    }
}

test "a Latin paragraph keeps its breaks" {
    var ts = try system();
    defer ts.deinit();
    const style: types.TextStyle = .{ .size = 14 };
    const s = "The quick brown fox jumps over the lazy dog";
    for (ts.wrap(s, style, ts.width("The quick brown", style) + 1)) |l| {
        if (l.start > 0) try testing.expectEqual(@as(u8, ' '), s[l.start - 1]);
    }
}

test "text area rows wrap Japanese the same way, glyph walk and logical widths" {
    if (!text.portable) return error.SkipZigTest;
    var ts = try system();
    defer ts.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const style: types.TextStyle = .{ .size = 14 };
    const lay = ts.layout(japanese, style);
    const w = lay.width / 5;
    const walk = tl.breakRows(a, lay, japanese, w);
    const logical = rows_mod.breakRows(a, lay, japanese, w);
    try testing.expectEqualSlices(u32, walk, logical);
    try testing.expect(walk.len >= 5);
    var cuts: [64][2]usize = undefined;
    for (walk, 0..) |r, k| cuts[k] = .{ r, if (k + 1 < walk.len) walk[k + 1] else japanese.len };
    try expectKinsoku(japanese, cuts[0..walk.len]);
}

const Field = struct {
    buf: ui.TextBuffer = .{},
    ta: ui.TextArea,
    area: bool = false,
    fn view(s: *Field, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        if (s.area) {
            _ = ui.textArea(c, &s.ta, .{ .placeholder = "Type", .width = .{ .px = 240 } });
        } else _ = ui.textField(c, &s.buf, .{ .placeholder = "Type", .width = .{ .px = 240 } });
    }
};

test "a composition shows inline, then its result replaces it" {
    inline for (.{ false, true }) |area| {
        var s: Field = .{ .area = area, .ta = .init(testing.allocator, "") };
        defer s.ta.deinit();
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Field.view), .{});
        defer t.deinit();
        try t.clickText("Type");
        t.typeText("A");
        // Composing: the text shows, marked, with the caret in it.
        t.textOps(&.{.{ .set_marked = .{ .text = "にほん", .sel_start = 9, .sel_len = 0 } }});
        const f = t.ctx.focused_text.?;
        try testing.expectEqualStrings("Aにほん", f.text);
        try testing.expectEqual(@as(?[2]usize, .{ 1, 10 }), f.marked);
        try testing.expectEqual(@as(usize, 10), f.caret);
        try testing.expect(t.findText("Aにほん") != null);
        // Converted, then committed: the result in its place, unmarked.
        t.textOps(&.{.{ .set_marked = .{ .text = "日本", .sel_start = 6, .sel_len = 0 } }});
        t.textOps(&.{.{ .insert = "日本" }});
        const g = t.ctx.focused_text.?;
        try testing.expectEqualStrings("A日本", g.text);
        try testing.expect(g.marked == null);
        // An empty composition after the result changes nothing.
        t.textOps(&.{.{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } }});
        try testing.expectEqualStrings("A日本", t.ctx.focused_text.?.text);
        // A composition cancelled (emptied) takes its text away.
        t.textOps(&.{.{ .set_marked = .{ .text = "ご", .sel_start = 3, .sel_len = 0 } }});
        t.textOps(&.{.{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } }});
        try testing.expectEqualStrings("A日本", t.ctx.focused_text.?.text);
        try testing.expect(t.ctx.focused_text.?.marked == null);
    }
}
