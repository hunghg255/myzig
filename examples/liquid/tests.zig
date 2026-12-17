const std = @import("std");
const ui = @import("myzig").ui;
const main = @import("main.zig");
const State = main.State;

fn tester(t: *ui.Tester, s: *State) !void {
    try t.init(std.testing.allocator, .init(s, State.view), .{ .width = 1280, .height = 800, .scale = 1 });
    t.settle(1);
}

test "the sidebar opens a component's page" {
    var s: State = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try std.testing.expect(t.hasText("Button"));
    try t.clickText("Slider");
    t.settle(1);
    try std.testing.expectEqualStrings("slider", main.pages.all[s.page].slug);
}

test "the theme's switch turns the page behind a band, and it ends by itself" {
    var s: State = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.click(1215, 32);
    try std.testing.expect(s.sweep.turning());
    try std.testing.expectEqual(main.Look.dark, s.sweep.look);
    // It asks for frames while it runs: the band moves every one.
    t.advance(1.2);
    try std.testing.expect(t.ctx.animating);
    t.advance(2.4);
    t.frame();
    try std.testing.expect(!s.sweep.turning());
    // A second press turns it back.
    t.click(1215, 32);
    try std.testing.expectEqual(main.Look.light, s.sweep.look);
}
