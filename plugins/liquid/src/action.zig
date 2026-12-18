//! The kit's action button (`glass-action-button.tsx`, the droplet of
//! `glass-layer.tsx`), with its numbers: a pill of tinted glass whose
//! arrow floats apart as a droplet. Pressed, the droplet melts into the
//! body, which stays one body while the action runs (a spinner) and after
//! it succeeds (a check): then the glass swells once, held until the new
//! label is in, and lets go. Each new label comes in letter by letter,
//! out of the dark. Set the state back to `.{}` and the droplet splits off
//! again on its slow spring.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const melt = @import("melt.zig");
const sweep_time = @import("sweep_time.zig");

const lerp = melt.lerp;
const smooth = melt.smooth;

/// The kit's springs (`SPRINGS` in engine.ts): the droplet separating,
/// slow with one small overshoot, and melting back in.
pub const droplet_out = material.spring(5, 0.72);
pub const droplet_in = material.spring(13, 0.7);
const press_spring = material.spring(16, 0.6);
const hover_x = material.spring(17, 0.42);
const hover_y = material.spring(12, 0.34);

/// The size `lg`: 48 tall, 24 of padding before the label, and room at
/// its end for the droplet apart (78) or for its icon merged (42).
const height: f32 = 48;
const pad_left: f32 = 24;
const apart_room: f32 = 78;
const merged_room: f32 = 42;
/// Hovered, the glass grows by this × its height, each way on its spring.
const hover_grow: f32 = 0.08;
/// Merged, the icon sits this far in from the droplet's middle.
const merged_shift: f32 = 3;
/// Letters: 0.25 s each, 0.01 s apart; the check draws in 0.54 s; the
/// swell of a success holds 0.6 s past the label's entrance.
const letter_time: f32 = 0.25;
const letter_gap: f32 = 0.01;
const check_time: f32 = 0.54;
const success_wait: f32 = 0.6;
/// A nod (a hover's swell for 0.16 s) as the droplet leaves or, 15% of
/// the way in, as it melts.
const nod_time: f32 = 0.16;
const nod_at: f32 = 0.15;
/// The label's width and the room at the end: 300 ms on this ease.
const width_ease: ui.motion.Animation = .curve(0.3, .cubicBezier(0.2, 0.8, 0.2, 1));

pub const ActionState = struct {
    /// When it was pressed, while its action runs or shows its end.
    began: ?f64 = null,
    /// How much the droplet is on its way in, eased (the bridge is held
    /// flat then), 0 to 1.
    closing: f32 = 0,
    /// When the label last changed, for its letters; when the nod began.
    label_at: f64 = -10,
    label_was: u8 = 0,
    nod_at: f64 = -10,
    nod_due: bool = false,
    apart_was: bool = true,
    /// The button as last laid out, in the window's points: where a
    /// sweep leaves from (`sweepFrom`).
    rect: ?ui.Rect = null,
    /// With `sweep`: set on the frame the success lands, when the page is
    /// to turn. Its caller turns it and clears this.
    turn: bool = false,
};

pub const ActionOptions = struct {
    color: ui.Color = .hex(0x0a6cff),
    text: ui.Color = .white,
    pending: []const u8 = "Deploying",
    success: []const u8 = "Deployed",
    /// How long the action takes, in seconds (the demo's wait).
    takes: f64 = 1.4,
    /// The action turns the page (the kit's `sweep`): when it succeeds
    /// the state's `turn` is set, and its caller turns a `Sweep` with
    /// `sweep_tune` from `sweepFrom`. The button is then drawn over the
    /// page, as an overlay where its place in the page is, so the page
    /// leans in and the band crosses under it, and it is left as it is.
    sweep: bool = false,
    key: []const u8 = "liquid.action",
};

