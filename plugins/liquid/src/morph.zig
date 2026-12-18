//! The kit's other way out of a control (MORPH in engine.ts, GlassPopup
//! with `opening: 'morph'`): the control itself becomes the panel. The
//! press throws the control down; 0.1 s later a surface of the card's
//! glass grows out of the control's box over it, the side with further
//! to go on a stiff spring and the other on a softer, bouncier one,
//! carried up to 60 points above its place and coming down into it. It
//! is a pill on the way and takes its own corners as it settles; the
//! control's label is gone at once and the content comes in with the
//! surface. Closing is a calm motion of its own: the content goes first
//! (0.12 s) and the surface slides back into the control on one spring.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const melt = @import("melt.zig");
const menus = @import("menus.zig");
const glow = @import("glow.zig");
const grow = @import("grow.zig");

const lerp = melt.lerp;
const smooth = melt.smooth;

/// MORPH's numbers (engine.ts); times in seconds, lengths in points.
pub const Tune = struct {
    open_speed: f32 = 30,
    cross_speed: f32 = 16,
    cross_damping: f32 = 0.58,
    calm_speed: f32 = 12,
    content_fade: f32 = 0.75,
    corners_from: f32 = 0.3,
    weight: f32 = 8,
    kick: f32 = 8,
    swing_speed: f32 = 17.5,
    swing_damping: f32 = 0.6,
    throw: f32 = 80,
    open_delay: f32 = 0.1,
    /// What the kit's page takes before the press shows (none, since a
    /// frame built twice steps its springs once).
    shows_after: f32 = 0,
    drop: f32 = 60,
    drop_delay: f32 = 0.2,
    drop_speed: f32 = 9,
    close_speed: f32 = 14,
    close_fade: f32 = 0.12,
    content_blur: f32 = 5.5,
    /// The control's clear glass gives way to the card's between these
    /// points of the calm follow.
    frost_from: f32 = 0,
    frost_to: f32 = 0.05,
};
pub const tune: Tune = .{};

/// The springs of one morphing popup.
pub const Springs = struct {
    open: melt.Spring = .{},
    cross: melt.Spring = .{},
    calm: melt.Spring = .{},
    drop: melt.Spring = .{},
    recoil: melt.Spring = .{},
    /// Seconds since the press that opened it, and since the close.
    waited: f32 = 0,
    closing: f32 = 0,
    pushed: bool = false,
    /// How much of the content shows: in with the calm follow; closing,
    /// gone `close_fade` seconds after the close begins, ahead of the glass.
    out: f32 = 0,

    /// Steps `dt` seconds toward open (`goal`) or shut; true while it moves.
    pub fn step(m: *Springs, goal: bool, dt: f32) bool {
        const k = tune;
        const heavy = @max(k.weight, 0.1);
        if (goal and !m.pushed) {
            m.pushed = true;
            // Reopened on its way back in: it carries on, with no throw and no wait.
            if (m.open.x > 0.02) m.waited = @max(k.open_delay, k.drop_delay) + k.shows_after else {
                m.waited = 0;
                m.recoil.v += k.kick / heavy;
            }
        }
        if (!goal) {
            if (m.pushed) m.closing = 0;
            m.pushed = false;
            m.closing += dt;
        }
        const g: f32 = if (goal) 1 else 0;
        const held = goal and m.waited < k.open_delay + k.shows_after;
        if (goal) m.waited += dt;
        var moving = held;
        if (!held) {
            const a = if (goal) m.open.step(1, k.open_speed, 1, dt) else m.open.step(0, k.close_speed, 1, dt);
            const b = if (goal) m.cross.step(1, k.cross_speed, k.cross_damping, dt) else m.cross.step(0, k.close_speed, 1, dt);
            const c = if (goal) m.calm.step(1, k.calm_speed, 1, dt) else m.calm.step(0, k.close_speed, 1, dt);
            moving = a or b or c;
        }
        const falls = goal and m.waited >= k.drop_delay + k.shows_after;
        if (goal and !falls) moving = true else if (m.drop.step(if (falls) 1 else g, if (goal) k.drop_speed else k.close_speed, 1, dt)) moving = true;
        if (m.recoil.step(0, k.swing_speed / @sqrt(heavy), k.swing_damping, dt)) moving = true;
        if (@abs(m.recoil.x) < 0.006 and @abs(m.recoil.v) < 0.02 and !moving) m.recoil = .{};
        const follows = smooth(0, k.content_fade, std.math.clamp(m.calm.x, 0, 1));
        m.out = if (goal) follows else @min(follows, @max(0, m.out - dt / k.close_fade));
        if (!goal and @max(m.open.x, @max(m.cross.x, m.calm.x)) < 0.004) {
            m.open = .{};
            m.cross = .{};
            m.calm = .{};
            m.drop = .{};
            m.out = 0;
            return @abs(m.recoil.x) > 0.006 or @abs(m.recoil.v) > 0.02;
        }
        return moving;
    }

    /// The surface over the control `a` growing to the panel `p` (both in
    /// window points): its middle, half size and corner radius.
    pub fn shape(m: Springs, a: ui.Rect, p: ui.Rect, radius: f32) melt.Box {
        const bx = a.x + a.w / 2;
        const by = a.y + a.h / 2;
        const bhx = a.w / 2;
        const bhy = a.h / 2;
        // The side with further to go leads, on `open`; the other follows on `cross`.
        const tall = @abs(p.h - a.h) >= @abs(p.w - a.w);
        const lead = m.open.x;
        const follow = m.cross.x;
        const hx = @max(lerp(bhx, p.w / 2, if (tall) follow else lead), 1);
        const hy = @max(lerp(bhy, p.h / 2, if (tall) lead else follow), 1);
        const cx = lerp(bx, p.x + p.w / 2, if (tall) follow else lead);
        const l = std.math.clamp(lead, 0, 1);
        // Carried above its place as it grows, and down into it on its own spring.
        const cy = lerp(by, p.y + p.h / 2, if (tall) lead else follow) - tune.drop * (l - @min(m.drop.x, l));
        // Round all the way while it grows; its own corners as it settles.
        const r = @min(lerp(@min(hx, hy), radius, smooth(tune.corners_from, 1, std.math.clamp(m.calm.x, 0, 1))), @min(hx, hy));
        return .{ .x = cx, .y = cy, .hx = hx, .hy = hy, .radius = r };
    }

    /// How far down the throw has the control, in points.
    pub fn thrown(m: Springs) f32 {
        return m.recoil.x * tune.throw;
    }

    /// How much of the panel's content shows.
    pub fn content(m: Springs) f32 {
        return m.out;
    }

    /// How soft the content is as it comes into focus (a blur, points):
    /// none under 2 pixels (the kit's SOFT_MIN), nor once it is still.
    pub fn soft(m: Springs, scale: f32) f32 {
        const still = @abs(m.open.x - 1) < 1e-3 and @abs(m.cross.x - 1) < 1e-3 and m.calm.x > 0.999 and m.drop.x > 0.9995;
        const s = if (still) 0 else tune.content_blur * (1 - smooth(0, 1, std.math.clamp(m.calm.x, 0, 1)));
        return if (s * scale >= 2) s else 0;
    }

    /// Whether any of it is out of the control.
    pub fn shown(m: Springs) bool {
        return m.open.x != 0 or m.cross.x != 0 or m.calm.x != 0;
    }

    /// Puts it where it goes at once (a key, or less motion).
    pub fn snap(m: *Springs, goal: bool) void {
        const g: f32 = if (goal) 1 else 0;
        m.* = .{ .open = .{ .x = g }, .cross = .{ .x = g }, .calm = .{ .x = g }, .drop = .{ .x = g }, .pushed = goal, .closing = 1, .out = g, .waited = 1 };
    }
};

