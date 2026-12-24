//! What a frame allocates, by phase, for `MYZIG_FRAME_LOG` (`frame_log.zig`):
//! while a logged frame runs, the context's and the text system's
//! allocators are wrapped in one that counts what passes through it and
//! hands everything to the allocator it wraps. Only builds with the frame
//! log have it (the inspector's), and only frames logged go through it.
//!
//! A frame's arena is not counted here: its blocks come from its own
//! allocator, kept from frame to frame (`arena_bytes` in the log).
const std = @import("std");
const Alignment = std.mem.Alignment;

/// Allocations and the bytes they asked for (a growing resize counts as
/// one, for the bytes it adds). As wide as a pointer, which every CPU
/// counts atomically: over 4 GB on 32 bits it wraps, as does `since`.
pub const Count = struct {
    n: usize = 0,
    bytes: usize = 0,

    pub fn since(now: Count, before: Count) Count {
        return .{ .n = now.n -% before.n, .bytes = now.bytes -% before.bytes };
    }
};

/// Every wrapped allocator adds to these: frames run on the main thread,
/// but a raster thread may allocate through an allocator a frame kept.
var n_total: std.atomic.Value(usize) = .init(0);
var bytes_total: std.atomic.Value(usize) = .init(0);

pub fn total() Count {
    return .{ .n = n_total.load(.monotonic), .bytes = bytes_total.load(.monotonic) };
}

fn add(bytes: usize) void {
    _ = n_total.fetchAdd(1, .monotonic);
    _ = bytes_total.fetchAdd(bytes, .monotonic);
}

/// An allocator that counts what it gives, in front of `parent`.
pub const Counting = struct {
    parent: std.mem.Allocator,

    pub fn allocator(self: *Counting) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: std.mem.Allocator.VTable = .{ .alloc = alloc, .resize = resize, .remap = remap, .free = free };

    fn alloc(ctx: *anyopaque, len: usize, a: Alignment, ra: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        add(len);
        return self.parent.rawAlloc(len, a, ra);
    }

    fn resize(ctx: *anyopaque, memory: []u8, a: Alignment, new_len: usize, ra: usize) bool {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        const ok = self.parent.rawResize(memory, a, new_len, ra);
        if (ok and new_len > memory.len) add(new_len - memory.len);
        return ok;
    }

    fn remap(ctx: *anyopaque, memory: []u8, a: Alignment, new_len: usize, ra: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        const p = self.parent.rawRemap(memory, a, new_len, ra);
        if (p != null and new_len > memory.len) add(new_len - memory.len);
        return p;
    }

    fn free(ctx: *anyopaque, memory: []u8, a: Alignment, ra: usize) void {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        self.parent.rawFree(memory, a, ra);
    }
};

/// The counting allocator in front of `parent`, made once per allocator
/// and never freed: what a logged frame keeps (a cache's list) may keep
/// allocating through it after the frame.
pub fn wrap(parent: std.mem.Allocator) std.mem.Allocator {
    if (parent.vtable == &Counting.vtable) return parent;
    const key = Key{ .ptr = parent.ptr, .vtable = parent.vtable };
    const gop = wrappers.getOrPut(std.heap.page_allocator, key) catch return parent;
    if (!gop.found_existing) {
        const w = std.heap.page_allocator.create(Counting) catch {
            _ = wrappers.remove(key);
            return parent;
        };
        w.* = .{ .parent = parent };
        gop.value_ptr.* = w;
    }
    return gop.value_ptr.*.allocator();
}

/// `a` itself, unwrapped if `wrap` made it.
pub fn unwrap(a: std.mem.Allocator) std.mem.Allocator {
    if (a.vtable != &Counting.vtable) return a;
    const w: *Counting = @ptrCast(@alignCast(a.ptr));
    return w.parent;
}

const Key = struct { ptr: *anyopaque, vtable: *const std.mem.Allocator.VTable };
var wrappers: std.AutoHashMapUnmanaged(Key, *Counting) = .empty;

test "a counting allocator counts allocations and the bytes they grow by" {
    const before = total();
    const a = wrap(std.testing.allocator);
    try std.testing.expect(wrap(a).vtable == a.vtable);
    try std.testing.expect(unwrap(a).vtable == std.testing.allocator.vtable);
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.ensureTotalCapacityPrecise(a, 10);
    const c = total().since(before);
    try std.testing.expectEqual(@as(u64, 1), c.n);
    try std.testing.expectEqual(@as(u64, 10), c.bytes);
    const p = try a.alloc(u32, 4);
    a.free(p);
    try std.testing.expectEqual(@as(u64, 2), total().since(before).n);
    try std.testing.expectEqual(@as(u64, 26), total().since(before).bytes);
}
