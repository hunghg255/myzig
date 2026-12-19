//! What a Vulkan renderer (`vk.zig`) makes once: the instance, a device
//! with a graphics queue, and the main pipeline (`vk.glsl`'s shaders, the
//! instance attributes, the descriptor set of the three textures, the
//! push constant, premultiplied blending) with its render passes.
const std = @import("std");
const vk = @import("vk_api.zig");
const shaders = @import("vk_shaders.zig");
const gpu = @import("gpu.zig");

const t = vk.types;
const s = vk.structs;
const p = vk.pipeline;

/// The format of targets: BGRA bytes, as frames are read back.
pub const target_format: t.Format = .b8g8r8a8_unorm;

pub const Device = struct {
    instance: t.Instance = .null_handle,
    inst: vk.InstanceFns = undefined,
    physical: t.PhysicalDevice = .null_handle,
    family: u32 = 0,
    device: t.Device = .null_handle,
    d: vk.DeviceFns = undefined,
    queue: t.Queue = .null_handle,
    mem: s.PhysicalDeviceMemoryProperties = undefined,
    props: s.PhysicalDeviceProperties = undefined,

    /// An instance and a device on the first GPU with a graphics queue (a
    /// CPU driver such as lavapipe when there is nothing else), or
    /// `error.Unsupported` where there is no loader, driver or device.
    pub fn init(gpa: std.mem.Allocator) !Device {
        const global = vk.load() catch return error.Unsupported;
        var self: Device = .{};
        const app: s.ApplicationInfo = .{ .application_name = "myzig", .engine_name = "myzig" };
        const info: s.InstanceCreateInfo = .{ .application_info = &app };
        vk.check(global.vkCreateInstance(&info, null, &self.instance)) catch return error.Unsupported;
        // Without vkDestroyInstance there is nothing to free it with.
        self.inst = vk.loadInstance(self.instance) catch return error.Unsupported;
        errdefer self.deinit();
        try self.pick(gpa);
        const priority: f32 = 1;
        const queue_info: s.DeviceQueueCreateInfo = .{ .queue_family_index = self.family, .queue_count = 1, .queue_priorities = @ptrCast(&priority) };
        const device_info: s.DeviceCreateInfo = .{ .queue_create_info_count = 1, .queue_create_infos = @ptrCast(&queue_info) };
        vk.check(self.inst.vkCreateDevice(self.physical, &device_info, null, &self.device)) catch return error.Unsupported;
        self.d = vk.loadDevice(&self.inst, self.device) catch {
            // Nor without vkDestroyDevice: only the instance is freed.
            self.device = .null_handle;
            return error.Unsupported;
        };
        self.d.vkGetDeviceQueue(self.device, self.family, 0, &self.queue);
        return self;
    }

    /// Picks the physical device: a GPU before a CPU driver.
    fn pick(self: *Device, gpa: std.mem.Allocator) !void {
        var count: u32 = 0;
        try vk.check(self.inst.vkEnumeratePhysicalDevices(self.instance, &count, null));
        if (count == 0) return error.Unsupported;
        const all = try gpa.alloc(t.PhysicalDevice, count);
        defer gpa.free(all);
        try vk.check(self.inst.vkEnumeratePhysicalDevices(self.instance, &count, all.ptr));
        var best: ?struct { pd: t.PhysicalDevice, family: u32, rank: u8 } = null;
        for (all[0..count]) |pd| {
            const family = graphicsFamily(&self.inst, pd) orelse continue;
            var props: s.PhysicalDeviceProperties = undefined;
            self.inst.vkGetPhysicalDeviceProperties(pd, &props);
            const rank: u8 = switch (props.device_type) {
                .discrete_gpu => 4,
                .integrated_gpu => 3,
                .virtual_gpu => 2,
                .cpu => 1,
                else => 0,
            };
            if (best == null or rank > best.?.rank) best = .{ .pd = pd, .family = family, .rank = rank };
        }
        const b = best orelse return error.Unsupported;
        self.physical = b.pd;
        self.family = b.family;
        self.inst.vkGetPhysicalDeviceProperties(b.pd, &self.props);
        self.inst.vkGetPhysicalDeviceMemoryProperties(b.pd, &self.mem);
    }

    pub fn deinit(self: *Device) void {
        if (self.device != .null_handle) self.d.vkDestroyDevice(self.device, null);
        if (self.instance != .null_handle) self.inst.vkDestroyInstance(self.instance, null);
        self.* = .{};
    }
};

