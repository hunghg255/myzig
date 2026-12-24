//! Device memory for the Vulkan renderer (`vk_mem.zig`), sub-allocated:
//! drivers cap the number of `vkAllocateMemory` calls (often 4096) and
//! want few, large ones, so a buffer or an image takes a range of a block.
//!
//! A block is `block_size` bytes of one memory type. Buffers and images
//! never share a block, which keeps `bufferImageGranularity` out of the
//! way: all buffers are linear and all images optimal, so two kinds never
//! sit side by side. Host blocks (those of buffers) stay mapped while
//! they live. They are coherent, so nothing is flushed and
//! `nonCoherentAtomSize` does not apply. A resource over `dedicated_above`
//! gets a block of its own, freed with it. An empty block is freed, but one
//! per pool stays for the next resource.
//!
//! `Ranges` is the bookkeeping of one block and needs no GPU.
const std = @import("std");
const vk = @import("vk_api.zig");

const t = vk.types;
const s = vk.structs;

/// The free space of one block: sorted, never touching ranges, so a freed
/// range is merged with the free ones beside it.
pub const Ranges = struct {
    pub const Range = struct { offset: u64, size: u64 };

    free: std.ArrayList(Range) = .empty,
    total: u64 = 0,
    /// Ranges handed out and not released yet. The free list never has
    /// more than `live + 1` entries, so room for that many is kept and
    /// `release` cannot fail.
    live: usize = 0,

    pub fn init(gpa: std.mem.Allocator, total: u64) !Ranges {
        var r: Ranges = .{ .total = total };
        try r.free.append(gpa, .{ .offset = 0, .size = total });
        return r;
    }

    pub fn deinit(r: *Ranges, gpa: std.mem.Allocator) void {
        r.free.deinit(gpa);
        r.* = .{};
    }

    /// The offset of `size` bytes at a multiple of `alignment` (a power of
    /// two), in the first free range that holds them; null when none does.
    pub fn alloc(r: *Ranges, gpa: std.mem.Allocator, size: u64, alignment: u64) !?u64 {
        const n = @max(size, 1);
        try r.free.ensureTotalCapacity(gpa, r.live + 2);
        for (r.free.items, 0..) |f, i| {
            const start = std.mem.alignForward(u64, f.offset, @max(alignment, 1));
            const end = start + n;
            if (end > f.offset + f.size) continue;
            const before = start - f.offset;
            const after = f.offset + f.size - end;
            if (before == 0 and after == 0) {
                _ = r.free.orderedRemove(i);
            } else if (before == 0) {
                r.free.items[i] = .{ .offset = end, .size = after };
            } else {
                r.free.items[i].size = before;
                if (after > 0) r.free.insertAssumeCapacity(i + 1, .{ .offset = end, .size = after });
            }
            r.live += 1;
            return start;
        }
        return null;
    }

    /// Gives back what `alloc` returned for the same `size`.
    pub fn release(r: *Ranges, offset: u64, size: u64) void {
        const n = @max(size, 1);
        const items = r.free.items;
        var at: usize = 0;
        while (at < items.len and items[at].offset < offset) at += 1;
        std.debug.assert(offset + n <= r.total);
        std.debug.assert(at == items.len or offset + n <= items[at].offset);
        std.debug.assert(at == 0 or items[at - 1].offset + items[at - 1].size <= offset);
        r.live -= 1;
        const joins_before = at > 0 and items[at - 1].offset + items[at - 1].size == offset;
        const joins_after = at < items.len and offset + n == items[at].offset;
        if (joins_before and joins_after) {
            items[at - 1].size += n + items[at].size;
            _ = r.free.orderedRemove(at);
        } else if (joins_before) {
            items[at - 1].size += n;
        } else if (joins_after) {
            items[at] = .{ .offset = offset, .size = n + items[at].size };
        } else {
            r.free.insertAssumeCapacity(at, .{ .offset = offset, .size = n });
        }
    }

    /// Nothing is handed out: the block can go.
    pub fn isEmpty(r: *const Ranges) bool {
        return r.live == 0;
    }

    /// Bytes handed out, padding included.
    pub fn used(r: *const Ranges) u64 {
        var free: u64 = 0;
        for (r.free.items) |f| free += f.size;
        return r.total - free;
    }
};

/// What a block serves: buffers (linear, in host memory, mapped) or images
/// (optimal tiling). Kinds have blocks apart.
pub const Kind = enum(u1) { buffer, image };

pub const block_size: u64 = 16 << 20;
/// A resource larger than this has a block of its own.
pub const dedicated_above: u64 = block_size / 4;

const max_types = 32;

/// The pool of a memory type and a kind, in `Heap.pools`.
pub fn poolIndex(type_index: u32, kind: Kind) usize {
    return @as(usize, type_index) * 2 + @backingInt(kind);
}

