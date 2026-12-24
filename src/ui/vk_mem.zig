//! The Vulkan renderer's memory (`vk.zig`): buffers and images with the
//! memory bound to them, image barriers, uploads through a staging buffer
//! and one-shot command buffers. Their memory is a range of a block
//! (`vk_alloc.zig`). Host buffers are host-visible and coherent (Vulkan
//! promises such a type), mapped while they live, so nothing is flushed by
//! hand.
const std = @import("std");
const vk = @import("vk_api.zig");
const alloc = @import("vk_alloc.zig");

const t = vk.types;
const s = vk.structs;
const p = vk.pipeline;

/// The device and what the helpers here need of it.
pub const Ctx = struct {
    d: vk.DeviceFns,
    device: t.Device,
    queue: t.Queue,
    mem: s.PhysicalDeviceMemoryProperties,
    /// Where buffers and images live (`vk_alloc.zig`).
    heap: *alloc.Heap,
    /// One command buffer and its fence, reused by every submission: the
    /// renderer waits for each before recording the next. The pool is
    /// reset as a whole, which resets the buffer.
    pool: t.CommandPool = .null_handle,
    cb: t.CommandBuffer = .null_handle,
    fence: t.Fence = .null_handle,
    /// What pipelines are made with (`vk_cache.zig`), or none.
    pipeline_cache: t.PipelineCache = .null_handle,

    /// Resets and begins the command buffer.
    pub fn begin(c: *const Ctx) !void {
        try vk.check(c.d.vkResetCommandPool(c.device, c.pool, 0));
        const info: s.CommandBufferBeginInfo = .{ .flags = t.CommandBufferUsageFlags.one_time_submit };
        try vk.check(c.d.vkBeginCommandBuffer(c.cb, &info));
    }

    /// Ends the command buffer, submits it and waits until it has run.
    pub fn finish(c: *const Ctx) !void {
        try vk.check(c.d.vkEndCommandBuffer(c.cb));
        try vk.check(c.d.vkResetFences(c.device, 1, @ptrCast(&c.fence)));
        const submit: s.SubmitInfo = .{ .command_buffer_count = 1, .command_buffers = @ptrCast(&c.cb) };
        try vk.check(c.d.vkQueueSubmit(c.queue, 1, @ptrCast(&submit), c.fence));
        try vk.check(c.d.vkWaitForFences(c.device, 1, @ptrCast(&c.fence), 1, std.math.maxInt(u64)));
    }
};

/// The first memory type among `bits` with all of `want`.
pub fn memoryType(mem: *const s.PhysicalDeviceMemoryProperties, bits: u32, want: t.Flags) ?u32 {
    for (0..mem.memory_type_count) |i| {
        const ok = bits & (@as(u32, 1) << @intCast(i)) != 0;
        if (ok and mem.memory_types[i].property_flags & want == want) return @intCast(i);
    }
    return null;
}

/// Memory for `req` of the first of `wants` the device has, a range of a
/// block (`vk_alloc.zig`).
fn allocate(c: *const Ctx, req: t.MemoryRequirements, wants: []const t.Flags, kind: alloc.Kind) !alloc.Allocation {
    const index = for (wants) |w| {
        if (memoryType(&c.mem, req.memory_type_bits, w)) |i| break i;
    } else return error.NoMemoryType;
    return c.heap.alloc(req, index, kind);
}

const host = t.MemoryPropertyFlags.host_visible | t.MemoryPropertyFlags.host_coherent;

/// A buffer in host memory, mapped: instances, rows and uploads on their
/// way to the GPU, pixels on their way back.
pub const Buffer = struct {
    buffer: t.Buffer = .null_handle,
    memory: alloc.Allocation = .{},
    size: usize = 0,
    /// The buffer's first byte.
    map: [*]u8 = undefined,

    /// `size` bytes for `usage`; `cached` prefers memory the CPU reads fast.
    pub fn init(c: *const Ctx, size: usize, usage: t.Flags, cached: bool) !Buffer {
        var b: Buffer = .{ .size = size };
        errdefer b.deinit(c);
        const info: s.BufferCreateInfo = .{ .size = size, .usage = usage };
        try vk.check(c.d.vkCreateBuffer(c.device, &info, null, &b.buffer));
        var req: t.MemoryRequirements = undefined;
        c.d.vkGetBufferMemoryRequirements(c.device, b.buffer, &req);
        const wants: []const t.Flags = if (cached) &.{ host | t.MemoryPropertyFlags.host_cached, host } else &.{host};
        b.memory = try allocate(c, req, wants, .buffer);
        try vk.check(c.d.vkBindBufferMemory(c.device, b.buffer, b.memory.memory, b.memory.offset));
        b.map = b.memory.map orelse return error.MemoryMapFailed;
        return b;
    }

    pub fn deinit(b: *Buffer, c: *const Ctx) void {
        if (b.buffer != .null_handle) c.d.vkDestroyBuffer(c.device, b.buffer, null);
        c.heap.free(&b.memory);
        b.* = .{};
    }

    /// At least `size` bytes, made anew (larger, by half again) when it is
    /// smaller: nothing may be using it.
    pub fn reserve(b: *Buffer, c: *const Ctx, size: usize, usage: t.Flags, cached: bool, least: usize) !void {
        if (b.buffer != .null_handle and b.size >= size) return;
        const want = @max(size * 3 / 2, least);
        b.deinit(c);
        b.* = try Buffer.init(c, want, usage, cached);
    }
};

