//! The `wave` scene (myzig's only): the liquid plugin's wave
//! (`liquid.wave`, Distortion Waves) over and over, on `turn`'s page: a
//! turn from the top to the dark look, then a ring from a button that
//! leaves the page in its look, then a turn back to the light. Every frame
//! of a wave redraws most of the window: it bends and blurs the page and
//! colours it.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");
const turn = @import("turn_scene.zig");

const Look = turn.Look;

/// A wave and a little rest: a turn takes 3.6 s, a ring 4.2 s.
const period: f32 = 4.4;

var sweep: liquid.Sweep(Look) = .{ .look = .light };
/// The wave on the screen: which of them since the start.
var current: ?u32 = null;
const blue = liquid.wave.paint(liquid.wave.blue);

pub fn view(t: f32, c: *ui.Context) void {
    const n: u32 = @intFromFloat(@floor(t / period));
    const into = t - @as(f32, @floatFromInt(n)) * period;
    // Light to dark, a ring on the dark, dark to light, a ring on the light.
    const step = n % 4;
    const from: Look = if (step == 0 or step == 3) .light else .dark;
    const to: Look = if (step == 1 or step == 2) .dark else .light;
    const ring = step % 2 == 1;
    const w = c.size.w;
    // The turn `into` seconds in, whatever the frames before it were.
    if (current != n) {
        current = n;
        sweep = .{ .look = from };
        const at: ui.Point = if (ring) .{ .x = w / 2, .y = 300 } else .{ .x = w - 60, .y = 30 };
        sweep.turn(c, to, at, .{
            .old_bg = turn.background(from),
            .new_bg = turn.background(to),
            .wave = if (ring) .{ .paint = blue } else .{},
            .ring = if (ring) .{ .x = w / 2 - 70, .y = 282, .w = 140, .h = 36 } else null,
        });
    }
    sweep.began = c.time - into;
    sweep.draw(c, {}, turn.page);
}
