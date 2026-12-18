//! The date reel's motion, the kit's (`DATE_REEL`, measured on Arc UI's
//! Date reel): a drag that moves one entry for each 42 points, a flick
//! that glides on by a friction of e^-3t and lands on an entry, a settle
//! on a spring of ω 17.5 ζ 1.04 (ω 12.75 for a value set from outside),
//! a stretch past the ends of a reel that ends, and the scroll wheel on
//! a stiffer spring. Positions are in entries; the view draws them.
const std = @import("std");

pub const row: f32 = 36;
/// A row turns the drum this far: 20°.
pub const angle: f32 = 20.0 * std.math.pi / 180.0;
/// The drum's radius, in rows, and how far the eye is, in radii.
pub const radius: f32 = 3.36;
pub const depth: f32 = 4;
/// A row's opacity is cos(angle)^fade.
pub const fade: f32 = 1.5;
/// Points the pointer moves for one entry.
pub const drag_px: f32 = 42;
pub const friction: f32 = 3;
pub const Pace = struct { omega: f32, zeta: f32 };
pub const settle_pace: Pace = .{ .omega = 17.5, .zeta = 1.04 };
pub const set_pace: Pace = .{ .omega = 12.75, .zeta = 1.04 };
pub const wheel_pace: Pace = .{ .omega = 52.5, .zeta = 1.18 };
pub const stretch_limit: f32 = 3;
pub const stretch_resistance: f32 = 0.5;
/// Points of the wheel for one entry.
pub const wheel_px: f32 = 60;
/// Seconds between two reels setting off together.
pub const stagger: f32 = 0.07;
/// Rows each reel turns on its way in (one more for each reel after).
pub const intro_rows: f32 = 6;
/// The way in: the fade's length, and when the reel starts to turn.
pub const reveal_seconds: f32 = 0.36;
pub const reveal_turn: f32 = 0.12;

pub const Motion = enum { rest, drag, glide, spring, wheel };

const Sample = struct { t: f64, y: f32 };

