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

    pub fn get(r: *const Rects, id: u64) ?Rect {
        if (r.island.count() > 0) if (r.island.get(id)) |x| return x;
        return r.frame.get(id);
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
    r.dropIsland();
    try std.testing.expect(!r.contains(1) and !r.contains(2));
}
