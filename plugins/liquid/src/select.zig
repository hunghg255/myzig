//! The kit's select (`glass-select.tsx` on `glass-popup.tsx`'s gooey
//! popup), with its numbers (`GOOEY` in engine.ts): its list is one body
//! of glass with its button. It swells out of the whole button, holds on
//! by a neck that gathers at the middle, thins and snaps; both take the
//! jolt; the options rise in one after another. Closing is the same
//! motion played back, faster.
const std = @import("std");
const ui = @import("myzig").ui;
const melt = @import("melt.zig");
const controls = @import("controls.zig");
const Tokens = controls.Tokens;

const lerp = melt.lerp;
const smooth = melt.smooth;

/// `GOOEY`: the panel opens at ω11 ζ1 and closes at ω26 ζ.7; it lets go
/// of the button 10% of the way out, and the neck thins at ω5.6; the
/// bridge is 50 points soft at full strength (14 on a small control) and
/// the panel leans 11 back toward the button while it holds; the snap
/// kicks with 6 over a weight of 6, swinging back at ω4/√6; the button
/// sags 6 toward the panel while attached. The options start rising 85%
/// of the way out, 0.06 s apart, 0.22 s each, from 6 points down.
pub const gooey = struct {
    pub const weight: f32 = 6;
    pub const open_speed: f32 = 11;
    pub const close_speed: f32 = 26;
    pub const detach_at: f32 = 0.1;
    pub const snap_speed: f32 = 5.6;
    pub const neck_softness: f32 = 50;
    pub const neck_pull: f32 = 11;
    pub const kick: f32 = 6;
    pub const recoil_speed: f32 = 4;
    pub const trigger_sag: f32 = 6;
    pub const items_at: f32 = 0.85;
    pub const items_gap: f32 = 0.06;
    pub const items_fade: f32 = 0.22;
    pub const small_neck_softness: f32 = 14;
    pub const small_edge_reach: f32 = 0.5;
    pub const small_neck: f32 = 0.6;
    pub const small_neck_wide: f32 = 1.2;
};
/// The bridge forms at ω28 and, once the thread has broken, lets go at ω16.
const attach: f32 = 28;
const let_go: f32 = 16;
/// How far through the opening the near edge has crossed the gap.
const near_edge: f32 = 0.3;
/// Closing, the list is gone this long after the close begins.
const list_out: f32 = 0.07;
const hover_grow: f32 = 0.08;

pub const SelectState = struct {
    open: bool = false,
    spring: melt.Spring = .{},
    bridge: melt.Spring = .{ .x = 1 },
    recoil: melt.Spring = .{},
    pushed: bool = false,
    snapped: bool = false,
    joined: bool = false,
    was_joined: bool = false,
    /// Seconds the options have been rising, and how much of the list shows.
    reveal: f32 = 0,
    out: f32 = 0,
    /// The option highlighted: as the list opens the chosen one, or the
    /// first that can be picked (Base UI's, under the kit); then the one
    /// the pointer is over.
    highlight: ?usize = null,
    /// The opening, frame by frame: closing plays it backwards (the kit's
    /// `rec`, `rewind`), from where it last moved, at 26/11 of its pace.
    rec: [rec_cap]Frame = undefined,
    rec_len: usize = 0,
    rec_t: f32 = 0,
    rewind: ?f32 = null,
    /// An option held down (last frame), and where, as a share of the list:
    /// the glass lights there, and the light goes in with it.
    pick_down: bool = false,
    pick_at: [2]f32 = .{ 0.5, 0.5 },
    /// The frame its springs last stepped: a frame built again (a click
    /// changes state) steps them once.
    stepped: f64 = -1,
};

/// One frame of an opening, as the kit records it.
pub const Frame = struct { t: f32, open: f32, bridge: f32, rc: f32, reveal: f32, snapped: bool };
/// Frames kept of an opening: four seconds at 60 a second, more than one
/// takes to come to rest.
const rec_cap = 240;

pub const SelectOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    width: f32 = 256,
    height: f32 = 48,
    /// Between the button and the list.
    gap: f32 = 12,
    /// Options shown but not to be picked (dimmed).
    disabled: []const usize = &.{},
    key: []const u8 = "liquid.select",
};

