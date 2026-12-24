//! What the Vulkan renderer's effect passes (`vk_fx.zig`) draw with: the
//! pipelines of `vk_fx.glsl` (one vertex shader and five fragment ones,
//! `gl_fx.zig`'s programs) and of effect shaders (`vk_effect.glsl`) with
//! their layout, the render pass into the passes' textures, the textures,
//! each with its framebuffer and the descriptor set that reads it, kept
//! from frame to frame by their size (`Pool`, as `gl_fx.zig`'s and
//! `d3d11_fx.zig`'s), and the effects' params (`Params`).
const std = @import("std");
const vk = @import("vk_api.zig");
const mem = @import("vk_mem.zig");
const setup = @import("vk_setup.zig");
const shaders = @import("vk_shaders.zig");

const t = vk.types;
const s = vk.structs;
const p = vk.pipeline;
const Use = mem.Use;
const gpa = std.heap.page_allocator;

/// The passes' push constants (`fx` in `vk_fx.glsl`): `gl_fx.zig`'s
/// uniforms without the effect's params.
pub const Constants = extern struct {
    area: [4]f32 = @splat(0),
    info: [4]f32 = @splat(0),
    dir: [4]f32 = @splat(0),
    shape: [4]f32 = @splat(0),
    shape2: [4]f32 = @splat(0),
    clip: [4]f32 = @splat(0),
    origin: [4]f32 = @splat(0),
    target: [4]f32 = @splat(0),
};

comptime {
    std.debug.assert(@sizeOf(Constants) == 128);
}

/// The passes' pipelines, their layout, and the render pass into textures.
pub const Kit = struct {
    /// Set 0: the pass's source.
    set_layout: t.DescriptorSetLayout = .null_handle,
    /// Set 1, read by the effect passes: the effect's params.
    params_layout: t.DescriptorSetLayout = .null_handle,
    layout: t.PipelineLayout = .null_handle,
    /// Kept for the pipelines of effect shaders, made when first drawn.
    vs: t.ShaderModule = .null_handle,
    /// Into a pass's texture, which the pass draws whole: what it held is
    /// not loaded. Compatible with the frame's render passes (one format,
    /// the same dependencies), so the pipelines draw into both; barriers
    /// around each pass (`Tex.to`) order it.
    tex_pass: t.RenderPass = .null_handle,
    down: t.Pipeline = .null_handle,
    blur: t.Pipeline = .null_handle,
    layer: t.Pipeline = .null_handle,
    clear: t.Pipeline = .null_handle,
    plain: t.Pipeline = .null_handle,
    sampler: t.Sampler = .null_handle,

    pub fn init(c: *const mem.Ctx, sampler: t.Sampler) !Kit {
        const d = &c.d;
        const device = c.device;
        var k: Kit = .{ .sampler = sampler };
        errdefer k.deinit(c);
        const F = t.ShaderStageFlags;
        const binding: s.DescriptorSetLayoutBinding = .{ .binding = 0, .descriptor_type = .combined_image_sampler, .stage_flags = F.fragment };
        const set_info: s.DescriptorSetLayoutCreateInfo = .{ .binding_count = 1, .bindings = @ptrCast(&binding) };
        try vk.check(d.vkCreateDescriptorSetLayout(device, &set_info, null, &k.set_layout));
        const params: s.DescriptorSetLayoutBinding = .{ .binding = 0, .descriptor_type = .uniform_buffer_dynamic, .stage_flags = F.fragment };
        const params_info: s.DescriptorSetLayoutCreateInfo = .{ .binding_count = 1, .bindings = @ptrCast(&params) };
        try vk.check(d.vkCreateDescriptorSetLayout(device, &params_info, null, &k.params_layout));
        const sets = [2]t.DescriptorSetLayout{ k.set_layout, k.params_layout };
        const push: s.PushConstantRange = .{ .stage_flags = F.vertex | F.fragment, .offset = 0, .size = @sizeOf(Constants) };
        const layout_info: s.PipelineLayoutCreateInfo = .{
            .set_layout_count = sets.len,
            .set_layouts = &sets,
            .push_constant_range_count = 1,
            .push_constant_ranges = @ptrCast(&push),
        };
        try vk.check(d.vkCreatePipelineLayout(device, &layout_info, null, &k.layout));
        k.tex_pass = try setup.renderPass(d, device, .dont_care);
        k.vs = try module(d, device, shaders.fx_vert);
        return k;
    }

    pub fn deinit(k: *Kit, c: *const mem.Ctx) void {
        const d = &c.d;
        inline for (.{ "down", "blur", "layer", "clear", "plain" }) |f| {
            if (@field(k, f) != .null_handle) d.vkDestroyPipeline(c.device, @field(k, f), null);
        }
        if (k.vs != .null_handle) d.vkDestroyShaderModule(c.device, k.vs, null);
        if (k.tex_pass != .null_handle) d.vkDestroyRenderPass(c.device, k.tex_pass, null);
        if (k.layout != .null_handle) d.vkDestroyPipelineLayout(c.device, k.layout, null);
        if (k.set_layout != .null_handle) d.vkDestroyDescriptorSetLayout(c.device, k.set_layout, null);
        if (k.params_layout != .null_handle) d.vkDestroyDescriptorSetLayout(c.device, k.params_layout, null);
        k.* = .{};
    }

    /// The pipeline of a pass of every effect or layer, made when first
    /// drawn: effects need no layers' passes, and those with a shader no
    /// plain one.
    pub fn fixed(k: *Kit, c: *const mem.Ctx, comptime which: enum { down, blur, layer, clear, plain }) !t.Pipeline {
        const at = &@field(k, @tagName(which));
        if (at.* == .null_handle) {
            const spirv = if (which == .plain) shaders.fx_effect else @field(shaders, "fx_" ++ @tagName(which));
            at.* = try pipeline(&c.d, c.device, c.pipeline_cache, k.layout, k.tex_pass, k.vs, spirv, which == .layer or which == .plain);
        }
        return at.*;
    }

    /// The pipeline of an effect shader's SPIR-V (`effect.Shader.spirv`).
    pub fn effectPipeline(k: *const Kit, c: *const mem.Ctx, spirv: []const u32) !t.Pipeline {
        return pipeline(&c.d, c.device, c.pipeline_cache, k.layout, k.tex_pass, k.vs, spirv, true);
    }
};

