//! The kit's Menu (MENU in engine.ts, GlassPopup with `opening: 'grow'`):
//! the control's own glass is the menu. Its outline is thrown toward
//! where the menu lies and swells into it; along the way and across it,
//! the edge that leads and the size each run on a spring of their own,
//! so the glass lands past the menu and comes back. It is a pill on the
//! way and takes the menu's corners once there. The control's label goes
//! at once and its clear glass gives way to the card's early on; the
//! content comes into focus under the glass, a little larger than it is
//! from the edge by the control, and settles. Closing, every spring runs
//! back as one, the content gone 0.12 s in; reversed half way, it carries
//! on from where it is.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const melt = @import("melt.zig");
const menus = @import("menus.zig");
const glow = @import("glow.zig");

const lerp = melt.lerp;
const smooth = melt.smooth;

/// MENU's numbers: springs as periods (seconds) and bounces, the rest
/// as points of the way (0 to 1), seconds or points.
pub const Tune = struct {
    open: f32 = 0.94,
    open_bounce: f32 = 0.18,
    close: f32 = 0.56,
    close_bounce: f32 = 0.1,
    reach: f32 = 0.43,
    reach_bounce: f32 = 0.47,
    size: f32 = 0.33,
    size_bounce: f32 = 0,
    reach_across: f32 = 0.54,
    reach_across_bounce: f32 = 0.28,
    size_across: f32 = 0.58,
    size_across_bounce: f32 = 0.2,
    round: f32 = 0.5,
    round_from: f32 = 0.55,
    round_until: f32 = 0.85,
    label_from: f32 = 0.01,
    label_to: f32 = 0.12,
    label_blur: f32 = 3,
    content_from: f32 = 0.3,
    content_to: f32 = 0.7,
    close_fade: f32 = 0.12,
    content_blur: f32 = 8,
    content_zoom: f32 = 0.22,
    content_zoom_from: f32 = 0.45,
    frost_from: f32 = 0,
    frost_to: f32 = 0.3,
    /// What the kit's page takes before an opening shows, measured: a frame.
    shows_after: f32 = 0.016,
};
pub const tune: Tune = .{};

/// A spring of period `p` seconds and bounce `b`, as ω and ζ.
fn period(p: f32, b: f32) [2]f32 {
    return .{ 2 * std.math.pi / @max(p, 0.05), 1 - std.math.clamp(b, 0, 0.95) };
}

/// The glass on its way: its middle, half size and corners; which axis
/// it is thrown along, and which way.
pub const Shape = struct { x: f32, y: f32, hx: f32, hy: f32, radius: f32, along_y: bool, dir: f32 };

