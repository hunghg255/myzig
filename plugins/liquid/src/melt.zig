//! One body of liquid glass made of several shapes, as the kit melts
//! them (a polynomial smooth minimum of their signed distances): a pill
//! with droplets that bud off and melt back in, or a control and the
//! panel that swells out of it on a neck. The glass draws over the sharp
//! page in a box larger than the shapes (an over shader,
//! `ui.shader.Options.over`), its drop shadow too, so a droplet, a neck
//! and the shadow are one picture with the body.
//!
//!     liquid.melt.drops(c, .{ .x = 8, .y = 8, .hx = 90, .hy = 24 }, &.{
//!         .{ .x = 140, .y = 32, .r = 24, .k = 16 },
//!     }, .{});
//!
//! Lengths are points, from the corner of the box that is open.
const std = @import("std");
const ui = @import("myzig").ui;

pub const drops_shader = ui.shader.compileWith("liquid-drops", @embedFile("melt_drops.zsl") ++ @embedFile("melt.zsl"), .{ .over = true });
pub const neck_shader = ui.shader.compileWith("liquid-neck", @embedFile("melt_neck.zsl") ++ @embedFile("melt.zsl"), .{ .over = true });

/// A rounded box: its middle, half size and corner radius.
pub const Box = struct {
    x: f32,
    y: f32,
    hx: f32,
    hy: f32,
    radius: f32 = 999,
};

/// A droplet: its middle, radius, and the softness of its bridge.
pub const Drop = struct {
    x: f32 = 0,
    y: f32 = 0,
    r: f32 = 0,
    k: f32 = 0,
};

/// A panel melted into the body: its box, the bridge's softness at its
/// neck, the neck's middle across (from the body's middle) and width
/// (0: as soft all along), and how much the softness fades toward the
/// body's far edge, and how far in (× the body's height).
pub const Blob = struct {
    box: Box,
    k: f32,
    neck_x: f32 = 0,
    neck_w: f32 = 0,
    fade: f32 = 0,
    fade_reach: f32 = 0.5,
};

/// The glass: its tint, frost, bend and light, and what changes frame to
/// frame. The shadow's numbers are the kit's at the body's height
/// (`shadowFor`).
pub const Look = struct {
    tint: ui.Color = .{ .r = 1, .g = 1, .b = 1, .a = 0.16 },
    blur: f32 = 2,
    /// How far the rim bends, and how wide its band, in points.
    bend: f32 = 10,
    band: f32 = 9,
    sheen: f32 = 0.12,
    /// The drop shadow's strength (the kit's 0.12), 0 for none.
    shadow: f32 = 0.12,
    /// How far pressed (0 to 1): the shadow deepens and spreads.
    pressed: f32 = 0,
    /// The light of a press (the kit's GLOW: 3.55 for one press), where
    /// (in the open box's points, the body's middle if null), and how far
    /// it reaches (0: 1.65 × the body's height).
    flash: f32 = 0,
    flash_at: ?[2]f32 = null,
    reach: f32 = 0,
};

/// The kit's drop shadow at a body `h` points tall: strength, softness
/// and offset down, deeper as it is pressed (`engine.ts`, design height
/// 120: softness 34 and offset 22 design units).
pub fn shadowFor(h: f32, l: Look) [3]f32 {
    const unit = h / 120;
    const p = std.math.clamp(l.pressed, 0, 1);
    return .{ l.shadow * (0.55 + 0.45 * p), 34 * unit * (0.6 + 0.4 * p), 22 * unit * (0.5 + 0.5 * p) };
}

/// Room around the shapes' bounds for the shadow, in points: sides, top,
/// bottom.
fn room(body: Box, l: Look) [3]f32 {
    if (l.shadow <= 0) return .{ 4, 4, 4 };
    const s = shadowFor(2 * body.hy, l);
    return .{ s[1] * 1.5 + 6, 6, s[2] * 1.6 + s[1] * 1.5 + 6 };
}

/// The bounds of the body and its droplets.
fn bounds(body: Box, extra: []const Box) [4]f32 {
    var b = [4]f32{ body.x - body.hx, body.y - body.hy, body.x + body.hx, body.y + body.hy };
    for (extra) |e| {
        b[0] = @min(b[0], e.x - e.hx);
        b[1] = @min(b[1], e.y - e.hy);
        b[2] = @max(b[2], e.x + e.hx);
        b[3] = @max(b[3], e.y + e.hy);
    }
    return b;
}

