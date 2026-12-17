//! A slider and a switch made of the plugin's panes, as an app can make
//! its own controls of liquid glass (the plugin skins them in a later
//! phase): a glass track with a clear lens for a thumb, and a glass pill
//! whose knob, a lens, slides across.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");

const held = liquid.spring(16, 0.6);

fn lens(tint: f32) liquid.Material {
    var m: liquid.Material = .clear;
    m.tint = .{ .r = 1, .g = 1, .b = 1, .a = tint };
    m.shadow = .{ .color = .{ .a = 0.18 }, .blur = 14, .y = 5 };
    return m;
}

/// A slider: `value` from 0 to 1. The thumb swells while held.
pub fn slider(c: *ui.Context, value: *f32, width: f32, key: []const u8) void {
    const track_h: f32 = 12;
    const thumb_w: f32 = 70;
    const thumb_h: f32 = 46;
    const row = c.open(.{ .width = .{ .px = width }, .height = .{ .px = thumb_h + 8 } }, key);
    defer c.end();
    const it = c.interact(row, .{});
    if (it.hovered) c.cursor = .hand;
    if (it.pressed) if (it.rect) |r| {
        value.* = std.math.clamp((c.input.mouse.x - r.x - thumb_w / 2) / (width - thumb_w), 0, 1);
        c.changed = true;
    };
    var track: liquid.Material = .frost;
    track.blur = 6;
    track.shadow = null;
    _ = liquid.pane(c, .{ .absolute = true, .offset = .{ .x = 0, .y = (thumb_h + 8 - track_h) / 2 }, .width = .{ .px = width }, .height = .{ .px = track_h }, .radius = track_h / 2 }, track, null);
    _ = c.leaf(.{ .width = .{ .px = (width - thumb_w) * value.* + thumb_w / 2 }, .height = .fill, .radius = track_h / 2, .background = .{ .r = 1, .g = 1, .b = 1, .a = 0.5 } }, .none, null);
    c.end();
    const s = ui.motion.animateTo(c, it.id, "held", if (it.pressed) 1.18 else 1, held);
    const t = c.open(.{ .absolute = true, .offset = .{ .x = (width - thumb_w) * value.*, .y = 4 }, .width = .{ .px = thumb_w }, .height = .{ .px = thumb_h }, .radius = thumb_h / 2, .transform = .scaling(s, s) }, null);
    liquid.apply(c, t, lens(0.04), .{ .swell = 1 + (s - 1) * 4 });
    c.end();
}

/// A switch: a glass pill, green when on, whose knob slides across.
pub fn toggle(c: *ui.Context, on: *bool, key: []const u8) void {
    const w: f32 = 84;
    const h: f32 = 44;
    var m: liquid.Material = if (on.*) .tinted(.hex(0x22c55e)) else .frost;
    m.shadow = null;
    const b = liquid.pane(c, .{ .width = .{ .px = w }, .height = .{ .px = h }, .radius = h / 2, .control = true }, m, key);
    defer c.end();
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    if (it.clicked) {
        on.* = !on.*;
        c.changed = true;
    }
    const x = ui.motion.animateTo(c, it.id, "x", if (on.*) w - h + 2 else 2, liquid.spring(17, 0.7));
    const s = ui.motion.animateTo(c, it.id, "s", if (it.pressed) 1.15 else 1, held);
    const k = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = 2 }, .width = .{ .px = h - 4 + (s - 1) * 60 }, .height = .{ .px = h - 4 }, .radius = (h - 4) / 2 }, null);
    liquid.apply(c, k, lens(0.32), .{});
    c.end();
}
