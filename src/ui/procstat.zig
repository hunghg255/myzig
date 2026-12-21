//! The app's own memory and CPU, read from inside, after Rune's `procwatch`
//! (MIT): what the system counts against it, its resident memory and that
//! memory's peak, CPU time across all its threads (those that have exited
//! too), threads and open files. Cheap enough to read once a second: a
//! few system calls, no allocation (`perf_hud.zig` does).
//!
//! - macOS: `task_info(TASK_VM_INFO)`'s physical footprint (what Activity
//!   Monitor and the memory killer count), `proc_pidinfo` for threads and
//!   files.
//! - Linux: `/proc/self/status` (anonymous resident memory is the
//!   footprint) and `/proc/self/fd`.
//! - Windows: `GetProcessMemoryInfo`'s private bytes, the handle count for
//!   files.
//! - Elsewhere (the web): zeros, and `supported` is false.
const std = @import("std");
const builtin = @import("builtin");

pub const Usage = struct {
    /// Bytes the system counts against the app.
    footprint: u64 = 0,
    resident: u64 = 0,
    peak_resident: u64 = 0,
    /// User and system time of every thread, in nanoseconds.
    cpu_ns: u64 = 0,
    threads: u32 = 0,
    /// Open files (handles, on Windows).
    files: u32 = 0,

    /// The share of one core the app used between `before` and `u`,
    /// `seconds` apart: 1.5 is a core and a half.
    pub fn cpuSince(u: Usage, before: Usage, seconds: f64) f64 {
        if (seconds <= 0 or u.cpu_ns < before.cpu_ns) return 0;
        return @as(f64, @floatFromInt(u.cpu_ns - before.cpu_ns)) / 1e9 / seconds;
    }
};

const os = builtin.os.tag;
pub const supported = os == .linux or os == .macos or os == .windows;

/// The app's usage now.
pub fn usage() Usage {
    return switch (os) {
        .linux => linuxUsage(),
        .macos => macUsage(),
        .windows => windowsUsage(),
        else => .{},
    };
}

fn rusageNs() u64 {
    const r = std.posix.getrusage(std.posix.rusage.SELF);
    const tv = struct {
        fn ns(t: anytype) u64 {
            return @as(u64, @intCast(@max(0, t.sec))) * std.time.ns_per_s + @as(u64, @intCast(@max(0, t.usec))) * std.time.ns_per_us;
        }
    };
    return tv.ns(r.utime) + tv.ns(r.stime);
}

// Linux ---------------------------------------------------------------

/// The number after `key` in /proc's `status` ("VmRSS:   1234 kB").
fn statusField(text: []const u8, key: []const u8) u64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |ln| {
        if (!std.mem.startsWith(u8, ln, key)) continue;
        const rest = std.mem.trim(u8, ln[key.len..], " \t:");
        const end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        return std.fmt.parseInt(u64, rest[0..end], 10) catch 0;
    }
    return 0;
}

fn linuxUsage() Usage {
    const linux = std.os.linux;
    var u: Usage = .{ .cpu_ns = rusageNs() };
    var buf: [4096]u8 = undefined;
    const fd = linux.open("/proc/self/status", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(fd) == .SUCCESS) {
        defer _ = linux.close(@intCast(fd));
        var n: usize = 0;
        while (n < buf.len) {
            const r = linux.read(@intCast(fd), buf[n..].ptr, buf.len - n);
            if (linux.errno(r) != .SUCCESS or r == 0) break;
            n += r;
        }
        const text = buf[0..n];
        u.resident = statusField(text, "VmRSS:") * 1024;
        u.peak_resident = statusField(text, "VmHWM:") * 1024;
        u.footprint = statusField(text, "RssAnon:") * 1024;
        u.threads = @intCast(statusField(text, "Threads:"));
    }
    const dir = linux.open("/proc/self/fd", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
    if (linux.errno(dir) == .SUCCESS) {
        defer _ = linux.close(@intCast(dir));
        var count: u32 = 0;
        var dents: [2048]u8 align(8) = undefined;
        while (true) {
            const r = linux.getdents64(@intCast(dir), &dents, dents.len);
            if (linux.errno(r) != .SUCCESS or r == 0) break;
            var at: usize = 0;
            while (at < r) {
                const d: *align(1) const linux.dirent64 = @ptrCast(&dents[at]);
                const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&dents[at + @offsetOf(linux.dirent64, "name")])), 0);
                if (name[0] != '.') count += 1;
                at += d.reclen;
            }
        }
        // Not the one reading the directory.
        u.files = count -| 1;
    }
    return u;
}

// macOS ---------------------------------------------------------------

