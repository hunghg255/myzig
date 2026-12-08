//! Rows out of view are not laid out: a box a clipping or scrolling box
//! leaves out of view, by more than a view's length, keeps the place its
//! parent gives it, and the boxes inside it are neither placed nor painted
//! this frame (`Node.culled`). They are as boxes not yet laid out: no
//! place in `Context.rects`, no ink, no hits. What must be laid out
//! wherever it is pins the boxes around it as the view builds
//! (`Node.pinned`): an absolute or moved box, selectable text, a scrolling
//! box, the focus, an overlay, a box taking input of its own. With
//! assistive technology on, every box is laid out: its tree has the rows
//! out of view too.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const none = @import("node.zig").none;

/// Pins the open boxes: something inside them is laid out wherever it is.
pub fn pinOpen(c: *Context) void {
    var i = c.stack.items.len;
    while (i > 0) {
        i -= 1;
        const n = &c.nodes.items[c.stack.items[i]];
        if (n.pinned) return;
        n.pinned = true;
    }
}

/// Pins a box just added, and the boxes around it, when it must be laid
/// out wherever it is.
pub fn pinNew(c: *Context, n: *Node) void {
    const st = &n.style;
    if (!(st.absolute or st.selectable or st.scroll or st.transform != null or
        st.offset.x != 0 or st.offset.y != 0 or (n.id == c.focus and n.id != 0))) return;
    n.pinned = true;
    pinOpen(c);
}

/// Whether arranging may leave boxes out of view.
pub fn on(c: *const Context) bool {
    return !c.access.enabled;
}

/// Whether `r` lies out of `view` by more than the view's own length.
pub fn outside(r: types.Rect, view: types.Rect) bool {
    const my = @max(256, view.h);
    const mx = @max(256, view.w);
    return r.y + r.h < view.y - my or r.y > view.y + view.h + my or
        r.x + r.w < view.x - mx or r.x > view.x + view.w + mx;
}

/// The last box of box `i`'s subtree, which runs from `i` to it in the
/// tree's order (as a culled box's, which holds no overlay).
pub fn lastOf(nodes: []const Node, i: usize) usize {
    var j = i;
    while (nodes[j].last_child != none) j = nodes[j].last_child;
    return j;
}

test outside {
    const view: types.Rect = .{ .x = 0, .y = 0, .w = 400, .h = 300 };
    try std.testing.expect(!outside(.{ .x = 0, .y = 100, .w = 400, .h = 28 }, view));
    try std.testing.expect(!outside(.{ .x = 0, .y = 550, .w = 400, .h = 28 }, view));
    try std.testing.expect(outside(.{ .x = 0, .y = 700, .w = 400, .h = 28 }, view));
    try std.testing.expect(outside(.{ .x = 0, .y = -400, .w = 400, .h = 28 }, view));
    try std.testing.expect(outside(.{ .x = 900, .y = 0, .w = 50, .h = 28 }, view));
}

const Rows = struct {
    offset: f32 = 0,
    ids: [400]u64 = undefined,
    pinned_id: u64 = 0,

    fn view(s: *Rows, c: *Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
        defer c.end();
        _ = c.open(.{ .width = .fill, .offset = .{ .y = -s.offset } }, null);
        defer c.end();
        for (0..400) |i| {
            s.ids[i] = c.peekId(null);
            _ = c.open(.{ .width = .fill, .height = .{ .px = 20 }, .direction = .row }, null);
            defer c.end();
            // Row 300 holds selectable text: laid out wherever it is.
            if (i == 300) s.pinned_id = c.peekId(null);
            _ = c.leaf(.{ .selectable = i == 300 }, .{ .text = .{ .str = "row", .style = .{ .size = 12 }, .color = .black } }, null);
        }
    }
};

test "rows far out of view keep their place, and nothing inside them is laid out" {
    const ui = @import("ui.zig");
    var s: Rows = .{};
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&s, Rows.view), .{ .width = 300, .height = 200 });
    defer t.deinit();
    t.frame();
    // Every row has its place; the text of a row in view has one, that
    // of a row a long way down has none, but for the pinned row's.
    for (s.ids, 0..) |id, i| try std.testing.expectEqual(@as(f32, @floatFromInt(i * 20)), t.ctx.rects.get(id).?.y);
    try std.testing.expect(t.ctx.rects.get(s.pinned_id) != null);
    try std.testing.expect(t.hasText("row"));
    var placed: usize = 0;
    for (t.ctx.nodes.items) |n| if (n.content == .text and t.ctx.rects.contains(n.id)) {
        placed += 1;
    };
    // The rows in view and a view's length around it, and the pinned one.
    try std.testing.expect(placed >= 10 and placed < 60);
    // Scrolled there, the rows are laid out again.
    s.offset = 5000;
    t.frame();
    var near: usize = 0;
    for (t.ctx.nodes.items) |n| if (n.content == .text and t.ctx.rects.get(n.id) != null) {
        if (t.ctx.rects.get(n.id).?.y >= -20 and t.ctx.rects.get(n.id).?.y < 220) near += 1;
    };
    try std.testing.expect(near >= 10);
    // With assistive technology on, every box is laid out.
    t.ctx.access.enabled = true;
    t.frame();
    placed = 0;
    for (t.ctx.nodes.items) |n| if (n.content == .text and t.ctx.rects.contains(n.id)) {
        placed += 1;
    };
    try std.testing.expectEqual(@as(usize, 400), placed);
}
