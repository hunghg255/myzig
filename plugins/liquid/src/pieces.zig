//! The kit's tabs, action button, slide to confirm and button group, on
//! the plugin's glass: white-ish on a light page, smoky on a dark one.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const Material = material.Material;
const Tokens = controls.Tokens;

/// Glass for a light page or a dark one: what the kit's clear glass looks
/// like over its docs' stage.
pub fn pill(dark: bool) Material {
    var m: Material = .clear;
    m.tint = if (dark) .{ .r = 0.16, .g = 0.17, .b = 0.19, .a = 0.55 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.55 };
    m.blur = 2;
    m.bend = 0.24;
    m.band = 0.2;
    m.sheen = if (dark) 0.06 else 0.16;
    m.rim_light = if (dark) 0.35 else 0.7;
    m.shadow = .{ .color = .{ .a = if (dark) 0.4 else 0.12 }, .blur = 18, .y = 6 };
    return m;
}

const press_spring = material.spring(16, 0.6);
const slide_spring = material.spring(14, 0.75);

pub const TabsOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    /// Each item's height (the kit's lg 40) and label size.
    height: f32 = 40,
    size: f32 = 14,
    key: []const u8 = "liquid.tabs",
};

/// A segmented control: the items on a faint pill, the chosen one on a
/// white pill; on a change the white pill gives way to a clear lens that
/// slides to the new item on a spring, bending the labels it passes.
/// Returns the choice, changed when one is clicked.
pub fn tabs(c: *ui.Context, labels: []const []const u8, chosen: usize, opts: TabsOptions) usize {
    const t = opts.tokens;
    const bar = c.open(.{
        .direction = .row,
        .gap = 4,
        .padding = .all(4),
        .radius = opts.height / 2 + 4,
        .background = if (opts.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.08 } else .{ .a = 0.05 },
    }, opts.key);
    defer c.end();
    const bar_id = c.node(bar).id;
    const bar_rect = c.rects.get(bar_id);
    // Where the chosen item was laid out last frame.
    var goal_x: f32 = 0;
    var goal_w: f32 = 0;
    if (bar_rect) |br| if (chosen < labels.len) {
        c.keyed(chosen);
        const id = c.peekId(null);
        c.next_key_int = null;
        if (c.rects.get(id)) |r| {
            goal_x = r.x - br.x;
            goal_w = r.w;
        }
    };
    const x = ui.motion.animateTo(c, bar_id, "liquid.x", goal_x, slide_spring);
    const w = ui.motion.animateTo(c, bar_id, "liquid.w", goal_w, slide_spring);
    // The kit's rule: the lens stays clear while its middle is further
    // than 6 % of the option's width from the option's middle, so it turns
    // back into the pill as the spring's tail comes in, not after it.
    const going = @abs(x + w / 2 - (goal_x + goal_w / 2)) > 0.06 * goal_w;
    const o = std.math.clamp(ui.motion.animateTo(c, bar_id, "liquid.open", if (going) 1 else 0, material.spring(16, 0.6)), 0, 1.3);
    // The white pill, under the labels; it gives way to the lens.
    if (goal_w > 0 and o < 0.98) {
        _ = c.leaf(.{
            .absolute = true,
            .offset = .{ .x = x - 4, .y = 0 },
            .width = .{ .px = w },
            .height = .{ .px = opts.height },
            .radius = opts.height / 2,
            .background = if (opts.dark) .hex(0x404040) else .white,
            .opacity = 1 - std.math.clamp(o, 0, 1),
            .shadow = .{ .color = .{ .a = 0.08 }, .blur = 4, .y = 1 },
        }, .none, "liquid.highlight");
    }
    var pick = chosen;
    for (labels, 0..) |l, k| {
        c.keyed(k);
        const b = c.open(.{ .height = .{ .px = opts.height }, .padding = .xy(16, 0), .radius = opts.height / 2, .align_items = .center, .justify = .center, .control = true }, null);
        const it = c.interact(b, .{ .focusable = true, .keys = true });
        if (it.hovered) c.cursor = .hand;
        if (it.clicked and k != chosen) {
            pick = k;
            c.changed = true;
        }
        ui.text(c, l, .{ .size = opts.size, .weight = .bold, .color = if (k == chosen and !going) t.text else t.muted });
        c.end();
    }
    // The lens, after the labels so that it bends them.
    if (goal_w > 0 and o > 0.02) {
        const sw = w * (1 + 0.1 * o);
        const sh = opts.height * (1 + 0.22 * o);
        var m = pill(opts.dark);
        m.tint.a *= 0.4 * (1 - std.math.clamp(o, 0, 1));
        m.blur = 0;
        m.bend = 0.06 + 0.3 * o;
        m.dispersion = 0.14 * o;
        m.shadow = .{ .color = .{ .a = 0.1 * o }, .blur = 12, .y = 4 };
        const lens = c.open(.{ .absolute = true, .offset = .{ .x = x - 4 - (sw - w) / 2, .y = -(sh - opts.height) / 2 }, .width = .{ .px = sw }, .height = .{ .px = sh }, .radius = sh / 2 }, "liquid.lens");
        material.apply(c, lens, m, .{ .swell = 1 });
        c.end();
    }
    // Laid out for the first time: once more, with the pill in place.
    if (bar_rect == null) c.animationFrame();
    return pick;
}

