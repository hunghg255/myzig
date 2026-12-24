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
const types = @import("types.zig");

/// The key of `s` laid out in `style` (`extra` tells layouts of one text
/// apart): hashed in one go where it fits a small buffer, as most texts
/// of an interface do, rather than field by field.
pub fn lineKey(s: []const u8, style: types.TextStyle, extra: u64) u64 {
    const family = style.family orelse "";
    var buf: [256]u8 = undefined;
    const fixed = @sizeOf(f32) + 3 + @sizeOf(@TypeOf(style.weight_value)) + 4;
    if (s.len + family.len + style.features.len + fixed <= buf.len) {
        var w: usize = 0;
        const put = struct {
            fn f(b: []u8, at: *usize, bytes: []const u8) void {
                @memcpy(b[at.* .. at.* + bytes.len], bytes);
                at.* += bytes.len;
            }
        }.f;
        put(&buf, &w, s);
        put(&buf, &w, std.mem.asBytes(&style.size));
        put(&buf, &w, &.{ @intFromEnum(style.weight), @intFromBool(style.mono), @intFromBool(style.italic) });
        put(&buf, &w, std.mem.asBytes(&style.weight_value));
        // The lengths keep a family and features apart from the text.
        put(&buf, &w, &.{ @truncate(family.len), @truncate(family.len >> 8), @truncate(style.features.len), @truncate(style.features.len >> 8) });
        put(&buf, &w, family);
        put(&buf, &w, style.features);
        return std.hash.Wyhash.hash(extra, buf[0..w]);
    }
    var h = std.hash.Wyhash.init(extra ^ 0x9e3779b97f4a7c15);
    h.update(s);
    h.update(std.mem.asBytes(&style.size));
    h.update(&.{ @intFromEnum(style.weight), @intFromBool(style.mono), @intFromBool(style.italic) });
    h.update(std.mem.asBytes(&style.weight_value));
    h.update(std.mem.asBytes(&family.len));
    h.update(family);
    h.update(style.features);
    return h.final();
}

pub const max_age = 120;
pub const sweep_every = 60;
pub const slack = 4;
/// Lines below which the cache never sweeps for its size.
pub const floor = 4096;

pub fn Keep(comptime Layout: type, comptime free: fn (std.mem.Allocator, Layout) void) type {
    return struct {
        const Self = @This();
        pub const Entry = struct { layout: Layout, used: u32 };

        /// Where a line lay when last used (`use`), while no line came or
        /// went since.
        pub const Mark = struct { e: ?*Entry = null, moves: u32 = 0 };

        map: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
        frame: u32 = 0,
        /// Counts the lines that came and went: entries may have moved.
        moves: u32 = 0,
        /// Lines used in this frame and the last.
        used_now: usize = 0,
        used_last: usize = 0,
        /// Lines boxes kept across frames may show (a retained island's,
        /// `retained.zig`): kept on top of what frames use, since those
        /// boxes are not measured again each frame.
        held: usize = 0,

        pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
            self.clear(gpa);
            self.map.deinit(gpa);
        }

        /// Lets go of every line.
        pub fn clear(self: *Self, gpa: std.mem.Allocator) void {
            var it = self.map.valueIterator();
            while (it.next()) |e| free(gpa, e.layout);
            self.map.clearRetainingCapacity();
            self.moves +%= 1;
        }

        pub fn get(self: *Self, k: u64) ?Layout {
            const e = self.map.getPtr(k) orelse return null;
            self.used(e);
            return e.layout;
        }

        fn used(self: *Self, e: *Entry) void {
            if (e.used != self.frame) {
                e.used = self.frame;
                self.used_now += 1;
            }
        }

        /// Tells the cache this frame uses line `k`, found where `m` says
        /// it lay while no line came or went since; `m` keeps where it is.
        pub fn use(self: *Self, k: u64, m: *Mark) void {
            if (m.e) |e| if (m.moves == self.moves) return self.used(e);
            const e = self.map.getPtr(k) orelse {
                m.* = .{};
                return;
            };
            self.used(e);
            m.* = .{ .e = e, .moves = self.moves };
        }

        /// Keeps `l` under `k`; false (and `l` not taken) when it can't.
        pub fn put(self: *Self, gpa: std.mem.Allocator, k: u64, l: Layout) bool {
            const gop = self.map.getOrPut(gpa, k) catch return false;
            if (gop.found_existing) free(gpa, gop.value_ptr.layout) else {
                self.used_now += 1;
                self.moves +%= 1;
            }
            gop.value_ptr.* = .{ .layout = l, .used = self.frame };
            return true;
        }

        /// Starts a frame: lets go of what has not been used for long, or,
        /// past the cache's size, of all but the last two frames' lines.
        pub fn beginFrame(self: *Self, gpa: std.mem.Allocator) void {
            self.used_last = self.used_now;
            self.used_now = 0;
            self.frame +%= 1;
            const budget = @max(floor, slack * (self.used_last + 1)) + self.held;
            if (self.map.count() > budget) {
                self.sweep(gpa, 1);
            } else if (self.frame % sweep_every == 0) {
                self.sweep(gpa, max_age);
            }
        }

        /// Lets go of the lines not used in the last `age` frames.
        fn sweep(self: *Self, gpa: std.mem.Allocator, age: u32) void {
            const before = self.map.count();
            var it = self.map.iterator();
            while (it.next()) |kv| {
                if (self.frame -% kv.value_ptr.used <= age) continue;
                free(gpa, kv.value_ptr.layout);
                self.map.removeByPtr(kv.key_ptr);
                self.moves +%= 1;
                // Removing rehashes nothing: the iterator goes on.
            }
            // A removed line's slot stays marked, and the map counts it as
            // room: once marks fill the map, looking for a new line walks
            // all of it. `moves` changed above, so no `Mark` is followed.
            if (self.map.count() < before) self.map.rehash(std.hash_map.AutoContext(u64){});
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
        // Free slots end a search: lines let go leave some. Without them
        // each new line walks the whole map.
        var free: usize = 0;
        for (k.map.metadata.?[0..k.map.capacity()]) |m| free += @intFromBool(m.isFree());
        try std.testing.expect(free * 10 >= k.map.capacity());
    }
}

