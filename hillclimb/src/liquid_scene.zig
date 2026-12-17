//! The `liquid` scene (myzig's only): 20 panes of the liquid plugin's
//! glass at rest over stripes, and one button swelling and shrinking as
//! a hovered and pressed one does. Drawn in part, a frame redraws the
//! button alone; drawn whole (`--whole`), all 20 panes.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");

const colors = [_]u24{ 0xf43f5e, 0xf59e0b, 0x10b981, 0x3b82f6, 0x8b5cf6, 0xec4899 };

pub fn view(t: f32, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(10), .gap = 6, .background = .hex(0x0f172a) });
    defer ui.end(c);
    for (0..34) |i| {
        c.keyed(i);
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = 12 }, .radius = 6, .background = .hex(colors[i % colors.len]) }, .none, null);
    }
    const presets = [_]liquid.Material{ .frost, .clear, .smoke, .tinted(.hex(0x3b82f6)) };
    for (0..20) |k| {
        c.keyed(k);
        const x = 20 + @as(f32, @floatFromInt(k % 5)) * 150;
        const y = 20 + @as(f32, @floatFromInt(k / 5)) * 130;
        _ = liquid.pane(c, .{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = 130 }, .height = .{ .px = 100 }, .radius = 24 }, presets[k % presets.len], null);
        c.end();
    }
    // The button, apart: it swells to ×1.08 and back, its rim bending
    // more, its glow and press flash with it.
    const s = 1 + 0.04 * (1 - @cos(t * 4));
    const k = (s - 1) / 0.08;
    _ = c.open(.{ .absolute = true, .offset = .{ .x = 780, .y = 560 }, .width = .{ .px = 96 }, .height = .{ .px = 44 }, .transform = .scaling(s, s) }, "button");
    const g = c.open(.{ .absolute = true, .width = .fill, .height = .fill, .radius = 22 }, null);
    liquid.apply(c, g, liquid.button_glass, .{ .glow = k, .press = k, .press_at = .{ 48, 22 }, .swell = 1 + (s - 1) * 6 });
    c.end();
    c.end();
}