pub const SlideState = struct {
    /// Where the thumb is held, 0 to 1, while it is.
    held: ?f32 = null,
    grabbed_at: f32 = 0,
    done: bool = false,
};

pub const SlideOptions = struct {
    width: f32 = 288,
    /// The kit's sizes: sm 40, md 48, lg 56, xl 96.
    height: f32 = 64,
    tokens: Tokens = .light,
    dark: bool = false,
    icon: []const u8 = "square",
    /// The kit's shimmer: a band of light crossing the words every 2 s.
    shimmer: bool = true,
    key: []const u8 = "liquid.slide",
};

/// The kit's shimmer (motion-primitives' Text Shimmer): over the dim
/// words, the same words lit (`lit`), seen through a band 4 points a
/// letter wide whose light falls off linearly from its middle, crossing
/// from 75% of their width before them to 75% past, every 2 s. The band
/// is cut in slices, each the lit words clipped and faded to the band's
/// light there.
fn shimmer(c: *ui.Context, label: []const u8, style: ui.TextStyle, x0: f32, room: f32, lit: ui.Color, fade: f32) void {
    const tw = c.text.width(label, style);
    const left = x0 + (room - tw) / 2;
    const letters: f32 = @floatFromInt(std.unicode.utf8CountCodepoints(label) catch label.len);
    const bw = 4 * letters;
    const t: f32 = @floatCast(@mod(c.time, 2) / 2);
    const mid = left + tw / 2 + (-0.75 + 1.5 * t) * tw;
    const slices = 12;
    const sw = bw / slices;
    var lit_style = style;
    lit_style.color = lit.alpha(fade);
    for (0..slices) |k| {
        const x = mid - bw / 2 + @as(f32, @floatFromInt(k)) * sw;
        const u = (x + sw / 2 - mid) / (bw / 2);
        const a = 1 - @abs(u);
        // Only where the words are.
        if (x + sw < left or x > left + tw or a <= 0) continue;
        c.keyed(k);
        _ = c.open(.{ .absolute = true, .offset = .{ .x = x }, .width = .{ .px = sw }, .height = .fill, .clip = true, .opacity = a }, "shine");
        _ = c.open(.{ .absolute = true, .offset = .{ .x = left - x }, .height = .fill, .align_items = .center }, "words");
        ui.text(c, label, lit_style);
        c.end();
        c.end();
    }
    c.animationFrame();
}

