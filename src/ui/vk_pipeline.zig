//! The pipeline, render pass, framebuffer and barrier structs of Vulkan 1.0
//! an offscreen renderer uses, with the C layout of `vulkan_core.h`. Like
//! `vk_structs.zig`, `s_type` has a default and names are `snake_case`.
const t = @import("vk_types.zig");

const Flags = t.Flags;
const Bool32 = t.Bool32;
const DeviceSize = t.DeviceSize;
const Next = ?*const anyopaque;

pub const PipelineShaderStageCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_shader_stage_create_info,
    next: Next = null,
    flags: Flags = 0,
    stage: Flags,
    module: t.ShaderModule,
    name: [*:0]const u8 = "main",
    specialization_info: ?*const anyopaque = null,
};

pub const VertexInputBindingDescription = extern struct {
    binding: u32,
    stride: u32,
    input_rate: t.VertexInputRate,
};

pub const VertexInputAttributeDescription = extern struct {
    location: u32,
    binding: u32,
    format: t.Format,
    offset: u32,
};

pub const PipelineVertexInputStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_vertex_input_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    vertex_binding_description_count: u32 = 0,
    vertex_binding_descriptions: ?[*]const VertexInputBindingDescription = null,
    vertex_attribute_description_count: u32 = 0,
    vertex_attribute_descriptions: ?[*]const VertexInputAttributeDescription = null,
};

pub const PipelineInputAssemblyStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_input_assembly_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    topology: t.PrimitiveTopology,
    primitive_restart_enable: Bool32 = 0,
};

pub const PipelineViewportStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_viewport_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    viewport_count: u32 = 1,
    viewports: ?[*]const t.Viewport = null,
    scissor_count: u32 = 1,
    scissors: ?[*]const t.Rect2D = null,
};

pub const PipelineRasterizationStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_rasterization_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    depth_clamp_enable: Bool32 = 0,
    rasterizer_discard_enable: Bool32 = 0,
    polygon_mode: t.PolygonMode = .fill,
    cull_mode: Flags = t.CullModeFlags.none,
    front_face: t.FrontFace = .counter_clockwise,
    depth_bias_enable: Bool32 = 0,
    depth_bias_constant_factor: f32 = 0,
    depth_bias_clamp: f32 = 0,
    depth_bias_slope_factor: f32 = 0,
    line_width: f32 = 1,
};

pub const PipelineMultisampleStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_multisample_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    rasterization_samples: Flags = t.SampleCountFlags.@"1",
    sample_shading_enable: Bool32 = 0,
    min_sample_shading: f32 = 0,
    sample_mask: ?[*]const t.SampleMask = null,
    alpha_to_coverage_enable: Bool32 = 0,
    alpha_to_one_enable: Bool32 = 0,
};

pub const PipelineColorBlendAttachmentState = extern struct {
    blend_enable: Bool32 = 0,
    src_color_blend_factor: t.BlendFactor = .one,
    dst_color_blend_factor: t.BlendFactor = .zero,
    color_blend_op: t.BlendOp = .add,
    src_alpha_blend_factor: t.BlendFactor = .one,
    dst_alpha_blend_factor: t.BlendFactor = .zero,
    alpha_blend_op: t.BlendOp = .add,
    color_write_mask: Flags = t.ColorComponentFlags.rgba,
};

pub const PipelineColorBlendStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_color_blend_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    logic_op_enable: Bool32 = 0,
    logic_op: t.LogicOp = .copy,
    attachment_count: u32 = 0,
    attachments: ?[*]const PipelineColorBlendAttachmentState = null,
    blend_constants: [4]f32 = .{ 0, 0, 0, 0 },
};

pub const PipelineDynamicStateCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_dynamic_state_create_info,
    next: Next = null,
    flags: Flags = 0,
    dynamic_state_count: u32 = 0,
    dynamic_states: ?[*]const t.DynamicState = null,
};