/// A select: returns the choice, changed when one is picked.
pub fn select(c: *ui.Context, s: *SelectState, options: []const []const u8, chosen: ?usize, placeholder: []const u8, opts: SelectOptions) ?usize {
    const t = opts.tokens;
    const h = opts.height;
    const b = c.open(.{ .direction = .row, .width = .{ .px = opts.width }, .height = .{ .px = h }, .padding = .{ .left = 20, .right = 16 }, .align_items = .center, .control = true }, opts.key);
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    // Opened or shut by a key, the list is there or gone at once, as the kit's.
    var by_key = false;
    if (it.clicked) {
        s.open = !s.open;
        by_key = !c.input.released;
        c.changed = true;
        if (s.open) s.highlight = if (chosen) |k| k else first(options.len, opts.disabled);
    }
    if (s.open and c.input.key == .escape) {
        s.open = false;
        by_key = true;
        c.changed = true;
    }
    if (ui.motion.reduced(c) or by_key) {
        // Less motion, or a key: the list is where it goes at once.
        const goal: f32 = if (s.open) 1 else 0;
        s.* = .{ .open = s.open, .spring = .{ .x = goal }, .bridge = .{ .x = 1 - goal }, .reveal = if (s.open) 99 else 0, .out = goal, .pushed = s.open, .snapped = s.open, .joined = !s.open, .was_joined = !s.open, .highlight = s.highlight, .stepped = c.time };
    } else if (s.stepped == c.time) {
        // Built again this frame: stepped already.
        c.animationFrame();
    } else if (step(s, @min(c.dt, 0.05), options.len)) c.animationFrame();
    s.stepped = c.time;
    const gx = ui.motion.animateTo(c, it.id, "liquid.gx", if (it.hovered and !s.open) 1 else 0, melt_spring(17, 0.42));
    const gy = ui.motion.animateTo(c, it.id, "liquid.gy", if (it.hovered and !s.open) 1 else 0, melt_spring(12, 0.34));
    const lit = melt.pressLight(c, it.id, it.pressed, h);
    const shown = s.spring.x > 0.004 or s.open;
    // The kit's card (CARD in glass-popup.tsx): a 60% tint that its
    // frost (frostMix 0.89) carries most of the way to the tint's colour,
    // bent only at a thin rim.
    const tint: ui.Color = if (opts.dark) .{ .a = 0.82 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.84 };
    var look: melt.Look = .{ .tint = tint, .blur = 10.25, .bend = 4, .band = 4, .sheen = if (opts.dark) 0.05 else 0.1, .flash = lit[0], .reach = lit[1] };
    // A choice lights the list where it is pressed (the kit's GLOW, from
    // an option's height), and the light goes back in with the glass.
    const picked = melt.pressLight(c, it.id +% 1, s.pick_down, 40);
    var g: ?Geometry = null;
    if (it.rect) |a| {
        g = geometry(s, a, opts, options.len, gx, gy);
        if (picked[0] > lit[0]) {
            const bb = g.?.blob.box;
            look.flash = picked[0];
            look.reach = picked[1];
            look.flash_at = .{ bb.x + (2 * s.pick_at[0] - 1) * bb.hx, bb.y + (2 * s.pick_at[1] - 1) * bb.hy };
        }
        // The part over the button, under its label: from its own box.
        const in_box = [4]f32{ -1e4, -1e4, 1e4, a.h };
        if (shown) {
            var inner = look;
            if (look.flash_at) |f| inner.flash_at = .{ f[0] - a.x - 20, f[1] - a.y };
            melt.neck(c, moved(g.?.body, -a.x - 20, -a.y), movedBlob(g.?.blob, -a.x - 20, -a.y), inner, in_box);
        } else melt.drops(c, moved(g.?.body, -a.x - 20, -a.y), &.{}, look);
    } else c.animationFrame();
    ui.text(c, if (chosen) |k| options[k] else placeholder, .{ .size = 15, .weight = .medium, .color = t.text });
    _ = c.leaf(.{ .grow = 1 }, .none, "gap");
    _ = ui.svg(c, ui.lucide.svg("chevron-down"), .{ .width = 16, .height = 16, .crisp = true, .color = t.text.alpha(0.6) });
    c.end();
    if (!shown) return chosen;
    const a = it.rect orelse return chosen;
    const gm = g.?;
    var pick = chosen;
    // The rest of the glass, over the page; the card's soft shadow under it.
    _ = c.openOverlay(.{ .absolute = true, .width = .{ .px = 0 }, .height = .{ .px = 0 } }, "liquid.select.layer");
    const bb = gm.blob.box;
    _ = c.leaf(.{
        .absolute = true,
        .offset = .{ .x = bb.x - bb.hx, .y = bb.y - bb.hy },
        .width = .{ .px = 2 * bb.hx },
        .height = .{ .px = 2 * bb.hy },
        .radius = @min(bb.radius, bb.hx, bb.hy),
        .shadow = .{ .color = .{ .a = (if (opts.dark) @as(f32, 0.34) else 0.105) * s.out * gm.out }, .blur = 48, .y = 20 },
    }, .none, "card-shadow");
    melt.neck(c, gm.body, gm.blob, look, .{ -1e4, a.y + a.h, 1e4, 1e4 });
    // The list, at the panel's place: each option rises in on its turn.
    const p = gm.panel;
    const list = c.open(.{ .absolute = true, .offset = .{ .x = p.x, .y = p.y }, .width = .{ .px = p.w }, .padding = .all(6), .opacity = s.out }, "liquid.select.list");
    const pit = c.interact(list, .{});
    s.pick_down = false;
    for (options, 0..) |l, k| {
        c.keyed(k);
        const place: f32 = @floatFromInt(@min(k, 7));
        const in = std.math.clamp((s.reveal - place * gooey.items_gap) / gooey.items_fade, 0, 1);
        const row = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 40 }, .padding = .xy(14, 0), .radius = 16, .align_items = .center, .opacity = in, .offset = .{ .y = (1 - in) * 6 }, .control = true }, null);
        const off = isOff(k, opts.disabled);
        if (off) c.node(row).style.opacity = in * 0.4;
        const rit = c.interact(row, .{ .focusable = !off, .keys = !off });
        if (rit.hovered and !off and s.open) {
            c.cursor = .hand;
            if (s.highlight != k) c.changed = true;
            s.highlight = k;
        }
        if (s.highlight == k) c.node(row).style.background = if (opts.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.12 } else .{ .a = 0.08 };
        if (rit.pressed and !off) {
            s.pick_down = true;
            s.pick_at = .{ std.math.clamp((c.input.mouse.x - p.x) / p.w, 0, 1), std.math.clamp((c.input.mouse.y - p.y) / p.h, 0, 1) };
        }
        if (rit.clicked and s.open and !off) {
            pick = k;
            s.highlight = null;
            s.open = false;
            c.changed = true;
        }
        ui.text(c, l, .{ .size = 15, .weight = if (chosen == k) .semibold else .medium, .color = t.text });
        c.end();
    }
    c.end();
    c.end();
    if (s.open and c.pressedOutside(pit.id) and !it.hovered) {
        s.open = false;
        c.changed = true;
    }
    return pick;
}

