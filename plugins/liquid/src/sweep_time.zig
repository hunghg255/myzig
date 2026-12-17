//! The timeline of a page turn, after the liquid-glass kit's `sweepPage`
//! (glass-sweep.ts, MIT, Bilal Abdullah Gürşen): the page leans in towards
//! a point, is struck, and a band crosses the window with the new page
//! behind it while the old one lets go and a ripple runs out of the point.
//! Pure numbers, frame by frame: `at(tune, seconds)`.
const std = @import("std");

/// a + b cos(2π(c t + d)), each a triplet: the band's colours.
pub const Palette = struct {
    a: [3]f32,
    b: [3]f32,
    d: [3]f32,

    /// The kit's theme switch on its way to dark: orange, red, purple and
    /// indigo, run through OKLCH (glimm's `accentChain`).
    pub const to_dark: Palette = .{ .a = .{ 0.6845, 0.4668, 0.5485 }, .b = .{ 0.3523, 0.3275, 0.4449 }, .d = .{ 0.8777, 0.2144, 0.525 } };
    /// On its way to light: teal, cyan, blue and indigo.
    pub const to_light: Palette = .{ .a = .{ 0.2145, 0.5587, 0.8347 }, .b = .{ 0.258, 0.2285, 0.173 }, .d = .{ 0.3511, 0.9302, 0.6401 } };
    /// The kit's own band (`SWEEP.palette`): cyan, blue, indigo, purple.
    pub const kit: Palette = .{ .a = .{ 0.3868, 0.4775, 0.9051 }, .b = .{ 0.3987, 0.2431, 0.0931 }, .d = .{ 0.4333, 0.0268, 0.7671 } };
};

pub const Side = enum(u2) { top, bottom, left, right };

/// The turn's numbers, the kit's names (times in seconds). The defaults
/// are its theme switch (`TURN` in its site/theme.ts).
pub const Tune = struct {
    /// How long the page leans in, and how far (`hold`); how far the blow
    /// takes it once that is done (`strike`), in `snap`.
    gather: f32 = 0.62,
    hold: f32 = 1,
    strike: f32 = 1,
    snap: f32 = 0.44,
    /// How long the old page takes to let go, and the band to cross.
    release: f32 = 0.22,
    run: f32 = 2.7,
    /// How long the band takes to come up to strength, and how far along
    /// its travel it waits.
    ramp: f32 = 0.14,
    peek: f32 = 0.08,
    /// The band: how narrow, how far its ends trail (screens), its
    /// strength at the crest, its colour's brightness, its highlights.
    tight: f32 = 28,
    curve: f32 = 0.12,
    alpha: f32 = 1.1,
    brightness: f32 = 1.15,
    swell: f32 = 0.15,
    /// How far the old page runs into the new one, in half-widths of the
    /// band either side of its crest, and how much the page darkens while
    /// it leans in.
    soft: f32 = 1.2,
    dusk: f32 = 0.09,
    /// The ripple that leaves the point as the page is struck: its
    /// strength and how long it takes to reach the end of the field.
    ripple: f32 = 1,
    ripple_run: f32 = 0.9,
    palette: Palette = .to_dark,
    /// Where on the palette the band starts (the kit's is random, and
    /// drifts with the page's age); 1 matches the kit's recorded turn.
    hue: f32 = 1,
    from: Side = .top,
};

/// GATHER of the kit's glass-gather.ts: where the ripple's crest starts,
/// as a share of the field.
pub const gather_peek: f32 = 0.08;

pub const Phase = enum { lean, run, done };

/// Where the turn is, one frame of it.
pub const Frame = struct {
    phase: Phase,
    /// Seconds since the band began to run (0 before).
    since: f32 = 0,
    /// How far in the page is (0 to 2), how soft the ring around the point.
    gather: f32 = 0,
    haze: f32 = 0,
    /// The band: how far along its travel (0 to 1), how strong.
    progress: f32 = 0,
    strength: f32 = 0,
    /// The ripple: how far out, as a share of the field, and how strong.
    along: f32 = 0,
    ring: f32 = 0,
    /// How much the page away from the point darkens.
    dusk: f32 = 0,
};

fn clamp01(v: f32) f32 {
    return std.math.clamp(v, 0, 1);
}