pub const Springs = struct {
    /// The pace: what lies on the glass follows it.
    open: melt.Spring = .{},
    /// Along the way: the edge that leads and the size; across it, the same.
    edge_a: melt.Spring = .{},
    size_a: melt.Spring = .{},
    edge_x: melt.Spring = .{},
    size_x: melt.Spring = .{},
    /// How much of the content shows.
    out: f32 = 0,
    /// Seconds since it was asked to open.
    waited: f32 = 0,

    /// Steps `dt` seconds toward open (`goal`) or shut; true while it moves.
    pub fn step(m: *Springs, goal: bool, dt: f32) bool {
        const k = tune;
        if (!goal) m.waited = 0 else if (m.waited < k.shows_after and m.open.x == 0) {
            m.waited += dt;
            return true;
        }
        const g: f32 = if (goal) 1 else 0;
        const back = period(k.close, k.close_bounce);
        const pace = if (goal) period(k.open, k.open_bounce) else back;
        var moving = m.open.step(g, pace[0], pace[1], dt);
        const own = struct {
            fn of(open: bool, p: f32, b: f32, closing: [2]f32) [2]f32 {
                return if (open) period(p, b) else closing;
            }
        };
        const s1 = own.of(goal, k.reach, k.reach_bounce, back);
        const s2 = own.of(goal, k.size, k.size_bounce, back);
        const s3 = own.of(goal, k.reach_across, k.reach_across_bounce, back);
        const s4 = own.of(goal, k.size_across, k.size_across_bounce, back);
        if (m.edge_a.step(g, s1[0], s1[1], dt)) moving = true;
        if (m.size_a.step(g, s2[0], s2[1], dt)) moving = true;
        if (m.edge_x.step(g, s3[0], s3[1], dt)) moving = true;
        if (m.size_x.step(g, s4[0], s4[1], dt)) moving = true;
        const follows = smooth(k.content_from, @max(k.content_to, k.content_from + 0.01), std.math.clamp(m.open.x, 0, 1));
        // Closing, the content goes ahead of the glass.
        m.out = if (goal) follows else @min(follows, @max(0, m.out - dt / @max(k.close_fade, 0.01)));
        // Back on the control, as good as still: it is shut.
        if (!goal and m.open.x <= 0.012 and @abs(m.open.v) <= 0.15) {
            m.* = .{};
            return false;
        }
        return moving;
    }

    /// Puts it where it goes at once (a key, or less motion).
    pub fn snap(m: *Springs, goal: bool) void {
        const g: f32 = if (goal) 1 else 0;
        m.* = .{ .open = .{ .x = g }, .edge_a = .{ .x = g }, .size_a = .{ .x = g }, .edge_x = .{ .x = g }, .size_x = .{ .x = g }, .out = g, .waited = 1 };
    }

    /// Whether any of it is out of the control.
    pub fn shown(m: Springs) bool {
        return m.open.x != 0 or m.open.v != 0;
    }

    /// The control's outline `a` (its middle and half size) growing into
    /// the panel `p`, whose own corners are `radius`.
    pub fn shape(m: Springs, a: melt.Box, p: ui.Rect, radius: f32) Shape {
        const px = p.x + p.w / 2;
        const py = p.y + p.h / 2;
        // Which way the panel lies: the shape is thrown along that axis.
        const apart_y = p.y >= a.y + a.hy - 0.5 or p.y + p.h <= a.y - a.hy + 0.5;
        const apart_x = p.x >= a.x + a.hx - 0.5 or p.x + p.w <= a.x - a.hx + 0.5;
        const off_x = @abs(px - a.x) / @max(p.w, 1);
        const off_y = @abs(py - a.y) / @max(p.h, 1);
        const along_y = if (apart_y == apart_x) off_y >= off_x else apart_y;
        const x = axis(a.x, a.hx, px, p.w / 2, if (along_y) m.edge_x.x else m.edge_a.x, if (along_y) m.size_x.x else m.size_a.x);
        const y = axis(a.y, a.hy, py, p.h / 2, if (along_y) m.edge_a.x else m.edge_x.x, if (along_y) m.size_a.x else m.size_x.x);
        // Corners: from the control's (a pill) to the panel's own, and no
        // tighter than `round` of the shorter side on the way.
        const half = @min(x[0], y[0]);
        const far = std.math.clamp(m.open.x, 0, 1);
        const own = lerp(@min(a.hx, a.hy), @min(radius, half), far);
        const round = @min(half, @max(own, 2 * tune.round * half));
        const r = @min(half, lerp(own, round, 1 - smooth(tune.round_from, @max(tune.round_until, tune.round_from + 0.01), far)));
        const d = if (along_y) py - a.y else px - a.x;
        return .{ .x = x[1], .y = y[1], .hx = x[0], .hy = y[0], .radius = r, .along_y = along_y, .dir = if (d < 0) -1 else 1 };
    }

    /// How far the control's label has gone (0 to 1).
    pub fn away(m: Springs) f32 {
        return smooth(tune.label_from, @max(tune.label_to, tune.label_from + 0.01), std.math.clamp(m.open.x, 0, 1));
    }

    /// How far the control's clear glass has given way to the card's.
    pub fn card(m: Springs) f32 {
        return smooth(tune.frost_from, @max(tune.frost_to, tune.frost_from + 0.01), std.math.clamp(m.open.x, 0, 1));
    }

    /// How much larger than it is the content shows.
    pub fn zoom(m: Springs) f32 {
        if (m.out <= 0) return 1;
        const far = std.math.clamp((m.open.x - tune.content_zoom_from) / @max(1 - tune.content_zoom_from, 0.01), 0, 1);
        return 1 + tune.content_zoom * std.math.pow(f32, 1 - far, 1.5);
    }

    /// How soft the content is (a blur, points): only while it fades,
    /// and none under 2 pixels (the kit's SOFT_MIN).
    pub fn soft(m: Springs, scale: f32) f32 {
        const s = if (m.out > 0 and m.out < 1) tune.content_blur * (1 - m.out) else 0;
        return if (s * scale >= 2) s else 0;
    }
};

