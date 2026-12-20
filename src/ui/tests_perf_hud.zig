//! The performance HUD and the knobs panel through `Tester`: their keys,
//! what they show, a reading a second, and a knob changed in the panel
//! reaching the view.
const std = @import("std");
const ui = @import("ui.zig");
const procstat = @import("procstat.zig");
const hud_mod = @import("perf_hud.zig");
const knobs_mod = @import("knobs.zig");
const testing = std.testing;

var reads: u32 = 0;
fn fakeRead() procstat.Usage {
    reads += 1;
    return .{ .footprint = 84 << 20, .resident = 90 << 20, .peak_resident = 120 << 20, .cpu_ns = reads * 250 * std.time.ns_per_ms, .threads = 7, .files = 12 };
}

const App = struct {
    hud: ui.PerfHud = .{ .read = fakeRead },
    knobs: ui.Knobs = .{},
    gap: f32 = 0,
    density: usize = 0,

    fn view(s: *App, c: *ui.Context) void {
        s.gap = s.knobs.number("list.gap", 8, .{ .min = 0, .max = 40, .step = 1 });
        s.density = s.knobs.choice("list.density", &.{ "compact", "cozy" }, 1);
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(10), .gap = s.gap });
        ui.text(c, "Content", .{});
        ui.end(c);
        ui.knobsPanel(c, &s.knobs);
        ui.perfHud(c, &s.hud);
    }
};

test "perf HUD: its keys show it, it reads the system once a second" {
    reads = 0;
    var s: App = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, App.view), .{ .width = 800, .height = 500 });
    defer t.deinit();
    try testing.expect(!t.containsText("fps"));
    try testing.expectEqual(@as(u32, 0), reads);
    try testing.expect(t.shortcut(hud_mod.keys));
    t.frame();
    try testing.expect(s.hud.open);
    try testing.expect(t.containsText("fps"));
    try testing.expect(t.hasText("mem 84.0 MB · cpu 0%"));
    try testing.expect(t.hasText("7 threads · 12 files"));
    const first = reads;
    // Frames within the second read nothing more.
    for (0..5) |_| t.frame();
    try testing.expectEqual(first, reads);
    t.advance(1.2);
    t.frame();
    try testing.expect(reads > first);
    // 250 ms of CPU in about a second and a fraction.
    try testing.expect(s.hud.cpu > 0.1 and s.hud.cpu < 0.3);
    try testing.expect(s.hud.count > 0);
    try testing.expect(t.shortcut(hud_mod.keys));
    t.frame();
    try testing.expect(!t.containsText("fps"));
}

test "perf HUD: bytes for a person" {
    var s: App = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, App.view), .{ .width = 400, .height = 300 });
    defer t.deinit();
    const c = &t.ctx;
    try testing.expectEqualStrings("812 KB", hud_mod.bytes(c, 812 * 1024));
    try testing.expectEqualStrings("84.2 MB", hud_mod.bytes(c, 84 * (1 << 20) + 210 * 1024));
    try testing.expectEqualStrings("1.31 GB", hud_mod.bytes(c, 1341 * (1 << 20)));
}

test "knobs: the panel lists them by group, filters, and its changes reach the view" {
    if (!knobs_mod.enabled) return error.SkipZigTest;
    var s: App = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, App.view), .{ .width = 900, .height = 600 });
    defer t.deinit();
    try testing.expectEqual(@as(f32, 8), s.gap);
    try testing.expect(!t.hasText("Knobs"));
    try testing.expect(t.shortcut(knobs_mod.keys));
    t.frame();
    try testing.expect(t.hasText("Knobs"));
    try testing.expect(t.hasText("list"));
    try testing.expect(t.hasText("gap"));
    try testing.expect(t.hasText("density"));
    // A choice, clicked.
    try t.clickText("compact");
    t.frame();
    try testing.expectEqual(@as(usize, 0), s.density);
    try testing.expect(t.hasText("↺"));
    // The slider, dragged to its end.
    const label = t.findText("gap").?;
    const y = label.y + label.h + 12;
    t.drag(900 - 290, y, 900 - 4, y);
    t.frame();
    try testing.expectEqual(@as(f32, 40), s.gap);
    const text = try s.knobs.changed(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("list.gap = 40\nlist.density = compact\n", text);
    // Filtered to one.
    const f = t.findText("Filter").?;
    t.click(f.x + 4, f.y + 4);
    t.typeText("dens");
    t.frame();
    try testing.expect(!t.hasText("gap"));
    try testing.expect(t.hasText("density"));
    // Reset.
    try t.clickText("Reset");
    t.frame();
    try testing.expectEqual(@as(f32, 8), s.gap);
    try testing.expectEqual(@as(usize, 1), s.density);
}