/// An effect's params as a pass binds them: set 1 at a dynamic offset.
pub const Bound = struct { set: t.DescriptorSet, offset: u32 };

/// The effects' params for set 1 (`vec4 params[4]`, 64 bytes an effect;
/// a wide shader's `vec4 params[8]`, 128, which the binding's range spans),
/// in slots of a host buffer `slot` bytes apart (Vulkan's largest
/// `minUniformBufferOffsetAlignment`), each effect pass at its slot's
/// dynamic offset. A frame takes slots from the first; when they run out,
/// a buffer twice as large takes over and the full one is freed once the
/// frame has run (`reset`, after its submission was waited on).
pub const Params = struct {
    now: Block = .{},
    used: u32 = 0,
    full: std.ArrayList(Block) = .empty,
    pub const slot = 256;

    const Block = struct {
        buf: mem.Buffer = .{},
        pool: t.DescriptorPool = .null_handle,
        set: t.DescriptorSet = .null_handle,
        slots: u32 = 0,

        fn init(c: *const mem.Ctx, k: *const Kit, slots: u32) !Block {
            const d = &c.d;
            var b: Block = .{ .slots = slots };
            errdefer b.deinit(c);
            b.buf = try mem.Buffer.init(c, @as(usize, slots) * slot, t.BufferUsageFlags.uniform_buffer, false);
            const size: s.DescriptorPoolSize = .{ .descriptor_type = .uniform_buffer_dynamic, .descriptor_count = 1 };
            const pool_info: s.DescriptorPoolCreateInfo = .{ .max_sets = 1, .pool_size_count = 1, .pool_sizes = @ptrCast(&size) };
            try vk.check(d.vkCreateDescriptorPool(c.device, &pool_info, null, &b.pool));
            const set_info: s.DescriptorSetAllocateInfo = .{ .descriptor_pool = b.pool, .descriptor_set_count = 1, .set_layouts = @ptrCast(&k.params_layout) };
            try vk.check(d.vkAllocateDescriptorSets(c.device, &set_info, @ptrCast(&b.set)));
            const info: s.DescriptorBufferInfo = .{ .buffer = b.buf.buffer, .offset = 0, .range = 128 };
            const write: s.WriteDescriptorSet = .{ .dst_set = b.set, .dst_binding = 0, .descriptor_type = .uniform_buffer_dynamic, .buffer_info = @ptrCast(&info) };
            d.vkUpdateDescriptorSets(c.device, 1, @ptrCast(&write), 0, null);
            return b;
        }

        fn deinit(b: *Block, c: *const mem.Ctx) void {
            if (b.pool != .null_handle) c.d.vkDestroyDescriptorPool(c.device, b.pool, null);
            b.buf.deinit(c);
            b.* = .{};
        }
    };

    /// Writes `values` (four vec4s, or a wide shader's eight) into the
    /// next slot: the set to bind and its offset.
    pub fn put(ps: *Params, c: *const mem.Ctx, k: *const Kit, values: []const [4]f32) !Bound {
        if (ps.used == ps.now.slots) {
            var next = try Block.init(c, k, @max(16, ps.now.slots * 2));
            errdefer next.deinit(c);
            if (ps.now.slots > 0) try ps.full.append(gpa, ps.now);
            ps.now = next;
            ps.used = 0;
        }
        const offset = ps.used * slot;
        const bytes = std.mem.sliceAsBytes(values);
        @memcpy(ps.now.buf.map[offset..][0..bytes.len], bytes);
        ps.used += 1;
        return .{ .set = ps.now.set, .offset = offset };
    }

    /// A frame has run: its slots are free, and the buffers it filled go.
    pub fn reset(ps: *Params, c: *const mem.Ctx) void {
        for (ps.full.items) |*b| b.deinit(c);
        ps.full.clearRetainingCapacity();
        ps.used = 0;
    }

    pub fn deinit(ps: *Params, c: *const mem.Ctx) void {
        ps.reset(c);
        ps.full.deinit(gpa);
        ps.now.deinit(c);
        ps.* = .{};
    }
};

