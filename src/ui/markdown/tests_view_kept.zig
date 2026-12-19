//! Settled blocks kept by memos (`view_chunks.zig`) and tables' settled
//! rows (`view_table.zig`): they show what blocks built every frame show,
//! their links, hover, selection and Copy answer, and only the blocks
//! still being written run each frame.
const std = @import("std");
const ui = @import("../ui.zig");
const md = @import("view.zig");
const testing = std.testing;

const svg_bytes = "<svg xmlns='http://www.w3.org/2000/svg' width='12' height='12'><rect width='12' height='12' fill='red'/></svg>";

const Page = struct {
    src: []const u8,
    /// Null shows the page without a state: parsed and built whole each frame.
    state: ?md.Markdown,
    opts: md.Options = .{},
    last: md.Result = .{},
    clicked: ?[]const u8 = null,
    copied: ?[]const u8 = null,
    /// Images read, and whether the reader has them yet.
    reads: usize = 0,
    loaded: bool = true,

    fn read(ctx: *anyopaque, _: *ui.Context, _: []const u8) ?md.Image {
        const p: *Page = @ptrCast(@alignCast(ctx));
        p.reads += 1;
        return if (p.loaded) .{ .key = "img", .bytes = svg_bytes, .svg = true } else null;
    }

    fn view(p: *Page, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        defer ui.end(c);
        var o = p.opts;
        o.state = if (p.state) |*s| s else null;
        p.last = md.markdown(c, p.src, o);
        if (p.last.link) |l| p.clicked = l;
        if (p.last.copied) |s| p.copied = s;
    }
};

/// 40 short blocks: a heading, paragraphs with links, a list, code and a
/// table, then paragraphs to the end.
fn longDoc(gpa: std.mem.Allocator) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(gpa, "# Kept\n\nSee [the docs](https://example.com/docs) here.\n\n```zig\nconst x = 1;\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- one\n- two\n\n");
    for (0..36) |k| try out.print(gpa, "Paragraph {d} of text.\n\n", .{k});
    try out.appendSlice(gpa, "The end");
    return out.toOwnedSlice(gpa);
}

/// The same instances, but for positions apart by float rounding (a
/// row in a kept group is placed from the group's top, not the table's)
/// and glyphs' places in the atlas (`uv`), which follow the order text
/// was first drawn in.
fn sameInstances(a: *ui.Tester, b: *ui.Tester) !void {
    try testing.expectEqual(b.instances.items.len, a.instances.items.len);
    const wa = std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(a.instances.items));
    const wb = std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(b.instances.items));
    const words = @sizeOf(@TypeOf(a.instances.items[0])) / 4;
    const uv = @offsetOf(@TypeOf(a.instances.items[0]), "uv") / 4;
    for (wa, wb, 0..) |x, y, k| if (x != y and !(k % words >= uv and k % words < uv + 4)) {
        const fx: f32 = @bitCast(x);
        const fy: f32 = @bitCast(y);
        const d = @abs(fx - fy);
        if (!(d <= 1e-3 * @max(1, @abs(fy)))) {
            std.debug.print("instance {d}, word {d}: {d} / {d}\n", .{ k / words, k % words, fx, fy });
            return error.TestExpectedEqual;
        }
    };
}

test "kept chunks show what blocks built every frame show" {
    const gpa = testing.allocator;
    const src = try longDoc(gpa);
    defer gpa.free(src);
    var kept: Page = .{ .src = src, .state = .init(gpa) };
    defer kept.state.?.deinit();
    var built: Page = .{ .src = src, .state = null };
    var a: ui.Tester = undefined;
    try a.init(gpa, .init(&kept, Page.view), .{ .width = 480, .height = 2400 });
    defer a.deinit();
    var b: ui.Tester = undefined;
    try b.init(gpa, .init(&built, Page.view), .{ .width = 480, .height = 2400 });
    defer b.deinit();
    for (0..4) |_| {
        a.frame();
        b.frame();
        try sameInstances(&a, &b);
    }
    try testing.expect(a.ctx.island.memos.count() > 0);
    // Narrower, the text wraps again in both.
    a.resize(300, 2400);
    b.resize(300, 2400);
    for (0..4) |_| {
        a.frame();
        b.frame();
        try sameInstances(&a, &b);
    }
}

