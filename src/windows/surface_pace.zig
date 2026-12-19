//! What drives a native UI window's animation frames on Windows
//! (`ui/pacing.zig`'s `Driver`): the monitor's refresh (`vblank.zig`)
//! while frames present with Direct3D, else a 16 ms timer: frames drawn on
//! the CPU, or a display clock that failed (a remote session, no output
//! for the monitor) until the display changes. Idle, neither runs.
const std = @import("std");
const w = @import("win32.zig");
const pacing = @import("../ui/pacing.zig");
const vblank = @import("vblank.zig");

pub const WM_VBLANK = vblank.WM_VBLANK;
pub const tick_timer: usize = 1;
const WM_DISPLAYCHANGE = 0x007E;
const WM_MOVE = 0x0003;

pub const Pace = struct {
    driver: pacing.Driver = .{},
    clock: vblank.Clock,
    /// The refresh the next frame is for, taken by it.
    refresh: ?f64 = null,

    pub fn init(gpa: std.mem.Allocator) Pace {
        return .{ .clock = .{ .gpa = gpa } };
    }

    pub fn deinit(p: *Pace) void {
        p.clock.deinit();
    }

    fn apply(p: *Pace, h: w.HWND, c: pacing.Driver.Change) void {
        switch (c.stop) {
            .timer => _ = w.KillTimer(h, tick_timer),
            .vblank => p.clock.stop(),
            .none => {},
        }
        switch (c.start) {
            .timer => _ = w.SetTimer(h, tick_timer, 16, null),
            .vblank => if (!p.clock.start(h)) p.apply(h, p.driver.fail()),
            .none => {},
        }
    }

    /// After a frame: `more` frames must follow; `gpu`, they present
    /// with Direct3D.
    pub fn after(p: *Pace, h: w.HWND, more: bool, gpu: bool) void {
        p.apply(h, p.driver.update(more, gpu));
    }

    /// No frames while the window is minimized.
    pub fn stop(p: *Pace, h: w.HWND) void {
        p.apply(h, p.driver.stop());
    }

    /// The time a frame is built at: the refresh it is for, so steps are
    /// whole periods; null (now) for others, input's included, so a drag
    /// keeps its speed.
    pub fn time(p: *Pace) ?f64 {
        defer p.refresh = null;
        return p.refresh;
    }

    /// A `WM_VBLANK`: whether it asks for a frame. A failed clock hands
    /// over to the timer.
    pub fn vblankMessage(p: *Pace, h: w.HWND, wp: w.WPARAM) bool {
        if (wp != 0) {
            p.apply(h, p.driver.fail());
            return false;
        }
        p.clock.taken();
        if (p.driver.source != .vblank) return false;
        p.refresh = p.clock.latest();
        return true;
    }

    /// Messages saying the window's monitor or the display changed.
    pub fn watch(p: *Pace, h: w.HWND, msg: u32) void {
        switch (msg) {
            WM_DISPLAYCHANGE => {
                p.driver.displayChanged();
                p.clock.displayChanged();
                p.clock.follow(h);
            },
            WM_MOVE, w.WM_DPICHANGED => if (p.clock.running) p.clock.follow(h),
            else => {},
        }
    }
};
