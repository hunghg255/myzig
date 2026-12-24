//! The Vulkan renderer: the OpenGL renderer's API (`gl.zig`) and pixels,
//! drawn with `vk.glsl`'s pipeline (one instanced draw a frame, the
//! instances of `gpu.zig`) into targets read back. Vulkan is loaded at run
//! time (`vk_api.zig`) on Linux and Windows; elsewhere, and where there is
//! no driver or device, `init` fails with `error.Unsupported`. Offscreen
//! only for now (`rfc/vulkan.md`, phase 1): nothing but tests reference it.
//!
//! Every draw is recorded into one command buffer, submitted and waited
//! on with a fence, so nothing is in flight between calls: buffers and
//! images are replaced freely.
const std = @import("std");
const vk = @import("vk_api.zig");
const mem = @import("vk_mem.zig");
const alloc = @import("vk_alloc.zig");
const setup = @import("vk_setup.zig");
const gpu = @import("gpu.zig");
const types = @import("types.zig");
const raster = @import("raster.zig");
const images_mod = @import("images.zig");
const damage = @import("damage.zig");
const fx_mod = @import("vk_fx.zig");
const cache_mod = @import("vk_cache.zig");

pub const Instance = gpu.Instance;
pub const Pixels = gpu.Pixels;

const t = vk.types;
const s = vk.structs;
const p = vk.pipeline;
const Use = mem.Use;
const U = t.ImageUsageFlags;

