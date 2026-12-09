//! Each laid out box's place, by its id (`Context.rects`): the frame's
//! boxes, and a retained island's (`retained.zig`), kept from frame to
//! frame while nothing moves the island's boxes.
const std = @import("std");
const Rect = @import("types.zig").Rect;

const Map = std.AutoHashMapUnmanaged(u64, Rect);

/// An island box's place, by its index from the island's first box
/// (the island may move in the tree as a block), while it has one.
const Slot = struct { rect: Rect = .{}, on: bool = false };

pub const Rects = struct {
    frame: Map = .empty,
    /// The island's boxes, when it shows: their indices (from its first)
    /// by their ids, and their places by their indices. A box moved writes its place
    /// without looking its id up.
    island: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    slots: std.ArrayList(Slot) = .empty,
    /// `island` holds the places the island's boxes have now.
    island_kept: bool = false,
    /// How far the island's boxes moved since `island` was filled: its
    /// places are this far from where it has them.
    shift: [2]f32 = .{ 0, 0 },

    pub fn get(r: *const Rects, id: u64) ?Rect {
        if (r.island.count() > 0) if (r.island.get(id)) |i| if (i < r.slots.items.len and r.slots.items[i].on) {
            const x = r.slots.items[i].rect;
            return .{ .x = x.x + r.shift[0], .y = x.y + r.shift[1], .w = x.w, .h = x.h };
        };
        return r.frame.get(id);
    }

    /// Puts the island's box `index` (from its first), of id `id`.
    pub fn putIsland(r: *Rects, gpa: std.mem.Allocator, id: u64, index: u32, rect: Rect) !void {
        if (index >= r.slots.items.len) try r.slots.appendNTimes(gpa, .{}, index + 1 - r.slots.items.len);
        try r.island.put(gpa, id, index);
        r.slots.items[index] = .{ .rect = .{ .x = rect.x - r.shift[0], .y = rect.y - r.shift[1], .w = rect.w, .h = rect.h }, .on = true };
    }

    /// The island's box `index` (from its first), held, moved to `rect`.
    pub fn moveIslandBox(r: *Rects, index: u32, rect: Rect) void {
        if (index >= r.slots.items.len) return;
        const x = &r.slots.items[index];
        if (x.on) x.rect = .{ .x = rect.x - r.shift[0], .y = rect.y - r.shift[1], .w = rect.w, .h = rect.h };
    }

    /// Takes the island's box `index` (from its first), of id `id`, out:
    /// it has no place.
    pub fn offIsland(r: *Rects, id: u64, index: u32) void {
        _ = r.island.remove(id);
        if (index < r.slots.items.len) r.slots.items[index].on = false;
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
        r.slots.clearRetainingCapacity();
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
        r.slots.deinit(gpa);
    }
};

test "an island's places are found before the frame's, and kept" {
    const gpa = std.testing.allocator;
    var r: Rects = .{};
    defer r.deinit(gpa);
    try r.put(gpa, 1, .{ .x = 1 });
    try r.putIsland(gpa, 2, 5, .{ .x = 2 });
    try r.putIsland(gpa, 1, 6, .{ .x = 3 });
    try std.testing.expectEqual(@as(f32, 3), r.get(1).?.x);
    r.clearRetainingCapacity();
    try std.testing.expectEqual(@as(f32, 2), r.get(2).?.x);
    try std.testing.expect(r.contains(1));
    r.moveIsland(0, 5);
    try std.testing.expectEqual(Rect{ .x = 2, .y = 5 }, r.get(2).?);
    try r.putIsland(gpa, 4, 9, .{ .y = 7 });
    try std.testing.expectEqual(@as(f32, 7), r.get(4).?.y);
    try std.testing.expectEqual(@as(f32, 2), r.slots.items[9].rect.y);
    r.moveIslandBox(9, .{ .x = 1, .y = 8 });
    try std.testing.expectEqual(Rect{ .x = 1, .y = 8 }, r.get(4).?);
    r.offIsland(4, 9);
    try std.testing.expect(!r.contains(4));
    r.moveIslandBox(9, .{ .y = 1 });
    try std.testing.expect(!r.contains(4));
    r.dropIsland();
    try std.testing.expect(!r.contains(1) and !r.contains(2));
}
