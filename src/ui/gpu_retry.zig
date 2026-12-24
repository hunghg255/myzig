//! When a window whose GPU was lost tries it again. A driver's update, a
//! reset after it hung, or a laptop changing GPUs takes the device away,
//! and a new one works, at once or after some seconds. Until then frames
//! are drawn on the CPU. A GPU that keeps failing is let be, and so is a
//! machine that never had one.
const std = @import("std");

pub const Retry = struct {
    /// When to make the renderer (`clock.now`); null: never again, or it
    /// is being made or there.
    due: ?f64 = 0,
    /// When the last one was made; null until there was one.
    made_at: ?f64 = null,
    /// Tries since one lasted.
    tries: u8 = 0,

    /// Seconds before each try. Nothing wakes for them: the first frame
    /// drawn after makes the renderer.
    const delays = [_]f64{ 0.5, 2, 8, 30, 120 };
    /// A renderer that lasted this long worked: its loss is a new one.
    const lasted = 300;

    /// Whether to start making the renderer now; true once for each try.
    pub fn begin(r: *Retry, now: f64) bool {
        if (now < r.due orelse return false) return false;
        r.due = null;
        return true;
    }

    /// The renderer is there.
    pub fn made(r: *Retry, now: f64) void {
        r.made_at = now;
    }

    /// It could not be made: tried again only where there was one before.
    pub fn failed(r: *Retry, now: f64) void {
        if (r.made_at != null) r.later(now);
    }

    /// The renderer there failed.
    pub fn lost(r: *Retry, now: f64) void {
        if (r.made_at) |at| if (now - at >= lasted) {
            r.tries = 0;
        };
        r.later(now);
    }

    fn later(r: *Retry, now: f64) void {
        r.due = if (r.tries < delays.len) now + delays[r.tries] else null;
        r.tries +|= 1;
    }
};

const t = std.testing;

test "a GPU lost is tried again, later each time, and let be when it keeps failing" {
    var r: Retry = .{};
    try t.expect(r.begin(10));
    // Being made: not started twice.
    try t.expect(!r.begin(11));
    r.made(11);
    var now: f64 = 12;
    for (Retry.delays) |d| {
        r.lost(now);
        try t.expect(!r.begin(now + d - 0.01));
        now += d;
        try t.expect(r.begin(now));
        r.made(now);
    }
    r.lost(now);
    try t.expect(!r.begin(now + 1e6));
}

test "a GPU that worked for long starts over; one that cannot be made yet is tried again" {
    var r: Retry = .{};
    _ = r.begin(0);
    r.made(0);
    r.lost(1);
    try t.expect(r.begin(2));
    // The driver is not back yet.
    r.failed(2);
    try t.expect(!r.begin(3.9));
    try t.expect(r.begin(4));
    r.made(4);
    r.lost(4 + Retry.lasted);
    try t.expect(r.begin(4 + Retry.lasted + Retry.delays[0]));
}

test "a machine without a GPU is asked once" {
    var r: Retry = .{};
    try t.expect(r.begin(0));
    r.failed(0);
    try t.expect(!r.begin(1e6));
}
