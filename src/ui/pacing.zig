//! Pacing animation frames by the display's refresh, without the platform:
//! what decides, on the main thread, which source drives a window's
//! animation frames (`Driver`), and what decides, on the thread waiting
//! for the display, which of its wakes become frames and at what time
//! (`Ticks`). Windows uses both (`windows/vblank.zig`); they are here so
//! that tests run everywhere. The ideas (a refresh-period floor against
//! waits that return at once, phase-locked admission against a compositor
//! clock faster than the window's monitor) follow Rune's Windows pacing.
const std = @import("std");

/// What drives a window's animation frames.
pub const Source = enum { none, vblank, timer };

/// The main thread's choice of source.
pub const Driver = struct {
    source: Source = .none,
    /// The display's clock failed (a remote session, no output for the
    /// monitor): the timer drives frames until the display changes.
    failed: bool = false,

    pub const Change = struct {
        stop: Source = .none,
        start: Source = .none,

        pub fn any(c: Change) bool {
            return c.stop != .none or c.start != .none;
        }
    };

    fn to(d: *Driver, want: Source) Change {
        if (want == d.source) return .{};
        const c: Change = .{ .stop = d.source, .start = want };
        d.source = want;
        return c;
    }

    /// After a frame: `more` is whether another must follow (an
    /// animation, a hover that changed), `vblank` whether the display's
    /// clock can drive them (frames present on the GPU).
    pub fn update(d: *Driver, more: bool, vblank: bool) Change {
        return d.to(if (!more) .none else if (vblank and !d.failed) .vblank else .timer);
    }

    /// The display's clock failed: the timer takes over, if it drove.
    pub fn fail(d: *Driver) Change {
        d.failed = true;
        return if (d.source == .vblank) d.to(.timer) else .{};
    }

    /// The display changed (a monitor, its mode): its clock is tried
    /// again at the next frame.
    pub fn displayChanged(d: *Driver) void {
        d.failed = false;
    }

    /// Nothing drives frames (the window was minimized, or goes).
    pub fn stop(d: *Driver) Change {
        return d.to(.none);
    }
};

/// The time a frame is built at and its step, in seconds: `t` (the
/// display's last refresh, or now), never before the last frame's.
pub fn step(last: f64, t: f64) struct { time: f64, dt: f32 } {
    if (last <= 0) return .{ .time = t, .dt = 1.0 / 60.0 };
    const time = @max(t, last);
    return .{ .time = time, .dt = @floatCast(@min(time - last, 0.1)) };
}

/// Plausible refresh rates, in Hz; others (0 and 1 mean "the default"
/// to Windows) are taken as 60.
const min_hz = 10;
const max_hz = 1000;
/// A wait shorter than this returned at once: displays refresh at most
/// 1000 times a second.
const instant: f64 = 0.001;
/// Waits in a row that returned at once, or failed, before the clock is
/// taken as broken.
const max_fast = 8;
const max_misses = 5;

/// The waiting thread's view of the display's refreshes.
pub const Ticks = struct {
    period: f64 = 1.0 / 60.0,
    /// When the last tick was admitted (0: none since `reset`).
    last: f64 = 0,
    /// When the next tick is due, phase-locked to the monitor's refresh.
    due: f64 = 0,
    /// The last frame time given, even steps apart.
    stamp: f64 = 0,
    fast: u8 = 0,
    misses: u8 = 0,

    pub const Verdict = union(enum) {
        /// A frame, at this time.
        frame: f64,
        /// A tick of a clock faster than the monitor: no frame.
        skip,
        /// The wait returned at once: sleep this long, no frame.
        sleep: f64,
        /// The clock is broken: the timer takes over.
        fail,
    };

    pub fn setHz(t: *Ticks, hz: u32) void {
        t.period = if (hz >= min_hz and hz <= max_hz) 1.0 / @as(f64, @floatFromInt(hz)) else 1.0 / 60.0;
    }

    /// Starting again (an animation, a monitor bound).
    pub fn reset(t: *Ticks) void {
        t.* = .{ .period = t.period };
    }

    /// A wait for the display's refresh began at `start` and returned at
    /// `end`, both in seconds.
    pub fn tick(t: *Ticks, start: f64, end: f64) Verdict {
        t.misses = 0;
        const since = end - t.last;
        if (end - start < instant and t.last > 0 and since < t.period * 0.75) {
            // A display that is off, a remote session: the wait returns at
            // once. The period's floor keeps the thread from spinning.
            t.fast += 1;
            if (t.fast >= max_fast) return .fail;
            return .{ .sleep = @max(instant, t.period - since) };
        }
        if (end - start >= instant) t.fast = 0;
        // A compositor's clock faster than the monitor (a 60 Hz monitor
        // beside a 144 Hz one): only ticks near the monitor's own count.
        if (t.due > 0 and end < t.due - t.period / 10) return .skip;
        // Late (the faster clock's tick after the due time): the phase holds.
        // Early, within the margin (a monitor faster than its nominal rate,
        // 59.94 Hz said as 59): it moves half way to the tick, so drift
        // skips no refresh and a faster clock's ticks don't pull it ahead.
        const held = t.due > 0 and end - t.due < t.period;
        t.due = (if (!held) end else if (end >= t.due) t.due else t.due - (t.due - end) / 2) + t.period;
        t.last = end;
        t.stamp = t.even(end);
        return .{ .frame = t.stamp };
    }

    /// The time for a refresh seen at `end`: the last one plus whole
    /// periods, so steps are even despite the thread's waking late now
    /// and then, drawn a sixteenth toward `end` so the phase follows the
    /// display's real rate.
    fn even(t: *const Ticks, end: f64) f64 {
        if (t.stamp <= 0) return end;
        // Truncated after adding a half: rounded, without a call for it.
        const n: f64 = @floatFromInt(@as(i64, @intFromFloat((end - t.stamp) / t.period + 0.5)));
        if (n < 1) return end;
        // Rounded to whole periods: never more than half of one away.
        const predicted = t.stamp + n * t.period;
        return predicted + (end - predicted) / 16;
    }

    /// The wait timed out or failed at `end`: a frame anyway (the
    /// animation goes on, slower), until too many in a row.
    pub fn miss(t: *Ticks, end: f64) Verdict {
        t.misses += 1;
        if (t.misses >= max_misses) return .fail;
        t.last = end;
        t.due = 0;
        t.stamp = end;
        return .{ .frame = end };
    }
};