/// One axis of the shape: the edge on the panel's side goes by `e` and
/// the size by `s`, so the edge on the control's side is what the two
/// leave it. Returns the half size and the middle.
fn axis(c0: f32, h0: f32, c1: f32, h1: f32, e: f32, s: f32) [2]f32 {
    const dh = h1 - h0;
    const w = std.math.clamp(@abs(c1 - c0) / @max(@abs(dh), 1), 0, 1);
    const q = lerp(e, s, w);
    const sign: f32 = if (c1 > c0) 1 else if (c1 < c0) -1 else 0;
    return .{ @max(h0 + dh * q, 0.5), c0 + (c1 - c0) * e + w * sign * dh * (e - q) };
}

/// Each numeric field of `a` toward `b`.
/// The glass `k` of the way from `a` to `b`.
pub fn mix(a: material.Material, b: material.Material, k: f32) material.Material {
    var m = a;
    m.tint = .{ .r = lerp(a.tint.r, b.tint.r, k), .g = lerp(a.tint.g, b.tint.g, k), .b = lerp(a.tint.b, b.tint.b, k), .a = lerp(a.tint.a, b.tint.a, k) };
    inline for (.{ "blur", "bend", "bend_max", "band", "band_max", "dispersion", "sheen", "rim", "rim_light", "shade", "saturation" }) |f| @field(m, f) = lerp(@field(a, f), @field(b, f), k);
    return m;
}