const Block = struct {
    memory: t.DeviceMemory,
    size: u64,
    /// The start of the block, for a mapped one.
    map: ?[*]u8,
    ranges: Ranges,
    pool: usize,
    dedicated: bool,
};

/// A resource's range of memory; empty (`block` null) until made.
pub const Allocation = struct {
    block: ?*Block = null,
    memory: t.DeviceMemory = .null_handle,
    offset: u64 = 0,
    size: u64 = 0,
    /// The range's first byte, for a buffer.
    map: ?[*]u8 = null,
};

pub const Heap = struct {
    gpa: std.mem.Allocator,
    d: vk.DeviceFns,
    device: t.Device,
    pools: [max_types * 2]std.ArrayList(*Block) = @splat(.empty),
    /// The `vkAllocateMemory` calls made, for tests.
    allocations: u32 = 0,

    pub fn create(gpa: std.mem.Allocator, d: vk.DeviceFns, device: t.Device) !*Heap {
        const h = try gpa.create(Heap);
        h.* = .{ .gpa = gpa, .d = d, .device = device };
        return h;
    }

    /// Frees every block, resources still in them included.
    pub fn destroy(h: *Heap) void {
        for (&h.pools) |*pool| {
            for (pool.items) |b| h.freeBlock(b);
            pool.deinit(h.gpa);
        }
        h.gpa.destroy(h);
    }

    /// Memory for `req` from memory type `type_index`.
    pub fn alloc(h: *Heap, req: t.MemoryRequirements, type_index: u32, kind: Kind) !Allocation {
        const pi = poolIndex(type_index, kind);
        const pool = &h.pools[pi];
        const big = req.size > dedicated_above;
        if (!big) for (pool.items) |b| {
            if (b.dedicated) continue;
            if (try b.ranges.alloc(h.gpa, req.size, req.alignment)) |off| return at(b, off, req.size);
        };
        const b = try h.newBlock(type_index, kind, if (big) req.size else block_size, big);
        errdefer h.drop(b);
        const off = (try b.ranges.alloc(h.gpa, req.size, req.alignment)) orelse return error.OutOfDeviceMemory;
        return at(b, off, req.size);
    }

    /// Gives `a`'s range back; its block goes when it is then empty (a
    /// pool's last stays).
    pub fn free(h: *Heap, a: *Allocation) void {
        if (a.block) |b| {
            b.ranges.release(a.offset, a.size);
            if (b.ranges.isEmpty() and (b.dedicated or h.pools[b.pool].items.len > 1)) h.drop(b);
        }
        a.* = .{};
    }

    fn at(b: *Block, offset: u64, size: u64) Allocation {
        return .{ .block = b, .memory = b.memory, .offset = offset, .size = size, .map = if (b.map) |m| m + @as(usize, @intCast(offset)) else null };
    }

    fn newBlock(h: *Heap, type_index: u32, kind: Kind, size: u64, dedicated: bool) !*Block {
        const pi = poolIndex(type_index, kind);
        try h.pools[pi].ensureUnusedCapacity(h.gpa, 1);
        const b = try h.gpa.create(Block);
        errdefer h.gpa.destroy(b);
        var ranges: Ranges = try .init(h.gpa, size);
        errdefer ranges.deinit(h.gpa);
        const info: s.MemoryAllocateInfo = .{ .allocation_size = size, .memory_type_index = type_index };
        var m: t.DeviceMemory = .null_handle;
        try vk.check(h.d.vkAllocateMemory(h.device, &info, null, &m));
        errdefer h.d.vkFreeMemory(h.device, m, null);
        h.allocations += 1;
        var map: ?[*]u8 = null;
        if (kind == .buffer) {
            var ptr: ?*anyopaque = null;
            try vk.check(h.d.vkMapMemory(h.device, m, 0, t.whole_size, 0, &ptr));
            map = @ptrCast(ptr orelse return error.MemoryMapFailed);
        }
        b.* = .{ .memory = m, .size = size, .map = map, .ranges = ranges, .pool = pi, .dedicated = dedicated };
        h.pools[pi].appendAssumeCapacity(b);
        return b;
    }

    /// Frees an empty block.
    fn drop(h: *Heap, b: *Block) void {
        const items = h.pools[b.pool].items;
        for (items, 0..) |x, i| if (x == b) {
            _ = h.pools[b.pool].swapRemove(i);
            break;
        };
        h.freeBlock(b);
    }

    fn freeBlock(h: *Heap, b: *Block) void {
        h.d.vkFreeMemory(h.device, b.memory, null);
        b.ranges.deinit(h.gpa);
        h.gpa.destroy(b);
    }
};

const testing = std.testing;

