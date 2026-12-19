//! The Vulkan 1.0 core types an offscreen renderer needs: handles, enums,
//! flags and the `extern struct`s of the create-infos, with the C layout
//! (field order and sizes of `vulkan_core.h`). No headers are used: this is
//! written by hand, and `vk_api.zig` loads the functions that take them.
//!
//! Dispatchable handles are pointer-sized, non-dispatchable ones 64 bits;
//! both are enums with a `null_handle` so one kind cannot stand for another.
//! Flags are `u32` with their bits in a namespace beside them.
const std = @import("std");
const builtin = @import("builtin");

/// `VKAPI_CALL`: stdcall on 32-bit Windows, the C convention elsewhere.
pub const call_conv: std.builtin.CallingConvention = if (builtin.os.tag == .windows) .winapi else .c;

pub const Flags = u32;
pub const Bool32 = u32;
pub const DeviceSize = u64;
pub const SampleMask = u32;

pub const max_physical_device_name_size = 256;
pub const uuid_size = 16;
pub const max_memory_types = 32;
pub const max_memory_heaps = 16;
pub const remaining_mip_levels = 0xFFFFFFFF;
pub const remaining_array_layers = 0xFFFFFFFF;
pub const queue_family_ignored = 0xFFFFFFFF;
pub const subpass_external = 0xFFFFFFFF;
pub const whole_size = std.math.maxInt(u64);
pub const attachment_unused = 0xFFFFFFFF;

pub fn makeVersion(major: u32, minor: u32, patch: u32) u32 {
    return (major << 22) | (minor << 12) | patch;
}
pub const api_version_1_0 = makeVersion(1, 0, 0);

// Handles.
pub const Instance = enum(usize) { null_handle = 0, _ };
pub const PhysicalDevice = enum(usize) { null_handle = 0, _ };
pub const Device = enum(usize) { null_handle = 0, _ };
pub const Queue = enum(usize) { null_handle = 0, _ };
pub const CommandBuffer = enum(usize) { null_handle = 0, _ };
pub const Semaphore = enum(u64) { null_handle = 0, _ };
pub const Fence = enum(u64) { null_handle = 0, _ };
pub const DeviceMemory = enum(u64) { null_handle = 0, _ };
pub const Buffer = enum(u64) { null_handle = 0, _ };
pub const Image = enum(u64) { null_handle = 0, _ };
pub const ImageView = enum(u64) { null_handle = 0, _ };
pub const BufferView = enum(u64) { null_handle = 0, _ };
pub const Sampler = enum(u64) { null_handle = 0, _ };
pub const ShaderModule = enum(u64) { null_handle = 0, _ };
pub const DescriptorSetLayout = enum(u64) { null_handle = 0, _ };
pub const DescriptorPool = enum(u64) { null_handle = 0, _ };
pub const DescriptorSet = enum(u64) { null_handle = 0, _ };
pub const PipelineLayout = enum(u64) { null_handle = 0, _ };
pub const PipelineCache = enum(u64) { null_handle = 0, _ };
pub const Pipeline = enum(u64) { null_handle = 0, _ };
pub const RenderPass = enum(u64) { null_handle = 0, _ };
pub const Framebuffer = enum(u64) { null_handle = 0, _ };
pub const CommandPool = enum(u64) { null_handle = 0, _ };

/// `VkAllocationCallbacks`: always passed as null.
pub const AllocationCallbacks = opaque {};

pub const Result = enum(i32) {
    success = 0,
    not_ready = 1,
    timeout = 2,
    event_set = 3,
    event_reset = 4,
    incomplete = 5,
    error_out_of_host_memory = -1,
    error_out_of_device_memory = -2,
    error_initialization_failed = -3,
    error_device_lost = -4,
    error_memory_map_failed = -5,
    error_layer_not_present = -6,
    error_extension_not_present = -7,
    error_feature_not_present = -8,
    error_incompatible_driver = -9,
    error_too_many_objects = -10,
    error_format_not_supported = -11,
    error_fragmented_pool = -12,
    error_unknown = -13,
    _,
};

pub const Error = error{
    OutOfHostMemory,
    OutOfDeviceMemory,
    InitializationFailed,
    DeviceLost,
    MemoryMapFailed,
    LayerNotPresent,
    ExtensionNotPresent,
    FeatureNotPresent,
    IncompatibleDriver,
    TooManyObjects,
    FormatNotSupported,
    FragmentedPool,
    Unknown,
};