const testing = std.testing;

test "Driver: vblank while animating on the GPU, the timer otherwise, nothing idle" {
    var d: Driver = .{};
    try testing.expectEqual(Driver.Change{}, d.update(false, true));
    try testing.expectEqual(Driver.Change{ .stop = .none, .start = .vblank }, d.update(true, true));
    // Frames go on: no change, the thread keeps its wakes.
    try testing.expect(!d.update(true, true).any());
    try testing.expectEqual(Driver.Change{ .stop = .vblank, .start = .none }, d.update(false, true));
    // Frames on the CPU (no swap chain): the timer.
    try testing.expectEqual(Driver.Change{ .stop = .none, .start = .timer }, d.update(true, false));
    // The GPU came: the display's clock takes over.
    try testing.expectEqual(Driver.Change{ .stop = .timer, .start = .vblank }, d.update(true, true));
    try testing.expectEqual(Driver.Change{ .stop = .vblank, .start = .none }, d.stop());
    try testing.expect(!d.stop().any());
}

test "Driver: a failed clock falls back to the timer until the display changes" {
    var d: Driver = .{};
    _ = d.update(true, true);
    try testing.expectEqual(Driver.Change{ .stop = .vblank, .start = .timer }, d.fail());
    try testing.expect(!d.update(true, true).any());
    try testing.expectEqual(Source.timer, d.source);
    // A failure reported late, the timer already driving: nothing changes.
    try testing.expect(!d.fail().any());
    d.displayChanged();
    try testing.expectEqual(Driver.Change{ .stop = .timer, .start = .vblank }, d.update(true, true));
    // Idle, a failure changes nothing but the next start.
    _ = d.update(false, true);
    try testing.expect(!d.fail().any());
    try testing.expectEqual(Driver.Change{ .stop = .none, .start = .timer }, d.update(true, true));
}

test "step: the first frame steps a 60th, later ones by the time between, never back" {
    const a = step(0, 5.0);
    try testing.expectEqual(@as(f64, 5.0), a.time);
    try testing.expectApproxEqAbs(@as(f32, 1.0 / 60.0), a.dt, 1e-6);
    const b = step(5.0, 5.007);
    try testing.expectApproxEqAbs(@as(f32, 0.007), b.dt, 1e-6);
    // A refresh older than the last frame (built for input): no step back.
    const c = step(5.007, 5.004);
    try testing.expectEqual(@as(f64, 5.007), c.time);
    try testing.expectEqual(@as(f32, 0), c.dt);
    // A long pause steps at most a tenth of a second.
    try testing.expectEqual(@as(f32, 0.1), step(5.0, 9.0).dt);
}

/// Feeds `t` a wait of `len` seconds ending at `end`.
fn wake(t: *Ticks, end: f64, len: f64) Ticks.Verdict {
    return t.tick(end - len, end);
}

