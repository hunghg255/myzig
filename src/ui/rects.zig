//! Each laid out box's place, by its id (`Context.rects`): the frame's
//! boxes, and a retained island's (`retained.zig`), kept from frame to
//! frame while nothing moves the island's boxes.
const std = @import("std");
const Rect = @import("types.zig").Rect;

const Map = std.AutoHashMapUnmanaged(u64, Rect);

pub const Rects = struct {
    frame: Map = .empty,
    /// The island's boxes, when it shows.
    island: Map = .empty,
    /// `island` holds the places the island's boxes have now.
    island_kept: bool = false,
    /// How far the island's boxes moved since `island` was filled: its
    /// places are this far from where it has them.
    shift: [2]f32 = .{ 0, 0 },

    pub fn get(r: *const Rects, id: u64) ?Rect {
        if (r.island.count() > 0) if (r.island.get(id)) |x| return .{ .x = x.x + r.shift[0], .y = x.y + r.shift[1], .w = x.w, .h = x.h };
        return r.frame.get(id);
    }

    /// Puts a box of the island.
    pub fn putIsland(r: *Rects, gpa: std.mem.Allocator, id: u64, rect: Rect) !void {
        try r.island.put(gpa, id, .{ .x = rect.x - r.shift[0], .y = rect.y - r.shift[1], .w = rect.w, .h = rect.h });
    }

    /// The island's box `id`, held, moved to `rect`.
    pub fn moveIslandBox(r: *Rects, id: u64, rect: Rect) void {
        if (r.island.getPtr(id)) |x| x.* = .{ .x = rect.x - r.shift[0], .y = rect.y - r.shift[1], .w = rect.w, .h = rect.h };
    }

    /// The island's boxes all moved by (dx, dy).
    pub fn moveIsland(r: *Rects, dx: f32, dy: f32) void {
        r.shift[0] += dx;
        r.shift[1] += dy;
    }

    pub fn contains(r: *const Rects, id: u64) bool {
        return r.get(id) != null;
    }

    /// Puts a box of the frame.
    pub fn put(r: *Rects, gpa: std.mem.Allocator, id: u64, rect: Rect) !void {
        try r.frame.put(gpa, id, rect);
    }

    /// Lets go of the frame's boxes; the island's are kept.
    pub fn clearRetainingCapacity(r: *Rects) void {
        r.frame.clearRetainingCapacity();
    }

    /// Lets go of the island's boxes.
    pub fn dropIsland(r: *Rects) void {
        r.island.clearRetainingCapacity();
        r.island_kept = false;
        r.shift = .{ 0, 0 };
    }

    /// The frame's boxes, not the island's.
    pub fn iterator(r: *const Rects) Map.Iterator {
        return r.frame.iterator();
    }

    pub fn deinit(r: *Rects, gpa: std.mem.Allocator) void {
        r.frame.deinit(gpa);
        r.island.deinit(gpa);
    }
};

test "an island's places are found before the frame's, and kept" {
    const gpa = std.testing.allocator;
    var r: Rects = .{};
    defer r.deinit(gpa);
    try r.put(gpa, 1, .{ .x = 1 });
    try r.island.put(gpa, 2, .{ .x = 2 });
    try r.island.put(gpa, 1, .{ .x = 3 });
    try std.testing.expectEqual(@as(f32, 3), r.get(1).?.x);
    r.clearRetainingCapacity();
    try std.testing.expectEqual(@as(f32, 2), r.get(2).?.x);
    try std.testing.expect(r.contains(1));
    r.moveIsland(0, 5);
    try std.testing.expectEqual(Rect{ .x = 2, .y = 5 }, r.get(2).?);
    try r.putIsland(gpa, 4, .{ .y = 7 });
    try std.testing.expectEqual(@as(f32, 7), r.get(4).?.y);
    try std.testing.expectEqual(@as(f32, 2), r.island.get(4).?.y);
    r.dropIsland();
    try std.testing.expect(!r.contains(1) and !r.contains(2));
}