pub fn ease(t: f32) f32 {
    return t * t * (3 - 2 * t);
}

/// A blow: fastest as it starts, slowing as it lands.
fn land(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u;
}

/// When the page turns: the lean and the blow are over.
pub fn turnAt(k: Tune) f32 {
    const top = @max(k.strike, k.hold);
    const length = if (top > 0) k.snap * (1 - k.hold / top) else 0;
    return k.gather + length;
}

/// The band's travel: where its crest starts and ends, in screens.
pub fn travel(k: Tune) [2]f32 {
    const tail = @max(0.2, @sqrt(4.6 / k.tight));
    return .{ -0.2, 1 + tail + k.curve };
}

/// The veil's half-width, in points, for a travel `along` points long.
pub fn zone(k: Tune, along: f32) f32 {
    return @max(0, k.soft) * 0.5 * along / @sqrt(k.tight);
}

/// From where on the band's travel nothing of the old page is left.
pub fn gone(k: Tune, along: f32) f32 {
    const t = travel(k);
    return ((1 + k.curve + zone(k, along) / along) - t[0]) / (t[1] - t[0]);
}

/// The turn `t` seconds in.
pub fn at(k: Tune, t: f32) Frame {
    // A page that leans in all the way while it waits: the band comes up
    // with the lean, nothing is left for a blow.
    const whole = k.hold >= k.strike;
    const turn = turnAt(k);
    if (t < turn) {
        const pull = clamp01(t / k.gather);
        var f: Frame = .{ .phase = .lean };
        f.gather = k.hold * ease(pull) * pull;
        f.haze = if (whole) @min(1, f.gather) else 0;
        f.strength = (if (whole) @as(f32, 1) else 0.55) * ease(pull);
        f.progress = k.peek * ease(pull);
        if (t >= k.gather) {
            const top = @max(k.strike, k.hold);
            const b = clamp01((t - k.gather) / (turn - k.gather));
            f.gather = k.hold + (top - k.hold) * land(b);
            f.haze = ease(b);
            f.strength = @max(f.strength, ease(b));
        }
        f.dusk = clamp01(k.dusk) * clamp01(f.gather);
        return f;
    }
    // The band runs from where the lean left it.
    const before = at(k, @max(0, turn - 1e-4));
    const since = t - turn;
    const r = clamp01(since / k.run);
    if (r >= 1) return .{ .phase = .done, .since = since };
    var f: Frame = .{ .phase = .run, .since = since };
    const go_ = @max(0, 1 - since / k.release);
    f.gather = before.gather * go_ * go_;
    f.haze = @min(1, before.gather) * go_ * go_;
    const rr = if (k.ripple_run > 0) clamp01(since / k.ripple_run) else 1;
    f.along = gather_peek + (1 - gather_peek) * (1 - std.math.pow(f32, 1 - rr, 2.4));
    f.ring = k.ripple * std.math.pow(f32, 1 - rr, 1.2) * ease(clamp01(since / k.ramp));
    f.progress = k.peek + (1 - k.peek) * (1 - std.math.pow(f32, 1 - r, 2.4));
    const ramp = before.strength + (1 - before.strength) * ease(clamp01(since / k.ramp));
    f.strength = std.math.pow(f32, 1 - r, 1.2) * ramp;
    f.dusk = clamp01(k.dusk) * clamp01(f.gather);
    return f;
}

test "the theme's turn: the page leans in for 620 ms, then the band runs 2.7 s" {
    const k: Tune = .{};
    try std.testing.expectApproxEqAbs(@as(f32, 0.62), turnAt(k), 1e-6);
    const mid = at(k, 0.31);
    try std.testing.expectEqual(Phase.lean, mid.phase);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), mid.gather, 1e-6);
    const run = at(k, 0.62 + 0.11);
    try std.testing.expectEqual(Phase.run, run.phase);
    // Let go as (1 - t / 220 ms)².
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), run.gather, 1e-3);
    try std.testing.expect(run.progress > k.peek and run.progress < 1);
    try std.testing.expectEqual(Phase.done, at(k, 0.62 + 2.71).phase);
    // The old page is gone a little past the screen's end.
    try std.testing.expect(gone(k, 800) > 0.8 and gone(k, 800) < 0.9);
}