/// Opens the effect box over `b` grown by `r` (within `in`, x0 y0 x1
/// y1, if given), and returns its corner.
fn canvas(c: *ui.Context, b: [4]f32, r: [3]f32, in: ?[4]f32, key: []const u8) struct { u32, [2]f32 } {
    var e = [4]f32{ @floor(b[0] - r[0]), @floor(b[1] - r[1]), @ceil(b[2] + r[0]), @ceil(b[3] + r[2]) };
    if (in) |w| e = .{ @max(e[0], w[0]), @max(e[1], w[1]), @min(e[2], w[2]), @max(@min(e[3], w[3]), @max(e[1], w[1])) };
    const i = c.open(.{
        .absolute = true,
        .offset = .{ .x = e[0], .y = e[1] },
        .width = .{ .px = @max(e[2] - e[0], 0) },
        .height = .{ .px = e[3] - e[1] },
    }, key);
    return .{ i, .{ e[0], e[1] } };
}

fn common(body: Box, l: Look, at: [2]f32) struct { [4]f32, f32, [3]f32, [2]f32, [2]f32 } {
    const f = l.flash_at orelse [2]f32{ body.x, body.y };
    return .{
        .{ body.x - at[0], body.y - at[1], body.hx, body.hy },
        @min(body.radius, body.hx, body.hy),
        shadowFor(2 * body.hy, l),
        .{ f[0] - at[0], f[1] - at[1] },
        .{ l.bend, l.band },
    };
}

/// The kit's pill and its droplet (`glass-layer.tsx`) in a host `w` by
/// `h`, from its left edge and middle: `t` how far the droplet is apart
/// (0 merged, 1 apart; its spring overshoots), `closing` how much it is
/// on its way in (its bridge held flat), `k` the press's scale over the
/// host's, `grow` the hover's swell and `gx`, `gy` how far it has come.
pub fn pill(w: f32, h: f32, t: f32, closing: f32, k: f32, grow: f32, gx: f32, gy: f32) struct { Box, Drop } {
    const pull = h * (1 + 0.25) * t;
    const hy = h / 2 * k + grow * gy;
    const drop_x = (w / 2 - h / 2) * k + grow * lerp(gx - gy, gx * 0.5, smooth(0, 0.15, t));
    const bridge = h * 0.34 * smooth(0, 0.15, t) * (1 - smooth(0.8, 1, t));
    const dip = @sqrt(hy * hy + (pull * k / 2) * (pull * k / 2)) - hy;
    const cx = w / 2;
    const body: Box = .{ .x = cx - pull / 2 * k, .y = h / 2, .hx = (w / 2 - pull / 2) * k + grow * gx, .hy = hy };
    const drop: Drop = if (t > 0.001) .{ .x = cx + drop_x, .y = h / 2, .r = hy, .k = lerp(bridge, @min(bridge, 4 * dip), closing) } else .{};
    return .{ body, drop };
}

/// Draws a body with up to three droplets melted into it, one after
/// another (droplets of radius 0 are left out).
pub fn drops(c: *ui.Context, body: Box, ds: []const Drop, l: Look) void {
    var boxes: [3]Box = undefined;
    var d3: [3]Drop = @splat(.{});
    const n = @min(ds.len, 3);
    for (ds[0..n], 0..) |d, k| {
        d3[k] = d;
        boxes[k] = .{ .x = d.x, .y = d.y, .hx = d.r, .hy = d.r };
    }
    const cv = canvas(c, bounds(body, boxes[0..n]), room(body, l), null, "liquid.melt");
    defer c.end();
    const at = cv[1];
    const k = common(body, l, at);
    const rel = struct {
        fn of(d: Drop, o: [2]f32) [4]f32 {
            return .{ d.x - o[0], d.y - o[1], d.r, d.k };
        }
    };
    c.node(cv[0]).style.effect = ui.shaderEffect(c, &drops_shader, .{
        .body = k[0],
        .radius = k[1],
        .drop0 = rel.of(d3[0], at),
        .drop1 = rel.of(d3[1], at),
        .drop2 = rel.of(d3[2], at),
        .tint = [4]f32{ l.tint.r, l.tint.g, l.tint.b, l.tint.a },
        .shadow = k[2],
        .reach = if (l.reach > 0) l.reach else 3.3 * body.hy,
        .press = l.flash,
        .press_at = k[3],
        .bend = k[4],
        .sheen = l.sheen,
    }, null, .{ .blur = l.blur });
}

/// Draws a body and a panel melted into it by a neck (`Blob`), the part
/// of it within `in` (x0, y0, x1, y1) if given: two boxes drawing the
/// same shape each its part (one under a control's label, one over the
/// page) meet without a seam.
pub fn neck(c: *ui.Context, body: Box, b: Blob, l: Look, in: ?[4]f32) void {
    const cv = canvas(c, bounds(body, &.{b.box}), room(body, l), in, "liquid.melt");
    defer c.end();
    const at = cv[1];
    const k = common(body, l, at);
    c.node(cv[0]).style.effect = ui.shaderEffect(c, &neck_shader, .{
        .body = k[0],
        .radius = k[1],
        .blob = [4]f32{ b.box.x - at[0], b.box.y - at[1], b.box.hx, b.box.hy },
        .neck = [4]f32{ @min(b.box.radius, b.box.hx, b.box.hy), b.k, b.neck_x, b.neck_w },
        .fade = [2]f32{ b.fade, b.fade_reach },
        .tint = [4]f32{ l.tint.r, l.tint.g, l.tint.b, l.tint.a },
        .shadow = k[2],
        .reach = if (l.reach > 0) l.reach else 3.3 * body.hy,
        .press = l.flash,
        .press_at = k[3],
        .bend = k[4],
        .sheen = l.sheen,
    }, null, .{ .blur = l.blur });
}

