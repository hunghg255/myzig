//! The accessibility audit through `Tester`: each rule found where it
//! should be, and the library's own widgets passing it in both themes.
const std = @import("std");
const ui = @import("ui.zig");
const audit = @import("access_audit.zig");
const testing = std.testing;

const Bad = struct {
    name: ui.TextBuffer = .{},

    fn view(s: *Bad, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(12), .gap = 8 });
        defer ui.end(c);
        // A heading of level 1, then one of 3.
        ui.heading(c, "Page");
        if (c.access.enabled) c.describe(c.peekId(null), .{ .role = .heading, .level = 3 });
        ui.text(c, "Skipped", .{ .size = 16 });
        // An icon button with no name: focusable, but nothing to call it.
        {
            const b = c.open(.{ .width = .{ .px = 32 }, .height = .{ .px = 32 }, .control = true }, null);
            const it = c.interact(b, .{ .focusable = true, .keys = true });
            c.describe(it.id, .{ .role = .button });
            ui.icon(c, "x", .{});
            c.end();
        }
        // A pressable the keyboard can't reach, small.
        {
            const b = c.open(.{ .width = .{ .px = 16 }, .height = .{ .px = 16 } }, null);
            const it = c.interact(b, .{});
            c.describe(it.id, .{ .role = .button, .label = "Close" });
            c.end();
        }
        _ = ui.textField(c, &s.name, .{ .placeholder = "Email" });
        // Gray on white, and a light gray kept large.
        ui.text(c, "Faint words", .{ .color = .hex(0xbbbbbb) });
        ui.text(c, "Large gray", .{ .size = 28, .color = .hex(0x949494) });
        // A slider whose value lies outside its range.
        {
            const b = c.open(.{ .width = .{ .px = 100 }, .height = .{ .px = 24 } }, null);
            const it = c.interact(b, .{ .focusable = true });
            c.describe(it.id, .{ .role = .slider, .label = "Level", .range = .{ .min = 0, .max = 1, .now = 3 } });
            c.end();
        }
    }
};

test "audit: each rule finds what it should" {
    var s: Bad = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Bad.view), .{ .width = 600, .height = 500, .theme = ui.Theme.light });
    defer t.deinit();
    t.frame();
    var r = try t.audit(.{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.count(.heading_order));
    try testing.expectEqual(@as(usize, 1), r.count(.unnamed));
    try testing.expectEqual(@as(usize, 1), r.count(.keyboard_unreachable));
    try testing.expectEqual(@as(usize, 1), r.count(.unlabeled_field));
    try testing.expectEqual(@as(usize, 1), r.count(.range));
    try testing.expect(r.count(.small_target) >= 1);
    // The faint words fail; the large gray passes at 3:1.
    var faint = false;
    for (r.findings) |f| if (f.rule == .contrast) {
        try testing.expect(!std.mem.eql(u8, f.name, "Large gray"));
        if (std.mem.eql(u8, f.name, "Faint words")) faint = true;
    };
    try testing.expect(faint);
    try testing.expect(r.errors() >= 3);
    // Rules can be left out.
    var quiet = try t.audit(.{ .ignore = &.{ .contrast, .small_target } });
    defer quiet.deinit();
    try testing.expectEqual(@as(usize, 0), quiet.count(.contrast));
}

const Good = struct {
    remember: bool = false,
    wifi: bool = true,
    volume: f32 = 0.5,
    name: ui.TextBuffer = .{},
    mode: usize = 0,
    tab: usize = 0,
    size: usize = 0,
    pick: ui.SelectState = .{},
    plan: u8 = 0,
    count: f64 = 3,

    fn view(s: *Good, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(12), .gap = 10, .width = .fill });
        defer ui.end(c);
        ui.heading(c, "Settings");
        _ = ui.tabs(c, &.{ "General", "Advanced" }, &s.tab, .{});
        _ = ui.button(c, "Save", .{});
        _ = ui.button(c, "Delete", .{ .disabled = true });
        _ = ui.checkbox(c, "Remember me", &s.remember);
        _ = ui.toggle(c, "Wi-Fi", &s.wifi);
        _ = ui.slider(c, &s.volume, .{ .label = "Volume" });
        _ = ui.textField(c, &s.name, .{ .label = "Name", .placeholder = "Your name" });
        _ = ui.segmented(c, &.{ "List", "Grid" }, &s.mode);
        _ = ui.select(c, &s.size, &.{ "Small", "Medium", "Large" }, &s.pick, .{ .label = "Size" });
        _ = ui.radio(c, &s.plan, 0, "Free");
        _ = ui.radio(c, &s.plan, 1, "Pro");
        _ = ui.stepper(c, &s.count, .{ .label = "Count" });
        ui.text(c, "Plain words", .{});
        ui.label(c, "A muted note");
    }
};

test "audit: the library's widgets have no errors, nor warnings but targets, in both themes" {
    for ([_]ui.Theme{ ui.Theme.light, ui.Theme.dark_theme }) |theme| {
        var s: Good = .{};
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Good.view), .{ .width = 700, .height = 800, .theme = theme });
        defer t.deinit();
        t.frame();
        try t.expectAccessible(.{ .ignore = &.{.small_target} }, true);
    }
}
