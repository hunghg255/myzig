//! Lines replayed from the last frame (`paint_glyphs.zig`) are the very
//! instances paint makes of them: pages scrolled by whole and fractional
//! points, moved sideways, recolored, clipped at their right edge, wrapped,
//! selectable and styled, and the fonts changed.
const std = @import("std");
const testing = std.testing;
const ui = @import("ui.zig");
const kg = @import("paint_glyphs.zig");
const gpu = @import("gpu.zig");

const Page = struct {
    offset: f32 = 0,
    dx: f32 = 0,
    tint: u24 = 0,
    fn view(s: *Page, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(8), .clip = true });
        defer ui.end(c);
        ui.column(c, .{ .width = .fill, .offset = .{ .x = s.dx, .y = -s.offset }, .gap = 4 });
        defer ui.end(c);
        for (0..60) |i| {
            ui.row(c, .{ .width = .fill, .gap = 8, .align_items = .center, .selectable = i % 11 == 0 });
            defer ui.end(c);
            // Cut at its clip's right edge, some of it.
            ui.column(c, .{ .width = .{ .px = 60 + @as(f32, @floatFromInt(i % 5)) * 0.25 }, .clip = true });
            ui.textf(c, .{ .size = 13 }, "Row {d} with a long label", .{i});
            ui.end(c);
            const color: ui.Color = if (i % 4 == 0) .hex(0x204080 + s.tint) else .hex(0x202020);
            ui.text(c, "steady", .{ .size = 12, .color = color });
            if (i % 7 == 0) {
                ui.column(c, .{ .width = .{ .px = 120 } });
                ui.text(c, "wrapping words that run on past the width of the row", .{ .size = 12, .wrap = true });
                ui.end(c);
            }
            if (i % 9 == 0) ui.richText(c, "rich and bold", &.{.{ .start = 9, .end = 13, .weight = .bold }}, .{});
        }
    }
};

test "replayed lines are the instances paint makes of them" {
    const gpa = testing.allocator;
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Page.view), .{ .width = 320, .height = 240 });
    defer t.deinit();
    defer kg.on = true;
    var want: std.ArrayList(gpu.Instance) = .empty;
    defer want.deinit(gpa);
    const before = kg.replayed;
    const steps = [_][3]f32{
        .{ 0, 0, 0 },     .{ 0, 0, 0 },       .{ 1, 0, 0 },    .{ 3.5, 0, 0 }, .{ 3.75, 0, 0 },    .{ 40.25, 0, 1 },
        .{ 40.25, 0, 1 }, .{ 40.25, 0.5, 1 }, .{ 41, 0.5, 2 }, .{ 300, 0, 2 }, .{ 301.125, 0, 2 }, .{ 301.125, 0, 2 },
    };
    for (steps) |st| {
        s.offset = st[0];
        s.dx = st[1];
        s.tint = @intFromFloat(st[2]);
        kg.on = false;
        t.frame();
        want.clearRetainingCapacity();
        try want.appendSlice(gpa, t.instances.items);
        kg.on = true;
        t.frame();
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.items), std.mem.sliceAsBytes(t.instances.items));
    }
    try testing.expect(kg.replayed > before);
    // Other fonts: nothing kept is replayed.
    var th = t.theme;
    th.font = "Serif Other";
    t.theme = th;
    const after = kg.replayed;
    kg.on = false;
    t.frame();
    want.clearRetainingCapacity();
    try want.appendSlice(gpa, t.instances.items);
    kg.on = true;
    t.frame();
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.items), std.mem.sliceAsBytes(t.instances.items));
    try testing.expectEqual(after, kg.replayed);
}

test "a still page replays its lines" {
    const gpa = testing.allocator;
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Page.view), .{ .width = 320, .height = 240 });
    defer t.deinit();
    t.frame();
    const before = kg.replayed;
    t.frame();
    // Every line in view but the styled ones.
    try testing.expect(kg.replayed - before >= 10);
}