/// The kit's light of a press (`GLOW` in engine.ts): one press is 3.55,
/// held while pressed and 0.2 s at least, up on a spring of ω60, fading
/// on one of ω5.5; it reaches 1.65 × the glass's height `h` and spreads
/// 3 × it more as it fades (ω5). Returns the amount and the reach.
pub fn pressLight(c: *ui.Context, id: u64, pressed: bool, h: f32) [2]f32 {
    const at = ui.motion.channel(c, id, "liquid.lit_at", -10) orelse return .{ 0, h };
    if (pressed) at[0].value = c.time;
    const held = pressed or c.time - at[0].value < 0.2;
    if (held and !pressed) c.animationFrame();
    const crit = struct {
        fn of(omega: f32) ui.motion.Animation {
            return .{ .spring = .{ .stiffness = omega * omega, .damping = 2 * omega } };
        }
    };
    const a = ui.motion.animateTo(c, id, "liquid.lit", if (held) 1 else 0, crit.of(if (held) 60 else 5.5));
    const spread = if (held) ui.motion.jump(c, id, "liquid.spread", 0) else ui.motion.animateTo(c, id, "liquid.spread", 1, crit.of(5));
    return .{ 3.55 * @max(a, 0), (1.65 + 3 * spread) * h };
}

/// Where a control was last pressed, in its points: followed while
/// held, kept as the flash fades.
pub fn pressPoint(c: *ui.Context, it: ui.Interaction, r: ui.Rect) [2]f32 {
    const px = ui.motion.channel(c, it.id, "liquid.px", r.w / 2) orelse return .{ r.w / 2, r.h / 2 };
    if (it.pressed) px[0].value = std.math.clamp(c.input.mouse.x - r.x, 0, r.w);
    const x: f32 = @floatCast(px[0].value);
    const py = ui.motion.channel(c, it.id, "liquid.py", r.h / 2) orelse return .{ x, r.h / 2 };
    if (it.pressed) py[0].value = std.math.clamp(c.input.mouse.y - r.y, 0, r.h);
    return .{ x, @floatCast(py[0].value) };
}

/// The kit's spring (`stepSpring` in engine.ts), for motion that takes
/// kicks: solved exactly over a step, at rest within 5e-4 of its target
/// (× the target past 1). `omega` in radians a second, `zeta` its
/// damping ratio.
pub const Spring = struct {
    x: f32 = 0,
    v: f32 = 0,

    /// Steps `dt` seconds toward `target`; true while it moves.
    pub fn step(s: *Spring, target: f32, omega: f32, zeta: f32, dt: f32) bool {
        const d = s.x - target;
        if (zeta > 0.9995) {
            const b = s.v + omega * d;
            const e = @exp(-omega * dt);
            s.x = target + (d + b * dt) * e;
            s.v = (s.v - omega * b * dt) * e;
        } else {
            const wd = omega * @sqrt(1 - zeta * zeta);
            const b = (s.v + zeta * omega * d) / wd;
            const e = @exp(-zeta * omega * dt);
            const co = @cos(wd * dt);
            const si = @sin(wd * dt);
            const x = (d * co + b * si) * e;
            s.x = target + x;
            s.v = e * wd * (b * co - d * si) - zeta * omega * x;
        }
        const scale = @max(1, @abs(target));
        const settled = @abs(s.x - target) < 5e-4 * scale and @abs(s.v) < 0.005 * scale;
        if (settled) {
            s.x = target;
            s.v = 0;
        }
        return !settled;
    }
};

/// The kit's `smooth`: a smoothstep from `a` to `b`.
pub fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

pub fn lerp(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

test "the kit's spring lands where it is sent, an underdamped one past it first" {
    var s: Spring = .{};
    var over = false;
    var t: f32 = 0;
    while (t < 3) : (t += 1.0 / 60.0) {
        _ = s.step(1, 13, 0.7, 1.0 / 60.0);
        if (s.x > 1.001) over = true;
    }
    try std.testing.expect(over);
    try std.testing.expectEqual(@as(f32, 1), s.x);
    var c: Spring = .{};
    while (c.step(1, 28, 1, 1.0 / 60.0)) {}
    try std.testing.expectEqual(@as(f32, 1), c.x);
}

test "the melt shaders take their uniforms, and draw over the frame" {
    try std.testing.expect(drops_shader.effect.over != null);
    try std.testing.expect(neck_shader.effect.over != null);
    try std.testing.expect(drops_shader.effect.wide);
}