test "links, hover, Copy and selection answer in kept chunks" {
    const gpa = testing.allocator;
    const src = try longDoc(gpa);
    defer gpa.free(src);
    var p: Page = .{ .src = src, .state = .init(gpa) };
    defer p.state.?.deinit();
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&p, Page.view), .{ .width = 480, .height = 2400 });
    defer t.deinit();
    for (0..4) |_| t.frame();
    var r: ui.Rect = undefined;
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (std.mem.indexOf(u8, tx.str, "the docs") != null) {
            r = n.rect;
        },
        else => {},
    };
    const lay = t.text.layout("See the d", .{ .size = 14, .leading = 1.45, .wrap = true });
    t.moveTo(r.x + lay.width, r.y + r.h / 2);
    try testing.expectEqualStrings("https://example.com/docs", p.last.hovered_link.?);
    t.click(r.x + lay.width, r.y + r.h / 2);
    try testing.expectEqualStrings("https://example.com/docs", p.clicked.?);
    try t.clickText("Copy");
    try testing.expectEqualStrings("const x = 1;", p.copied.?);
    // A selection from a kept chunk to the blocks built after it.
    const first = t.findText("Paragraph 0 of text.").?;
    const last = t.findText("The end").?;
    t.drag(first.x + 1, first.y + first.h / 2, last.x + last.w - 1, last.y + last.h / 2);
    const sel = t.ctx.selection.text.items;
    try testing.expect(std.mem.indexOf(u8, sel, "Paragraph 0 of text.") != null);
    try testing.expect(std.mem.indexOf(u8, sel, "Paragraph 35 of text.") != null);
    try testing.expect(std.mem.indexOf(u8, sel, "The end") != null);
}

test "kept chunks do not run; a chunk with an image not read yet runs until it is" {
    const gpa = testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    for (0..40) |k| try src.print(gpa, "Image {d}: ![x](x.svg)\n\n", .{k});
    var p: Page = .{ .src = src.items, .state = .init(gpa) };
    defer p.state.?.deinit();
    p.opts.images = .{ .ctx = &p, .read = Page.read };
    p.loaded = false;
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    for (0..4) |_| t.frame();
    // Not read yet: every block runs each frame.
    p.reads = 0;
    t.frame();
    try testing.expectEqual(40, p.reads);
    p.loaded = true;
    for (0..4) |_| t.frame();
    // Read: the first 32 are kept, the 8 after them run.
    p.reads = 0;
    t.frame();
    try testing.expectEqual(8, p.reads);
}

test "a streamed table keeps its settled rows, and shows what it shows built whole" {
    const gpa = testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    try src.appendSlice(gpa, "| # | Name | Note |\n|--:|---|:-:|\n");
    for (0..120) |k| try src.print(gpa, "| {d} | item **{d}** | [n](https://example.com/{d}) |\n", .{ k, k * 7, k });
    var kept: Page = .{ .src = "", .state = .init(gpa) };
    defer kept.state.?.deinit();
    kept.opts.streaming = true;
    var a: ui.Tester = undefined;
    try a.init(gpa, .init(&kept, Page.view), .{ .width = 480, .height = 4000 });
    defer a.deinit();
    var i: usize = 0;
    while (i < src.items.len) {
        i = @min(src.items.len, i + 9);
        kept.src = src.items[0..i];
        a.frame();
    }
    kept.opts.streaming = false;
    for (0..4) |_| a.frame();
    var built: Page = .{ .src = src.items, .state = null };
    var b: ui.Tester = undefined;
    try b.init(gpa, .init(&built, Page.view), .{ .width = 480, .height = 4000 });
    defer b.deinit();
    for (0..3) |_| b.frame();
    try sameInstances(&a, &b);
    try testing.expect(a.ctx.island.memos.count() >= 3);
}

test "a table past max_table_cells sums up its other rows, and Copy copies it whole" {
    const gpa = testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    try src.appendSlice(gpa, "| a | b |\n|---|---|\n");
    for (0..50) |k| try src.print(gpa, "| {d} | row {d} |\n", .{ k, k });
    var p: Page = .{ .src = src.items, .state = .init(gpa) };
    defer p.state.?.deinit();
    p.opts.max_table_cells = 20;
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&p, Page.view), .{ .width = 480, .height = 900 });
    defer t.deinit();
    // The header and 9 rows: 20 cells.
    try testing.expect(t.hasText("row 8"));
    try testing.expect(!t.hasText("row 9"));
    try testing.expect(t.hasText("… 41 more rows"));
    try t.clickText("Copy");
    try testing.expectEqualStrings(std.mem.trimEnd(u8, src.items, "\n"), p.copied.?);
}
