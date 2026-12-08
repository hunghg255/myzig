//! The bytes of a frame's texts: copied, or printed, one after another
//! into blocks of the frame's arena. Thousands of texts a frame each took
//! an allocation through the arena's interface, and printing one grew a
//! buffer and copied it again; here a text is a bump of a pointer.
const std = @import("std");

pub const Bytes = struct {
    next: [*]u8 = undefined,
    left: usize = 0,
    /// The next block's size: small first (a retained row has its own
    /// bytes and few of them), doubled up to `block`.
    size: usize = 256,

    const block = 16 * 1024;

    /// Forgets the blocks (the arena was reset).
    pub fn reset(b: *Bytes) void {
        b.* = .{};
    }

    /// `str` copied into the frame.
    pub inline fn dupe(b: *Bytes, arena: std.mem.Allocator, str: []const u8) []const u8 {
        if (str.len == 0) return "";
        if (str.len > b.left) b.refill(arena, str.len);
        const out = b.next[0..str.len];
        copy(out, str);
        b.take(str.len);
        return out;
    }

    /// Short texts, most of them, copied in two overlapping halves
    /// rather than by a call.
    inline fn copy(to: []u8, from: []const u8) void {
        const n = from.len;
        if (n > 32) return @memcpy(to, from);
        if (n >= 16) return halves(16, to, from);
        if (n >= 8) return halves(8, to, from);
        if (n >= 4) return halves(4, to, from);
        for (to, from) |*t, f| t.* = f;
    }

    inline fn halves(comptime k: usize, to: []u8, from: []const u8) void {
        const n = from.len;
        const a = from[0..k].*;
        const z = from[n - k ..][0..k].*;
        to[0..k].* = a;
        to[n - k ..][0..k].* = z;
    }

    /// `fmt` printed into the frame; "…" when memory ran out.
    pub fn print(b: *Bytes, arena: std.mem.Allocator, comptime fmt: []const u8, args: anytype) []const u8 {
        if (b.left < 64) b.refill(arena, 64);
        if (std.fmt.bufPrint(b.next[0..b.left], fmt, args)) |out| {
            b.take(out.len);
            return out;
        } else |_| {}
        // Longer than what is left: counted, then printed into its room.
        const n = std.fmt.count(fmt, args);
        b.refill(arena, n);
        const out = std.fmt.bufPrint(b.next[0..b.left], fmt, args) catch return "…";
        b.take(out.len);
        return out;
    }

    fn take(b: *Bytes, n: usize) void {
        b.next += n;
        b.left -= n;
    }

    /// A new block of at least `n` bytes.
    fn refill(b: *Bytes, arena: std.mem.Allocator, n: usize) void {
        const size = @max(b.size, n);
        b.size = @min(2 * b.size, block);
        const mem = arena.alloc(u8, size) catch @panic("OOM");
        b.next = mem.ptr;
        b.left = size;
    }
};

test "texts copied and printed one after another, across blocks" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var b: Bytes = .{};
    var kept: std.ArrayList([]const u8) = .empty;
    defer kept.deinit(std.testing.allocator);
    for (0..3000) |i| {
        try kept.append(std.testing.allocator, b.print(a, "Row {d}", .{i}));
        try kept.append(std.testing.allocator, b.dupe(a, "a name"));
    }
    const long_arr: [40000]u8 = @splat('x');
    const long: []const u8 = &long_arr;
    const l = b.dupe(a, long);
    const p = b.print(a, "{s}{s}", .{ long, "!" });
    for (0..3000) |i| {
        var buf: [32]u8 = undefined;
        try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buf, "Row {d}", .{i}), kept.items[2 * i]);
        try std.testing.expectEqualStrings("a name", kept.items[2 * i + 1]);
    }
    try std.testing.expectEqualStrings(long, l);
    try std.testing.expectEqual(@as(usize, 40001), p.len);
    try std.testing.expectEqual(@as(u8, '!'), p[40000]);
    b.reset();
    try std.testing.expectEqualStrings("", b.dupe(a, ""));
    // Every short length, copied whole.
    const src = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGH";
    for (0..src.len + 1) |n| try std.testing.expectEqualStrings(src[0..n], b.dupe(a, src[0..n]));
}
