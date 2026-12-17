//! Liquid glass panes and the widgets made of them: a pane is a box whose
//! backdrop bends at its rim; buttons swell on springs as the pointer comes
//! and presses.
const std = @import("std");
const ui = @import("myzig").ui;

const shader = ui.shader.compile("liquid", @embedFile("glass.zsl"));

pub const clear: [4]f32 = .{ 0, 0, 0, 0 };
pub const frost: [4]f32 = .{ 1, 1, 1, 0.10 };
pub const smoke: [4]f32 = .{ 0.05, 0.07, 0.12, 0.28 };

/// Springs after the kit's: hovering eases in, pressing wobbles.
pub const hover_spring: ui.motion.Animation = .{ .spring = .{ .stiffness = 289, .damping = 14.3 } };
pub const press_spring: ui.motion.Animation = .{ .spring = .{ .stiffness = 256, .damping = 19.2 } };

pub const Pane = struct {
    tint: [4]f32 = frost,
    /// How far the rim bends the page, in points.
    bulge: f32 = 16,
    blur: f32 = 8,
    glow: f32 = 0,
};

/// Sets box `index` to be a pane of glass with its corner radius.
pub fn apply(c: *ui.Context, index: u32, p: Pane) void {
    const st = &c.node(index).style;
    st.effect = ui.shaderEffect(c, &shader, .{ .radius = st.radius, .tint = p.tint, .bulge = p.bulge, .glow = p.glow }, null, .{ .blur = p.blur });
}

/// Opens a pane of glass; close it with `c.end()`.
pub fn pane(c: *ui.Context, style: ui.Style, p: Pane, key: ?[]const u8) u32 {
    const i = c.open(style, key);
    apply(c, i, p);
    return i;
}

/// A glass button: it grows ×1.04 under the pointer and ×1.08 held, on
/// springs, and its rim bends more as it does. True when clicked.
pub fn button(c: *ui.Context, label: []const u8, opts: struct { width: ui.Length = .auto, tint: [4]f32 = frost, size: f32 = 16 }) bool {
    const i = c.open(.{ .width = opts.width, .padding = .xy(26, 14), .radius = 999, .align_items = .center, .justify = .center }, label);
    defer c.end();
    const it = c.interact(i, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    const target: f32 = if (it.pressed) 1.08 else if (it.hovered) 1.04 else 1;
    const s = ui.motion.animateTo(c, it.id, "scale", target, if (it.pressed) press_spring else hover_spring);
    const glow = ui.motion.animateTo(c, it.id, "glow", if (it.hovered) 1 else 0, .curve(0.2, .ease_out));
    c.node(i).style.transform = .scaling(s, s);
    // The radius is the pill's: half its last height.
    if (it.rect) |r| c.node(i).style.radius = r.h / 2;
    apply(c, i, .{ .tint = opts.tint, .bulge = 10 + (s - 1) * 160, .blur = 3, .glow = glow });
    ui.text(c, label, .{ .size = opts.size, .weight = .bold, .color = .hex(0xffffff) });
    return it.clicked;
}

/// A row of choices on one pane, the chosen one under a lens that slides
/// to it on a spring. Returns the new choice.
pub fn segmented(c: *ui.Context, labels: []const []const u8, chosen: usize, key: []const u8) usize {
    const item_w: f32 = 104;
    const h: f32 = 44;
    var pick = chosen;
    const n: f32 = @floatFromInt(labels.len);
    const outer = pane(c, .{ .width = .{ .px = item_w * n + 12 }, .height = .{ .px = h + 12 }, .radius = (h + 12) / 2, .padding = .all(6), .direction = .row }, .{ .bulge = 14, .blur = 8 }, key);
    defer c.end();
    const id = c.node(outer).id;
    const x = ui.motion.animateTo(c, id, "x", @as(f32, @floatFromInt(chosen)) * item_w, .{ .spring = .{ .stiffness = 289, .damping = 20 } });
    // The lens, behind the labels.
    _ = pane(c, .{ .absolute = true, .offset = .{ .x = 6 + x, .y = 6 }, .width = .{ .px = item_w }, .height = .{ .px = h }, .radius = h / 2 }, .{ .tint = .{ 1, 1, 1, 0.20 }, .bulge = 12, .blur = 0 }, null);
    c.end();
    for (labels, 0..) |l, k| {
        c.keyed(k);
        const b = c.open(.{ .width = .{ .px = item_w }, .height = .{ .px = h }, .align_items = .center, .justify = .center }, null);
        const it = c.interact(b, .{ .focusable = true, .keys = true });
        if (it.hovered) c.cursor = .hand;
        if (it.clicked) pick = k;
        ui.text(c, l, .{ .size = 15, .weight = if (k == chosen) .bold else .regular, .color = .hex(0xffffff) });
        c.end();
    }
    return pick;
}

/// A slider: a glass track, and a clear lens for a thumb that swells while
/// held. `value` is from 0 to 1.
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
    _ = pane(c, .{ .absolute = true, .offset = .{ .x = 0, .y = (thumb_h + 8 - track_h) / 2 }, .width = .{ .px = width }, .height = .{ .px = track_h }, .radius = track_h / 2 }, .{ .bulge = 4, .blur = 6 }, null);
    _ = c.leaf(.{ .width = .{ .px = (width - thumb_w) * value.* + thumb_w / 2 }, .height = .fill, .radius = track_h / 2, .background = .{ .r = 1, .g = 1, .b = 1, .a = 0.45 } }, .none, null);
    c.end();
    const s = ui.motion.animateTo(c, it.id, "held", if (it.pressed) 1.18 else 1, press_spring);
    const t = pane(c, .{ .absolute = true, .offset = .{ .x = (width - thumb_w) * value.*, .y = 4 }, .width = .{ .px = thumb_w }, .height = .{ .px = thumb_h }, .radius = thumb_h / 2 }, .{ .tint = clear, .bulge = 14 + (s - 1) * 80, .blur = 0 }, null);
    c.node(t).style.transform = .scaling(s, s);
    c.end();
}

/// A switch: a glass pill whose knob, a lens, slides across.
pub fn toggle(c: *ui.Context, on: *bool, key: []const u8) void {
    const w: f32 = 84;
    const h: f32 = 44;
    const tint: [4]f32 = if (on.*) .{ 0.15, 0.85, 0.4, 0.6 } else frost;
    const b = pane(c, .{ .width = .{ .px = w }, .height = .{ .px = h }, .radius = h / 2 }, .{ .tint = tint, .bulge = 10, .blur = 8 }, key);
    defer c.end();
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    if (it.clicked) {
        on.* = !on.*;
        c.changed = true;
    }
    const x = ui.motion.animateTo(c, it.id, "x", if (on.*) w - h + 2 else 2, .{ .spring = .{ .stiffness = 289, .damping = 16 } });
    const s = ui.motion.animateTo(c, it.id, "s", if (it.pressed) 1.15 else 1, press_spring);
    const k = pane(c, .{ .absolute = true, .offset = .{ .x = x, .y = 2 }, .width = .{ .px = h - 4 + (s - 1) * 60 }, .height = .{ .px = h - 4 }, .radius = (h - 4) / 2 }, .{ .tint = .{ 1, 1, 1, 0.35 }, .bulge = 12, .blur = 0 }, null);
    _ = k;
    c.end();
}
