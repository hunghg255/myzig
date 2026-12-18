//! The kit's controls: a switch, a slider and a checkbox. Each draws its
//! track or box flat, and over it a white pill that turns to clear glass
//! while held, bending what is under it, on the kit's springs and sizes
//! (controls/Switch.tsx, RangeSlider.tsx, Checkbox.tsx).
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const studio = @import("studio.zig");
const Material = material.Material;

/// The kit's colours for its controls, on a light page and a dark one
/// (controls/glass/tokens.ts).
pub const Tokens = struct {
    track: ui.Color,
    accent: ui.Color = .hex(0x3291ff),
    text: ui.Color,
    muted: ui.Color,
    well: ui.Color,
    /// How white a press lights the glass (the kit's LIGHT strength).
    shine: f32 = 0.3,

    pub const light: Tokens = .{
        .track = .hex(0xc6c5c9),
        .text = .hex(0x1d1d1f),
        .muted = .hex(0x6e6e75),
        .well = .{ .a = 0.055 },
    };
    pub const dark: Tokens = .{
        .track = .hex(0x34353b),
        .text = .hex(0xf5f5f7),
        .muted = .hex(0x8d8d95),
        .well = .{ .r = 1, .g = 1, .b = 1, .a = 0.06 },
        .shine = 0.16,
    };
};

/// The press, after the kit: ω16 ζ.6.
const press_spring = material.spring(16, 0.6);

/// The glass of a knob or thumb `h` points tall: a white pill at rest,
/// clear glass as `press` goes to 1. The kit's slider optics, scaled.
pub fn knob(press: f32, h: f32) Material {
    const p = std.math.clamp(press, 0, 1);
    const k = h / 120;
    return .{
        .tint = .{ .r = 1, .g = 1, .b = 1, .a = 1 - 0.97 * p },
        .blur = 0,
        .bend = 0.08 + 0.22 * p,
        .bend_max = 37 * k * 2,
        .band = 0.3,
        .band_max = 62 * k,
        .dispersion = 0.12 * p,
        .sheen = 0.3 * p,
        .rim_light = 0.55,
        .shade = 0.1 * p,
        .saturation = 1,
        .shadow = .{ .color = .{ .a = 0.12 + 0.06 * (1 - p) }, .blur = @max(6, 34 * k), .y = @max(2, 22 * k * (1 - 0.5 * p)) },
    };
}

/// The glass of the kit's canvas controls (`Material.studio`), `h`
/// points tall in a design of `unit` points: frosted white by `frost` at
/// rest, clear as it is pressed, bending its rim from `rest_bend` to
/// `bend` of its height through the outer 0.35 of a bevel 0.42 to 0.52
/// of it, as the kit's `pressedLens` does.
pub fn lens(press: f32, h: f32, unit: f32, rest_bend: f32, bend: f32, frost: f32) Material {
    const p = std.math.clamp(press, 0, 1);
    const fr = frost * (1 - p);
    const clear = 1 - fr;
    var m = knob(press, h);
    m.tint.a = fr;
    m.bend = (rest_bend + (bend - rest_bend) * p) * (0.06 + 0.94 * clear);
    m.bend_max = 1e4;
    m.band = 0.42 + 0.1 * p;
    m.band_max = 1e4;
    m.dispersion = 0.12 * clear;
    m.sheen = 0.3 * clear;
    m.rim_light = 0.55 * (0.04 + 0.96 * clear);
    m.shade = 0.1 * clear;
    m.saturation = 1;
    m.studio = unit;
    // Its shadow is the kit's, drawn apart (`studio.shadow`).
    m.shadow = null;
    return m;
}

/// The kit's cursor light: with the pointer on the window, the rim of
/// glass box `index` leans 0.4 of the way toward it.
pub fn pointerLight(c: *ui.Context, index: u32) material.State {
    const r = c.rects.get(c.node(index).id) orelse return .{};
    const m = c.input.mouse;
    if (m.x < -1e5) return .{};
    const dx = m.x - (r.x + r.w / 2);
    const dy = m.y - (r.y + r.h / 2);
    const len = @sqrt(dx * dx + dy * dy);
    if (len < 0.5) return .{ .light = .{ 1, 0 }, .lean = 0.4 };
    return .{ .light = .{ dx / len, dy / len }, .lean = 0.4 };
}

