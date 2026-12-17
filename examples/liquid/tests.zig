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

test "every page shows its demo, in both looks" {
    for ([_]main.Look{ .light, .dark }) |look| {
        for (main.pages.all, 0..) |p, i| {
            var s: State = .{ .page = i };
            s.sweep.look = look;
            var t: ui.Tester = undefined;
            try tester(&t, &s);
            defer t.deinit();
            std.testing.expect(!t.hasText("Soon")) catch |e| {
                std.debug.print("no demo on {s}\n", .{p.slug});
                return e;
            };
        }
    }
}

test "the sweep page's button turns the page from where it was pressed" {
    var s: State = .{ .page = main.pages.index("sweep").? };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try t.clickText("Pay now");
    try std.testing.expect(s.sweep.turning());
    try std.testing.expectEqual(main.Look.dark, s.sweep.look);
}

test "the tabs' demo shows the distance of the range picked" {
    var s: State = .{ .page = main.pages.index("tabs").? };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try std.testing.expect(t.hasText("52.1"));
    try t.clickText("Year");
    t.settle(2);
    try std.testing.expect(t.hasText("2,480"));
    try std.testing.expect(t.hasText("Distance this year"));
}

test "the date reel's quick picks set its wheels" {
    var s: State = .{ .page = main.pages.index("date-reel").? };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try t.clickText("Monday, 9:00");
    try std.testing.expectEqual(@as(usize, 21), s.demos.show.day);
    try std.testing.expectEqual(@as(usize, 8), s.demos.show.hour);
}