/// One reel's motion, kept by the app (in `ReelState`).
pub const Wheel = struct {
    /// Where it is, in entries (fractional while it turns; a reel that
    /// goes round may leave 0..count).
    pos: f32 = 0,
    /// The entry it was last sent to.
    target: f32 = 0,
    v: f32 = 0,
    motion: Motion = .rest,
    pace: Pace = settle_pace,
    /// A glide: the rate the distance left falls at, a second.
    rate: f32 = friction,
    /// Seconds before its motion starts.
    wait: f32 = 0,
    /// The motion is the user's: the entry it lands on is chosen.
    commit: bool = false,
    wheel_target: f32 = 0,
    wheel_idle: f32 = 0,
    y0: f32 = 0,
    pos0: f32 = 0,
    moved: f32 = 0,
    samples: [8]Sample = undefined,
    count_samples: usize = 0,
    /// The value it last saw in the app's index: one changed from outside
    /// turns it there.
    value: usize = 0,
    /// Set up (its first frame seen).
    ready: bool = false,
    /// Its motion began in this frame: as the kit's loop, it first moves
    /// in the next.
    fresh: bool = false,

    pub fn moving(w: *const Wheel) bool {
        return w.motion != .rest and w.motion != .drag;
    }

    /// Sends it to `target` on a spring, from where it is and as fast as
    /// it goes.
    pub fn settle(w: *Wheel, target: f32, commit: bool, wait: f32, pace: Pace) void {
        w.target = target;
        w.pace = pace;
        w.commit = commit;
        w.wait = wait;
        w.motion = .spring;
        w.fresh = true;
    }

    /// The entry it would land on from `at` (held at the ends of a reel
    /// that ends).
    pub fn land(_: *const Wheel, at: f32, count: usize, cyclic: bool) f32 {
        const i = @round(at);
        return if (cyclic) i else std.math.clamp(i, 0, @as(f32, @floatFromInt(count)) - 1);
    }

    pub fn press(w: *Wheel, y: f32, t: f64) void {
        w.motion = .drag;
        w.wait = 0;
        w.y0 = y;
        w.pos0 = w.pos;
        w.moved = 0;
        w.samples[0] = .{ .t = t, .y = y };
        w.count_samples = 1;
    }

    pub fn dragTo(w: *Wheel, y: f32, t: f64, count: usize, cyclic: bool) void {
        w.moved = @max(w.moved, @abs(y - w.y0));
        // A frame built again is the same move.
        if (w.count_samples > 0 and w.samples[w.count_samples - 1].t == t) {
            w.count_samples -= 1;
        } else if (w.count_samples == w.samples.len) {
            std.mem.copyForwards(Sample, w.samples[0 .. w.samples.len - 1], w.samples[1..]);
            w.count_samples -= 1;
        }
        w.samples[w.count_samples] = .{ .t = t, .y = y };
        w.count_samples += 1;
        const raw = w.pos0 - (y - w.y0) / drag_px;
        const last = @as(f32, @floatFromInt(count)) - 1;
        w.pos = if (cyclic) raw else if (raw < 0) -rubberBand(-raw) else if (raw > last) last + rubberBand(raw - last) else raw;
    }

    /// Let go at `y`, `rel` points below the reel's middle.
    pub fn release(w: *Wheel, rel: f32, t: f64, count: usize, cyclic: bool) void {
        // A tap off the band turns the entry tapped in.
        if (w.moved < 4) {
            const r = radius * row;
            const rows = std.math.asin(std.math.clamp(rel / r, -1, 1)) / angle;
            w.settle(w.land(w.pos + rows, count, cyclic), true, 0, settle_pace);
            return;
        }
        // The pointer's speed over its last 60 ms, in entries a second.
        var first: ?Sample = null;
        var end: Sample = w.samples[w.count_samples - 1];
        for (w.samples[0..w.count_samples]) |s| if (t - s.t < 0.06) {
            if (first == null) first = s;
            end = s;
        };
        var v: f32 = 0;
        if (first) |f| {
            const span: f32 = @floatCast(end.t - f.t);
            if (span > 0.004) v = -((end.y - f.y) / drag_px) / span;
        }
        w.v = v;
        const last = @as(f32, @floatFromInt(count)) - 1;
        const past = !cyclic and (w.pos < 0 or w.pos > last);
        if (!past and @abs(v) > 0.5) {
            // A flick glides on, slowing by friction, reshaped a little to
            // end on the entry it reaches.
            const target = w.land(w.pos + v / friction, count, cyclic);
            const rate = v / (target - w.pos);
            if (rate > 1 and rate < 8) {
                w.target = target;
                w.rate = rate;
                w.motion = .glide;
                w.commit = true;
                w.wait = 0;
                w.fresh = true;
                return;
            }
            w.settle(target, true, 0, settle_pace);
            w.v = v;
            return;
        }
        w.settle(w.land(w.pos, count, cyclic), true, 0, settle_pace);
    }

    /// The wheel turned by `dy` points (down positive, as the web's deltaY).
    pub fn scroll(w: *Wheel, dy: f32, count: usize, cyclic: bool) void {
        if (w.motion != .wheel) w.wheel_target = if (w.motion == .rest) w.target else w.pos;
        if (w.motion != .wheel) w.fresh = true;
        w.motion = .wheel;
        w.commit = true;
        w.wait = 0;
        w.wheel_idle = 0;
        w.wheel_target += dy / wheel_px;
        if (!cyclic) w.wheel_target = std.math.clamp(w.wheel_target, 0, @as(f32, @floatFromInt(count)) - 1);
    }

    /// Advances `dt` seconds. Returns the entry chosen, when it came to
    /// rest on one the user turned it to.
    pub fn step(w: *Wheel, dt: f32, count: usize, cyclic: bool, reduced: bool) ?usize {
        if (!w.moving()) return null;
        if (w.fresh) {
            w.fresh = false;
            return null;
        }
        if (w.wait > 0) {
            w.wait -= dt;
            return null;
        }
        if (reduced and w.motion != .wheel) {
            w.pos = w.target;
            return w.rest(count, cyclic);
        }
        switch (w.motion) {
            .glide => {
                const left = (w.target - w.pos) * @exp(-w.rate * dt);
                w.pos = w.target - left;
                w.v = w.rate * left;
                if (@abs(left) < 0.002) {
                    w.pos = w.target;
                    return w.rest(count, cyclic);
                }
            },
            .wheel => {
                w.wheel_idle += dt;
                const idle = w.wheel_idle > 0.15;
                if (idle) w.wheel_target = w.land(w.wheel_target, count, cyclic);
                const still = reduced or springStep(&w.pos, &w.v, w.wheel_target, wheel_pace, dt);
                if (reduced) w.pos = w.land(w.wheel_target, count, cyclic);
                if (still and idle) {
                    w.target = w.wheel_target;
                    return w.rest(count, cyclic);
                }
            },
            else => if (springStep(&w.pos, &w.v, w.target, w.pace, dt)) return w.rest(count, cyclic),
        }
        return null;
    }

    fn rest(w: *Wheel, count: usize, cyclic: bool) ?usize {
        w.motion = .rest;
        w.v = 0;
        const n: f32 = @floatFromInt(count);
        if (cyclic) {
            const wrapped = @mod(w.target, n);
            w.pos += wrapped - w.target;
            w.target = wrapped;
        }
        if (!w.commit) return null;
        w.commit = false;
        return @intFromFloat(std.math.clamp(w.target, 0, n - 1));
    }
};

