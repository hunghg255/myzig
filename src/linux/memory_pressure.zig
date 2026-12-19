//! Memory pressure on Linux: two pressure stall triggers on
//! `/proc/pressure/memory` (PSI, Linux 5.2), watched by GLib's main loop
//! (`fdwatch.zig`): some tasks stalled on memory for 150 ms within 2 s is
//! a warning, all of them for 100 ms a critical level. A 2 s window is
//! the shortest an unprivileged process may ask for. Where the kernel has
//! no PSI, or refuses the trigger, `start` fails with `error.Unsupported`.
const std = @import("std");
const fdwatch = @import("fdwatch.zig");
const Level = @import("../memory_pressure.zig").Level;

const path = "/proc/pressure/memory";
const triggers = [2][:0]const u8{ "some 150000 2000000", "full 100000 2000000" };

var watches: [2]?fdwatch.Watch = .{ null, null };
var tell: *const fn (Level) void = undefined;

/// Calls `func` on the main thread as the system's memory pressure rises.
pub fn start(func: *const fn (Level) void) !void {
    tell = func;
    if (watches[0] != null) return;
    for (triggers, 0..) |trig, i| {
        const fd = trigger(trig) orelse break;
        watches[i] = fdwatch.urgent(fd, @ptrFromInt(i + 1), fired) catch {
            _ = std.c.close(fd);
            break;
        };
    }
    if (watches[0] == null) return error.Unsupported;
}

/// A file descriptor that polls with `POLLPRI` when `trig` fires, or null.
fn trigger(trig: [:0]const u8) ?std.posix.fd_t {
    const fd = std.c.open(path, .{ .ACCMODE = .RDWR, .NONBLOCK = true, .CLOEXEC = true });
    if (fd < 0) return null;
    // The trigger with its terminating zero, as the kernel's example writes it.
    if (std.c.write(fd, trig.ptr, trig.len + 1) < 0) {
        _ = std.c.close(fd);
        return null;
    }
    return fd;
}

fn fired(ctx: ?*anyopaque) callconv(.c) void {
    tell(if (@intFromPtr(ctx orelse return) == 2) .critical else .warning);
}

test "a pressure stall trigger, where the kernel lets one be made" {
    const fd = trigger(triggers[0]) orelse return error.SkipZigTest;
    _ = std.c.close(fd);
}
