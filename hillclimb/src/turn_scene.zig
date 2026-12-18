//! The `turn` scene (myzig's only): the liquid plugin's page turn
//! (`liquid.Sweep`) over and over, a page of text, rows and a grid turning
//! from light to dark and back: it leans in towards the top-right corner
//! for 620 ms, then a band of colour crosses it in 2.7 s, the new page
//! behind it. Every frame of a turn redraws most of the window.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");

pub const Look = enum { light, dark };

/// A turn and a little rest.
const period: f32 = 3.5;

var sweep: liquid.Sweep(Look) = .{ .look = .light };

pub fn view(t: f32, c: *ui.Context) void {
    const n: u32 = @intFromFloat(@floor(t / period));
    const into = t - @as(f32, @floatFromInt(n)) * period;
    const to: Look = if (n % 2 == 0) .dark else .light;
    // The turn `into` seconds in, whatever the frames before it were.
    sweep.look = to;
    sweep.was = if (to == .dark) .light else .dark;
    sweep.began = c.time - into;
    sweep.point = .{ .x = c.size.w - 60, .y = 30 };
    sweep.opts = .{ .old_bg = background(sweep.was.?), .new_bg = background(to), .wave = null };
    sweep.draw(c, {}, page);
}

pub fn background(look: Look) ui.Color {
    return if (look == .dark) .hex(0x08090a) else .hex(0xfbfbfc);
}

pub fn page(_: void, c: *ui.Context, look: Look) void {
    const fg: ui.Color = if (look == .dark) .hex(0xf4f4f5) else .hex(0x0b0b0c);
    const line: ui.Color = fg.alpha(0.08);
    _ = c.open(.{ .width = .fill, .height = .fill, .background = background(look), .padding = .all(24), .gap = 10 }, null);
    defer c.end();
    // A grid over the page, as the liquid example's.
    for (0..12) |i| {
        c.keyed(i);
        const x = @as(f32, @floatFromInt(i)) * 80;
        _ = c.leaf(.{ .absolute = true, .offset = .{ .x = x }, .width = .{ .px = 1 }, .height = .fill, .background = line }, .none, null);
    }
    ui.text(c, "Components", .{ .size = 28, .weight = .bold, .color = fg });
    for (0..14) |i| {
        c.keyed(100 + i);
        _ = c.open(.{ .direction = .row, .gap = 12, .align_items = .center }, null);
        _ = c.leaf(.{ .width = .{ .px = 28 }, .height = .{ .px = 28 }, .radius = 8, .background = fg.alpha(0.12) }, .none, null);
        ui.textf(c, .{ .size = 14, .color = fg }, "Row {d}: a line of text the band passes over", .{i + 1});
        c.end();
    }
}