/// The kit's `rubberBand(offset, 3, 0.5)`.
pub fn rubberBand(offset: f32) f32 {
    return stretch_limit * (1 - 1 / (offset * stretch_resistance / stretch_limit + 1));
}

/// The kit's `stepSpring`: an exact step of a damped spring. True once it
/// has settled (and then it is at `target`).
pub fn springStep(x: *f32, v: *f32, target: f32, p: Pace, dt: f32) bool {
    const d = x.* - target;
    if (p.zeta > 0.9995) {
        const b = v.* + p.omega * d;
        const e = @exp(-p.omega * dt);
        x.* = target + (d + b * dt) * e;
        v.* = (v.* - p.omega * b * dt) * e;
    } else {
        const wd = p.omega * @sqrt(1 - p.zeta * p.zeta);
        const b = (v.* + p.zeta * p.omega * d) / wd;
        const e = @exp(-p.zeta * p.omega * dt);
        const xs = (d * @cos(wd * dt) + b * @sin(wd * dt)) * e;
        x.* = target + xs;
        v.* = e * wd * (b * @cos(wd * dt) - d * @sin(wd * dt)) - p.zeta * p.omega * xs;
    }
    const scale = @max(1, @abs(target));
    if (@abs(x.* - target) < 5e-4 * scale and @abs(v.*) < 0.005 * scale) {
        x.* = target;
        v.* = 0;
        return true;
    }
    return false;
}

/// Where a row `off` entries from the middle is drawn: its offset from
/// the middle, its scale across and down, its opacity on the drum; null
/// once it has turned away.
pub fn place(off: f32) ?struct { y: f32, sx: f32, sy: f32, alpha: f32 } {
    const theta = off * angle;
    if (@abs(theta) >= std.math.pi / 2.0 - 1e-3) return null;
    const r = radius * row;
    const d = depth * r;
    const cos = @cos(theta);
    const p = d / (d + r * (1 - cos));
    return .{ .y = r * @sin(theta), .sx = p, .sy = p * cos, .alpha = std.math.pow(f32, cos, fade) };
}

test "a flick glides on and lands on an entry; a short drag settles back" {
    var w: Wheel = .{ .pos = 5, .target = 5, .ready = true };
    w.press(100, 0);
    var t: f64 = 0;
    var y: f32 = 100;
    for (0..6) |_| {
        t += 1.0 / 60.0;
        y -= 20;
        w.dragTo(y, t, 40, true);
    }
    w.release(0, t, 40, true);
    try std.testing.expectEqual(Motion.glide, w.motion);
    var chosen: ?usize = null;
    for (0..400) |_| if (w.step(1.0 / 60.0, 40, true, false)) |k| {
        chosen = k;
        break;
    };
    try std.testing.expect(chosen != null);
    try std.testing.expect(chosen.? > 8);
    try std.testing.expectEqual(@round(w.pos), w.pos);
    // Past its end, a reel that ends stretches and comes back.
    var e: Wheel = .{ .ready = true };
    e.press(0, 0);
    e.dragTo(400, 0.5, 10, false);
    try std.testing.expect(e.pos < 0 and e.pos > -stretch_limit);
    e.release(0, 2, 10, false);
    for (0..200) |_| _ = e.step(1.0 / 60.0, 10, false, false);
    try std.testing.expectEqual(@as(f32, 0), e.pos);
}

test "rows on the drum narrow and fade as they turn away" {
    const mid = place(0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), mid.sy, 1e-6);
    const two = place(2).?;
    try std.testing.expect(two.sy < 0.8 and two.alpha < 0.8 and two.y > 2 * row * 0.9);
    try std.testing.expect(place(4.6) == null);
}