fn isOff(k: usize, disabled: []const usize) bool {
    return std.mem.indexOfScalar(usize, disabled, k) != null;
}

/// The first option that can be picked.
fn first(n: usize, disabled: []const usize) ?usize {
    for (0..n) |k| if (!isOff(k, disabled)) return k;
    return null;
}

fn melt_spring(omega: f32, zeta: f32) ui.motion.Animation {
    return .{ .spring = .{ .stiffness = omega * omega, .damping = 2 * zeta * omega } };
}

/// The springs, a step: true while any moves. Closing, the opening is
/// played backwards.
fn step(s: *SelectState, dt: f32, n: usize) bool {
    const goal: f32 = if (s.open) 1 else 0;
    if (rewound(s, dt, n)) return true;
    const moving = springs(s, dt, goal);
    if (s.open and moving and s.rec_len < rec_cap) {
        s.rec_t += dt;
        s.rec[s.rec_len] = .{ .t = s.rec_t, .open = s.spring.x, .bridge = s.bridge.x, .rc = s.recoil.x, .reveal = s.reveal, .snapped = s.snapped };
        s.rec_len += 1;
    }
    return moving;
}

/// The close as the opening played backwards (`advance` in
/// glass-popup.tsx): true while it plays.
fn rewound(s: *SelectState, dt: f32, n: usize) bool {
    if (s.open) {
        // Reopened on the way back: the opening carries on from here.
        if (s.rewind) |at| {
            var k: usize = 0;
            while (k < s.rec_len and s.rec[k].t <= at) k += 1;
            s.rec_len = k;
            s.rec_t = at;
            s.rewind = null;
            s.spring.v = 0;
            s.bridge.v = 0;
            s.recoil.v = 0;
            s.pushed = s.spring.x > 0.02;
            s.out = 1;
        }
        return false;
    }
    if (s.rewind == null and s.rec_len > 1 and s.spring.x > 0.004) {
        // Past the settled tail, where nothing that shows is left to undo.
        const shown = @as(f32, @floatFromInt(@min(n, 7))) * gooey.items_gap + gooey.items_fade;
        var i = s.rec_len - 1;
        while (i > 0 and s.rec[i].open >= 0.995 and s.rec[i].bridge <= 0.02 and s.rec[i].reveal >= shown) i -= 1;
        // The kit's surface starts back two frames after the close (its
        // render and the closing style), measured: they keep it where it is.
        s.rewind = s.rec[@min(i + 1, s.rec_len - 1)].t + 2 * 0.016 * gooey.close_speed / gooey.open_speed;
    }
    const at = s.rewind orelse return false;
    const left = at - dt * gooey.close_speed / gooey.open_speed;
    if (left <= 0) {
        s.rewind = null;
        s.rec_len = 0;
        s.rec_t = 0;
        s.spring = .{};
        s.bridge = .{ .x = 1 };
        s.recoil = .{};
        s.pushed = false;
        s.snapped = false;
        s.reveal = 0;
        s.out = 0;
        return false;
    }
    s.rewind = left;
    var j: usize = s.rec_len - 2;
    while (j > 0 and s.rec[j].t > left) j -= 1;
    const f0 = s.rec[j];
    const f1 = s.rec[j + 1];
    const u = std.math.clamp((left - f0.t) / @max(f1.t - f0.t, 1e-4), 0, 1);
    s.spring = .{ .x = lerp(f0.open, f1.open, u) };
    s.bridge = .{ .x = lerp(f0.bridge, f1.bridge, u) };
    s.recoil = .{ .x = lerp(f0.rc, f1.rc, u) };
    s.snapped = f0.snapped;
    s.was_joined = s.joined;
    s.reveal = lerp(f0.reveal, f1.reveal, u);
    // The list fades ahead of the glass.
    s.out = @max(0, s.out - dt / list_out);
    return true;
}