/// A 2D image in device memory with a view of its color.
pub const Image = struct {
    image: t.Image = .null_handle,
    memory: alloc.Allocation = .{},
    view: t.ImageView = .null_handle,
    w: u32 = 0,
    h: u32 = 0,

    pub fn init(c: *const Ctx, w: u32, h: u32, format: t.Format, usage: t.Flags) !Image {
        var im: Image = .{ .w = w, .h = h };
        errdefer im.deinit(c);
        const info: s.ImageCreateInfo = .{ .format = format, .extent = .{ .width = w, .height = h, .depth = 1 }, .usage = usage };
        try vk.check(c.d.vkCreateImage(c.device, &info, null, &im.image));
        var req: t.MemoryRequirements = undefined;
        c.d.vkGetImageMemoryRequirements(c.device, im.image, &req);
        im.memory = try allocate(c, req, &.{ t.MemoryPropertyFlags.device_local, 0 }, .image);
        try vk.check(c.d.vkBindImageMemory(c.device, im.image, im.memory.memory, im.memory.offset));
        const view: s.ImageViewCreateInfo = .{ .image = im.image, .format = format, .subresource_range = color_range };
        try vk.check(c.d.vkCreateImageView(c.device, &view, null, &im.view));
        return im;
    }

    pub fn deinit(im: *Image, c: *const Ctx) void {
        if (im.view != .null_handle) c.d.vkDestroyImageView(c.device, im.view, null);
        if (im.image != .null_handle) c.d.vkDestroyImage(c.device, im.image, null);
        c.heap.free(&im.memory);
        im.* = .{};
    }
};

pub const color_range: t.ImageSubresourceRange = .{ .aspect_mask = t.ImageAspectFlags.color, .base_mip_level = 0, .level_count = 1, .base_array_layer = 0, .layer_count = 1 };
const color_layers: t.ImageSubresourceLayers = .{ .aspect_mask = t.ImageAspectFlags.color, .mip_level = 0, .base_array_layer = 0, .layer_count = 1 };

/// A layout and what reads or writes the image in it: one end of a barrier.
pub const Use = struct {
    layout: t.ImageLayout,
    access: t.Flags,
    stages: t.Flags,

    const S = t.PipelineStageFlags;
    const A = t.AccessFlags;
    pub const none: Use = .{ .layout = .undefined, .access = 0, .stages = S.top_of_pipe };
    pub const copy_to: Use = .{ .layout = .transfer_dst_optimal, .access = A.transfer_write, .stages = S.transfer };
    pub const copy_from: Use = .{ .layout = .transfer_src_optimal, .access = A.transfer_read, .stages = S.transfer };
    /// Sampled by both stages (`rows` is read by the vertex shader too).
    pub const sampled: Use = .{ .layout = .shader_read_only_optimal, .access = A.shader_read, .stages = S.vertex_shader | S.fragment_shader };
    pub const target: Use = .{ .layout = .color_attachment_optimal, .access = A.color_attachment_read | A.color_attachment_write, .stages = S.color_attachment_output };
};

/// Records a barrier moving `image` from one use to another.
pub fn barrier(c: *const Ctx, image: t.Image, from: Use, to: Use) void {
    const b: p.ImageMemoryBarrier = .{
        .src_access_mask = from.access,
        .dst_access_mask = to.access,
        .old_layout = from.layout,
        .new_layout = to.layout,
        .image = image,
        .subresource_range = color_range,
    };
    c.d.vkCmdPipelineBarrier(c.cb, from.stages, to.stages, 0, 0, null, 0, null, 1, @ptrCast(&b));
}