/// `menus.popup` with `over`: the trigger, and the panel it becomes,
/// centred on it.
pub fn popup(c: *ui.Context, s: *menus.PopupState, trigger: menus.Trigger, opts: menus.PopupOptions) ?menus.Panel {
    const m = &s.morph;
    const pr = menus.press(c, s, trigger, opts, true);
    const it = pr.it;
    const dt = s.dt(c);
    const was_out = m.shown();
    if (ui.motion.reduced(c) or pr.by_key) {
        m.snap(s.open);
        s.spelled = null;
    } else if (m.step(s.open, dt)) c.animationFrame();
    const out = m.shown() or s.open;
    // Back in, the label returns letter by letter.
    if (was_out and !out and !pr.by_key) s.spelled = c.time;
    if (out) s.spelled = null;
    const spell: ?f32 = if (s.spelled) |at| @floatCast(c.time - at) else null;
    if (spell) |x| if (x < 0.4 + 0.01 * @as(f32, @floatFromInt(trigger.label.len))) c.animationFrame();
    const sw = menus.swell(c, it, out);
    c.node(pr.box).style.transform = ui.Affine.scaling(sw, sw).then(.translation(0, m.thrown()));
    // Its light: GLOW at the press; the press that opens it grows with the panel.
    const a0 = it.rect;
    const lt = if (a0) |r| glow.tuneFor(true, r.w, r.h) else glow.morph_wide;
    if (s.light.step(it.pressed, s.open, m.open.x, lt, dt)) c.animationFrame();
    var st: material.State = .{ .swell = 1 + (sw - 1) * 6 };
    if (!out) if (a0) |r| {
        const l = s.light.shapeHome(r.h, lt, null, 0, true);
        if (l.amount > 0) st = .{ .swell = st.swell, .press = l.amount, .press_at = .{ r.w / 2 + l.x, r.h / 2 + l.y }, .press_reach = l.r };
    };
    material.apply(c, pr.box, menus.glass(opts.dark), st);
    menus.label(c, trigger, opts.tokens, if (out) .{ .alpha = 0, .icons = 0 } else .{ .spell = spell });
    c.end();
    const a = a0 orelse return null;
    if (!out) return null;
    // The panel's box, centred on the control, as laid out last frame.
    const pw = if (opts.width > 0) opts.width else a.w;
    const ph = if (c.rects.get(s.inner)) |w| w.h else if (opts.height > 0) opts.height else 4 * trigger.height;
    const p: ui.Rect = .{ .x = a.x + a.w / 2 - pw / 2, .y = a.y + a.h / 2 - ph / 2, .w = pw, .h = ph };
    const box = m.shape(a, p, 24);
    const x0 = box.x - box.hx;
    const y0 = box.y - box.hy;
    _ = c.openOverlay(.{ .absolute = true, .width = .{ .px = 0 }, .height = .{ .px = 0 } }, "liquid.popup.layer");
    // The card's own shadow comes out with it.
    const sticks = smooth(0, 48, 2 * @max(box.hx - a.w / 2, box.hy - a.h / 2));
    _ = c.leaf(.{ .absolute = true, .offset = .{ .x = x0, .y = y0 }, .width = .{ .px = 2 * box.hx }, .height = .{ .px = 2 * box.hy }, .radius = box.radius, .shadow = menus.cardShadow(opts.dark, sticks) }, .none, "card-shadow");
    const panel = c.open(.{ .absolute = true, .offset = .{ .x = x0, .y = y0 }, .width = .{ .px = 2 * box.hx }, .height = .{ .px = 2 * box.hy }, .radius = box.radius, .clip = true }, "liquid.popup.panel");
    const pit = c.interact(panel, .{});
    if (s.open and s.pressedOutside(c, pit.id) and !it.hovered) {
        s.open = false;
        c.changed = true;
    }
    // A choice in it lights it around the choice; closing softly, that light comes into the control.
    if (s.open and pit.hovered and c.input.pressed) s.light.lit(.{ c.input.mouse.x - (a.x + a.w / 2), c.input.mouse.y - (a.y + a.h / 2) }, false, true, lt);
    // The card's glass from the first frame, lit by the press that opened it.
    const l = s.light.shapeHome(a.h, lt, .{ box.x - (a.x + a.w / 2), box.y - (a.y + a.h / 2), box.hx, box.hy }, m.open.x, !s.open);
    var ps: material.State = .{};
    if (l.amount > 0) ps = .{ .press = l.amount, .press_at = .{ a.x + a.w / 2 + l.x - x0, a.y + a.h / 2 + l.y - y0 }, .press_reach = l.r };
    // The control's clear glass gives way to the card's early on, and
    // comes back as it lands.
    const k = smooth(tune.frost_from, tune.frost_to, std.math.clamp(m.calm.x, 0, 1));
    var gm = grow.mix(menus.glass(opts.dark), menus.card(opts.dark), k);
    if (gm.shadow) |sh| gm.shadow = .{ .color = .{ .a = sh.color.a * (1 - k) }, .blur = sh.blur, .y = sh.y };
    material.apply(c, panel, gm, ps);
    // The content as large as the glass is far along, centred in it, coming into focus.
    const zoom = std.math.clamp(@sqrt(box.hx / (pw / 2) * box.hy / (ph / 2)), 0.1, 1.5);
    const inner = c.open(.{
        .absolute = true,
        .offset = .{ .x = box.hx - pw / 2, .y = box.hy - ph / 2 },
        .width = .{ .px = pw },
        .padding = .all(opts.padding),
        .gap = opts.spacing,
        .opacity = m.content(),
        .blur = m.soft(c.scale),
    }, "liquid.popup.inner");
    c.node(inner).style.transform = .scaling(zoom, zoom);
    s.inner = c.node(inner).id;
    return .{ .c = c, .open = m.open.x, .ends = 3 };
}

test "a morph waits 0.1 s for the throw, grows out over the control and goes back in" {
    var m: Springs = .{};
    var t: f32 = 0;
    while (t < 0.09) : (t += 0.016) _ = m.step(true, 0.016);
    try std.testing.expect(m.open.x == 0);
    try std.testing.expect(m.thrown() > 1);
    while (t < 0.35) : (t += 0.016) _ = m.step(true, 0.016);
    try std.testing.expect(m.open.x > 0.9);
    const a: ui.Rect = .{ .x = 100, .y = 100, .w = 120, .h = 48 };
    const p: ui.Rect = .{ .x = 60, .y = 40, .w = 200, .h = 168 };
    var n: usize = 0;
    while (m.step(true, 0.016)) n += 1;
    const box = m.shape(a, p, 18);
    try std.testing.expectApproxEqAbs(@as(f32, 160), box.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 84), box.hy, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 18), box.radius, 0.5);
    try std.testing.expect(m.content() == 1);
    _ = m.step(false, 0.13);
    try std.testing.expect(m.content() == 0);
    n = 0;
    while (m.step(false, 0.016)) n += 1;
    try std.testing.expect(m.open.x == 0 and n < 40);
}
