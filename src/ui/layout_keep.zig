//! The text systems' cache of shaped lines, by key: a line is kept while
//! frames use it, and a while after, so that a text shown every other
//! frame, or back after a filter or a search took it away for a moment, is
//! not shaped again. A line is never let go in the frame after the one
//! that last used it: what a frame laid out stays valid through the next.
//!
//! Lines unused for `max_age` frames go every `sweep_every` frames. Text
//! that changes every frame (a clock, a counter, a log) would keep a
//! frame's worth of lines a frame: past `slack` times the lines the last
//! frame used, the cache keeps only those of the last two frames, as a
//! cache of two generations would.
const std = @import("std");

pub const max_age = 120;
pub const sweep_every = 60;
pub const slack = 4;
/// Lines below which the cache never sweeps for its size.
pub const floor = 4096;

pub fn Keep(comptime Layout: type, comptime free: fn (std.mem.Allocator, Layout) void) type {
    return struct {
        const Self = @This();
        const Entry = struct { layout: Layout, used: u32 };

        map: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
        frame: u32 = 0,
        /// Lines used in this frame and the last.
        used_now: usize = 0,
        used_last: usize = 0,

        pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
            self.clear(gpa);
            self.map.deinit(gpa);
        }

        /// Lets go of every line.
        pub fn clear(self: *Self, gpa: std.mem.Allocator) void {
            var it = self.map.valueIterator();
            while (it.next()) |e| free(gpa, e.layout);
            self.map.clearRetainingCapacity();
        }

        pub fn get(self: *Self, k: u64) ?Layout {
            const e = self.map.getPtr(k) orelse return null;
            if (e.used != self.frame) {
                e.used = self.frame;
                self.used_now += 1;
            }
            return e.layout;
        }

        /// Keeps `l` under `k`; false (and `l` not taken) when it can't.
        pub fn put(self: *Self, gpa: std.mem.Allocator, k: u64, l: Layout) bool {
            const gop = self.map.getOrPut(gpa, k) catch return false;
            if (gop.found_existing) free(gpa, gop.value_ptr.layout) else self.used_now += 1;
            gop.value_ptr.* = .{ .layout = l, .used = self.frame };
            return true;
        }

        /// Starts a frame: lets go of what has not been used for long, or,
        /// past the cache's size, of all but the last two frames' lines.
        pub fn beginFrame(self: *Self, gpa: std.mem.Allocator) void {
            self.used_last = self.used_now;
            self.used_now = 0;
            self.frame +%= 1;
            const budget = @max(floor, slack * (self.used_last + 1));
            if (self.map.count() > budget) {
                self.sweep(gpa, 1);
            } else if (self.frame % sweep_every == 0) {
                self.sweep(gpa, max_age);
            }
        }

        /// Lets go of the lines not used in the last `age` frames.
        fn sweep(self: *Self, gpa: std.mem.Allocator, age: u32) void {
            var it = self.map.iterator();
            while (it.next()) |kv| {
                if (self.frame -% kv.value_ptr.used <= age) continue;
                free(gpa, kv.value_ptr.layout);
                self.map.removeByPtr(kv.key_ptr);
                // Removing rehashes nothing: the iterator goes on.
            }
        }
    };
}

const Fake = struct {
    var freed: usize = 0;
    fn free(_: std.mem.Allocator, _: u32) void {
        freed += 1;
    }
};

test "a line stays through the next frame, and a while after" {
    const gpa = std.testing.allocator;
    var k: Keep(u32, Fake.free) = .{};
    defer k.deinit(gpa);
    Fake.freed = 0;
    try std.testing.expect(k.put(gpa, 1, 10));
    // Unused for a few frames: still there.
    for (0..10) |_| k.beginFrame(gpa);
    try std.testing.expectEqual(@as(?u32, 10), k.get(1));
    // Unused for longer than max_age: gone at a sweep.
    for (0..max_age + sweep_every + 1) |_| k.beginFrame(gpa);
    try std.testing.expectEqual(@as(?u32, null), k.get(1));
    try std.testing.expectEqual(@as(usize, 1), Fake.freed);
}

test "lines that change every frame keep the cache within its size, never the last two frames" {
    const gpa = std.testing.allocator;
    var k: Keep(u32, Fake.free) = .{};
    defer k.deinit(gpa);
    var key: u64 = 0;
    for (0..200) |frame| {
        k.beginFrame(gpa);
        // 5,000 new lines a frame, and the one the last frame made.
        if (frame > 0) try std.testing.expect(k.get(key - 1) != null);
        for (0..5000) |_| {
            try std.testing.expect(k.put(gpa, key, 0));
            key += 1;
        }
        try std.testing.expect(k.map.count() <= slack * 5001 + 5000 + 1);
    }
}
