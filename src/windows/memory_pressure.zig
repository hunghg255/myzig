//! Memory pressure on Windows: the system's low memory resource
//! notification, waited on by a thread of its own, which posts
//! `WM_MEMORY_PRESSURE` to the app's hidden window; the main thread then
//! calls the listener (`app_extras.zig`). The system signals it while
//! physical memory is very low, so it is the critical level; once told,
//! the thread waits for memory to recover before it waits again.
const std = @import("std");
const w = @import("win32.zig");
const Level = @import("../memory_pressure.zig").Level;

pub const WM_MEMORY_PRESSURE = w.WM_APP + 50;

const HANDLE = *anyopaque;
extern "kernel32" fn CreateMemoryResourceNotification(kind: u32) callconv(.winapi) ?HANDLE;
extern "kernel32" fn QueryMemoryResourceNotification(h: HANDLE, state: *w.BOOL) callconv(.winapi) w.BOOL;
extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.winapi) u32;
extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;

var started = false;

/// Calls `func` on the main thread (through `hwnd`'s messages) when the
/// system's memory runs low.
pub fn start(hwnd: w.HWND, func: *const fn (Level) void) !void {
    if (started) return;
    const low = CreateMemoryResourceNotification(0) orelse return error.Unsupported; // LowMemoryResourceNotification
    const t = std.Thread.spawn(.{ .stack_size = 64 * 1024 }, wait, .{ low, hwnd, func }) catch return error.Unsupported;
    t.detach();
    started = true;
}

fn wait(low: HANDLE, hwnd: w.HWND, func: *const fn (Level) void) void {
    while (WaitForSingleObject(low, 0xFFFFFFFF) == 0) {
        _ = w.PostMessageW(hwnd, WM_MEMORY_PRESSURE, @backingInt(Level.critical), @bitCast(@intFromPtr(func)));
        // Signaled for as long as memory is low: once a warning.
        var still: w.BOOL = 1;
        while (QueryMemoryResourceNotification(low, &still) != 0 and still != 0) Sleep(5000);
    }
}

/// The hidden window's `WM_MEMORY_PRESSURE`: the listener, with the level.
pub fn deliver(wp: w.WPARAM, lp: w.LPARAM) void {
    const func: *const fn (Level) void = @ptrFromInt(@as(usize, @bitCast(lp)));
    func(@fromBackingInt(@intCast(wp)));
}