test "Ranges hands out aligned ranges that do not overlap" {
    var r: Ranges = try .init(testing.allocator, 1024);
    defer r.deinit(testing.allocator);
    const a = (try r.alloc(testing.allocator, 10, 1)).?;
    const b = (try r.alloc(testing.allocator, 100, 64)).?;
    const c = (try r.alloc(testing.allocator, 1, 256)).?;
    try testing.expectEqual(@as(u64, 0), a);
    try testing.expectEqual(@as(u64, 64), b);
    try testing.expectEqual(@as(u64, 256), c);
    try testing.expectEqual(@as(u64, 111), r.used());
    // The gap before an aligned range is still free.
    try testing.expectEqual(@as(?u64, 10), try r.alloc(testing.allocator, 54, 2));
    try testing.expectEqual(@as(?u64, 164), try r.alloc(testing.allocator, 8, 4));
}

test "Ranges reuses what was released, and merges neighbors" {
    var r: Ranges = try .init(testing.allocator, 256);
    defer r.deinit(testing.allocator);
    const a = (try r.alloc(testing.allocator, 64, 1)).?;
    const b = (try r.alloc(testing.allocator, 64, 1)).?;
    const c = (try r.alloc(testing.allocator, 64, 1)).?;
    const d = (try r.alloc(testing.allocator, 64, 1)).?;
    try testing.expectEqual(@as(?u64, null), try r.alloc(testing.allocator, 1, 1));
    r.release(b, 64);
    // A hole of 64 holds no 65.
    try testing.expectEqual(@as(?u64, null), try r.alloc(testing.allocator, 65, 1));
    r.release(d, 64);
    r.release(c, 64);
    try testing.expectEqual(@as(usize, 1), r.free.items.len);
    // b, c and d are one range now.
    try testing.expectEqual(@as(?u64, b), try r.alloc(testing.allocator, 192, 1));
    r.release(b, 192);
    r.release(a, 64);
    try testing.expect(r.isEmpty());
    try testing.expectEqual(@as(usize, 1), r.free.items.len);
    try testing.expectEqual(@as(u64, 256), r.free.items[0].size);
}

test "Ranges merges in any release order" {
    const orders = [_][4]usize{ .{ 0, 1, 2, 3 }, .{ 3, 2, 1, 0 }, .{ 1, 3, 0, 2 }, .{ 2, 0, 3, 1 } };
    for (orders) |order| {
        var r: Ranges = try .init(testing.allocator, 400);
        defer r.deinit(testing.allocator);
        var offsets: [4]u64 = undefined;
        for (&offsets) |*o| o.* = (try r.alloc(testing.allocator, 100, 1)).?;
        for (order) |i| r.release(offsets[i], 100);
        try testing.expect(r.isEmpty());
        try testing.expectEqual(@as(usize, 1), r.free.items.len);
        try testing.expectEqual(@as(?u64, 0), try r.alloc(testing.allocator, 400, 1));
    }
}

test "Ranges stays correct against a model under random use" {
    var prng: std.Random.DefaultPrng = .init(7);
    const rand = prng.random();
    var r: Ranges = try .init(testing.allocator, 4096);
    defer r.deinit(testing.allocator);
    const Live = struct { offset: u64, size: u64 };
    var live: std.ArrayList(Live) = .empty;
    defer live.deinit(testing.allocator);
    for (0..2000) |_| {
        if (live.items.len > 0 and rand.boolean()) {
            const x = live.swapRemove(rand.uintLessThan(usize, live.items.len));
            r.release(x.offset, x.size);
        } else {
            const size = rand.intRangeAtMost(u64, 1, 200);
            const alignment = @as(u64, 1) << rand.uintLessThan(u6, 7);
            if (try r.alloc(testing.allocator, size, alignment)) |off| {
                try testing.expectEqual(@as(u64, 0), off % alignment);
                try testing.expect(off + size <= 4096);
                for (live.items) |x| try testing.expect(off + size <= x.offset or x.offset + x.size <= off);
                try live.append(testing.allocator, .{ .offset = off, .size = size });
            }
        }
        var sum: u64 = 0;
        for (live.items) |x| sum += x.size;
        try testing.expectEqual(sum, r.used());
        try testing.expectEqual(live.items.len, r.live);
    }
    while (live.pop()) |x| r.release(x.offset, x.size);
    try testing.expectEqual(@as(u64, 0), r.used());
    try testing.expectEqual(@as(usize, 1), r.free.items.len);
}

test "buffers and images have pools apart in every memory type" {
    var seen: [max_types * 2]bool = @splat(false);
    for (0..max_types) |i| for ([_]Kind{ .buffer, .image }) |k| {
        const pi = poolIndex(@intCast(i), k);
        try testing.expect(!seen[pi]);
        seen[pi] = true;
    };
    try testing.expect(poolIndex(3, .buffer) != poolIndex(3, .image));
    try testing.expect(dedicated_above < block_size);
}