const TaskVmInfo = extern struct {
    virtual_size: u64,
    region_count: i32,
    page_size: i32,
    resident_size: u64,
    resident_size_peak: u64,
    rest: [14]u64,
    phys_footprint: u64,
};
const ProcTaskInfo = extern struct {
    virtual_size: u64,
    resident_size: u64,
    total_user: u64,
    total_system: u64,
    threads_user: u64,
    threads_system: u64,
    counts: [9]i32,
    threadnum: i32,
    numrunning: i32,
    priority: i32,
};
const mac = struct {
    extern "c" var mach_task_self_: u32;
    extern "c" fn task_info(task: u32, flavor: i32, info: *anyopaque, count: *u32) i32;
    extern "c" fn proc_pidinfo(pid: c_int, flavor: c_int, arg: u64, buffer: ?*anyopaque, size: c_int) c_int;
    extern "c" fn getpid() c_int;
};

fn macUsage() Usage {
    var u: Usage = .{ .cpu_ns = rusageNs() };
    var vm: TaskVmInfo = undefined;
    var count: u32 = @sizeOf(TaskVmInfo) / 4;
    if (mac.task_info(mac.mach_task_self_, 22, &vm, &count) == 0) { // TASK_VM_INFO
        u.footprint = vm.phys_footprint;
        u.resident = vm.resident_size;
        u.peak_resident = vm.resident_size_peak;
    }
    const pid = mac.getpid();
    var ti: ProcTaskInfo = undefined;
    if (mac.proc_pidinfo(pid, 4, 0, &ti, @sizeOf(ProcTaskInfo)) == @sizeOf(ProcTaskInfo)) // PROC_PIDTASKINFO
        u.threads = @intCast(@max(0, ti.threadnum));
    // PROC_PIDLISTFDS with no buffer: the bytes the list takes, 8 a file.
    const bytes = mac.proc_pidinfo(pid, 1, 0, null, 0);
    if (bytes > 0) u.files = @intCast(@divTrunc(bytes, 8));
    return u;
}

// Windows -------------------------------------------------------------

const MemoryCounters = extern struct {
    cb: u32,
    page_faults: u32,
    peak_working_set: usize,
    working_set: usize,
    pools: [4]usize,
    pagefile: usize,
    peak_pagefile: usize,
    private: usize,
};
const FileTime = extern struct { low: u32, high: u32 };
const win = struct {
    extern "kernel32" fn K32GetProcessMemoryInfo(process: *anyopaque, counters: *MemoryCounters, cb: u32) callconv(.winapi) i32;
    extern "kernel32" fn GetProcessTimes(process: *anyopaque, created: *FileTime, exited: *FileTime, kernel: *FileTime, user: *FileTime) callconv(.winapi) i32;
    extern "kernel32" fn GetProcessHandleCount(process: *anyopaque, count: *u32) callconv(.winapi) i32;
};

fn windowsUsage() Usage {
    var u: Usage = .{};
    // GetCurrentProcess()'s pseudo-handle.
    const self: *anyopaque = @ptrFromInt(std.math.maxInt(usize));
    var mc: MemoryCounters = std.mem.zeroes(MemoryCounters);
    mc.cb = @sizeOf(MemoryCounters);
    if (win.K32GetProcessMemoryInfo(self, &mc, mc.cb) != 0) {
        u.footprint = mc.private;
        u.resident = mc.working_set;
        u.peak_resident = mc.peak_working_set;
    }
    var created: FileTime = undefined;
    var exited: FileTime = undefined;
    var kernel: FileTime = undefined;
    var user: FileTime = undefined;
    if (win.GetProcessTimes(self, &created, &exited, &kernel, &user) != 0) {
        const t = struct {
            fn ns(f: FileTime) u64 {
                return ((@as(u64, f.high) << 32) | f.low) * 100;
            }
        };
        u.cpu_ns = t.ns(kernel) + t.ns(user);
    }
    var handles: u32 = 0;
    if (win.GetProcessHandleCount(self, &handles) != 0) u.files = handles;
    return u;
}

test "the app's own usage reads, and CPU time only grows" {
    if (!supported) return error.SkipZigTest;
    const a = usage();
    var x: u64 = 0;
    for (0..2_000_000) |i| x +%= i *% i;
    std.mem.doNotOptimizeAway(x);
    const b = usage();
    try std.testing.expect(b.cpu_ns >= a.cpu_ns);
    try std.testing.expect(a.resident > 0);
    try std.testing.expect(a.peak_resident >= a.resident / 2);
    try std.testing.expect(a.threads >= 1);
    try std.testing.expect(a.files >= 1);
    try std.testing.expect(b.cpuSince(a, 1) >= 0);
    try std.testing.expectEqual(@as(f64, 0), a.cpuSince(b, 1));
}

test statusField {
    const text = "Name:\tx\nVmHWM:\t  2048 kB\nVmRSS:\t  1024 kB\nThreads:\t7\n";
    try std.testing.expectEqual(@as(u64, 1024), statusField(text, "VmRSS:"));
    try std.testing.expectEqual(@as(u64, 7), statusField(text, "Threads:"));
    try std.testing.expectEqual(@as(u64, 0), statusField(text, "Nope:"));
}