/// How glass box `index` (`w` by `h`) of a control is lit: toward the
/// pointer, and where a press landed while `held`.
fn lit(c: *ui.Context, index: u32, w: f32, h: f32, held: bool, t: Tokens) material.State {
    var s = pointerLight(c, index);
    studio.light(c, index, w, h, held, t.shine, &s);
    return s;
}

const spring = ui.motion.animateTo;

pub const SwitchOptions = struct {
    label: []const u8 = "",
    description: []const u8 = "",
    tokens: Tokens = .light,
    /// The track's height: the kit's sm 22, md 28, lg 36.
    height: f32 = 28,
    key: []const u8 = "liquid.switch",
};

/// A switch: a track that fills with the accent, and a knob that slides
/// across, swelling into a clear lens ×1.55 while it travels or is held.
/// Returns true when it was flipped this frame.
pub fn switchControl(c: *ui.Context, on: *bool, opts: SwitchOptions) bool {
    const unit = opts.height / 60;
    const w = 137 * unit;
    const h = opts.height;
    const kw = 81 * unit;
    const kh = 51 * unit;
    const pad = (h - kh) / 2;
    const row = c.open(.{ .direction = .row, .gap = 12, .align_items = .center, .control = true }, opts.key);
    defer c.end();
    const it = c.interact(row, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    var flipped = false;
    if (it.clicked) {
        on.* = !on.*;
        c.changed = true;
        flipped = true;
    }
    const pos = spring(c, it.id, "liquid.pos", if (on.*) 1 else 0, material.spring(15, 0.7));
    const travelling = @abs(pos - @as(f32, if (on.*) 1 else 0)) > 0.08;
    const press = spring(c, it.id, "liquid.press", if (it.pressed or travelling) 1 else 0, press_spring);
    const t = opts.tokens;
    _ = c.open(.{ .width = .{ .px = w }, .height = .{ .px = h }, .radius = h / 2, .background = t.track }, "track");
    _ = c.leaf(.{ .absolute = true, .width = .fill, .height = .fill, .radius = h / 2, .background = t.accent, .opacity = std.math.clamp(pos, 0, 1) }, .none, "fill");
    const s = 1 + 0.55 * std.math.clamp(press, 0, 1.2);
    const x = pad + kw / 2 + pos * (w - kw - 2 * pad);
    const pc = std.math.clamp(press, 0, 1);
    studio.shadow(c, x - kw * s / 2, h / 2 - kh * s / 2, kw * s, kh * s, kh * s / 2, .kit(pc, pc, 51 * 1.55 / 120.0, unit), .{ -60 * unit, -50 * unit, w + 60 * unit, h + 130 * unit });
    const kb = c.open(.{
        .absolute = true,
        .offset = .{ .x = x - kw * s / 2, .y = h / 2 - kh * s / 2 },
        .width = .{ .px = kw * s },
        .height = .{ .px = kh * s },
        .radius = kh * s / 2,
    }, "knob");
    material.apply(c, kb, lens(press, kh * s, unit, 0.077, 26.0 / 79.0, 1), lit(c, kb, kw * s, kh * s, it.pressed, t));
    c.end();
    c.end();
    if (opts.label.len > 0) {
        _ = c.open(.{ .gap = 1 }, "label");
        ui.text(c, opts.label, .{ .size = 13, .weight = .medium, .color = t.text });
        if (opts.description.len > 0) ui.text(c, opts.description, .{ .size = 12, .color = t.muted });
        c.end();
    }
    return flipped;
}

pub const SliderOptions = struct {
    label: []const u8 = "",
    /// The value shown at the label's right, as a whole number of this
    /// many (0: none).
    scale: f32 = 100,
    tokens: Tokens = .light,
    width: f32 = 400,
    /// The track's height: the kit's sm 8, md 12, lg 18, xl 26.
    track: f32 = 12,
    /// Icons at either end (Lucide's names), or none.
    start_icon: ?[]const u8 = null,
    end_icon: ?[]const u8 = null,
    key: []const u8 = "liquid.slider",
};

/// A slider of `value` from 0 to 1: a flat track filled with the accent,
/// and a white thumb that becomes a wide clear lens while held, leading
/// the fill a little. Returns true when the value changed.
pub fn slider(c: *ui.Context, value: *f32, comptime opts: SliderOptions) bool {
    const unit = opts.track / 32;
    const rest_w = 132 * unit;
    const rest_h = 68 * unit;
    const held_w = 245 * unit;
    const held_h = 120 * unit;
    const t = opts.tokens;
    _ = c.open(.{ .width = .{ .px = opts.width }, .gap = 8 }, opts.key);
    defer c.end();
    if (opts.label.len > 0) {
        _ = c.open(.{ .direction = .row, .width = .fill, .padding = .xy(4, 0) }, "head");
        ui.text(c, opts.label, .{ .size = 13, .weight = .medium, .color = t.text });
        _ = c.leaf(.{ .grow = 1 }, .none, "gap");
        if (opts.scale > 0) ui.textf(c, .{ .size = 13, .weight = .medium, .color = t.muted }, "{d}", .{@as(i32, @intFromFloat(@round(value.* * opts.scale)))});
        c.end();
    }
    _ = c.open(.{ .direction = .row, .width = .fill, .gap = 16, .align_items = .center }, "row");
    defer c.end();
    const icon_size = @max(14, opts.track + 4);
    if (opts.start_icon) |n| _ = ui.svg(c, ui.lucide.svg(n), .{ .width = icon_size, .height = icon_size, .crisp = true, .color = t.muted });
    const area = c.open(.{ .grow = 1, .height = .{ .px = rest_h }, .control = true }, "area");
    const it = c.interact(area, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    var changed = false;
    if (it.pressed) if (it.rect) |r| {
        const v = std.math.clamp((c.input.mouse.x - r.x) / r.w, 0, 1);
        if (v != value.*) {
            value.* = v;
            c.changed = true;
            changed = true;
        }
    };
    const len = if (it.rect) |r| r.w else opts.width;
    // The kit's value spring: ω 30, critically damped.
    const shown = spring(c, it.id, "liquid.value", value.*, material.spring(30, 1));
    const press = spring(c, it.id, "liquid.press", if (it.pressed) 1 else 0, press_spring);
    const p = std.math.clamp(press, 0, 1);
    const y = rest_h / 2;
    _ = c.leaf(.{ .absolute = true, .offset = .{ .y = y - opts.track / 2 }, .width = .fill, .height = .{ .px = opts.track }, .radius = opts.track / 2, .background = t.track }, .none, "track");
    const fill_end = @max(opts.track, shown * len);
    _ = c.leaf(.{ .absolute = true, .offset = .{ .y = y - opts.track / 2 }, .width = .{ .px = fill_end }, .height = .{ .px = opts.track }, .radius = opts.track / 2, .background = t.accent }, .none, "fill");
    // The kit's squash and stretch, from the thumb's speed.
    const st = studio.stretch(c, it.id, ui.motion.velocity(c, it.id, "liquid.value") * len / unit);
    const gw = (rest_w + (held_w - rest_w) * press) * (1 + @abs(st));
    const gh = (rest_h + (held_h - rest_h) * press) * (1 - 0.45 * @abs(st));
    const inset = gw / 2 * (1 - 0.44 * p);
    const cx = std.math.clamp(shown * len - 22 * unit * p, inset, @max(inset, len - inset));
    studio.shadow(c, cx - gw / 2, y - gh / 2, gw, gh, gh / 2, .kit(p, p, 1, unit), .{ -80 * unit, y - 80 * unit, len + 80 * unit, y + 220 * unit });
    const g = c.open(.{ .absolute = true, .offset = .{ .x = cx - gw / 2, .y = y - gh / 2 }, .width = .{ .px = gw }, .height = .{ .px = gh }, .radius = gh / 2 }, "thumb");
    var ls = lit(c, g, gw, gh, it.pressed, t);
    ls.shift = -60 * st * unit;
    material.apply(c, g, lens(press, gh, unit, 0.088, 0.31, 1), ls);
    c.end();
    c.end();
    if (opts.end_icon) |n| _ = ui.svg(c, ui.lucide.svg(n), .{ .width = icon_size, .height = icon_size, .crisp = true, .color = t.muted });
    return changed;
}

pub const CheckboxOptions = struct {
    description: []const u8 = "",
    tokens: Tokens = .light,
    /// The box's side: the kit's md.
    size: f32 = 22,
    circle: bool = false,
    /// How far the cap swells while held.
    swell: f32 = 1.18,
    key: ?[]const u8 = null,
};

/// The kit's check: a round stroke 0.13 of the box wide that draws
/// itself in, from its short arm, as the fill arrives.
const Check = struct {
    drawn: f32,

    fn draw(k: Check, p: *ui.Painter) void {
        const b = p.size.w;
        const pts = [3][2]f32{ .{ -0.27, 0.02 }, .{ -0.08, 0.2 }, .{ 0.29, -0.2 } };
        var at: [3][2]f32 = undefined;
        for (pts, 0..) |q, i| at[i] = .{ b / 2 + q[0] * b, b / 2 + q[1] * b };
        const l1 = std.math.hypot(at[1][0] - at[0][0], at[1][1] - at[0][1]);
        const l2 = std.math.hypot(at[2][0] - at[1][0], at[2][1] - at[1][1]);
        const left = (l1 + l2) * std.math.clamp(k.drawn, 0, 1);
        var line = p.path();
        line.moveTo(at[0][0], at[0][1]);
        if (left <= l1) {
            const t = left / l1;
            line.lineTo(at[0][0] + (at[1][0] - at[0][0]) * t, at[0][1] + (at[1][1] - at[0][1]) * t);
        } else {
            const t = (left - l1) / l2;
            line.lineTo(at[1][0], at[1][1]);
            line.lineTo(at[1][0] + (at[2][0] - at[1][0]) * t, at[1][1] + (at[2][1] - at[1][1]) * t);
        }
        p.stroke(&line, .color(.white), .{ .width = b * 0.13, .join = .round, .cap = .round });
    }
};

/// A checkbox: a recessed box that fills with the accent as the check
/// draws in, under a cap of glass a fifth wider than the box that swells
/// while held. Returns true when it was flipped.
pub fn checkbox(c: *ui.Context, on: *bool, label: []const u8, opts: CheckboxOptions) bool {
    const b = opts.size;
    const r: f32 = if (opts.circle) b / 2 else b * 0.3;
    const row = c.open(.{ .direction = .row, .gap = 12, .align_items = .center, .control = true }, opts.key orelse label);
    defer c.end();
    const it = c.interact(row, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    var flipped = false;
    if (it.clicked) {
        on.* = !on.*;
        c.changed = true;
        flipped = true;
    }
    const fill = spring(c, it.id, "liquid.fill", if (on.*) 1 else 0, material.spring(18, 1));
    const press = spring(c, it.id, "liquid.press", if (it.pressed) 1 else 0, press_spring);
    const t = opts.tokens;
    _ = c.open(.{ .width = .{ .px = b }, .height = .{ .px = b }, .radius = r, .background = t.well, .align_items = .center, .justify = .center }, "box");
    const f = std.math.clamp(fill, 0, 1);
    if (f > 0) {
        _ = c.open(.{ .absolute = true, .width = .fill, .height = .fill, .radius = r, .background = t.accent, .opacity = f, .align_items = .center, .justify = .center }, "fill");
        if (f > 0.02) _ = ui.canvas(c, .{ .w = b, .h = b }, .{ .key = "mark" }, Check{ .drawn = f }, Check.draw);
        c.end();
    }
    const cap = b * 1.2 * (1 + (opts.swell - 1) * std.math.clamp(press, 0, 1.2));
    const cr = r * cap / b;
    // The kit's cap: clear glass that bends the box's edge, its rim lit
    // from the right; its shadow under the bottom.
    const pc = std.math.clamp(press, 0, 1);
    const u = b / 100;
    studio.shadow(c, (b - cap) / 2, (b - cap) / 2, cap, cap, cr, .kit(pc, 1, 1.2 * opts.swell, u), .{ -40 * u, -40 * u, b + 40 * u, b + 120 * u });
    const g = c.open(.{ .absolute = true, .offset = .{ .x = (b - cap) / 2, .y = (b - cap) / 2 }, .width = .{ .px = cap }, .height = .{ .px = cap }, .radius = cr }, "cap");
    material.apply(c, g, lens(press, cap, u, 0.2, 0.31, 0), lit(c, g, cap, cap, it.pressed, t));
    c.end();
    c.end();
    // Raised a pixel: the kit centres the words a pixel above the box's middle.
    _ = c.open(.{ .gap = 1, .padding = .{ .bottom = if (opts.description.len > 0) 0 else 2 } }, "label");
    ui.text(c, label, .{ .size = 13, .weight = .medium, .color = t.text });
    if (opts.description.len > 0) ui.text(c, opts.description, .{ .size = 12, .color = t.muted });
    c.end();
    return flipped;
}