/// The springs of an opening, or of a close with none to play back.
fn springs(s: *SelectState, dt: f32, goal: f32) bool {
    const kick = gooey.kick / gooey.weight;
    const m1 = if (s.open) s.spring.step(1, gooey.open_speed, 1, dt) else s.spring.step(0, gooey.close_speed, 0.7, dt);
    const attached = if (s.open) s.spring.x < gooey.detach_at else true;
    const omega: f32 = if (attached or !s.open) attach else if (s.snapped) let_go else gooey.snap_speed;
    const m2 = s.bridge.step(if (attached) 1 else 0, omega, 1, dt);
    if (s.open and !s.pushed and s.spring.x > 0.02) {
        s.pushed = true;
        s.recoil.v += kick * 0.5;
    }
    if (!s.open) {
        s.pushed = false;
        s.snapped = false;
    }
    if (s.was_joined and !s.joined and s.open and !s.snapped) {
        s.snapped = true;
        s.recoil.v += kick;
    }
    if (!s.was_joined and s.joined and !s.open and s.spring.x > 0.004) s.recoil.v += kick * 0.5;
    s.was_joined = s.joined;
    var m3 = s.recoil.step(0, gooey.recoil_speed / @sqrt(gooey.weight), 0.999, dt);
    if (m3 and @abs(s.recoil.x) < 0.006 and @abs(s.recoil.v) < 0.02) {
        s.recoil = .{};
        m3 = false;
    }
    var m4 = false;
    if (goal > 0) {
        s.out = 1;
        if (s.spring.x > gooey.items_at) s.reveal = @min(s.reveal + dt, 99);
        m4 = s.reveal < 7 * gooey.items_gap + gooey.items_fade;
    } else {
        s.out = @max(0, s.out - dt / list_out);
        if (s.out == 0) s.reveal = 0;
        m4 = s.out > 0;
    }
    return m1 or m2 or m3 or m4;
}