/// An action button: returns true on the press that starts it.
pub fn actionButton(c: *ui.Context, s: *ActionState, label: []const u8, opts: ActionOptions) bool {
    const h = height;
    const style: ui.Style = .{ .direction = .row, .height = .{ .px = h }, .padding = .{ .left = pad_left, .right = merged_room }, .align_items = .center, .control = true };
    const host = if (opts.sweep) layer: {
        // Its place in the page holds its size as last drawn; the button
        // is drawn there over everything, a frame behind the layout.
        const place = c.leaf(.{ .width = .{ .px = if (s.rect) |r| r.w else 0 }, .height = .{ .px = h } }, .none, opts.key);
        const at = c.rects.get(c.node(place).id);
        if (at == null) c.animationFrame();
        var st = style;
        st.absolute = true;
        st.offset = if (at) |r| .{ .x = r.x, .y = r.y } else .{};
        st.opacity = if (at == null) 0 else 1;
        break :layer c.openOverlay(st, opts.key);
    } else c.open(style, opts.key);
    defer c.end();
    const it = c.interact(host, .{ .focusable = true, .keys = true });
    const id = it.id;
    if (it.hovered and s.began == null) c.cursor = .hand;
    var started = false;
    if (it.clicked and s.began == null) {
        s.began = c.time;
        c.changed = true;
        started = true;
    }
    const since: f64 = if (s.began) |b| c.time - b else -1;
    const state: u8 = if (s.began == null) 0 else if (since < opts.takes) 1 else 2;
    if (opts.sweep and state == 2 and s.label_was == 1) s.turn = true;
    if (state == 1) c.animationFrame();
    const word = switch (state) {
        0 => label,
        1 => opts.pending,
        else => opts.success,
    };
    if (state != s.label_was) {
        s.label_was = state;
        s.label_at = c.time;
    }
    const calm = ui.motion.reduced(c);
    const letters = !calm and (since >= 0 or c.time - s.label_at < 1);
    const entrance = letter_time + letter_gap * @as(f32, @floatFromInt(word.len -| 1));
    const in_label: f32 = @floatCast(c.time - s.label_at);
    // The success swell: as if hovered and pressed, until the label and
    // the check are in, and a while more.
    const greeting = state == 2 and in_label < @max(entrance, check_time) + success_wait;
    const apart = state == 0 and !it.pressed;
    if (apart != s.apart_was) {
        s.apart_was = apart;
        s.nod_due = true;
    }
    const dt = @min(c.dt, 0.1);
    s.closing = if (calm) (if (apart) 0 else 1) else std.math.clamp(s.closing + (if (apart) -dt else dt) * 12, 0, 1);
    const t_raw = ui.motion.animateTo(c, id, "liquid.drop", if (apart) 1 else 0, if (apart) droplet_out else droplet_in);
    const t = std.math.clamp(t_raw, 0, 1.06);
    if (s.nod_due and (apart or t < nod_at)) {
        s.nod_due = false;
        s.nod_at = c.time;
    }
    const nodding = c.time - s.nod_at < nod_time;
    if (nodding or greeting or s.nod_due or (s.closing > 0 and s.closing < 1)) c.animationFrame();
    const hov: f32 = if (it.hovered or greeting or nodding) 1 else 0;
    const down = it.pressed or greeting;
    const scale = ui.motion.animateTo(c, id, "liquid.scale", if (down) 1.08 else if (hov > 0) 1.04 else 1, press_spring);
    const press = ui.motion.animateTo(c, id, "liquid.press", if (down) 1 else 0, press_spring);
    const gx = ui.motion.animateTo(c, id, "liquid.gx", hov, hover_x);
    const gy = ui.motion.animateTo(c, id, "liquid.gy", hov, hover_y);
    // A press lights the glass where it lands; a success, in the middle.
    const landing = state == 2 and in_label < 0.05;
    const lit = melt.pressLight(c, id, it.pressed or landing, h);
    c.node(host).style.transform = .scaling(scale, scale);

    s.rect = it.rect;
    // The glass: its shapes from the host's box as last laid out.
    if (it.rect) |r| {
        const w = r.w;
        const k = lerp(1, 1.08, std.math.clamp(press, -0.12, 1.15)) / scale;
        var shapes = melt.pill(w, h, t, s.closing, k, h * hover_grow, gx, gy);
        // (Absolute boxes are placed from the host's padding.)
        shapes[0].x -= pad_left;
        shapes[1].x -= pad_left;
        const body = shapes[0];
        const drop = shapes[1];
        melt.drops(c, body, &.{drop}, .{
            .tint = opts.color,
            .blur = 0,
            .bend = 10,
            .band = 9,
            .sheen = 0.1,
            .pressed = press,
            .flash = lit[0],
            .reach = lit[1],
            .flash_at = at: {
                const p = if (landing or (state == 2 and !it.pressed)) [2]f32{ r.w / 2, r.h / 2 } else melt.pressPoint(c, it, r);
                break :at .{ p[0] - pad_left, p[1] };
            },
        });
    } else c.animationFrame();

    // The label: its box springs to the new text's width (a sizer holds
    // it), and each letter comes in out of the dark.
    const sizer = c.open(.{ .absolute = true, .direction = .row, .opacity = 0 }, "sizer");
    var buf: [8]u8 = undefined;
    for (word, 0..) |ch, k| {
        c.keyed(k);
        _ = c.open(.{}, null);
        buf[0] = ch;
        ui.text(c, buf[0..1], .{ .size = 15, .weight = .semibold, .color = opts.text });
        c.end();
    }
    c.end();
    const tw = if (c.rects.get(c.node(sizer).id)) |sr| sr.w else 0;
    const lw = ui.motion.animateTo(c, id, "liquid.label", tw, width_ease);
    _ = c.open(.{ .direction = .row, .width = if (tw > 0) .{ .px = lw } else .auto, .clip = true }, "label");
    // In, the letters are one run of text again.
    if (!letters or in_label >= entrance) ui.text(c, word, .{ .size = 15, .weight = .semibold, .color = opts.text }) else for (word, 0..) |ch, k| {
        const start = letter_gap * @as(f32, @floatFromInt(k));
        const a = if (!letters) 1 else std.math.clamp((in_label - start) / letter_time, 0, 1);
        const e = 1 - (1 - a) * (1 - a) * (1 - a);
        if (a < 1) c.animationFrame();
        c.keyed(k);
        _ = c.open(.{}, null);
        buf[0] = ch;
        ui.text(c, buf[0..1], .{ .size = 15, .weight = .semibold, .color = mix(.black, opts.text, e).alpha(e) });
        c.end();
    }
    c.end();
    // The room at the end springs closed as the droplet melts in.
    const room = ui.motion.animateTo(c, id, "liquid.room", if (state == 0) apart_room - merged_room else 0, width_ease);
    _ = c.leaf(.{ .width = .{ .px = room } }, .none, "room");

    // The droplet's icon: the arrow, a spinner or the check.
    const shift = ui.motion.animateTo(c, id, "liquid.shift", if (state == 0) 0 else merged_shift, width_ease);
    const icon_in = std.math.clamp(in_label / 0.25, 0, 1);
    const slot = c.open(.{ .absolute = true, .offset = .{ .x = if (it.rect) |r| r.w - h - shift - pad_left else 0, .y = 0 }, .width = .{ .px = h }, .height = .{ .px = h }, .align_items = .center, .justify = .center }, "slot");
    switch (state) {
        0 => _ = ui.svg(c, ui.lucide.svg("arrow-right"), .{ .width = 18, .height = 18, .crisp = true, .color = opts.text.alpha(if (letters) icon_in else 1) }),
        1 => {
            const turn: f32 = @floatCast(@mod(since, 0.8) / 0.8);
            _ = c.open(.{ .transform = .rotation(turn * 360), .opacity = icon_in }, "spin");
            _ = ui.svg(c, ui.lucide.svg("loader-circle"), .{ .width = 18, .height = 18, .color = opts.text });
            c.end();
        },
        else => {
            const drawn = std.math.clamp(in_label / check_time, 0, 1);
            if (drawn < 1) c.animationFrame();
            _ = c.open(.{ .opacity = drawn, .transform = .scaling(0.6 + 0.4 * drawn, 0.6 + 0.4 * drawn) }, "check");
            _ = ui.svg(c, ui.lucide.svg("check"), .{ .width = 18, .height = 18, .crisp = true, .color = opts.text });
            c.end();
        },
    }
    c.end();
    _ = slot;
    return started;
}

