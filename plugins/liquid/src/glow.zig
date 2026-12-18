//! The kit's light of a press on a popup's control (`GLOW` in engine.ts,
//! `light` and `stepGlow` in glass-popup.tsx). A press lets light into
//! the glass where it lands: it holds a moment, then fades as it spreads.
//! The press that opens a morphing popup (`wide`) grows with the surface
//! until it covers it, and lets go once the surface is a little way out:
//! a flash, not a wash. The light paints nothing: it lifts the lightness
//! of what is there (L to L^(1/(1 + amount))), so dark glass glows grey.
const std = @import("std");
const melt = @import("melt.zig");

/// One set of GLOW's numbers. Speeds are springs' ω (critically damped).
pub const Tune = struct {
    /// One press at the centre of the light; presses add up to `stack`.
    amount: f32 = 3.55,
    stack: f32 = 3,
    /// Its reach at first and how much further it spreads as it fades
    /// (× the control's height).
    reach: f32 = 1.65,
    spread: f32 = 3,
    /// It stays at least this long (seconds).
    hold: f32 = 0.2,
    rise_speed: f32 = 60,
    fade_speed: f32 = 5.5,
    spread_speed: f32 = 5,
    /// A light that opens a surface reaches `cover` × the surface's
    /// diagonal, lets go once it is `cover_until` open and fades at
    /// `cover_fade_speed`.
    cover: f32 = 0.9,
    cover_until: f32 = 0.1,
    cover_fade_speed: f32 = 10,
    /// A choice made in the open surface: this much of a press, reaching
    /// `select_reach` and spreading `select_spread` more (× the height).
    select: f32 = 0.45,
    select_reach: f32 = 1.6,
    select_spread: f32 = 1.2,
    /// Closing softly, a choice's light narrows to this (× the height) as
    /// it comes into the control with the surface.
    close_reach: f32 = 1,
};

/// GLOW, for wider controls.
pub const wide: Tune = .{};
/// GLOW_SMALL: a single icon, or a label of about five letters.
pub const small: Tune = .{ .reach = 0.7, .spread = 0.7, .rise_speed = 24, .cover_until = 0.5 };
/// MORPH_GLOW: a morphing control's, staying longer and adding up further.
pub const morph_wide: Tune = .{ .stack = 3.5, .hold = 0.5 };
pub const morph_small: Tune = .{ .reach = 0.7, .spread = 0.7, .rise_speed = 24, .cover_until = 0.5, .stack = 3.5, .hold = 0.5 };

/// How small a control `w` by `h` is, 0 to 1: which set it takes.
pub fn smallness(w: f32, h: f32) f32 {
    return 1 - melt.smooth(2, 2.4, w / @max(h, 1));
}

/// The set for a control `w` by `h`: blended between the two.
pub fn tuneFor(morphs: bool, w: f32, h: f32) Tune {
    const a = if (morphs) morph_wide else wide;
    const b = if (morphs) morph_small else small;
    const k = smallness(w, h);
    var t: Tune = undefined;
    inline for (@typeInfo(Tune).@"struct".field_names) |f| @field(t, f) = melt.lerp(@field(a, f), @field(b, f), k);
    return t;
}

/// A light as drawn.
pub const Shape = struct { x: f32, y: f32, r: f32, amount: f32 };

/// One control's light.
pub const Light = struct {
    level: melt.Spring = .{},
    spreading: melt.Spring = .{},
    /// Where it landed, from the control's middle (points).
    at: [2]f32 = .{ 0, 0 },
    hold: f32 = 0,
    target: f32 = 0,
    /// It opens the surface: it grows with it.
    opens: bool = false,
    /// A choice in the surface: it stays around the choice.
    choice: bool = false,

    /// A press at `at` (from the control's middle; on the control, kept
    /// in its box), or a choice in the surface.
    pub fn press(l: *Light, at: [2]f32, opens: bool, t: Tune) void {
        l.lit(at, opens, false, t);
    }

    pub fn lit(l: *Light, at: [2]f32, opens: bool, choice: bool, t: Tune) void {
        if (l.level.x < 0.08) l.spreading = .{};
        l.at = at;
        l.target = @min(@max(l.level.x, 0) + (if (choice) t.select else 1), t.stack);
        l.opens = opens;
        l.choice = choice;
        l.hold = t.hold;
    }

    /// Steps `dt` seconds: `held` while the press is, `open_x` how far
    /// out the surface is, `opening` while it is on its way out. True
    /// while it changes.
    pub fn step(l: *Light, held: bool, opening: bool, open_x: f32, t: Tune, dt: f32) bool {
        const flash = l.opens and opening;
        const on = if (flash) open_x < t.cover_until else held or l.hold > 0;
        l.hold = @max(0, l.hold - dt);
        const a = l.level.step(if (on) l.target else 0, if (on) t.rise_speed else if (flash) t.cover_fade_speed else t.fade_speed, 1, dt);
        const b = l.spreading.step(if (on or l.level.x > 0.004) 1 else 0, t.spread_speed, 1, dt);
        if (!on and !a) l.level = .{};
        return l.hold > 0 or a or (b and l.level.x > 0.004);
    }

    /// The light as drawn: its middle (from the control's middle), reach
    /// and amount. `h` is the control's height; `blob` the surface's
    /// middle (from the control's) and half size, `t` how far out it is.
    /// `home`: a choice's light carried into the control by a soft close.
    pub fn shape(l: Light, h: f32, t: Tune, blob: ?[4]f32, open_t: f32) Shape {
        return l.shapeHome(h, t, blob, open_t, false);
    }

    pub fn shapeHome(l: Light, h: f32, t: Tune, blob: ?[4]f32, open_t: f32, carried: bool) Shape {
        const sp = std.math.clamp(l.spreading.x, 0, 1);
        const reach = h * (if (l.choice) t.select_reach + t.select_spread * sp else t.reach + t.spread * sp);
        const b = blob orelse [4]f32{ 0, 0, 0, 0 };
        const w = if (l.opens and blob != null and t.cover > 0) melt.smooth(0, 1, std.math.clamp(open_t, 0, 1)) else 0;
        const home = if (l.choice and carried) 1 - melt.smooth(0, 1, std.math.clamp(open_t, 0, 1)) else 0;
        const r0 = melt.lerp(reach, @min(reach, h * t.close_reach), home);
        return .{
            .x = melt.lerp(melt.lerp(l.at[0], 0, home), b[0], w),
            .y = melt.lerp(melt.lerp(l.at[1], 0, home), b[1], w),
            .r = melt.lerp(r0, @max(r0, 2 * t.cover * @sqrt(b[2] * b[2] + b[3] * b[3])), w),
            .amount = @max(0, l.level.x) * t.amount,
        };
    }
};

test "a press lights up at once, holds, fades, and a wide one lets go as its surface opens" {
    var l: Light = .{};
    const t = tuneFor(true, 140, 48);
    l.press(.{ 0, 0 }, true, t);
    var n: usize = 0;
    while (n < 6) : (n += 1) _ = l.step(false, true, 0, t, 0.016);
    try std.testing.expect(l.level.x > 0.9);
    // Out past cover_until: it fades at ω10.
    while (n < 40) : (n += 1) _ = l.step(false, true, 0.5, t, 0.016);
    try std.testing.expect(l.level.x < 0.05);
    const s = l.shape(48, t, .{ 0, 0, 100, 80 }, 1);
    try std.testing.expect(s.r > 200);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), tuneFor(false, 48, 48).cover_until, 1e-6);
}