/// Records a copy of `w` × `h` texels, tightly packed at `offset` in
/// `from`, to (`x`, `y`) of `to` (in `transfer_dst_optimal`).
pub fn copyToImage(c: *const Ctx, from: t.Buffer, offset: usize, to: t.Image, x: u32, y: u32, w: u32, h: u32) void {
    const region: t.BufferImageCopy = .{
        .buffer_offset = offset,
        .buffer_row_length = 0,
        .buffer_image_height = 0,
        .image_subresource = color_layers,
        .image_offset = .{ .x = @intCast(x), .y = @intCast(y), .z = 0 },
        .image_extent = .{ .width = w, .height = h, .depth = 1 },
    };
    c.d.vkCmdCopyBufferToImage(c.cb, from, to, .transfer_dst_optimal, 1, @ptrCast(&region));
}

/// Records a copy of `area` of `from` (in `transfer_src_optimal`) into
/// `to`, rows from the top, tightly packed.
pub fn copyFromImage(c: *const Ctx, from: Image, area: t.Rect2D, to: t.Buffer) void {
    const region: t.BufferImageCopy = .{
        .buffer_offset = 0,
        .buffer_row_length = 0,
        .buffer_image_height = 0,
        .image_subresource = color_layers,
        .image_offset = .{ .x = area.offset.x, .y = area.offset.y, .z = 0 },
        .image_extent = .{ .width = area.extent.width, .height = area.extent.height, .depth = 1 },
    };
    c.d.vkCmdCopyImageToBuffer(c.cb, from.image, .transfer_src_optimal, to, 1, @ptrCast(&region));
}

/// Fills the new image `im` with `bytes` (`texel` bytes a texel), through
/// `staging`, leaves it sampled, and waits until it is done.
pub fn fill(c: *const Ctx, staging: *Buffer, im: Image, bytes: []const u8, texel: usize) !void {
    const all = bytes[0 .. @as(usize, im.w) * im.h * texel];
    try staging.reserve(c, all.len, t.BufferUsageFlags.transfer_src, false, 64 * 1024);
    @memcpy(staging.map[0..all.len], all);
    try c.begin();
    barrier(c, im.image, Use.none, Use.copy_to);
    copyToImage(c, staging.buffer, 0, im.image, 0, 0, im.w, im.h);
    barrier(c, im.image, Use.copy_to, Use.sampled);
    try c.finish();
}

/// Rows of an atlas on their way to its image: copied to host memory as
/// they change, and sent with the next frame's commands (`record`) rather
/// than with a submission of their own to wait for.
pub const Rows = struct {
    staging: Buffer = .{},
    /// The rows waiting, [y0, y1); none when empty.
    y0: u32 = 0,
    y1: u32 = 0,

    /// Has rows [y0, y1) of `bytes` (the atlas, `row` bytes a row) wait,
    /// with those that wait already.
    pub fn add(r: *Rows, c: *const Ctx, bytes: []const u8, row: usize, y0: u32, y1: u32) !void {
        if (y1 <= y0) return;
        const waits = r.y1 > r.y0;
        const from = if (waits) @min(r.y0, y0) else y0;
        const to = if (waits) @max(r.y1, y1) else y1;
        const part = bytes[@as(usize, from) * row .. @as(usize, to) * row];
        try r.staging.reserve(c, part.len, t.BufferUsageFlags.transfer_src, false, 64 * 1024);
        @memcpy(r.staging.map[0..part.len], part);
        r.y0 = from;
        r.y1 = to;
    }

    /// Records the copy of the rows that wait into `im`, sampled before
    /// and after.
    pub fn record(r: *Rows, c: *const Ctx, im: Image) void {
        if (r.y1 <= r.y0) return;
        barrier(c, im.image, Use.sampled, Use.copy_to);
        copyToImage(c, r.staging.buffer, 0, im.image, 0, r.y0, im.w, r.y1 - r.y0);
        barrier(c, im.image, Use.copy_to, Use.sampled);
        r.drop();
    }

    /// Forgets the rows that wait: the image was replaced whole.
    pub fn drop(r: *Rows) void {
        r.y0 = 0;
        r.y1 = 0;
    }
};

/// Clears `im` to zeros and leaves it in `to`'s layout, recorded.
pub fn clearImage(c: *const Ctx, im: Image, to: Use) void {
    barrier(c, im.image, Use.none, Use.copy_to);
    const zero: t.ClearColorValue = .{ .float32 = .{ 0, 0, 0, 0 } };
    c.d.vkCmdClearColorImage(c.cb, im.image, .transfer_dst_optimal, &zero, 1, @ptrCast(&color_range));
    barrier(c, im.image, Use.copy_to, to);
}