pub const GraphicsPipelineCreateInfo = extern struct {
    s_type: t.StructureType = .graphics_pipeline_create_info,
    next: Next = null,
    flags: Flags = 0,
    stage_count: u32,
    stages: [*]const PipelineShaderStageCreateInfo,
    vertex_input_state: ?*const PipelineVertexInputStateCreateInfo,
    input_assembly_state: ?*const PipelineInputAssemblyStateCreateInfo,
    tessellation_state: ?*const anyopaque = null,
    viewport_state: ?*const PipelineViewportStateCreateInfo,
    rasterization_state: ?*const PipelineRasterizationStateCreateInfo,
    multisample_state: ?*const PipelineMultisampleStateCreateInfo,
    depth_stencil_state: ?*const anyopaque = null,
    color_blend_state: ?*const PipelineColorBlendStateCreateInfo,
    dynamic_state: ?*const PipelineDynamicStateCreateInfo = null,
    layout: t.PipelineLayout,
    render_pass: t.RenderPass,
    subpass: u32 = 0,
    base_pipeline_handle: t.Pipeline = .null_handle,
    base_pipeline_index: i32 = -1,
};

pub const AttachmentDescription = extern struct {
    flags: Flags = 0,
    format: t.Format,
    samples: Flags = t.SampleCountFlags.@"1",
    load_op: t.AttachmentLoadOp,
    store_op: t.AttachmentStoreOp,
    stencil_load_op: t.AttachmentLoadOp = .dont_care,
    stencil_store_op: t.AttachmentStoreOp = .dont_care,
    initial_layout: t.ImageLayout,
    final_layout: t.ImageLayout,
};

pub const AttachmentReference = extern struct { attachment: u32, layout: t.ImageLayout };

pub const SubpassDescription = extern struct {
    flags: Flags = 0,
    pipeline_bind_point: t.PipelineBindPoint = .graphics,
    input_attachment_count: u32 = 0,
    input_attachments: ?[*]const AttachmentReference = null,
    color_attachment_count: u32 = 0,
    color_attachments: ?[*]const AttachmentReference = null,
    resolve_attachments: ?[*]const AttachmentReference = null,
    depth_stencil_attachment: ?*const AttachmentReference = null,
    preserve_attachment_count: u32 = 0,
    preserve_attachments: ?[*]const u32 = null,
};

pub const SubpassDependency = extern struct {
    src_subpass: u32,
    dst_subpass: u32,
    src_stage_mask: Flags,
    dst_stage_mask: Flags,
    src_access_mask: Flags,
    dst_access_mask: Flags,
    dependency_flags: Flags = 0,
};

pub const RenderPassCreateInfo = extern struct {
    s_type: t.StructureType = .render_pass_create_info,
    next: Next = null,
    flags: Flags = 0,
    attachment_count: u32 = 0,
    attachments: ?[*]const AttachmentDescription = null,
    subpass_count: u32 = 0,
    subpasses: ?[*]const SubpassDescription = null,
    dependency_count: u32 = 0,
    dependencies: ?[*]const SubpassDependency = null,
};

pub const FramebufferCreateInfo = extern struct {
    s_type: t.StructureType = .framebuffer_create_info,
    next: Next = null,
    flags: Flags = 0,
    render_pass: t.RenderPass,
    attachment_count: u32,
    attachments: [*]const t.ImageView,
    width: u32,
    height: u32,
    layers: u32 = 1,
};

pub const RenderPassBeginInfo = extern struct {
    s_type: t.StructureType = .render_pass_begin_info,
    next: Next = null,
    render_pass: t.RenderPass,
    framebuffer: t.Framebuffer,
    render_area: t.Rect2D,
    clear_value_count: u32 = 0,
    clear_values: ?[*]const t.ClearValue = null,
};

pub const MemoryBarrier = extern struct {
    s_type: t.StructureType = .memory_barrier,
    next: Next = null,
    src_access_mask: Flags,
    dst_access_mask: Flags,
};

pub const BufferMemoryBarrier = extern struct {
    s_type: t.StructureType = .buffer_memory_barrier,
    next: Next = null,
    src_access_mask: Flags,
    dst_access_mask: Flags,
    src_queue_family_index: u32 = t.queue_family_ignored,
    dst_queue_family_index: u32 = t.queue_family_ignored,
    buffer: t.Buffer,
    offset: DeviceSize = 0,
    size: DeviceSize = t.whole_size,
};

pub const ImageMemoryBarrier = extern struct {
    s_type: t.StructureType = .image_memory_barrier,
    next: Next = null,
    src_access_mask: Flags,
    dst_access_mask: Flags,
    old_layout: t.ImageLayout,
    new_layout: t.ImageLayout,
    src_queue_family_index: u32 = t.queue_family_ignored,
    dst_queue_family_index: u32 = t.queue_family_ignored,
    image: t.Image,
    subresource_range: t.ImageSubresourceRange,
};
