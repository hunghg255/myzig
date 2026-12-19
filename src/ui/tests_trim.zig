//! Caches let go under memory pressure (`trim.zig`): emptied, and the
//! next frame drawn the same from nothing kept.
const std = @import("std");
const testing = std.testing;
const ui = @import("ui.zig");

const Scene = struct {
    picture: []const u8,
    n: u32 = 0,
    fn view(s: *Scene, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(12), .gap = 8, .width = .fill });
        defer ui.end(c);
        ui.text(c, "A paragraph long enough to wrap onto more than one line in a narrow window.", .{ .wrap = true });
        ui.textf(c, .{}, "count {d}", .{s.n});
        _ = ui.button(c, "Save", .{ .icon = "checkmark" });
        _ = ui.image(c, .{ .key = "gradient", .bytes = s.picture, .max_width = 48 });
    }
};

test "trimming caches lets go of shapes, wraps, glyphs and pictures, and draws the same after" {
    const gpa = testing.allocator;
    var px: [24 * 16 * 4]u8 = undefined;
    for (0..16) |y| for (0..24) |x| {
        px[(y * 24 + x) * 4 ..][0..4].* = .{ @intCast(x * 10), @intCast(y * 15), 200, 255 };
    };
    const picture = try @import("png.zig").encode(gpa, .{ .bytes = &px, .width = 24, .height = 16 });
    defer gpa.free(picture);
    var s: Scene = .{ .picture = picture };
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Scene.view), .{ .width = 220, .height = 200 });
    defer t.deinit();
    t.text.images.sync = true;
    t.settle(1);
    t.frame();
    const before = try t.render(gpa);
    defer before.deinit(gpa);
    try testing.expect(t.text.layouts.map.count() > 0);
    try testing.expect(t.text.images.decoded.count() > 0);

    ui.trimCaches(&t.ctx);
    try testing.expectEqual(@as(usize, 0), t.text.layouts.map.count());
    try testing.expectEqual(@as(usize, 0), t.text.wraps.count());
    try testing.expectEqual(@as(usize, 0), t.text.images.decoded.count());
    try testing.expectEqual(@as(usize, 0), t.text.images.pixels.len);
    try testing.expect(t.ctx.glyphs == null);
    try testing.expectEqual(@as(usize, 0), t.ctx.layout_cache.held.items.items.len);

    // The next frame makes what it needs again and looks the same.
    t.frame();
    const after = try t.render(gpa);
    defer after.deinit(gpa);
    try testing.expect(std.mem.eql(u8, before.bytes, after.bytes));
    // And frames go on as before: a change still shows.
    s.n = 1;
    t.trimCaches();
    try testing.expect(t.hasText("count 1"));
}
