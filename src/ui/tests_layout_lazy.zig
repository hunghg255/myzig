//! Rows measured without their boxes until arranged (`layout_lazy.zig`):
//! a long list lays out, places and paints as one measured whole, and
//! the rows out of view are never measured.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;

const List = struct {
    offset: f32 = 0,

    fn view(s: *List, c: *Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
        defer c.end();
        _ = c.open(.{ .width = .fill, .offset = .{ .y = -s.offset } }, null);
        defer c.end();
        for (0..200) |k| {
            _ = c.open(.{ .width = .fill, .height = .{ .px = 24 }, .direction = .row, .gap = 6, .align_items = .center, .padding = .xy(8, 0) }, null);
            _ = c.leaf(.{ .width = .{ .px = 12 }, .height = .{ .px = 12 }, .background = .black }, .none, null);
            ui.textf(c, .{ .size = 13 }, "Row {d}", .{k});
            // Wider than the list, one in seven: it still fills, no wider.
            if (k % 7 == 0) ui.text(c, "a label far wider than the list it sits in, on one line", .{ .size = 13 });
            // Wrapping text: measured with its boxes.
            if (k % 11 == 0) ui.text(c, "wrapping text that needs its width", .{ .size = 12, .wrap = true });
            c.end();
            // As wide as their content: measured whole.
            if (k % 13 == 0) {
                _ = c.open(.{ .height = .{ .px = 20 }, .direction = .row, .background = .hex(0xe0e0e5) }, null);
                ui.textf(c, .{ .size = 12 }, "Fit {d}", .{k});
                c.end();
            }
        }
    }
};

test "rows out of view are left unmeasured, laid out and painted as if measured" {
    const gpa = std.testing.allocator;
    var lazy: List = .{};
    var whole: List = .{};
    var a: ui.Tester = undefined;
    var b: ui.Tester = undefined;
    try a.init(gpa, .init(&lazy, List.view), .{ .width = 240, .height = 200 });
    defer a.deinit();
    try b.init(gpa, .init(&whole, List.view), .{ .width = 240, .height = 200 });
    defer b.deinit();
    // Without culling every row is measured with its boxes.
    b.ctx.access.enabled = true;
    for ([_]f32{ 0, 0, 30, 400, 2500, 4400, 100 }) |off| {
        lazy.offset = off;
        whole.offset = off;
        a.frame();
        b.frame();
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(a.instances.items), std.mem.sliceAsBytes(b.instances.items)));
        const x = a.ctx.hits.items;
        const y = b.ctx.hits.items;
        try std.testing.expectEqual(y.len, x.len);
        for (x, y) |h, k| try std.testing.expectEqual(k.rect, h.rect);
        var it = a.ctx.rects.frame.keyIterator();
        while (it.next()) |id| try std.testing.expectEqual(b.ctx.rects.get(id.*).?, a.ctx.rects.get(id.*).?);
        var left: usize = 0;
        for (a.ctx.nodes.items) |n| left += @intFromBool(n.lazy);
        try std.testing.expect(left > 100);
        for (b.ctx.nodes.items) |n| try std.testing.expect(!n.lazy);
    }
}

test "a focused text far out of view is laid out, and the rows around it" {
    const gpa = std.testing.allocator;
    var s: List = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, List.view), .{ .width = 240, .height = 200 });
    defer t.deinit();
    t.frame();
    const id = for (t.ctx.nodes.items) |n| {
        if (n.content == .text and std.mem.eql(u8, n.content.text.str, "Row 150")) break n.id;
    } else return error.NoRow;
    // Out of view: not laid out.
    t.frame();
    try std.testing.expect(t.ctx.rects.get(id) == null);
    // Focused: laid out where it is.
    t.ctx.focus = id;
    t.frame();
    const r = t.ctx.rects.get(id) orelse return error.NotLaidOut;
    try std.testing.expect(r.y > 150 * 24);
}