fn graphicsFamily(inst: *const vk.InstanceFns, pd: t.PhysicalDevice) ?u32 {
    var n: u32 = 0;
    inst.vkGetPhysicalDeviceQueueFamilyProperties(pd, &n, null);
    var families: [16]s.QueueFamilyProperties = undefined;
    n = @min(n, families.len);
    inst.vkGetPhysicalDeviceQueueFamilyProperties(pd, &n, &families);
    for (families[0..n], 0..) |f, i| {
        if (f.queue_flags & t.QueueFlags.graphics != 0 and f.queue_count > 0) return @intCast(i);
    }
    return null;
}

/// The main pipeline and what it is made with.
pub const Pipeline = struct {
    set_layout: t.DescriptorSetLayout = .null_handle,
    layout: t.PipelineLayout = .null_handle,
    /// Render passes into a target kept in `color_attachment_optimal`
    /// between frames: one clearing the render area first, one keeping what
    /// the target holds (after effects, `vk_fx.zig`). Compatible, so one
    /// pipeline and one framebuffer serve both.
    clear_pass: t.RenderPass = .null_handle,
    load_pass: t.RenderPass = .null_handle,
    pipeline: t.Pipeline = .null_handle,

    pub fn init(dev: *const vk.DeviceFns, device: t.Device, cache: t.PipelineCache) !Pipeline {
        var self: Pipeline = .{};
        errdefer self.deinit(dev, device);
        const F = t.ShaderStageFlags;
        const bindings = [3]s.DescriptorSetLayoutBinding{
            .{ .binding = 0, .descriptor_type = .combined_image_sampler, .stage_flags = F.fragment },
            .{ .binding = 1, .descriptor_type = .combined_image_sampler, .stage_flags = F.fragment },
            .{ .binding = 2, .descriptor_type = .combined_image_sampler, .stage_flags = F.vertex | F.fragment },
        };
        const set_info: s.DescriptorSetLayoutCreateInfo = .{ .binding_count = bindings.len, .bindings = &bindings };
        try vk.check(dev.vkCreateDescriptorSetLayout(device, &set_info, null, &self.set_layout));
        const push: s.PushConstantRange = .{ .stage_flags = F.vertex | F.fragment, .offset = 0, .size = 16 };
        const layout_info: s.PipelineLayoutCreateInfo = .{
            .set_layout_count = 1,
            .set_layouts = @ptrCast(&self.set_layout),
            .push_constant_range_count = 1,
            .push_constant_ranges = @ptrCast(&push),
        };
        try vk.check(dev.vkCreatePipelineLayout(device, &layout_info, null, &self.layout));
        self.clear_pass = try renderPass(dev, device, .clear);
        self.load_pass = try renderPass(dev, device, .load);
        self.pipeline = try makePipeline(dev, device, cache, self.layout, self.clear_pass);
        return self;
    }

    pub fn deinit(self: *Pipeline, dev: *const vk.DeviceFns, device: t.Device) void {
        if (self.pipeline != .null_handle) dev.vkDestroyPipeline(device, self.pipeline, null);
        if (self.clear_pass != .null_handle) dev.vkDestroyRenderPass(device, self.clear_pass, null);
        if (self.load_pass != .null_handle) dev.vkDestroyRenderPass(device, self.load_pass, null);
        if (self.layout != .null_handle) dev.vkDestroyPipelineLayout(device, self.layout, null);
        if (self.set_layout != .null_handle) dev.vkDestroyDescriptorSetLayout(device, self.set_layout, null);
        self.* = .{};
    }
};