/// A slide to confirm: a track with its words, and a white thumb that
/// turns to glass as it is dragged; let go past nine tenths and it
/// confirms (returns true once), earlier and it springs back.
pub fn slideToConfirm(c: *ui.Context, s: *SlideState, label: []const u8, opts: SlideOptions) bool {
    const h = opts.height;
    const pad: f32 = 4;
    const kd = h - 2 * pad;
    const track = c.open(.{ .width = .{ .px = opts.width }, .height = .{ .px = h }, .radius = h / 2, .background = if (opts.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.1 } else .{ .a = 0.07 }, .align_items = .center, .justify = .center, .control = true }, opts.key);
    defer c.end();
    const it = c.interact(track, .{ .focusable = true, .keys = true });
    const travel = opts.width - kd - 2 * pad;
    var confirmed = false;
    if (it.rect) |r| {
        const at = std.math.clamp((c.input.mouse.x - r.x - pad - kd / 2) / travel, 0, 1);
        if (it.pressed) {
            if (s.held == null) s.grabbed_at = at;
            s.held = std.math.clamp(at, 0, 1);
            c.changed = true;
        } else if (s.held) |v| {
            if (v > 0.9) {
                s.done = !s.done;
                confirmed = true;
            }
            s.held = null;
            c.changed = true;
        }
    }
    if (it.hovered) c.cursor = .hand;
    const goal: f32 = s.held orelse 0;
    // Held, it follows the pointer closely; let go, it springs back.
    const pos = ui.motion.animateTo(c, it.id, "liquid.pos", goal, if (s.held != null) material.spring(60, 1) else material.spring(18, 0.7));
    const press = ui.motion.animateTo(c, it.id, "liquid.press", if (s.held != null) 1 else 0, press_spring);
    // The words, centred right of the thumb's place, the kit's grey
    // (neutral-400; 500 on a dark page), in a medium weight.
    _ = c.open(.{ .absolute = true, .offset = .{ .x = h }, .width = .{ .px = opts.width - h }, .height = .fill, .align_items = .center, .justify = .center }, "words");
    const ink: ui.Color = if (opts.dark) .hex(0x737373) else .hex(0xa3a3a3);
    const fade = 1 - 0.8 * std.math.clamp(pos * 1.4, 0, 1);
    const style: ui.TextStyle = .{ .size = h * 0.208, .weight = .medium, .color = ink.alpha(fade) };
    ui.text(c, label, style);
    c.end();
    if (opts.shimmer and !ui.motion.reduced(c)) shimmer(c, label, style, h, opts.width - h, if (opts.dark) .white else .black, fade);
    const sc = 1 + 0.12 * std.math.clamp(press, 0, 1.2);
    const kb = c.open(.{
        .absolute = true,
        .offset = .{ .x = pad + pos * travel - kd * (sc - 1) / 2, .y = pad - kd * (sc - 1) / 2 },
        .width = .{ .px = kd * sc },
        .height = .{ .px = kd * sc },
        .radius = kd * sc / 2,
        .align_items = .center,
        .justify = .center,
    }, "thumb");
    // At rest the kit's thumb is a white disc on a close, soft shadow.
    var m = controls.knob(press, kd * sc);
    const pc = std.math.clamp(press, 0, 1);
    m.shadow = .{ .color = .{ .a = 0.16 + 0.04 * pc }, .blur = 8 + 16 * pc, .y = 3 + 5 * pc };
    material.apply(c, kb, m, .{});
    _ = c.leaf(.{ .width = .{ .px = kd * 0.36 }, .height = .{ .px = kd * 0.36 }, .radius = 4, .background = .hex(0x0b0b0c) }, .none, "mark");
    c.end();
    return confirmed;
}

pub const GroupItem = struct {
    label: []const u8 = "",
    /// An SVG document: `ui.lucide.svg("archive")`.
    icon: []const u8,
};

pub const ButtonGroupOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    height: f32 = 40,
    key: []const u8 = "liquid.button-group",
};

/// Related actions in one body of glass: point at any of them and the
/// whole body swells. Returns the item clicked, if one was.
pub fn buttonGroup(c: *ui.Context, items: []const GroupItem, opts: ButtonGroupOptions) ?usize {
    const h = opts.height;
    const t = opts.tokens;
    const body = c.open(.{ .direction = .row, .height = .{ .px = h }, .padding = .xy(6, 0), .radius = h / 2, .align_items = .center }, opts.key);
    const body_id = c.node(body).id;
    var hit: ?usize = null;
    var any = false;
    for (items, 0..) |item, k| {
        c.keyed(k);
        const b = c.open(.{ .direction = .row, .height = .fill, .gap = 6, .padding = .xy(if (item.label.len > 0) 12 else 6, 0), .align_items = .center, .control = true }, null);
        const it = c.interact(b, .{ .focusable = true, .keys = true });
        if (it.hovered) {
            c.cursor = .hand;
            any = true;
        }
        if (it.clicked) hit = k;
        _ = ui.svg(c, item.icon, .{ .width = 15, .height = 15, .crisp = true, .color = t.text });
        if (item.label.len > 0) ui.text(c, item.label, .{ .size = 14, .weight = .bold, .color = t.text });
        c.end();
    }
    const s = ui.motion.animateTo(c, body_id, "liquid.swell", if (any) 1.04 else 1, press_spring);
    c.node(body).style.transform = .scaling(s, s);
    material.apply(c, body, pill(opts.dark), .{ .swell = 1 + (s - 1) * 6 });
    c.end();
    return hit;
}