/// Success codes (including `not_ready`, `timeout`, `incomplete`) pass; a
/// negative result becomes its error.
pub fn check(r: Result) Error!void {
    return switch (r) {
        .error_out_of_host_memory => error.OutOfHostMemory,
        .error_out_of_device_memory => error.OutOfDeviceMemory,
        .error_initialization_failed => error.InitializationFailed,
        .error_device_lost => error.DeviceLost,
        .error_memory_map_failed => error.MemoryMapFailed,
        .error_layer_not_present => error.LayerNotPresent,
        .error_extension_not_present => error.ExtensionNotPresent,
        .error_feature_not_present => error.FeatureNotPresent,
        .error_incompatible_driver => error.IncompatibleDriver,
        .error_too_many_objects => error.TooManyObjects,
        .error_format_not_supported => error.FormatNotSupported,
        .error_fragmented_pool => error.FragmentedPool,
        else => if (@backingInt(r) < 0) error.Unknown else {},
    };
}

pub const StructureType = enum(i32) {
    application_info = 0,
    instance_create_info = 1,
    device_queue_create_info = 2,
    device_create_info = 3,
    submit_info = 4,
    memory_allocate_info = 5,
    mapped_memory_range = 6,
    fence_create_info = 8,
    buffer_create_info = 12,
    image_create_info = 14,
    image_view_create_info = 15,
    shader_module_create_info = 16,
    pipeline_cache_create_info = 17,
    pipeline_shader_stage_create_info = 18,
    pipeline_vertex_input_state_create_info = 19,
    pipeline_input_assembly_state_create_info = 20,
    pipeline_tessellation_state_create_info = 21,
    pipeline_viewport_state_create_info = 22,
    pipeline_rasterization_state_create_info = 23,
    pipeline_multisample_state_create_info = 24,
    pipeline_depth_stencil_state_create_info = 25,
    pipeline_color_blend_state_create_info = 26,
    pipeline_dynamic_state_create_info = 27,
    graphics_pipeline_create_info = 28,
    pipeline_layout_create_info = 30,
    sampler_create_info = 31,
    descriptor_set_layout_create_info = 32,
    descriptor_pool_create_info = 33,
    descriptor_set_allocate_info = 34,
    write_descriptor_set = 35,
    framebuffer_create_info = 37,
    render_pass_create_info = 38,
    command_pool_create_info = 39,
    command_buffer_allocate_info = 40,
    command_buffer_begin_info = 42,
    render_pass_begin_info = 43,
    buffer_memory_barrier = 44,
    image_memory_barrier = 45,
    memory_barrier = 46,
    _,
};

pub const Format = enum(i32) {
    undefined = 0,
    r8_unorm = 9,
    r8g8b8a8_unorm = 37,
    b8g8r8a8_unorm = 44,
    r32g32b32a32_sfloat = 109,
    _,
};

pub const ImageLayout = enum(i32) {
    undefined = 0,
    general = 1,
    color_attachment_optimal = 2,
    depth_stencil_attachment_optimal = 3,
    depth_stencil_read_only_optimal = 4,
    shader_read_only_optimal = 5,
    transfer_src_optimal = 6,
    transfer_dst_optimal = 7,
    preinitialized = 8,
    _,
};

pub const PhysicalDeviceType = enum(i32) { other = 0, integrated_gpu = 1, discrete_gpu = 2, virtual_gpu = 3, cpu = 4, _ };
pub const ImageType = enum(i32) { @"1d" = 0, @"2d" = 1, @"3d" = 2, _ };
pub const ImageViewType = enum(i32) { @"1d" = 0, @"2d" = 1, @"3d" = 2, cube = 3, @"1d_array" = 4, @"2d_array" = 5, cube_array = 6, _ };
pub const ImageTiling = enum(i32) { optimal = 0, linear = 1, _ };
pub const SharingMode = enum(i32) { exclusive = 0, concurrent = 1, _ };
pub const ComponentSwizzle = enum(i32) { identity = 0, zero = 1, one = 2, r = 3, g = 4, b = 5, a = 6, _ };
pub const Filter = enum(i32) { nearest = 0, linear = 1, _ };
pub const SamplerMipmapMode = enum(i32) { nearest = 0, linear = 1, _ };
pub const SamplerAddressMode = enum(i32) { repeat = 0, mirrored_repeat = 1, clamp_to_edge = 2, clamp_to_border = 3, _ };
pub const BorderColor = enum(i32) { float_transparent_black = 0, int_transparent_black = 1, float_opaque_black = 2, int_opaque_black = 3, float_opaque_white = 4, int_opaque_white = 5, _ };
pub const CompareOp = enum(i32) { never = 0, less = 1, equal = 2, less_or_equal = 3, greater = 4, not_equal = 5, greater_or_equal = 6, always = 7, _ };
pub const DescriptorType = enum(i32) { sampler = 0, combined_image_sampler = 1, sampled_image = 2, storage_image = 3, uniform_texel_buffer = 4, storage_texel_buffer = 5, uniform_buffer = 6, storage_buffer = 7, uniform_buffer_dynamic = 8, storage_buffer_dynamic = 9, input_attachment = 10, _ };
pub const CommandBufferLevel = enum(i32) { primary = 0, secondary = 1, _ };
pub const PipelineBindPoint = enum(i32) { graphics = 0, compute = 1, _ };
pub const PrimitiveTopology = enum(i32) { point_list = 0, line_list = 1, line_strip = 2, triangle_list = 3, triangle_strip = 4, triangle_fan = 5, _ };
pub const PolygonMode = enum(i32) { fill = 0, line = 1, point = 2, _ };
pub const FrontFace = enum(i32) { counter_clockwise = 0, clockwise = 1, _ };
pub const LogicOp = enum(i32) { clear = 0, copy = 3, _ };
pub const VertexInputRate = enum(i32) { vertex = 0, instance = 1, _ };
pub const DynamicState = enum(i32) { viewport = 0, scissor = 1, line_width = 2, _ };
pub const AttachmentLoadOp = enum(i32) { load = 0, clear = 1, dont_care = 2, _ };
pub const AttachmentStoreOp = enum(i32) { store = 0, dont_care = 1, _ };
pub const SubpassContents = enum(i32) { @"inline" = 0, secondary_command_buffers = 1, _ };
pub const IndexType = enum(i32) { uint16 = 0, uint32 = 1, _ };

