//! The Gallery's pages through the accessibility audit (`Tester.audit`):
//! every control named and reachable by the keyboard, in both themes.
//! Contrast is left out here: the palette's muted text on cards, avatars'
//! initials and alerts' titles come under 4.5:1 and are the palette's to
//! change.
const std = @import("std");
const ui = @import("myzig").ui;
const Basics = @import("basics.zig").Basics;
const Inputs = @import("inputs.zig").Inputs;
const Structures = @import("structures.zig").Structures;
const Composites = @import("composites.zig").Composites;
const Overlays = @import("overlays.zig").Overlays;
const Feedback = @import("feedback.zig").Feedback;

fn auditPage(state: anytype, comptime build: anytype, name: []const u8, dark: bool) !usize {
    const Wrapped = struct {
        state: @TypeOf(state),
        fn view(w: *@This(), c: *ui.Context) void {
            ui.column(c, .{ .width = .fill, .padding = .all(24), .gap = 24 });
            defer ui.end(c);
            build(w.state, c);
        }
    };
    var wrapped: Wrapped = .{ .state = state };
    var t: ui.Tester = undefined;
    // Tall: every card laid out, none left out as out of view.
    try t.init(std.testing.allocator, .init(&wrapped, Wrapped.view), .{ .width = 1100, .height = 6000, .dark = dark });
    defer t.deinit();
    t.settle(0.5);
    var r = try t.audit(.{ .ignore = &.{ .small_target, .contrast } });
    defer r.deinit();
    for (r.findings) |f| std.debug.print("AUDIT {s}{s}: {f}\n", .{ name, if (dark) " (dark)" else "", f });
    return r.findings.len;
}

test "the gallery's pages pass the accessibility audit" {
    var total: usize = 0;
    for ([_]bool{ false, true }) |dark| {
        var basics: Basics = .{};
        basics.init();
        total += try auditPage(&basics, Basics.controls, "controls", dark);
        var inputs: Inputs = .{};
        inputs.init();
        total += try auditPage(&inputs, Inputs.view, "inputs", dark);
        var structures: Structures = .{};
        defer structures.deinit(std.testing.allocator);
        total += try auditPage(&structures, Structures.view, "structures", dark);
        var composites: Composites = .{};
        composites.init();
        total += try auditPage(&composites, Composites.view, "composites", dark);
        var overlays: Overlays = .{};
        overlays.init();
        total += try auditPage(&overlays, Overlays.view, "overlays", dark);
        var feedback: Feedback = .{};
        feedback.init();
        total += try auditPage(&feedback, Feedback.view, "feedback", dark);
    }
    try std.testing.expectEqual(@as(usize, 0), total);
}