const Geometry = struct {
    body: melt.Box,
    blob: melt.Blob,
    panel: ui.Rect,
    out: f32,
};

fn moved(b: melt.Box, dx: f32, dy: f32) melt.Box {
    var m = b;
    m.x += dx;
    m.y += dy;
    return m;
}

fn movedBlob(b: melt.Blob, dx: f32, dy: f32) melt.Blob {
    var m = b;
    m.box = moved(b.box, dx, dy);
    return m;
}

/// The shapes in window points (`measure` in glass-popup.tsx), and
/// whether they are joined, for the next frame's jolts.
fn geometry(s: *SelectState, a: ui.Rect, opts: SelectOptions, n: usize, gx: f32, gy: f32) Geometry {
    const b = std.math.clamp(s.bridge.x, 0, 1.1);
    const rc = @round(s.recoil.x * 128) / 128;
    const grow = a.h * hover_grow;
    const hold = b * smooth(0, 0.6, std.math.clamp(s.spring.x, 0, 1));
    const body: melt.Box = .{
        .x = a.x + a.w / 2,
        .y = a.y + a.h / 2 + gooey.trigger_sag * hold,
        .hx = a.w / 2 + grow * gx - 1.5 * hold + 3.2 * rc,
        .hy = a.h / 2 + grow * gy + hold - 2 * rc,
    };
    // The panel's place: under the button, as wide, its options' height.
    const panel: ui.Rect = .{ .x = a.x, .y = a.y + a.h + opts.gap, .w = a.w, .h = 12 + 40 * @as(f32, @floatFromInt(@min(n, 7))) };
    const y = std.math.clamp(s.spring.x, -0.04, 1.08);
    const t = std.math.clamp(y, 0, 1);
    const edge = a.y + a.h;
    const near = lerp(edge - 6, panel.y - gooey.neck_pull * b, smooth(0, near_edge, t));
    const far = lerp(edge - 1, panel.y + panel.h, y);
    const hx = lerp(a.w * 0.3, panel.w / 2, y) * (1 - 0.012 * rc);
    const hy = @max(@abs(far - near) / 2, 0.5);
    const out = smooth(0, 48, far - edge);
    const small = 1 - smooth(2, 2.4, a.w / a.h);
    const k = @max(lerp(gooey.neck_softness, gooey.small_neck_softness, small) * b * smooth(0, 90, far - edge), 0.05);
    s.joined = k > 2 * @max(near - (body.y + body.hy), 0);
    const radius: f32 = 24;
    const box: melt.Box = .{ .x = lerp(body.x, panel.x + panel.w / 2, t), .y = (near + far) / 2, .hx = hx, .hy = hy, .radius = @min(lerp(radius, radius * 1.8, b), hx, hy) };
    const bc = std.math.clamp(b, 0, 1);
    return .{
        .body = body,
        .blob = .{
            .box = box,
            .k = k,
            .neck_x = 0,
            .neck_w = @max(a.w * lerp(0.2, 0.6, bc), small * a.h * lerp(gooey.small_neck, gooey.small_neck_wide, bc)),
            .fade = small,
            .fade_reach = gooey.small_edge_reach,
        },
        .panel = panel,
        .out = out,
    };
}