pub const BlendFactor = enum(i32) {
    zero = 0,
    one = 1,
    src_color = 2,
    one_minus_src_color = 3,
    dst_color = 4,
    one_minus_dst_color = 5,
    src_alpha = 6,
    one_minus_src_alpha = 7,
    dst_alpha = 8,
    one_minus_dst_alpha = 9,
    constant_color = 10,
    one_minus_constant_color = 11,
    constant_alpha = 12,
    one_minus_constant_alpha = 13,
    src_alpha_saturate = 14,
    _,
};
pub const BlendOp = enum(i32) { add = 0, subtract = 1, reverse_subtract = 2, min = 3, max = 4, _ };

// Flags: each namespace holds the bits of one `Vk...Flags`.
pub const QueueFlags = struct {
    pub const graphics: Flags = 0x1;
    pub const compute: Flags = 0x2;
    pub const transfer: Flags = 0x4;
};
pub const MemoryPropertyFlags = struct {
    pub const device_local: Flags = 0x1;
    pub const host_visible: Flags = 0x2;
    pub const host_coherent: Flags = 0x4;
    pub const host_cached: Flags = 0x8;
};
pub const BufferUsageFlags = struct {
    pub const transfer_src: Flags = 0x1;
    pub const transfer_dst: Flags = 0x2;
    pub const uniform_texel_buffer: Flags = 0x4;
    pub const storage_texel_buffer: Flags = 0x8;
    pub const uniform_buffer: Flags = 0x10;
    pub const storage_buffer: Flags = 0x20;
    pub const index_buffer: Flags = 0x40;
    pub const vertex_buffer: Flags = 0x80;
};
pub const ImageUsageFlags = struct {
    pub const transfer_src: Flags = 0x1;
    pub const transfer_dst: Flags = 0x2;
    pub const sampled: Flags = 0x4;
    pub const storage: Flags = 0x8;
    pub const color_attachment: Flags = 0x10;
    pub const depth_stencil_attachment: Flags = 0x20;
    pub const input_attachment: Flags = 0x80;
};
pub const ImageAspectFlags = struct {
    pub const color: Flags = 0x1;
    pub const depth: Flags = 0x2;
    pub const stencil: Flags = 0x4;
};
pub const SampleCountFlags = struct {
    pub const @"1": Flags = 0x1;
    pub const @"2": Flags = 0x2;
    pub const @"4": Flags = 0x4;
};
pub const AccessFlags = struct {
    pub const indirect_command_read: Flags = 0x1;
    pub const index_read: Flags = 0x2;
    pub const vertex_attribute_read: Flags = 0x4;
    pub const uniform_read: Flags = 0x8;
    pub const input_attachment_read: Flags = 0x10;
    pub const shader_read: Flags = 0x20;
    pub const shader_write: Flags = 0x40;
    pub const color_attachment_read: Flags = 0x80;
    pub const color_attachment_write: Flags = 0x100;
    pub const depth_stencil_attachment_read: Flags = 0x200;
    pub const depth_stencil_attachment_write: Flags = 0x400;
    pub const transfer_read: Flags = 0x800;
    pub const transfer_write: Flags = 0x1000;
    pub const host_read: Flags = 0x2000;
    pub const host_write: Flags = 0x4000;
    pub const memory_read: Flags = 0x8000;
    pub const memory_write: Flags = 0x10000;
};
pub const PipelineStageFlags = struct {
    pub const top_of_pipe: Flags = 0x1;
    pub const draw_indirect: Flags = 0x2;
    pub const vertex_input: Flags = 0x4;
    pub const vertex_shader: Flags = 0x8;
    pub const fragment_shader: Flags = 0x80;
    pub const early_fragment_tests: Flags = 0x100;
    pub const late_fragment_tests: Flags = 0x200;
    pub const color_attachment_output: Flags = 0x400;
    pub const compute_shader: Flags = 0x800;
    pub const transfer: Flags = 0x1000;
    pub const bottom_of_pipe: Flags = 0x2000;
    pub const host: Flags = 0x4000;
    pub const all_graphics: Flags = 0x8000;
    pub const all_commands: Flags = 0x10000;
};
pub const ShaderStageFlags = struct {
    pub const vertex: Flags = 0x1;
    pub const fragment: Flags = 0x10;
    pub const compute: Flags = 0x20;
    pub const all_graphics: Flags = 0x1F;
    pub const all: Flags = 0x7FFFFFFF;
};
pub const ColorComponentFlags = struct {
    pub const r: Flags = 0x1;
    pub const g: Flags = 0x2;
    pub const b: Flags = 0x4;
    pub const a: Flags = 0x8;
    pub const rgba: Flags = 0xF;
};
pub const CullModeFlags = struct {
    pub const none: Flags = 0;
    pub const front: Flags = 1;
    pub const back: Flags = 2;
    pub const front_and_back: Flags = 3;
};
pub const FormatFeatureFlags = struct {
    pub const sampled_image: Flags = 0x1;
    pub const storage_image: Flags = 0x2;
    pub const color_attachment: Flags = 0x80;
    pub const color_attachment_blend: Flags = 0x100;
    pub const blit_src: Flags = 0x400;
    pub const blit_dst: Flags = 0x800;
    pub const sampled_image_filter_linear: Flags = 0x1000;
};
pub const CommandPoolCreateFlags = struct {
    pub const transient: Flags = 0x1;
    pub const reset_command_buffer: Flags = 0x2;
};
pub const CommandBufferUsageFlags = struct {
    pub const one_time_submit: Flags = 0x1;
};
pub const FenceCreateFlags = struct {
    pub const signaled: Flags = 0x1;
};
pub const DescriptorPoolCreateFlags = struct {
    pub const free_descriptor_set: Flags = 0x1;
};
pub const DependencyFlags = struct {
    pub const by_region: Flags = 0x1;
};