fn mix(a: ui.Color, b: ui.Color, t: f32) ui.Color {
    return .{ .r = lerp(a.r, b.r, t), .g = lerp(a.g, b.g, t), .b = lerp(a.b, b.b, t), .a = 1 };
}

/// The kit's turn for an action (`SWEEP` of glass-sweep.ts): once the
/// work is done the page gathers towards where the band leaves from for
/// half a second (its wave's `anticipation` from an edge), the band
/// coming up with it, then a wide band of the kit's palette crosses the
/// screen from the top as the page lets go slowly and a ripple runs out
/// of where it left from. (The kit draws Distortion Waves' wave there
/// where WebGL2 is; this is its band, which it keeps for a page without.)
pub const sweep_tune: sweep_time.Tune = .{
    .gather = 0.5,
    .hold = 1,
    .strike = 1,
    .snap = 0.7,
    .release = 1.2,
    .run = 1.7,
    .ramp = 0.14,
    .peek = 0.08,
    .tight = 15,
    .curve = 0.4,
    .alpha = 1.1,
    .brightness = 1.8,
    .swell = 0.3,
    .soft = 0,
    .dusk = 0,
    .ripple = 1,
    .ripple_run = 0.9,
    .palette = .kit,
    .from = .top,
};

/// Where a sweep from side `from` leaves, for a control at `r` (the
/// window's points): the place of that side in line with it (the kit's
/// `sweepFrom`).
pub fn sweepFrom(c: *const ui.Context, r: ui.Rect, from: sweep_time.Side) ui.Point {
    const mx = r.x + r.w / 2;
    const my = r.y + r.h / 2;
    return switch (from) {
        .top => .{ .x = mx, .y = 0 },
        .bottom => .{ .x = mx, .y = c.size.h },
        .left => .{ .x = 0, .y = my },
        .right => .{ .x = c.size.w, .y = my },
    };
}