/// A render pass into a target in `color_attachment_optimal` before and
/// after, `load` its load op (the effect passes' textures, `vk_fx_setup.zig`,
/// take one too: render passes with one set of dependencies are compatible).
pub fn renderPass(dev: *const vk.DeviceFns, device: t.Device, load: t.AttachmentLoadOp) !t.RenderPass {
    const attachment: p.AttachmentDescription = .{
        .format = target_format,
        .load_op = load,
        .store_op = .store,
        .initial_layout = .color_attachment_optimal,
        .final_layout = .color_attachment_optimal,
    };
    const ref: p.AttachmentReference = .{ .attachment = 0, .layout = .color_attachment_optimal };
    const subpass: p.SubpassDescription = .{ .color_attachment_count = 1, .color_attachments = @ptrCast(&ref) };
    const S = t.PipelineStageFlags;
    const A = t.AccessFlags;
    // Before: the target's last copies and draws (frames read back, passes
    // of effects); after: copies reading it back.
    const deps = [2]p.SubpassDependency{
        .{
            .src_subpass = t.subpass_external,
            .dst_subpass = 0,
            .src_stage_mask = S.color_attachment_output | S.transfer | S.fragment_shader,
            .dst_stage_mask = S.color_attachment_output,
            .src_access_mask = A.color_attachment_write | A.transfer_write,
            .dst_access_mask = A.color_attachment_read | A.color_attachment_write,
        },
        .{
            .src_subpass = 0,
            .dst_subpass = t.subpass_external,
            .src_stage_mask = S.color_attachment_output,
            .dst_stage_mask = S.transfer | S.fragment_shader,
            .src_access_mask = A.color_attachment_write,
            .dst_access_mask = A.transfer_read | A.shader_read,
        },
    };
    const info: p.RenderPassCreateInfo = .{
        .attachment_count = 1,
        .attachments = @ptrCast(&attachment),
        .subpass_count = 1,
        .subpasses = @ptrCast(&subpass),
        .dependency_count = deps.len,
        .dependencies = &deps,
    };
    var pass: t.RenderPass = .null_handle;
    try vk.check(dev.vkCreateRenderPass(device, &info, null, &pass));
    return pass;
}

fn module(dev: *const vk.DeviceFns, device: t.Device, code: []const u32) !t.ShaderModule {
    const info: s.ShaderModuleCreateInfo = .{ .code_size = code.len * 4, .code = code.ptr };
    var m: t.ShaderModule = .null_handle;
    try vk.check(dev.vkCreateShaderModule(device, &info, null, &m));
    return m;
}

fn makePipeline(dev: *const vk.DeviceFns, device: t.Device, cache: t.PipelineCache, layout: t.PipelineLayout, pass: t.RenderPass) !t.Pipeline {
    const vs = try module(dev, device, shaders.vert);
    defer dev.vkDestroyShaderModule(device, vs, null);
    const fs = try module(dev, device, shaders.frag);
    defer dev.vkDestroyShaderModule(device, fs, null);
    const stages = [2]p.PipelineShaderStageCreateInfo{
        .{ .stage = t.ShaderStageFlags.vertex, .module = vs },
        .{ .stage = t.ShaderStageFlags.fragment, .module = fs },
    };
    // The instance's six vec4s, in `gpu.Instance`'s order, one per instance.
    comptime std.debug.assert(@sizeOf(gpu.Instance) == 96 and @offsetOf(gpu.Instance, "radius") == 80);
    const binding: p.VertexInputBindingDescription = .{ .binding = 0, .stride = @sizeOf(gpu.Instance), .input_rate = .instance };
    var attributes: [6]p.VertexInputAttributeDescription = undefined;
    for (&attributes, 0..) |*a, i| a.* = .{ .location = @intCast(i), .binding = 0, .format = .r32g32b32a32_sfloat, .offset = @intCast(i * 16) };
    const vertex_input: p.PipelineVertexInputStateCreateInfo = .{
        .vertex_binding_description_count = 1,
        .vertex_binding_descriptions = @ptrCast(&binding),
        .vertex_attribute_description_count = attributes.len,
        .vertex_attribute_descriptions = &attributes,
    };
    const assembly: p.PipelineInputAssemblyStateCreateInfo = .{ .topology = .triangle_strip };
    const viewport: p.PipelineViewportStateCreateInfo = .{};
    const raster: p.PipelineRasterizationStateCreateInfo = .{};
    const multisample: p.PipelineMultisampleStateCreateInfo = .{};
    // Premultiplied alpha: one, one minus source alpha, for color and alpha
    // alike (OpenGL's glBlendFunc).
    const blend_attachment: p.PipelineColorBlendAttachmentState = .{
        .blend_enable = 1,
        .src_color_blend_factor = .one,
        .dst_color_blend_factor = .one_minus_src_alpha,
        .src_alpha_blend_factor = .one,
        .dst_alpha_blend_factor = .one_minus_src_alpha,
    };
    const blend: p.PipelineColorBlendStateCreateInfo = .{ .attachment_count = 1, .attachments = @ptrCast(&blend_attachment) };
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
    var pipeline: t.Pipeline = .null_handle;
    try vk.check(dev.vkCreateGraphicsPipelines(device, cache, 1, @ptrCast(&info), null, @ptrCast(&pipeline)));
    return pipeline;
}