// Plain structs.
pub const Extent2D = extern struct { width: u32, height: u32 };
pub const Extent3D = extern struct { width: u32, height: u32, depth: u32 };
pub const Offset2D = extern struct { x: i32, y: i32 };
pub const Offset3D = extern struct { x: i32, y: i32, z: i32 };
pub const Rect2D = extern struct { offset: Offset2D, extent: Extent2D };
pub const Viewport = extern struct { x: f32, y: f32, width: f32, height: f32, min_depth: f32, max_depth: f32 };

pub const ClearColorValue = extern union { float32: [4]f32, int32: [4]i32, uint32: [4]u32 };
pub const ClearDepthStencilValue = extern struct { depth: f32, stencil: u32 };
pub const ClearValue = extern union { color: ClearColorValue, depth_stencil: ClearDepthStencilValue };

pub const ComponentMapping = extern struct {
    r: ComponentSwizzle = .identity,
    g: ComponentSwizzle = .identity,
    b: ComponentSwizzle = .identity,
    a: ComponentSwizzle = .identity,
};
pub const ImageSubresourceRange = extern struct {
    aspect_mask: Flags,
    base_mip_level: u32,
    level_count: u32,
    base_array_layer: u32,
    layer_count: u32,
};
pub const ImageSubresourceLayers = extern struct {
    aspect_mask: Flags,
    mip_level: u32,
    base_array_layer: u32,
    layer_count: u32,
};
pub const MemoryRequirements = extern struct { size: DeviceSize, alignment: DeviceSize, memory_type_bits: u32 };
pub const BufferCopy = extern struct { src_offset: DeviceSize, dst_offset: DeviceSize, size: DeviceSize };
pub const BufferImageCopy = extern struct {
    buffer_offset: DeviceSize,
    buffer_row_length: u32,
    buffer_image_height: u32,
    image_subresource: ImageSubresourceLayers,
    image_offset: Offset3D,
    image_extent: Extent3D,
};
pub const ImageBlit = extern struct {
    src_subresource: ImageSubresourceLayers,
    src_offsets: [2]Offset3D,
    dst_subresource: ImageSubresourceLayers,
    dst_offsets: [2]Offset3D,
};
