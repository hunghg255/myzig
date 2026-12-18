//! Animation frames at the display's refresh on Windows, as macOS's display
//! link and GTK's frame clock give them. A thread waits for the window's
//! monitor to refresh (`vblank_display.zig`) and posts `WM_VBLANK`; the
//! main thread builds a frame on it, never waiting itself.
//!
//! - The thread is made on the first animation and parks when it ends:
//!   blocked on an event, no wakes while idle. It keeps its monitor's
//!   output, so a hover's one frame after another binds nothing.
//! - One message at a time: a refresh while the last one's message waits
//!   posts none, only moves the time the frame reads (`latest`).
//! - It follows the window's monitor (`follow`) and display changes
//!   (`displayChanged`), binding again before its next wait.
//! - Which wakes are frames, and their even times, are `ui/pacing.zig`'s
//!   `Ticks`. When the clock fails it posts `WM_VBLANK` with `wParam` 1
//!   and parks: the surface's 16 ms timer takes over.
const std = @import("std");
const w = @import("win32.zig");
const clock = @import("../ui/clock.zig");
const pacing = @import("../ui/pacing.zig");
const display = @import("vblank_display.zig");

/// Posted for a refresh (`wParam` 0) or a clock that failed (1).
pub const WM_VBLANK = w.WM_APP + 5;

const HANDLE = *anyopaque;
extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.winapi) u32;
extern "kernel32" fn CreateEventW(attrs: ?*anyopaque, manual: w.BOOL, initial: w.BOOL, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
extern "kernel32" fn SetEvent(h: HANDLE) callconv(.winapi) w.BOOL;
extern "kernel32" fn ResetEvent(h: HANDLE) callconv(.winapi) w.BOOL;
extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.winapi) w.BOOL;
extern "kernel32" fn CreateThread(attrs: ?*anyopaque, stack: usize, start: *const fn (?*anyopaque) callconv(.winapi) u32, param: ?*anyopaque, flags: u32, id: ?*u32) callconv(.winapi) ?HANDLE;
extern "user32" fn MonitorFromWindow(hwnd: w.HWND, flags: u32) callconv(.winapi) ?*anyopaque;

const infinite: u32 = 0xffffffff;
const monitor_defaulttonearest = 2;
/// CreateThread's size is the stack's reservation, not its commit.
const stack_size_is_reservation = 0x10000;

/// An `f64` the thread writes and the main thread reads: one atomic on
/// 64-bit Windows, else `Halves`.
const Stamp = if (@sizeOf(usize) >= 8) struct {
    bits: std.atomic.Value(u64) = .init(0),

    fn store(s: *@This(), t: f64) void {
        s.bits.store(@bitCast(t), .release);
    }

    fn load(s: *const @This()) f64 {
        return @bitCast(s.bits.load(.acquire));
    }
} else Halves;

/// In two halves (32-bit Windows has no 64-bit atomics): a read retries
/// while a write is under way, a few instructions, so never for long.
const Halves = struct {
    seq: std.atomic.Value(u32) = .init(0),
    halves: [2]std.atomic.Value(u32) = .{ .init(0), .init(0) },

    fn store(s: *Halves, t: f64) void {
        const bits: u64 = @bitCast(t);
        _ = s.seq.fetchAdd(1, .acq_rel);
        s.halves[0].store(@truncate(bits), .release);
        s.halves[1].store(@truncate(bits >> 32), .release);
        _ = s.seq.fetchAdd(1, .acq_rel);
    }

    fn load(s: *const Halves) f64 {
        while (true) {
            const before = s.seq.load(.acquire);
            const lo = s.halves[0].load(.acquire);
            const hi = s.halves[1].load(.acquire);
            if (before & 1 == 0 and s.seq.load(.acquire) == before) return @bitCast(@as(u64, hi) << 32 | lo);
            std.atomic.spinLoopHint();
        }
    }
};