test "Ticks: jittered wakes at 144 Hz give even steps" {
    var t: Ticks = .{};
    t.setHz(144);
    const p = 1.0 / 144.0;
    // The thread wakes up to half a millisecond late.
    const late = [_]f64{ 0, 0.0004, 0.0001, 0.0005, 0.0, 0.0003, 0.0002, 0.0005, 0.0001, 0.0 };
    var prev: f64 = 0;
    for (late, 0..) |l, i| {
        const v = wake(&t, 10 + @as(f64, @floatFromInt(i)) * p + l, p * 0.9);
        const s = v.frame;
        if (i > 1) try testing.expectApproxEqAbs(p, s - prev, 0.00004);
        prev = s;
    }
}

test "Ticks: the phase follows a display slower than its nominal rate" {
    var t: Ticks = .{};
    t.setHz(60);
    const real = 1.0 / 59.94;
    var s: f64 = 0;
    for (0..2000) |i| s = wake(&t, 1 + @as(f64, @floatFromInt(i)) * real, real * 0.9).frame;
    // Without following, stamps would lag by 2000 × 17 µs = 33 ms.
    try testing.expectApproxEqAbs(1 + 1999 * real, s, 0.001);
}

test "Ticks: a monitor faster than its nominal rate skips no refresh" {
    var t: Ticks = .{};
    t.setHz(59);
    const real = 1.0 / 59.94;
    for (0..600) |i| {
        const v = wake(&t, 1 + @as(f64, @floatFromInt(i)) * real, real * 0.9);
        try testing.expect(v == .frame);
    }
}

test "Ticks: a missed refresh steps two periods" {
    var t: Ticks = .{};
    t.setHz(100);
    _ = wake(&t, 1.00, 0.009);
    const a = wake(&t, 1.01, 0.009).frame;
    const b = wake(&t, 1.0301, 0.019).frame;
    try testing.expectApproxEqAbs(@as(f64, 0.02), b - a, 0.0002);
}

test "Ticks: a 144 Hz compositor clock paces a 60 Hz monitor at about 60" {
    var t: Ticks = .{};
    t.setHz(60);
    const p = 1.0 / 144.0;
    var frames: usize = 0;
    var last: f64 = 0;
    var min_gap: f64 = 1;
    for (0..1440) |i| switch (wake(&t, 1 + @as(f64, @floatFromInt(i)) * p, p * 0.95)) {
        .frame => |s| {
            if (last > 0) min_gap = @min(min_gap, s - last);
            last = s;
            frames += 1;
        },
        .skip => {},
        else => return error.Unexpected,
    };
    // Ten seconds: about 600 frames, none closer than most of a period.
    try testing.expect(frames >= 590 and frames <= 610);
    try testing.expect(min_gap > 0.9 / 60.0 - 0.0001);
}

test "Ticks: waits returning at once sleep out the period, then fail" {
    var t: Ticks = .{};
    t.setHz(60);
    try testing.expectEqual(@as(f64, 1.0), wake(&t, 1.0, 0).frame);
    var now: f64 = 1.0;
    var frames: usize = 1;
    var failed = false;
    for (0..40) |_| {
        switch (wake(&t, now, 0)) {
            .sleep => |s| {
                try testing.expect(s > 0 and s <= t.period);
                now += s;
            },
            .frame => frames += 1,
            .fail => {
                failed = true;
                break;
            },
            .skip => {},
        }
    }
    try testing.expect(failed);
    // It slept between: never more frames than the refresh would give.
    try testing.expect(frames <= max_fast + 1);
    // A real wait after a few fast ones clears the count.
    var u: Ticks = .{};
    u.setHz(60);
    _ = wake(&u, 1.0, 0.016);
    _ = wake(&u, 1.001, 0);
    try testing.expect(u.fast == 1);
    _ = wake(&u, 1.017, 0.015);
    try testing.expect(u.fast == 0);
}

test "Ticks: timeouts still give frames, until too many in a row" {
    var t: Ticks = .{};
    for (0..max_misses - 1) |i| try testing.expect(t.miss(@floatFromInt(i)) == .frame);
    try testing.expect(t.miss(9) == .fail);
    var u: Ticks = .{};
    _ = u.miss(1);
    _ = wake(&u, 1.1, 0.016);
    try testing.expectEqual(@as(u8, 0), u.misses);
}

test "Ticks: refresh rates outside reason are taken as 60 Hz" {
    var t: Ticks = .{};
    t.setHz(1);
    try testing.expectEqual(1.0 / 60.0, t.period);
    t.setHz(0);
    try testing.expectEqual(1.0 / 60.0, t.period);
    t.setHz(165);
    try testing.expectEqual(1.0 / 165.0, t.period);
    t.reset();
    try testing.expectEqual(1.0 / 165.0, t.period);
    try testing.expectEqual(@as(f64, 0), t.last);
}
