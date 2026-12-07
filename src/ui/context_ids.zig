//! The ids of a frame's boxes: a box's id comes from its parent's and its
//! key, or, without one, its place among its parent's children, so that
//! the same box has the same id frame after frame.
const std = @import("std");
const Context = @import("context.zig").Context;

pub fn childId(c: *Context, key: ?[]const u8) u64 {
    const parent = &c.nodes.items[c.stack.items[c.stack.items.len - 1]];
    const k = key orelse c.next_key;
    c.next_key = null;
    defer c.next_key_int = null;
    if (k == null and c.next_key_int == null) {
        // By its place alone, as most boxes are: two numbers mixed, rather
        // than a hash's whole run, for thousands a frame.
        return mixId(parent.id, parent.child_count);
    }
    var h = std.hash.Wyhash.init(parent.id);
    if (k) |v| {
        h.update(v);
    } else {
        h.update("#");
        h.update(std.mem.asBytes(&c.next_key_int.?));
    }
    return h.final();
}

/// The id of child `place` of box `parent`: splitmix64's finalizer of
/// the two, apart from every keyed id, which Wyhash makes.
pub fn mixId(parent: u64, place: u32) u64 {
    var x = parent +% (@as(u64, place) +% 1) *% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

test "ids by place differ between places and parents, and keep" {
    var seen: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer seen.deinit(std.testing.allocator);
    var parent: u64 = 0x1234;
    for (0..200) |p| {
        for (0..200) |i| try seen.put(std.testing.allocator, mixId(parent, @intCast(i)), {});
        parent = mixId(parent, @intCast(p));
    }
    try std.testing.expectEqual(@as(u32, 200 * 200), seen.count());
    try std.testing.expectEqual(mixId(7, 3), mixId(7, 3));
}