/// What the thread and the main thread share.
const Shared = struct {
    hwnd: w.HWND,
    /// Set while frames are wanted (manual reset); `halt` the opposite,
    /// to end a wait on the compositor clock or a sleep at once.
    go: HANDLE,
    halt: HANDLE,
    quit: std.atomic.Value(bool) = .init(false),
    monitor: std.atomic.Value(usize) = .init(0),
    epoch: std.atomic.Value(u32) = .init(0),
    /// A `WM_VBLANK` waits to be taken.
    posted: std.atomic.Value(bool) = .init(false),
    /// The last refresh's time (0: none yet).
    stamp: Stamp = .{},

    fn entry(param: ?*anyopaque) callconv(.winapi) u32 {
        run(@ptrCast(@alignCast(param)));
        return 0;
    }

    fn run(s: *Shared) void {
        var d: display.Display = .{};
        defer d.release();
        var ticks: pacing.Ticks = .{};
        var monitor: usize = 0;
        var epoch: u32 = 0;
        while (true) {
            if (WaitForSingleObject(s.go, 0) != 0) {
                d.park();
                ticks.reset();
                _ = WaitForSingleObject(s.go, infinite);
                d.unpark();
            }
            if (s.quit.load(.acquire)) return;
            const m = s.monitor.load(.acquire);
            const e = s.epoch.load(.acquire);
            if (m != monitor or e != epoch or !d.bound()) {
                monitor = m;
                epoch = e;
                if (m == 0 or !d.bind(@ptrFromInt(m))) {
                    s.fail();
                    continue;
                }
                ticks.setHz(d.hz);
                ticks.reset();
            }
            const start = clock.now();
            const r = d.wait(s.halt);
            const end = clock.now();
            const v = switch (r) {
                .halted => continue,
                .tick => ticks.tick(start, end),
                .timeout => ticks.miss(end),
                .failed => blk: {
                    // A mode change, a device lost: bound again next time.
                    d.release();
                    monitor = 0;
                    break :blk ticks.miss(end);
                },
            };
            switch (v) {
                .frame => |t| s.post(t),
                .skip => {},
                .sleep => |sec| _ = WaitForSingleObject(s.halt, @as(u32, @intFromFloat(@min(sec, 0.1) * 1000)) + 1),
                .fail => s.fail(),
            }
        }
    }

    fn post(s: *Shared, t: f64) void {
        s.stamp.store(t);
        if (s.posted.swap(true, .acq_rel)) return;
        if (w.PostMessageW(s.hwnd, WM_VBLANK, 0, 0) == 0) s.posted.store(false, .release);
    }

    /// Parks, and has the main thread use the timer.
    fn fail(s: *Shared) void {
        _ = ResetEvent(s.go);
        _ = w.PostMessageW(s.hwnd, WM_VBLANK, 1, 0);
    }
};

/// A window's vblank thread, on the main thread.
pub const Clock = struct {
    gpa: std.mem.Allocator,
    shared: ?*Shared = null,
    thread: ?HANDLE = null,
    running: bool = false,
    /// When it started: refreshes from before are not this run's.
    started: f64 = 0,

    /// Has the thread post a `WM_VBLANK` each refresh of `hwnd`'s
    /// monitor; false when it can't be made.
    pub fn start(c: *Clock, hwnd: w.HWND) bool {
        if (c.running) return true;
        const s = c.shared orelse (c.spawn(hwnd) orelse return false);
        c.started = clock.now();
        s.posted.store(false, .release);
        c.follow(hwnd);
        _ = ResetEvent(s.halt);
        _ = SetEvent(s.go);
        c.running = true;
        return true;
    }

    fn spawn(c: *Clock, hwnd: w.HWND) ?*Shared {
        const go = CreateEventW(null, 1, 0, null) orelse return null;
        const halt = CreateEventW(null, 1, 1, null) orelse {
            _ = CloseHandle(go);
            return null;
        };
        const s = c.gpa.create(Shared) catch {
            _ = CloseHandle(go);
            _ = CloseHandle(halt);
            return null;
        };
        s.* = .{ .hwnd = hwnd, .go = go, .halt = halt };
        // It waits and posts: 64 KB of stack. CreateThread itself, not
        // std.Thread: an app pays for less.
        c.thread = CreateThread(null, 64 * 1024, Shared.entry, s, stack_size_is_reservation, null) orelse {
            _ = CloseHandle(go);
            _ = CloseHandle(halt);
            c.gpa.destroy(s);
            return null;
        };
        c.shared = s;
        return s;
    }

    /// Parks the thread: it ends its wait, or sleep, and posts no more.
    pub fn stop(c: *Clock) void {
        const s = c.shared orelse return;
        c.running = false;
        _ = ResetEvent(s.go);
        _ = SetEvent(s.halt);
    }

    /// The window may be on another monitor (it moved, its DPI changed).
    pub fn follow(c: *Clock, hwnd: w.HWND) void {
        const s = c.shared orelse return;
        s.monitor.store(@intFromPtr(MonitorFromWindow(hwnd, monitor_defaulttonearest)), .release);
    }

    /// Monitors or their modes changed: the thread binds again.
    pub fn displayChanged(c: *Clock) void {
        const s = c.shared orelse return;
        _ = s.epoch.fetchAdd(1, .acq_rel);
    }

    /// A `WM_VBLANK` was taken: the next refresh posts one again.
    pub fn taken(c: *Clock) void {
        if (c.shared) |s| s.posted.store(false, .release);
    }

    /// The last refresh's time, in `clock.now`'s seconds, while running.
    pub fn latest(c: *const Clock) ?f64 {
        if (!c.running) return null;
        const s = c.shared orelse return null;
        const t = s.stamp.load();
        return if (t >= c.started) t else null;
    }

    /// Ends the thread (the window goes). Its longest wait is a refresh,
    /// or the compositor clock's, which `halt` ends.
    pub fn deinit(c: *Clock) void {
        const s = c.shared orelse return;
        s.quit.store(true, .release);
        _ = SetEvent(s.halt);
        _ = SetEvent(s.go);
        if (c.thread) |t| {
            _ = WaitForSingleObject(t, infinite);
            _ = CloseHandle(t);
        }
        _ = CloseHandle(s.go);
        _ = CloseHandle(s.halt);
        c.gpa.destroy(s);
        c.* = .{ .gpa = c.gpa };
    }
};
