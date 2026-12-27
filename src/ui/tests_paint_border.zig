//! A box's border (`paint.zig`): its width falls on whole device pixels,
//! and a clipping box clips its children inside it, as CSS clips to the
//! padding box.
const std = @import("std");
const testing = std.testing;
const ui = @import("ui.zig");
const gpu = @import("gpu.zig");

const Card = struct {
    fn view(_: *Card, c: *ui.Context) void {
        ui.column(c, .{ .width = .{ .px = 100 }, .height = .{ .px = 60 }, .clip = true, .radius = 8, .border = .black, .border_width = 1, .background = .hex(0x3060c0) });
        defer ui.end(c);
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = 20 }, .background = .hex(0xe0401a) }, .none, null);
    }
};

fn find(items: []const gpu.Instance, color: ui.Color) ?gpu.Instance {
    const want = gpu.color4(color);
    for (items) |i| if (std.mem.eql(f32, &i.color, &want)) return i;
    return null;
}

test "a border falls on whole pixels, and children are clipped inside it" {
    for ([_]f32{ 1, 1.25, 1.5, 2 }) |scale| {
        var s: Card = .{};
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Card.view), .{ .width = 200, .height = 120, .scale = scale });
        defer t.deinit();
        t.frame();
        const card = find(t.instances.items, .hex(0x3060c0)).?;
        // At 1.25x a 1-point border is 1 pixel, not 1.25.
        const px = card.border_width * scale;
        try testing.expectApproxEqAbs(@round(px), px, 1e-4);
        try testing.expect(px >= 1);
        // The child, at the card's edge, is clipped where the border starts.
        const child = find(t.instances.items, .hex(0xe0401a)).?;
        try testing.expectApproxEqAbs(card.rect[0] + 1, child.clip[0], 1e-4);
        try testing.expectApproxEqAbs(card.rect[1] + 1, child.clip[1], 1e-4);
    }
}
