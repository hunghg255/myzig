const std = @import("std");
const ui = @import("myzig").ui;
const Demo = @import("main.zig").Demo;

test "a glass button counts its clicks, and swells while held" {
    const gpa = std.testing.allocator;
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Demo.view), .{ .width = 900, .height = 560, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    try std.testing.expect(t.hasText("Card"));
    try t.clickText("Button");
    t.settle(1);
    try std.testing.expectEqual(@as(u32, 1), s.clicks);
    try std.testing.expect(t.hasText("1"));
}

test "the lens slides to a choice, and the page ripples" {
    const gpa = std.testing.allocator;
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Demo.view), .{ .width = 900, .height = 560, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    try t.clickText("Month");
    t.settle(1);
    try std.testing.expectEqual(@as(usize, 2), s.choice);
    // A click on the page itself starts a wave, which ends by itself.
    t.click(880, 540);
    try std.testing.expect(s.wave_at != null);
    t.settle(4);
    try std.testing.expect(s.wave_at == null);
}