/// A texture drawn into and read: its image, framebuffer, and a descriptor
/// set reading it (from a pool of its own, freed with it), and how it was
/// last used, so the next use knows its barrier.
pub const Tex = struct {
    image: mem.Image = .{},
    fb: t.Framebuffer = .null_handle,
    pool: t.DescriptorPool = .null_handle,
    set: t.DescriptorSet = .null_handle,
    w: u32 = 0,
    h: u32 = 0,
    use: Use = Use.none,

    fn init(c: *const mem.Ctx, k: *const Kit, w: u32, h: u32) !Tex {
        const d = &c.d;
        const U = t.ImageUsageFlags;
        var x: Tex = .{ .w = w, .h = h };
        errdefer x.deinit(c);
        x.image = try mem.Image.init(c, w, h, setup.target_format, U.color_attachment | U.sampled | U.transfer_src | U.transfer_dst);
        const fb_info: p.FramebufferCreateInfo = .{ .render_pass = k.tex_pass, .attachment_count = 1, .attachments = @ptrCast(&x.image.view), .width = w, .height = h };
        try vk.check(d.vkCreateFramebuffer(c.device, &fb_info, null, &x.fb));
        const size: s.DescriptorPoolSize = .{ .descriptor_type = .combined_image_sampler, .descriptor_count = 1 };
        const pool_info: s.DescriptorPoolCreateInfo = .{ .max_sets = 1, .pool_size_count = 1, .pool_sizes = @ptrCast(&size) };
        try vk.check(d.vkCreateDescriptorPool(c.device, &pool_info, null, &x.pool));
        const set_info: s.DescriptorSetAllocateInfo = .{ .descriptor_pool = x.pool, .descriptor_set_count = 1, .set_layouts = @ptrCast(&k.set_layout) };
        try vk.check(d.vkAllocateDescriptorSets(c.device, &set_info, @ptrCast(&x.set)));
        const image_info: s.DescriptorImageInfo = .{ .sampler = k.sampler, .image_view = x.image.view, .image_layout = .shader_read_only_optimal };
        const write: s.WriteDescriptorSet = .{ .dst_set = x.set, .dst_binding = 0, .descriptor_type = .combined_image_sampler, .image_info = @ptrCast(&image_info) };
        d.vkUpdateDescriptorSets(c.device, 1, @ptrCast(&write), 0, null);
        return x;
    }

    pub fn deinit(x: *Tex, c: *const mem.Ctx) void {
        if (x.pool != .null_handle) c.d.vkDestroyDescriptorPool(c.device, x.pool, null);
        if (x.fb != .null_handle) c.d.vkDestroyFramebuffer(c.device, x.fb, null);
        x.image.deinit(c);
        x.* = .{};
    }

    /// Records the barrier into `u` from the last use.
    pub fn to(x: *Tex, c: *const mem.Ctx, u: Use) void {
        x.use = moveTo(c, x.image.image, x.use, u);
    }
};

const writes = t.AccessFlags.transfer_write | t.AccessFlags.color_attachment_write;

/// Records a barrier moving `image` from `from` to `to`, but between reads
/// in one layout, which need none; returns `to`.
pub fn moveTo(c: *const mem.Ctx, image: t.Image, from: Use, to: Use) Use {
    if (from.layout == to.layout and (from.access | to.access) & writes == 0) return to;
    mem.barrier(c, image, from, to);
    return to;
}

