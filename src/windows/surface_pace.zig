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

    /// The time a frame is built at: the last refresh while refreshes
    /// drive frames (for input's frames too, so steps stay whole
    /// periods), else null (now).
    pub fn time(p: *const Pace) ?f64 {
        return if (p.driver.source == .vblank) p.clock.latest() else null;
    }

    /// A `WM_VBLANK`: whether it asks for a frame. A failed clock hands
    /// over to the timer.
    pub fn vblankMessage(p: *Pace, h: w.HWND, wp: w.WPARAM) bool {
        if (wp != 0) {
            p.apply(h, p.driver.fail());
            return false;
        }
        p.clock.taken();
        return p.driver.source == .vblank;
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