test "lines kept boxes may show stay within the budget" {
    const gpa = std.testing.allocator;
    var k: Keep(u32, Fake.free) = .{};
    defer k.deinit(gpa);
    k.held = 20_000;
    for (0..20_000) |i| try std.testing.expect(k.put(gpa, i, 0));
    // Frames that use a few of them let go of none.
    for (0..10) |_| {
        k.beginFrame(gpa);
        for (0..100) |i| _ = k.get(i);
    }
    try std.testing.expectEqual(@as(u32, 20_000), k.map.count());
    k.held = 0;
    k.beginFrame(gpa);
    try std.testing.expect(k.map.count() <= 100);
}

test "line keys tell texts and styles apart, the same for the same" {
    const a = lineKey("Row 1", .{ .size = 13 }, 1);
    try std.testing.expectEqual(a, lineKey("Row 1", .{ .size = 13 }, 1));
    try std.testing.expect(a != lineKey("Row 2", .{ .size = 13 }, 1));
    try std.testing.expect(a != lineKey("Row 1", .{ .size = 12 }, 1));
    try std.testing.expect(a != lineKey("Row 1", .{ .size = 13, .weight = .bold }, 1));
    try std.testing.expect(a != lineKey("Row 1", .{ .size = 13 }, 2));
    try std.testing.expect(lineKey("ab", .{ .family = "c" }, 1) != lineKey("a", .{ .family = "bc" }, 1));
    try std.testing.expect(lineKey("x", .{ .family = "ab" }, 1) != lineKey("x", .{ .family = "a", .features = "b" }, 1));
    // Past the buffer, as in it: the same key for the same text.
    var long_buf: [400]u8 = undefined;
    for (&long_buf, 0..) |*ch, i| ch.* = "a long line of text "[i % 20];
    const long: []const u8 = &long_buf;
    try std.testing.expectEqual(lineKey(long, .{}, 1), lineKey(long, .{}, 1));
    try std.testing.expect(lineKey(long, .{}, 1) != lineKey(long[1..], .{}, 1));
}

test "a line used where it lay is kept as one looked up, and looked up again once lines come or go" {
    const gpa = std.testing.allocator;
    var k: Keep(u32, Fake.free) = .{};
    defer k.deinit(gpa);
    try std.testing.expect(k.put(gpa, 1, 10));
    var m: Keep(u32, Fake.free).Mark = .{};
    k.use(1, &m);
    try std.testing.expect(m.e != null);
    // Used each frame where it lay: never let go.
    for (0..max_age + 2 * sweep_every) |_| {
        k.beginFrame(gpa);
        k.use(1, &m);
    }
    try std.testing.expectEqual(@as(?u32, 10), k.get(1));
    // Lines added may move it: found again by its key.
    for (2..2000) |i| try std.testing.expect(k.put(gpa, i, 0));
    try std.testing.expect(m.moves != k.moves);
    k.use(1, &m);
    try std.testing.expectEqual(k.moves, m.moves);
    try std.testing.expectEqual(k.map.getPtr(1).?, m.e.?);
    // A line gone: nothing is marked.
    var gone: Keep(u32, Fake.free).Mark = .{};
    k.use(99_999, &gone);
    try std.testing.expect(gone.e == null);
}