/// `menus.popup` without `over`: the trigger, and the panel its glass
/// grows into.
pub fn popup(c: *ui.Context, s: *menus.PopupState, trigger: menus.Trigger, opts: menus.PopupOptions) ?menus.Panel {
    const m = &s.grow;
    const pr = menus.press(c, s, trigger, opts, false);
    const it = pr.it;
    const dt = s.dt(c);
    const a = it.rect;
    // The panel's box, as laid out last frame: until it has one, the glass waits for it.
    const was = c.rects.get(s.inner);
    if (ui.motion.reduced(c) or pr.by_key) m.snap(s.open) else if (s.open and was == null and opts.height <= 0) c.animationFrame() else if (m.step(s.open, dt)) c.animationFrame();
    const out = m.shown() or s.open;
    const sw = menus.swell(c, it, out);
    // Its light: GLOW at the press, staying where it landed.
    const lt = if (a) |r| glow.tuneFor(false, r.w, r.h) else glow.small;
    if (s.light.step(it.pressed, s.open, m.open.x, lt, dt)) c.animationFrame();
    // (A choice's light is measured on its row, 40 points high.)
    const lit = if (a) |r| s.light.shape(if (s.light.choice) 40 else r.h, lt, null, 0) else null;
    const pressing: material.State = if (lit) |l| .{ .press = l.amount, .press_at = .{ a.?.w / 2 + l.x, a.?.h / 2 + l.y }, .press_reach = l.r } else .{};
    if (!m.shown()) {
        // Shut: a button of glass, swelling under the pointer.
        c.node(pr.box).style.transform = .scaling(sw, sw);
        var st = pressing;
        st.swell = 1 + (sw - 1) * 6;
        material.apply(c, pr.box, menus.glass(opts.dark), st);
        menus.label(c, trigger, opts.tokens, .{});
    } else menus.label(c, trigger, opts.tokens, .{ .alpha = 0, .icons = 0 });
    c.end();
    const r = a orelse return null;
    if (!out) return null;
    const pw = if (opts.width > 0) opts.width else r.w;
    const ph = if (was) |w| w.h else if (opts.height > 0) opts.height else 4 * trigger.height;
    const p: ui.Rect = .{
        .x = if (opts.center) r.x + r.w / 2 - pw / 2 else r.x,
        .y = if (opts.above) r.y - opts.gap - ph else r.y + r.h + opts.gap,
        .w = pw,
        .h = ph,
    };
    const body: melt.Box = .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2, .hx = r.w / 2 * sw, .hy = r.h / 2 * sw };
    const g = m.shape(body, p, 24);
    const x0 = g.x - g.hx;
    const y0 = g.y - g.hy;
    const layer = c.openOverlay(.{ .absolute = true, .width = .{ .px = 0 }, .height = .{ .px = 0 } }, "liquid.popup.layer");
    _ = layer;
    // The card's own shadow comes out with the glass.
    const sticks = smooth(0, 48, 2 * @max(g.hx - body.hx, g.hy - body.hy));
    _ = c.leaf(.{ .absolute = true, .offset = .{ .x = x0, .y = y0 }, .width = .{ .px = 2 * g.hx }, .height = .{ .px = 2 * g.hy }, .radius = g.radius, .shadow = menus.cardShadow(opts.dark, sticks) }, .none, "card-shadow");
    const panel = c.open(.{ .absolute = true, .offset = .{ .x = x0, .y = y0 }, .width = .{ .px = 2 * g.hx }, .height = .{ .px = 2 * g.hy }, .radius = g.radius, .clip = true }, "liquid.popup.panel");
    const pit = c.interact(panel, .{});
    if (s.open and s.pressedOutside(c, pit.id) and !it.hovered) {
        s.open = false;
        c.changed = true;
    }
    // A choice in it lights it around the choice: the kit's engine
    // measures that light on the control, so it is kept in the control's
    // box and shows once the glass is back there.
    if (s.open and pit.hovered and c.input.pressed) s.light.lit(.{
        std.math.clamp(c.input.mouse.x - body.x, -r.w / 2, r.w / 2),
        std.math.clamp(c.input.mouse.y - body.y, -r.h / 2, r.h / 2),
    }, false, true, lt);
    // The control's clear glass giving way to the card's; its own shadow going with it.
    const k = m.card();
    var gm = mix(menus.glass(opts.dark), menus.card(opts.dark), k);
    const ps = menus.glass(opts.dark).shadow.?;
    gm.shadow = .{ .color = .{ .a = ps.color.a * (1 - k) * lerp(0.55, 1, std.math.clamp(m.open.x, 0, 1)) }, .blur = ps.blur, .y = ps.y };
    var st = pressing;
    if (lit) |l| st.press_at = .{ body.x + l.x - x0, body.y + l.y - y0 };
    // (The card's own glass takes over where the light is: it shows on
    // the control's clear glass alone.)
    st.press *= 1 - k;
    material.apply(c, panel, gm, st);
    // The label stays on the glass while it goes, softening.
    const gone = m.away();
    if (gone < 1) {
        _ = c.open(.{ .absolute = true, .offset = .{ .x = r.x - x0, .y = r.y - y0 }, .width = .{ .px = r.w }, .height = .{ .px = r.h }, .direction = .row, .gap = 8, .align_items = .center, .justify = .center }, "liquid.popup.label");
        // (Icons go at once, as the kit's.)
        menus.label(c, trigger, opts.tokens, .{ .alpha = 1 - gone, .icons = if (gone > 0) 0 else 1, .blur = tune.label_blur * gone });
        c.end();
    }
    // The content under the glass, larger than it is from the edge by the control.
    const z = m.zoom();
    const rx = if (!g.along_y) g.dir * (z - 1) * pw / 2 else 0;
    const ry = if (g.along_y) g.dir * (z - 1) * ph / 2 else 0;
    const inner = c.open(.{
        .absolute = true,
        .offset = .{ .x = p.x - x0 + rx, .y = p.y - y0 + ry },
        .width = .{ .px = pw },
        .padding = .all(opts.padding),
        .gap = opts.spacing,
        .opacity = m.out,
        .blur = m.soft(c.scale),
    }, "liquid.popup.inner");
    if (z != 1) c.node(inner).style.transform = .scaling(z, z);
    s.inner = c.node(inner).id;
    return .{ .c = c, .open = m.open.x, .ends = 3 };
}

test "a grow lands past the menu and comes back, and goes back in as one" {
    var m: Springs = .{};
    const a: melt.Box = .{ .x = 100, .y = 100, .hx = 24, .hy = 24 };
    const p: ui.Rect = .{ .x = 12, .y = 132, .w = 176, .h = 221 };
    var past = false;
    var t: f32 = 0;
    while (t < 2) : (t += 0.016) {
        _ = m.step(true, 0.016);
        const g = m.shape(a, p, 24);
        if (g.y + g.hy > p.y + p.h + 1) past = true;
    }
    try std.testing.expect(past);
    const g = m.shape(a, p, 24);
    try std.testing.expectApproxEqAbs(@as(f32, 100), g.x, 0.5);
    try std.testing.expectApproxEqAbs(p.h / 2, g.hy, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 24), g.radius, 0.5);
    try std.testing.expect(m.out == 1 and m.zoom() == 1);
    _ = m.step(false, 0.13);
    try std.testing.expect(m.out == 0);
    var n: usize = 0;
    while (m.step(false, 0.016)) n += 1;
    try std.testing.expect(!m.shown() and n < 40);
}