pub const Renderer = struct {
    gpa: std.mem.Allocator = std.heap.page_allocator,
    dev: setup.Device = .{},
    ctx: mem.Ctx = undefined,
    pipe: setup.Pipeline = .{},
    sampler: t.Sampler = .null_handle,
    desc_pool: t.DescriptorPool = .null_handle,
    set: t.DescriptorSet = .null_handle,
    /// Whether an image the descriptor set points at was replaced.
    set_stale: bool = true,
    /// The glyph atlas (R8) and the image atlas (BGRA bytes in RGBA8), as
    /// uploaded; 1 × 1 and clear until the first sync.
    atlas: mem.Image = .{},
    atlas_size: u32 = 0,
    atlas_generation: u64 = std.math.maxInt(u64),
    images: mem.Image = .{},
    images_side: u32 = 0,
    images_generation: u64 = std.math.maxInt(u64),
    /// The frame's rows (`gpu.Frame`), 1024 a texture row, RGBA floats.
    rows: mem.Image = .{},
    rows_staging: mem.Buffer = .{},
    /// The instances (a vertex buffer in host memory), grown as needed.
    instances: mem.Buffer = .{},
    /// The atlases' rows that changed, sent with the next frame.
    atlas_rows: mem.Rows = .{},
    images_rows: mem.Rows = .{},
    /// Frames read back.
    readback: mem.Buffer = .{},
    /// The target `drawOffscreen` draws into, kept while its size is asked.
    offscreen: ?Target = null,
    /// A frame's instances with its large shadows with continuous corners
    /// cut into pieces (`gpu_corners.zig`).
    pieces: std.ArrayList(Instance) = .empty,
    /// The frame being drawn (`prepare`): its instances and rows.
    frame: gpu.Frame = .{ .instances = &.{} },
    /// The passes of effects and blurred layers, made when first needed.
    fx: fx_mod.Passes = .{},
    /// The file the pipeline cache is kept in (`Options.pipeline_cache`).
    cache_path: ?[]u8 = null,

    pub const Options = struct {
        /// A file to keep the pipeline cache in between runs
        /// (`vk_cache.zig`), in the app's cache directory; null keeps
        /// none, and the driver compiles the shaders every run.
        pipeline_cache: ?[]const u8 = null,
    };

    /// A renderer on the first Vulkan device, or `error.Unsupported` where
    /// there is none (macOS, the web, no loader or driver): the caller
    /// draws otherwise then.
    pub fn init(gpa: std.mem.Allocator) !Renderer {
        return initWith(gpa, .{});
    }

    pub fn initWith(gpa: std.mem.Allocator, opts: Options) !Renderer {
        if (!vk.supported) return error.Unsupported;
        var self: Renderer = .{ .gpa = gpa };
        self.dev = try setup.Device.init(gpa);
        const heap = alloc.Heap.create(gpa, self.dev.d, self.dev.device) catch |e| {
            self.dev.deinit();
            return e;
        };
        self.ctx = .{ .d = self.dev.d, .device = self.dev.device, .queue = self.dev.queue, .mem = self.dev.mem, .heap = heap };
        errdefer self.deinit();
        const d = &self.ctx.d;
        const device = self.dev.device;
        const pool_info: s.CommandPoolCreateInfo = .{ .queue_family_index = self.dev.family };
        try vk.check(d.vkCreateCommandPool(device, &pool_info, null, &self.ctx.pool));
        const cb_info: s.CommandBufferAllocateInfo = .{ .command_pool = self.ctx.pool, .command_buffer_count = 1 };
        try vk.check(d.vkAllocateCommandBuffers(device, &cb_info, @ptrCast(&self.ctx.cb)));
        try vk.check(d.vkCreateFence(device, &.{}, null, &self.ctx.fence));
        if (opts.pipeline_cache) |path| self.cache_path = try gpa.dupe(u8, path);
        self.ctx.pipeline_cache = cache_mod.create(gpa, d, device, &self.dev.props, opts.pipeline_cache);
        self.pipe = try setup.Pipeline.init(d, device, self.ctx.pipeline_cache);
        // Sampled by texel: nearest, clamped (the shaders filter by hand).
        try vk.check(d.vkCreateSampler(device, &.{}, null, &self.sampler));
        const size: s.DescriptorPoolSize = .{ .descriptor_type = .combined_image_sampler, .descriptor_count = 3 };
        const dp_info: s.DescriptorPoolCreateInfo = .{ .max_sets = 1, .pool_size_count = 1, .pool_sizes = @ptrCast(&size) };
        try vk.check(d.vkCreateDescriptorPool(device, &dp_info, null, &self.desc_pool));
        const set_info: s.DescriptorSetAllocateInfo = .{ .descriptor_pool = self.desc_pool, .descriptor_set_count = 1, .set_layouts = @ptrCast(&self.pipe.set_layout) };
        try vk.check(d.vkAllocateDescriptorSets(device, &set_info, @ptrCast(&self.set)));
        // Every binding points at an image from the start, cleared.
        self.atlas = try mem.Image.init(&self.ctx, 1, 1, .r8_unorm, U.sampled | U.transfer_dst);
        self.images = try mem.Image.init(&self.ctx, 1, 1, .r8g8b8a8_unorm, U.sampled | U.transfer_dst);
        self.rows = try mem.Image.init(&self.ctx, 1024, 1, .r32g32b32a32_sfloat, U.sampled | U.transfer_dst);
        try self.ctx.begin();
        for ([_]mem.Image{ self.atlas, self.images, self.rows }) |im| mem.clearImage(&self.ctx, im, Use.sampled);
        try self.ctx.finish();
        return self;
    }

    pub fn deinit(self: *Renderer) void {
        if (self.dev.device == .null_handle) return;
        const c = &self.ctx;
        const d = &c.d;
        const device = self.dev.device;
        _ = d.vkDeviceWaitIdle(device);
        if (self.offscreen) |*o| self.freeTarget(o);
        self.fx.deinit(c);
        self.pieces.deinit(self.gpa);
        for ([_]*mem.Image{ &self.atlas, &self.images, &self.rows }) |im| im.deinit(c);
        for ([_]*mem.Buffer{ &self.rows_staging, &self.instances, &self.atlas_rows.staging, &self.images_rows.staging, &self.readback }) |b| b.deinit(c);
        if (self.desc_pool != .null_handle) d.vkDestroyDescriptorPool(device, self.desc_pool, null);
        if (self.sampler != .null_handle) d.vkDestroySampler(device, self.sampler, null);
        self.pipe.deinit(d, device);
        if (c.pipeline_cache != .null_handle) {
            if (self.cache_path) |path| cache_mod.save(self.gpa, d, device, c.pipeline_cache, path) catch |e| warn("pipeline cache", e);
            d.vkDestroyPipelineCache(device, c.pipeline_cache, null);
        }
        if (self.cache_path) |path| self.gpa.free(path);
        if (c.fence != .null_handle) d.vkDestroyFence(device, c.fence, null);
        if (c.pool != .null_handle) d.vkDestroyCommandPool(device, c.pool, null);
        c.heap.destroy();
        self.dev.deinit();
        self.* = .{};
    }

    /// The device's name ("llvmpipe (LLVM ...)" for Mesa's lavapipe).
    pub fn name(self: *const Renderer) []const u8 {
        return std.mem.sliceTo(&self.dev.props.device_name, 0);
    }

    /// Brings the GPU's glyph atlas up to date: the rows that changed since
    /// the last sync (`Atlas.takeDirty`), or all of it when they are not
    /// known (null).
    pub fn syncAtlas(self: *Renderer, mask: raster.Mask, generation: u64, dirty: ?[2]u32) void {
        if (mask.size == 0) return;
        if (mask.size != self.atlas_size) {
            self.replace(&self.atlas, &self.atlas_rows, mask.size, .r8_unorm, mask.pixels, 1) catch |e| return warn("atlas", e);
            self.atlas_size = mask.size;
        } else if (generation != self.atlas_generation) {
            const rows: [2]u32 = dirty orelse .{ 0, mask.size };
            self.atlas_rows.add(&self.ctx, mask.pixels, mask.size, rows[0], rows[1]) catch |e| return warn("atlas", e);
        }
        self.atlas_generation = generation;
    }

    /// Brings the GPU's image atlas up to date: the rows that changed.
    pub fn syncImages(self: *Renderer, im: *images_mod.Images) void {
        if (im.pixels.len == 0 or im.generation == self.images_generation) return;
        if (self.images_side != im.side) {
            self.replace(&self.images, &self.images_rows, im.side, .r8g8b8a8_unorm, im.pixels, 4) catch |e| return warn("image atlas", e);
            self.images_side = im.side;
        } else if (im.dirty) |rows| {
            self.images_rows.add(&self.ctx, im.pixels, @as(usize, im.side) * 4, rows[0], rows[1]) catch |e| return warn("image atlas", e);
        }
        im.dirty = null;
        self.images_generation = im.generation;
    }

    /// A new `side` × `side` image in place of `old`, holding `bytes`.
    fn replace(self: *Renderer, old: *mem.Image, rows: *mem.Rows, side: u32, format: t.Format, bytes: []const u8, texel: usize) !void {
        var im = try mem.Image.init(&self.ctx, side, side, format, U.sampled | U.transfer_dst);
        errdefer im.deinit(&self.ctx);
        rows.drop();
        try mem.fill(&self.ctx, &rows.staging, im, bytes, texel);
        old.deinit(&self.ctx);
        old.* = im;
        self.set_stale = true;
    }

    /// An image drawn into across frames, with its framebuffer: frames
    /// drawn in part, for tests. Kept in `color_attachment_optimal`.
    pub const Target = struct { image: mem.Image, fb: t.Framebuffer, w: u32, h: u32 };

    pub fn newTarget(self: *Renderer, w: u32, h: u32) !Target {
        const c = &self.ctx;
        var im = try mem.Image.init(c, w, h, setup.target_format, U.color_attachment | U.transfer_src | U.transfer_dst | U.sampled);
        errdefer im.deinit(c);
        const info: p.FramebufferCreateInfo = .{ .render_pass = self.pipe.clear_pass, .attachment_count = 1, .attachments = @ptrCast(&im.view), .width = w, .height = h };
        var fb: t.Framebuffer = .null_handle;
        try vk.check(c.d.vkCreateFramebuffer(c.device, &info, null, &fb));
        errdefer c.d.vkDestroyFramebuffer(c.device, fb, null);
        try c.begin();
        mem.clearImage(c, im, Use.target);
        try c.finish();
        return .{ .image = im, .fb = fb, .w = w, .h = h };
    }

    pub fn freeTarget(self: *Renderer, tg: *Target) void {
        const c = &self.ctx;
        c.d.vkDestroyFramebuffer(c.device, tg.fb, null);
        tg.image.deinit(c);
    }

    /// Draws `instances` over `clear` into `tg`, whole or only within
    /// `part`, keeping what it holds elsewhere (`damage.zig`): the render
    /// area and the scissor keep the clear and the draws to the part.
    pub fn drawPart(self: *Renderer, tg: Target, instances: []const Instance, scale: f32, clear: types.Color, part: ?damage.Box) !void {
        try self.prepare(instances, scale);
        try self.ctx.begin();
        try self.record(tg, scale, clear, part);
        try self.ctx.finish();
        self.fx.endFrame(&self.ctx);
    }

    /// Draws into `t`, whole or only `part` (`drawPart`).
    pub fn drawTarget(self: *Renderer, tg: Target, instances: []const Instance, scale: f32, clear: types.Color, part: ?damage.Box) !void {
        try self.drawPart(tg, instances, scale, clear, part);
    }

    /// Draws into `tg` as `drawPart` does and brings `out`, its size, which
    /// holds what `tg` held, up to date: only the part is read back, by
    /// the same submission, so that the CPU waits for the GPU once.
    pub fn drawInto(self: *Renderer, tg: Target, out: Pixels, instances: []const Instance, scale: f32, clear: types.Color, part: ?damage.Box) !void {
        std.debug.assert(out.width == tg.w and out.height == tg.h);
        const area = clamp(part, tg.w, tg.h) orelse return;
        try self.prepare(instances, scale);
        try self.reserveRead(tg);
        try self.ctx.begin();
        try self.record(tg, scale, clear, part);
        self.recordRead(tg, area);
        try self.ctx.finish();
        self.fx.endFrame(&self.ctx);
        self.copyRead(out, area);
    }

    /// `tg`'s pixels: premultiplied BGRA rows from the top.
    pub fn readTarget(self: *Renderer, gpa: std.mem.Allocator, tg: Target) !Pixels {
        try self.reserveRead(tg);
        try self.ctx.begin();
        self.recordRead(tg, clamp(null, tg.w, tg.h).?);
        try self.ctx.finish();
        const out: Pixels = .{ .bytes = try gpa.alloc(u8, @as(usize, tg.w) * tg.h * 4), .width = tg.w, .height = tg.h };
        self.copyRead(out, clamp(null, tg.w, tg.h).?);
        return out;
    }

    /// Draws into an offscreen target and returns its BGRA pixels,
    /// premultiplied, `width * 4` bytes per row: frames without a window.
    pub fn drawOffscreen(self: *Renderer, gpa: std.mem.Allocator, instances: []const Instance, size: types.Size, scale: f32, clear: types.Color) !Pixels {
        const w: u32 = @intFromFloat(@max(1, @round(size.w * scale)));
        const h: u32 = @intFromFloat(@max(1, @round(size.h * scale)));
        if (self.offscreen) |*o| if (o.w != w or o.h != h) {
            self.freeTarget(o);
            self.offscreen = null;
        };
        if (self.offscreen == null) self.offscreen = try self.newTarget(w, h);
        const out: Pixels = .{ .bytes = try gpa.alloc(u8, @as(usize, w) * h * 4), .width = w, .height = h };
        errdefer out.deinit(gpa);
        try self.drawInto(self.offscreen.?, out, instances, scale, clear, null);
        return out;
    }

    /// Cuts the frame's shadows (`gpu_corners.zig`) and copies its
    /// instances and rows into host buffers, grown as needed.
    fn prepare(self: *Renderer, all: []const Instance, scale: f32) !void {
        const c = &self.ctx;
        const fr = gpu.Frame.of(@import("gpu_corners.zig").split(self.gpa, all, scale, &self.pieces));
        self.frame = fr;
        if (fr.instances.len == 0) return;
        const bytes = std.mem.sliceAsBytes(fr.instances);
        try self.instances.reserve(c, bytes.len, t.BufferUsageFlags.vertex_buffer, false, 64 * 1024);
        @memcpy(self.instances.map[0..bytes.len], bytes);
        if (fr.rows.len == 0) return;
        const height: u32 = @intCast((fr.rows.len + 1023) / 1024);
        const row_bytes = std.mem.sliceAsBytes(fr.rows);
        try self.rows_staging.reserve(c, row_bytes.len, t.BufferUsageFlags.transfer_src, false, 64 * 1024);
        @memcpy(self.rows_staging.map[0..row_bytes.len], row_bytes);
        if (height > self.rows.h) {
            const grown = @max(height, self.rows.h * 2);
            var im = try mem.Image.init(c, 1024, grown, .r32g32b32a32_sfloat, U.sampled | U.transfer_dst);
            errdefer im.deinit(c);
            // Made sampled, as the copy (in `record`) expects.
            try c.begin();
            mem.clearImage(c, im, Use.sampled);
            try c.finish();
            self.rows.deinit(c);
            self.rows = im;
            self.set_stale = true;
        }
    }

    /// Records the frame `prepare` made into `tg`: the copies of the
    /// atlases' rows and the frame's, then the render pass.
    fn record(self: *Renderer, tg: Target, scale: f32, clear: types.Color, part: ?damage.Box) !void {
        const c = &self.ctx;
        const fr = self.frame;
        self.atlas_rows.record(c, self.atlas);
        self.images_rows.record(c, self.images);
        if (fr.rows.len > 0) {
            const full: u32 = @intCast(fr.rows.len / 1024);
            const rest: u32 = @intCast(fr.rows.len % 1024);
            mem.barrier(c, self.rows.image, Use.sampled, Use.copy_to);
            if (full > 0) mem.copyToImage(c, self.rows_staging.buffer, 0, self.rows.image, 0, 0, 1024, full);
            if (rest > 0) mem.copyToImage(c, self.rows_staging.buffer, @as(usize, full) * 1024 * 16, self.rows.image, 0, full, rest, 1);
            mem.barrier(c, self.rows.image, Use.copy_to, Use.sampled);
        }
        if (self.set_stale) self.writeSet();
        const area = clamp(part, tg.w, tg.h) orelse return;
        const pass: Pass = .{ .tg = tg, .area = area, .scale = scale };
        self.begin(pass, self.pipe.clear_pass, clear);
        if (fr.instances.len > 0) {
            var markers: damage.Markers = .{ .part = part };
            var start: usize = 0;
            for (fr.instances, 0..) |*i, k| {
                if (!gpu.isMarker(i.kind)) continue;
                self.drawRange(start, k);
                if (markers.draws(i, tg.w, tg.h, scale)) self.applyFx(pass, i, fr.rows);
                start = k + 1;
            }
            self.drawRange(start, fr.instances.len);
        }
        c.d.vkCmdEndRenderPass(c.cb);
    }

    /// Where a frame draws: its target, the area of it (all, or the part
    /// of `drawPart`), and pixels a point.
    pub const Pass = struct { tg: Target, area: t.Rect2D, scale: f32 };

    /// Begins `render_pass` (`pipe.clear_pass`, clearing the area to
    /// `clear`, or `pipe.load_pass`) and binds the main pipeline.
    pub fn begin(self: *Renderer, pass: Pass, render_pass: t.RenderPass, clear: types.Color) void {
        const c = &self.ctx;
        const d = &c.d;
        const value: t.ClearValue = .{ .color = .{ .float32 = .{ clear.r, clear.g, clear.b, 1 } } };
        const info: p.RenderPassBeginInfo = .{
            .render_pass = render_pass,
            .framebuffer = pass.tg.fb,
            .render_area = pass.area,
            .clear_value_count = @intFromBool(render_pass == self.pipe.clear_pass),
            .clear_values = @ptrCast(&value),
        };
        d.vkCmdBeginRenderPass(c.cb, &info, .@"inline");
        self.bindMain(pass);
    }

    /// The main pipeline, its viewport, scissor, textures, instances and
    /// push constant: drawing into the pass's target.
    pub fn bindMain(self: *Renderer, pass: Pass) void {
        const c = &self.ctx;
        const d = &c.d;
        // Rows from the top: positive height, no flip (`vk.glsl`).
        const viewport: t.Viewport = .{ .x = 0, .y = 0, .width = @floatFromInt(pass.tg.w), .height = @floatFromInt(pass.tg.h), .min_depth = 0, .max_depth = 1 };
        d.vkCmdSetViewport(c.cb, 0, 1, @ptrCast(&viewport));
        d.vkCmdSetScissor(c.cb, 0, 1, @ptrCast(&pass.area));
        d.vkCmdBindPipeline(c.cb, .graphics, self.pipe.pipeline);
        d.vkCmdBindDescriptorSets(c.cb, .graphics, self.pipe.layout, 0, 1, @ptrCast(&self.set), 0, null);
        const frame = [4]f32{ @floatFromInt(pass.tg.w), @floatFromInt(pass.tg.h), pass.scale, 0 };
        d.vkCmdPushConstants(c.cb, self.pipe.layout, t.ShaderStageFlags.vertex | t.ShaderStageFlags.fragment, 0, 16, &frame);
        if (self.instances.buffer != .null_handle) {
            const offset: t.DeviceSize = 0;
            d.vkCmdBindVertexBuffers(c.cb, 0, 1, @ptrCast(&self.instances.buffer), @ptrCast(&offset));
        }
    }

    /// Draws an effect or a blurred layer's mark (`vk_fx.zig`, as
    /// `gl.zig` calls `gl_fx.zig`'s `apply`): ends the render pass, records
    /// the passes over the target, then begins `pipe.load_pass` again, the
    /// part's render area and scissor as before. As on OpenGL and the CPU,
    /// the passes are not cut to a frame's part: the effects and layers
    /// that meet it lie in it (`damage.grow`), and `damage.Markers` leaves
    /// out the others.
    fn applyFx(self: *Renderer, pass: Pass, marker: *const Instance, rows: []const [4]f32) void {
        // Turned with their box, they are not drawn (as on the CPU).
        if (marker.kind >= 16) return;
        const c = &self.ctx;
        c.d.vkCmdEndRenderPass(c.cb);
        var f: fx_mod.Frame = .{ .image = pass.tg.image.image, .fb = pass.tg.fb, .load_pass = self.pipe.load_pass, .w = pass.tg.w, .h = pass.tg.h, .scale = pass.scale };
        self.fx.apply(c, self.sampler, &f, marker, rows);
        self.begin(pass, self.pipe.load_pass, .{ .r = 0, .g = 0, .b = 0 });
    }

    /// Draws instances [from, to) of the frame.
    fn drawRange(self: *Renderer, from: usize, to: usize) void {
        if (to <= from) return;
        self.ctx.d.vkCmdDraw(self.ctx.cb, 4, @intCast(to - from), 0, @intCast(from));
    }

    /// Points the descriptor set at the atlases and the rows.
    fn writeSet(self: *Renderer) void {
        const infos = [3]s.DescriptorImageInfo{
            .{ .sampler = self.sampler, .image_view = self.atlas.view, .image_layout = .shader_read_only_optimal },
            .{ .sampler = self.sampler, .image_view = self.images.view, .image_layout = .shader_read_only_optimal },
            .{ .sampler = self.sampler, .image_view = self.rows.view, .image_layout = .shader_read_only_optimal },
        };
        var writes: [3]s.WriteDescriptorSet = undefined;
        for (&writes, 0..) |*w, i| w.* = .{ .dst_set = self.set, .dst_binding = @intCast(i), .descriptor_type = .combined_image_sampler, .image_info = @ptrCast(&infos[i]) };
        self.ctx.d.vkUpdateDescriptorSets(self.ctx.device, writes.len, &writes, 0, null);
        self.set_stale = false;
    }

    fn reserveRead(self: *Renderer, tg: Target) !void {
        try self.readback.reserve(&self.ctx, @as(usize, tg.w) * tg.h * 4, t.BufferUsageFlags.transfer_dst, true, 0);
    }

    /// Records the copy of `area` of `tg` into `readback`.
    fn recordRead(self: *Renderer, tg: Target, area: t.Rect2D) void {
        const c = &self.ctx;
        mem.barrier(c, tg.image.image, Use.target, Use.copy_from);
        mem.copyFromImage(c, tg.image, area, self.readback.buffer);
        mem.barrier(c, tg.image.image, Use.copy_from, Use.target);
    }

    /// Copies `readback`, `area` of a target, to its place in `out`: BGRA
    /// already, rows from the top.
    fn copyRead(self: *Renderer, out: Pixels, area: t.Rect2D) void {
        const row = @as(usize, area.extent.width) * 4;
        const x = @as(usize, @intCast(area.offset.x)) * 4;
        const y: usize = @intCast(area.offset.y);
        if (row == out.width * 4) {
            @memcpy(out.bytes[y * row ..][0 .. row * area.extent.height], self.readback.map[0 .. row * area.extent.height]);
            return;
        }
        for (0..area.extent.height) |k| @memcpy(out.bytes[(y + k) * out.width * 4 + x ..][0..row], self.readback.map[k * row ..][0..row]);
    }
};

/// `part` within a `w` × `h` target, or all of it; null when empty.
fn clamp(part: ?damage.Box, w: u32, h: u32) ?t.Rect2D {
    const b = part orelse return .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = w, .height = h } };
    const x0: i32 = std.math.clamp(b[0], 0, @as(i32, @intCast(w)));
    const y0: i32 = std.math.clamp(b[1], 0, @as(i32, @intCast(h)));
    const x1: i32 = std.math.clamp(b[2], x0, @as(i32, @intCast(w)));
    const y1: i32 = std.math.clamp(b[3], y0, @as(i32, @intCast(h)));
    if (x1 <= x0 or y1 <= y0) return null;
    return .{ .offset = .{ .x = x0, .y = y0 }, .extent = .{ .width = @intCast(x1 - x0), .height = @intCast(y1 - y0) } };
}

fn warn(what: []const u8, e: anyerror) void {
    std.log.warn("myzig: Vulkan: {s}: {s}", .{ what, @errorName(e) });
}