/// The passes' textures, kept from frame to frame by their size: an
/// effect or a layer whose box moves draws through the textures of the
/// frame before; those no frame took for a while go. Textures given back
/// past `most`, and those swept, are freed only once the frame drawing
/// them has run (`sweep`, after its submission was waited on).
pub const Pool = struct {
    kept: std.ArrayList(struct { tex: Tex, used: u64 }) = .empty,
    /// Given back while a frame records, past `most`: freed at its end.
    dead: std.ArrayList(Tex) = .empty,
    frame: u64 = 0,
    made: usize = 0,
    const idle_frames = 120;
    const most = 24;

    pub fn take(pool: *Pool, c: *const mem.Ctx, k: *const Kit, w: u32, h: u32) !Tex {
        const tw = @max(w, 1);
        const th = @max(h, 1);
        for (pool.kept.items, 0..) |x, i| if (x.tex.w == tw and x.tex.h == th) return pool.kept.swapRemove(i).tex;
        const x = try Tex.init(c, k, tw, th);
        pool.made += 1;
        return x;
    }

    pub fn give(pool: *Pool, x: *Tex) void {
        if (x.image.image == .null_handle) return;
        if (pool.kept.items.len < most) {
            if (pool.kept.append(gpa, .{ .tex = x.*, .used = pool.frame })) |_| {
                x.* = .{};
                return;
            } else |_| {}
        }
        // On a failed allocation it leaks rather than be freed while a
        // command buffer records it.
        pool.dead.append(gpa, x.*) catch {};
        x.* = .{};
    }

    /// A frame has run: what it gave back past `most` and what no frame
    /// took for a while go.
    pub fn sweep(pool: *Pool, c: *const mem.Ctx) void {
        for (pool.dead.items) |*x| x.deinit(c);
        pool.dead.clearRetainingCapacity();
        pool.frame += 1;
        var i: usize = 0;
        while (i < pool.kept.items.len) {
            if (pool.frame - pool.kept.items[i].used > idle_frames) {
                pool.kept.items[i].tex.deinit(c);
                _ = pool.kept.swapRemove(i);
            } else i += 1;
        }
    }

    pub fn deinit(pool: *Pool, c: *const mem.Ctx) void {
        for (pool.kept.items) |*x| x.tex.deinit(c);
        for (pool.dead.items) |*x| x.deinit(c);
        pool.kept.deinit(gpa);
        pool.dead.deinit(gpa);
        pool.* = .{};
    }

    pub fn count(pool: *const Pool) usize {
        return pool.kept.items.len;
    }
};

fn module(d: *const vk.DeviceFns, device: t.Device, code: []const u32) !t.ShaderModule {
    const info: s.ShaderModuleCreateInfo = .{ .code_size = code.len * 4, .code = code.ptr };
    var m: t.ShaderModule = .null_handle;
    try vk.check(d.vkCreateShaderModule(device, &info, null, &m));
    return m;
}

/// A pass's pipeline: no vertex input (four vertices, a strip), the
/// viewport and scissor set when drawn, premultiplied blending or none.
fn pipeline(d: *const vk.DeviceFns, device: t.Device, cache: t.PipelineCache, layout: t.PipelineLayout, pass: t.RenderPass, vs: t.ShaderModule, frag: []const u32, blend_on: bool) !t.Pipeline {
    const fs = try module(d, device, frag);
    defer d.vkDestroyShaderModule(device, fs, null);
    const stages = [2]p.PipelineShaderStageCreateInfo{
        .{ .stage = t.ShaderStageFlags.vertex, .module = vs },
        .{ .stage = t.ShaderStageFlags.fragment, .module = fs },
    };
    const vertex_input: p.PipelineVertexInputStateCreateInfo = .{};
    const assembly: p.PipelineInputAssemblyStateCreateInfo = .{ .topology = .triangle_strip };
    const viewport: p.PipelineViewportStateCreateInfo = .{};
    const raster: p.PipelineRasterizationStateCreateInfo = .{};
    const multisample: p.PipelineMultisampleStateCreateInfo = .{};
    const attachment: p.PipelineColorBlendAttachmentState = if (blend_on) .{
        .blend_enable = 1,
        .src_color_blend_factor = .one,
        .dst_color_blend_factor = .one_minus_src_alpha,
        .src_alpha_blend_factor = .one,
        .dst_alpha_blend_factor = .one_minus_src_alpha,
    } else .{};
    const blend: p.PipelineColorBlendStateCreateInfo = .{ .attachment_count = 1, .attachments = @ptrCast(&attachment) };
    const dynamic_states = [2]t.DynamicState{ .viewport, .scissor };
    const dynamic: p.PipelineDynamicStateCreateInfo = .{ .dynamic_state_count = dynamic_states.len, .dynamic_states = &dynamic_states };
    const info: p.GraphicsPipelineCreateInfo = .{
        .stage_count = stages.len,
        .stages = &stages,
        .vertex_input_state = &vertex_input,
        .input_assembly_state = &assembly,
        .viewport_state = &viewport,
        .rasterization_state = &raster,
        .multisample_state = &multisample,
        .color_blend_state = &blend,
        .dynamic_state = &dynamic,
        .layout = layout,
        .render_pass = pass,
    };
    var out: t.Pipeline = .null_handle;
    try vk.check(d.vkCreateGraphicsPipelines(device, cache, 1, @ptrCast(&info), null, @ptrCast(&out)));
    return out;
}
