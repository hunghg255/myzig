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
const pieces = @import("pieces.zig");
const menus = @import("menus.zig");

const lerp = melt.lerp;
const smooth = melt.smooth;

/// MORPH's numbers (engine.ts); times in seconds, lengths in points.
pub const Tune = struct {
    open_speed: f32 = 30,
    cross_speed: f32 = 16,
    cross_damping: f32 = 0.58,
    calm_speed: f32 = 12,
    label_out: f32 = 0.02,
    content_fade: f32 = 0.75,
    corners_from: f32 = 0.3,
    weight: f32 = 8,
    kick: f32 = 8,
    swing_speed: f32 = 17.5,
    swing_damping: f32 = 0.6,
    throw: f32 = 80,
    open_delay: f32 = 0.1,
    /// What the kit's page takes before the press shows (its starting
    /// style and a frame of React), measured: 48 ms more of a wait.
    shows_after: f32 = 0.048,
    drop: f32 = 60,
    drop_delay: f32 = 0.2,
    drop_speed: f32 = 9,
    close_speed: f32 = 14,
    close_fade: f32 = 0.12,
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
        if (!goal and @max(m.open.x, @max(m.cross.x, m.calm.x)) < 0.004) {
            m.open = .{};
            m.cross = .{};
            m.calm = .{};
            m.drop = .{};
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

    /// How much of the control's label shows.
    pub fn label(m: Springs) f32 {
        return 1 - smooth(0, tune.label_out, std.math.clamp(m.open.x, 0, 1));
    }

    /// How much of the panel's content shows: in with the calm follow,
    /// out `close_fade` seconds after a close begins.
    pub fn content(m: Springs) f32 {
        const in = smooth(0, tune.content_fade, std.math.clamp(m.calm.x, 0, 1));
        if (m.pushed) return in;
        return in * std.math.clamp(1 - m.closing / tune.close_fade, 0, 1);
    }
};

/// `menus.popup` with `over`: the trigger, and the panel it becomes,
/// centred on it.
pub fn popup(c: *ui.Context, s: *menus.PopupState, trigger: menus.Trigger, opts: menus.PopupOptions) ?menus.Panel {
    const t = opts.tokens;
    const h = trigger.height;
    const m = &s.morph;
    const b = c.open(.{
        .direction = .row,
        .width = if (trigger.round) .{ .px = h } else trigger.width,
        .height = .{ .px = h },
        .gap = 8,
        .padding = if (trigger.round) .{} else .xy(16, 0),
        .radius = h / 2,
        .align_items = .center,
        .justify = if (trigger.round) .center else .start,
        .control = true,
    }, opts.key);
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    if (it.clicked) {
        s.open = !s.open;
        c.changed = true;
    }
    if (s.open and c.input.key == .escape) {
        s.open = false;
        c.changed = true;
    }
    if (ui.motion.reduced(c)) {
        const g: f32 = if (s.open) 1 else 0;
        m.* = .{ .open = .{ .x = g }, .cross = .{ .x = g }, .calm = .{ .x = g }, .drop = .{ .x = g }, .pushed = s.open, .closing = 1 };
    } else if (m.step(s.open, @min(c.dt, 0.05))) c.animationFrame();
    const out = std.math.clamp(m.open.x, 0, 1) > 0.002 or s.open;
    const swell = ui.motion.animateTo(c, it.id, "liquid.swell", if (out) 1 else if (it.pressed) 1.06 else if (it.hovered) 1.03 else 1, material.spring(16, 0.6));
    c.node(b).style.transform = ui.Affine.scaling(swell, swell).then(.translation(0, m.thrown()));
    material.apply(c, b, pieces.pill(opts.dark), .{ .swell = 1 + (swell - 1) * 6 });
    const shows = m.label();
    if (trigger.icon) |svg| _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = t.text.alpha(shows) });
    if (trigger.label.len > 0) ui.text(c, trigger.label, .{ .size = 14, .weight = trigger.weight, .color = (if (trigger.placeholder) t.muted else t.text).alpha(shows) });
    if (trigger.chevron) {
        _ = c.leaf(.{ .grow = 1 }, .none, "gap");
        _ = ui.svg(c, ui.lucide.svg("chevron-down"), .{ .width = 14, .height = 14, .crisp = true, .color = t.muted.alpha(shows) });
    }
    c.end();
    const a = it.rect orelse return null;
    if (!out) return null;
    // The panel's box, centred on the control, as laid out last frame.
    const pw = if (opts.width > 0) opts.width else a.w;
    const ph = if (c.rects.get(s.inner)) |w| w.h else 4 * h;
    const p: ui.Rect = .{ .x = a.x + a.w / 2 - pw / 2, .y = a.y + a.h / 2 - ph / 2, .w = pw, .h = ph };
    const box = m.shape(a, p, 18);
    const panel = c.openOverlay(.{
        .absolute = true,
        .offset = .{ .x = box.x - box.hx, .y = box.y - box.hy },
        .width = .{ .px = 2 * box.hx },
        .height = .{ .px = 2 * box.hy },
        .radius = box.radius,
        .clip = true,
    }, "liquid.popup.panel");
    const pit = c.interact(panel, .{});
    if (s.open and c.pressedOutside(pit.id) and !it.hovered) {
        s.open = false;
        c.changed = true;
    }
    // The card's glass from the first frame; its shadow comes out with it.
    const shadow = smooth(0, 48, 2 * @max(box.hx - a.w / 2, box.hy - a.h / 2));
    var pm = pieces.pill(opts.dark);
    // The kit's card (CARD): a tint its frost carries most of the way.
    pm.tint = if (opts.dark) .{ .a = 0.82 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.84 };
    pm.blur = 10;
    pm.bend = 0.12;
    pm.shadow = .{ .color = .{ .a = (if (opts.dark) @as(f32, 0.5) else 0.16) * shadow }, .blur = 30, .y = 12 };
    material.apply(c, panel, pm, .{});
    // The content as large as the glass is far along, centred in it.
    const zoom = std.math.clamp(@sqrt(box.hx / (pw / 2) * box.hy / (ph / 2)), 0.1, 1.5);
    const inner = c.open(.{
        .absolute = true,
        .offset = .{ .x = box.hx - pw / 2, .y = box.hy - ph / 2 },
        .width = .{ .px = pw },
        .padding = .all(6),
        .gap = 2,
        .opacity = m.content(),
    }, "liquid.popup.inner");
    c.node(inner).style.transform = .scaling(zoom, zoom);
    s.inner = c.node(inner).id;
    return .{ .c = c, .open = m.open.x };
}

test "a morph waits 0.1 s for the throw, grows out over the control and goes back in" {
    var m: Springs = .{};
    var t: f32 = 0;
    while (t < 0.09) : (t += 0.016) _ = m.step(true, 0.016);
    try std.testing.expect(m.open.x == 0);
    try std.testing.expect(m.thrown() > 1);
    while (t < 0.35) : (t += 0.016) _ = m.step(true, 0.016);
    try std.testing.expect(m.open.x > 0.9);
    try std.testing.expect(m.label() == 0);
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
