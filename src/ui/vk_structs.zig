//! The instance, device, query and resource structs of Vulkan 1.0 an offscreen
//! renderer uses, with the C layout of `vulkan_core.h` (`sType` first, then
//! `pNext`). Each `s_type` field has a default, so `.{ .field = ... }` builds
//! one. Names are `snake_case` versions of the C fields. Enums and flags are
//! in `vk_types.zig`, the pipeline and render pass structs in `vk_pipeline.zig`.
const t = @import("vk_types.zig");

const Flags = t.Flags;
const Bool32 = t.Bool32;
const DeviceSize = t.DeviceSize;
const Next = ?*const anyopaque;
const Names = ?[*]const [*:0]const u8;

pub const ApplicationInfo = extern struct {
    s_type: t.StructureType = .application_info,
    next: Next = null,
    application_name: ?[*:0]const u8 = null,
    application_version: u32 = 0,
    engine_name: ?[*:0]const u8 = null,
    engine_version: u32 = 0,
    api_version: u32 = t.api_version_1_0,
};

pub const InstanceCreateInfo = extern struct {
    s_type: t.StructureType = .instance_create_info,
    next: Next = null,
    flags: Flags = 0,
    application_info: ?*const ApplicationInfo = null,
    enabled_layer_count: u32 = 0,
    enabled_layer_names: Names = null,
    enabled_extension_count: u32 = 0,
    enabled_extension_names: Names = null,
};

pub const DeviceQueueCreateInfo = extern struct {
    s_type: t.StructureType = .device_queue_create_info,
    next: Next = null,
    flags: Flags = 0,
    queue_family_index: u32,
    queue_count: u32,
    queue_priorities: [*]const f32,
};

/// `VkPhysicalDeviceFeatures`: 55 `Bool32`s, all off unless set.
pub const PhysicalDeviceFeatures = extern struct {
    flags: [55]Bool32 = @splat(0),
};

pub const DeviceCreateInfo = extern struct {
    s_type: t.StructureType = .device_create_info,
    next: Next = null,
    flags: Flags = 0,
    queue_create_info_count: u32 = 0,
    queue_create_infos: ?[*]const DeviceQueueCreateInfo = null,
    enabled_layer_count: u32 = 0,
    enabled_layer_names: Names = null,
    enabled_extension_count: u32 = 0,
    enabled_extension_names: Names = null,
    enabled_features: ?*const PhysicalDeviceFeatures = null,
};

pub const PhysicalDeviceSparseProperties = extern struct {
    residency_standard_2d_block_shape: Bool32,
    residency_standard_2d_multisample_block_shape: Bool32,
    residency_standard_3d_block_shape: Bool32,
    residency_aligned_mip_size: Bool32,
    residency_non_resident_strict: Bool32,
};

pub const PhysicalDeviceLimits = extern struct {
    max_image_dimension_1d: u32,
    max_image_dimension_2d: u32,
    max_image_dimension_3d: u32,
    max_image_dimension_cube: u32,
    max_image_array_layers: u32,
    max_texel_buffer_elements: u32,
    max_uniform_buffer_range: u32,
    max_storage_buffer_range: u32,
    max_push_constants_size: u32,
    max_memory_allocation_count: u32,
    max_sampler_allocation_count: u32,
    buffer_image_granularity: DeviceSize,
    sparse_address_space_size: DeviceSize,
    max_bound_descriptor_sets: u32,
    max_per_stage_descriptor_samplers: u32,
    max_per_stage_descriptor_uniform_buffers: u32,
    max_per_stage_descriptor_storage_buffers: u32,
    max_per_stage_descriptor_sampled_images: u32,
    max_per_stage_descriptor_storage_images: u32,
    max_per_stage_descriptor_input_attachments: u32,
    max_per_stage_resources: u32,
    max_descriptor_set_samplers: u32,
    max_descriptor_set_uniform_buffers: u32,
    max_descriptor_set_uniform_buffers_dynamic: u32,
    max_descriptor_set_storage_buffers: u32,
    max_descriptor_set_storage_buffers_dynamic: u32,
    max_descriptor_set_sampled_images: u32,
    max_descriptor_set_storage_images: u32,
    max_descriptor_set_input_attachments: u32,
    max_vertex_input_attributes: u32,
    max_vertex_input_bindings: u32,
    max_vertex_input_attribute_offset: u32,
    max_vertex_input_binding_stride: u32,
    max_vertex_output_components: u32,
    max_tessellation_generation_level: u32,
    max_tessellation_patch_size: u32,
    max_tessellation_control_per_vertex_input_components: u32,
    max_tessellation_control_per_vertex_output_components: u32,
    max_tessellation_control_per_patch_output_components: u32,
    max_tessellation_control_total_output_components: u32,
    max_tessellation_evaluation_input_components: u32,
    max_tessellation_evaluation_output_components: u32,
    max_geometry_shader_invocations: u32,
    max_geometry_input_components: u32,
    max_geometry_output_components: u32,
    max_geometry_output_vertices: u32,
    max_geometry_total_output_components: u32,
    max_fragment_input_components: u32,
    max_fragment_output_attachments: u32,
    max_fragment_dual_src_attachments: u32,
    max_fragment_combined_output_resources: u32,
    max_compute_shared_memory_size: u32,
    max_compute_work_group_count: [3]u32,
    max_compute_work_group_invocations: u32,
    max_compute_work_group_size: [3]u32,
    sub_pixel_precision_bits: u32,
    sub_texel_precision_bits: u32,
    mipmap_precision_bits: u32,
    max_draw_indexed_index_value: u32,
    max_draw_indirect_count: u32,
    max_sampler_lod_bias: f32,
    max_sampler_anisotropy: f32,
    max_viewports: u32,
    max_viewport_dimensions: [2]u32,
    viewport_bounds_range: [2]f32,
    viewport_sub_pixel_bits: u32,
    min_memory_map_alignment: usize,
    min_texel_buffer_offset_alignment: DeviceSize,
    min_uniform_buffer_offset_alignment: DeviceSize,
    min_storage_buffer_offset_alignment: DeviceSize,
    min_texel_offset: i32,
    max_texel_offset: u32,
    min_texel_gather_offset: i32,
    max_texel_gather_offset: u32,
    min_interpolation_offset: f32,
    max_interpolation_offset: f32,
    sub_pixel_interpolation_offset_bits: u32,
    max_framebuffer_width: u32,
    max_framebuffer_height: u32,
    max_framebuffer_layers: u32,
    framebuffer_color_sample_counts: Flags,
    framebuffer_depth_sample_counts: Flags,
    framebuffer_stencil_sample_counts: Flags,
    framebuffer_no_attachments_sample_counts: Flags,
    max_color_attachments: u32,
    sampled_image_color_sample_counts: Flags,
    sampled_image_integer_sample_counts: Flags,
    sampled_image_depth_sample_counts: Flags,
    sampled_image_stencil_sample_counts: Flags,
    storage_image_sample_counts: Flags,
    max_sample_mask_words: u32,
    timestamp_compute_and_graphics: Bool32,
    timestamp_period: f32,
    max_clip_distances: u32,
    max_cull_distances: u32,
    max_combined_clip_and_cull_distances: u32,
    discrete_queue_priorities: u32,
    point_size_range: [2]f32,
    line_width_range: [2]f32,
    point_size_granularity: f32,
    line_width_granularity: f32,
    strict_lines: Bool32,
    standard_sample_locations: Bool32,
    optimal_buffer_copy_offset_alignment: DeviceSize,
    optimal_buffer_copy_row_pitch_alignment: DeviceSize,
    non_coherent_atom_size: DeviceSize,
};

pub const PhysicalDeviceProperties = extern struct {
    api_version: u32,
    driver_version: u32,
    vendor_id: u32,
    device_id: u32,
    device_type: t.PhysicalDeviceType,
    device_name: [t.max_physical_device_name_size]u8,
    pipeline_cache_uuid: [t.uuid_size]u8,
    limits: PhysicalDeviceLimits,
    sparse_properties: PhysicalDeviceSparseProperties,
};

pub const QueueFamilyProperties = extern struct {
    queue_flags: Flags,
    queue_count: u32,
    timestamp_valid_bits: u32,
    min_image_transfer_granularity: t.Extent3D,
};

pub const MemoryType = extern struct { property_flags: Flags, heap_index: u32 };
pub const MemoryHeap = extern struct { size: DeviceSize, flags: Flags };
pub const PhysicalDeviceMemoryProperties = extern struct {
    memory_type_count: u32,
    memory_types: [t.max_memory_types]MemoryType,
    memory_heap_count: u32,
    memory_heaps: [t.max_memory_heaps]MemoryHeap,
};

pub const FormatProperties = extern struct {
    linear_tiling_features: Flags,
    optimal_tiling_features: Flags,
    buffer_features: Flags,
};

pub const SubmitInfo = extern struct {
    s_type: t.StructureType = .submit_info,
    next: Next = null,
    wait_semaphore_count: u32 = 0,
    wait_semaphores: ?[*]const t.Semaphore = null,
    wait_dst_stage_mask: ?[*]const Flags = null,
    command_buffer_count: u32 = 0,
    command_buffers: ?[*]const t.CommandBuffer = null,
    signal_semaphore_count: u32 = 0,
    signal_semaphores: ?[*]const t.Semaphore = null,
};

pub const CommandPoolCreateInfo = extern struct {
    s_type: t.StructureType = .command_pool_create_info,
    next: Next = null,
    flags: Flags = 0,
    queue_family_index: u32,
};

pub const CommandBufferAllocateInfo = extern struct {
    s_type: t.StructureType = .command_buffer_allocate_info,
    next: Next = null,
    command_pool: t.CommandPool,
    level: t.CommandBufferLevel = .primary,
    command_buffer_count: u32,
};

pub const CommandBufferBeginInfo = extern struct {
    s_type: t.StructureType = .command_buffer_begin_info,
    next: Next = null,
    flags: Flags = 0,
    inheritance_info: ?*const anyopaque = null,
};

pub const FenceCreateInfo = extern struct {
    s_type: t.StructureType = .fence_create_info,
    next: Next = null,
    flags: Flags = 0,
};

pub const BufferCreateInfo = extern struct {
    s_type: t.StructureType = .buffer_create_info,
    next: Next = null,
    flags: Flags = 0,
    size: DeviceSize,
    usage: Flags,
    sharing_mode: t.SharingMode = .exclusive,
    queue_family_index_count: u32 = 0,
    queue_family_indices: ?[*]const u32 = null,
};

pub const ImageCreateInfo = extern struct {
    s_type: t.StructureType = .image_create_info,
    next: Next = null,
    flags: Flags = 0,
    image_type: t.ImageType = .@"2d",
    format: t.Format,
    extent: t.Extent3D,
    mip_levels: u32 = 1,
    array_layers: u32 = 1,
    samples: Flags = t.SampleCountFlags.@"1",
    tiling: t.ImageTiling = .optimal,
    usage: Flags,
    sharing_mode: t.SharingMode = .exclusive,
    queue_family_index_count: u32 = 0,
    queue_family_indices: ?[*]const u32 = null,
    initial_layout: t.ImageLayout = .undefined,
};

pub const MemoryAllocateInfo = extern struct {
    s_type: t.StructureType = .memory_allocate_info,
    next: Next = null,
    allocation_size: DeviceSize,
    memory_type_index: u32,
};

pub const MappedMemoryRange = extern struct {
    s_type: t.StructureType = .mapped_memory_range,
    next: Next = null,
    memory: t.DeviceMemory,
    offset: DeviceSize,
    size: DeviceSize,
};

pub const ImageViewCreateInfo = extern struct {
    s_type: t.StructureType = .image_view_create_info,
    next: Next = null,
    flags: Flags = 0,
    image: t.Image,
    view_type: t.ImageViewType = .@"2d",
    format: t.Format,
    components: t.ComponentMapping = .{},
    subresource_range: t.ImageSubresourceRange,
};

pub const SamplerCreateInfo = extern struct {
    s_type: t.StructureType = .sampler_create_info,
    next: Next = null,
    flags: Flags = 0,
    mag_filter: t.Filter = .nearest,
    min_filter: t.Filter = .nearest,
    mipmap_mode: t.SamplerMipmapMode = .nearest,
    address_mode_u: t.SamplerAddressMode = .clamp_to_edge,
    address_mode_v: t.SamplerAddressMode = .clamp_to_edge,
    address_mode_w: t.SamplerAddressMode = .clamp_to_edge,
    mip_lod_bias: f32 = 0,
    anisotropy_enable: Bool32 = 0,
    max_anisotropy: f32 = 1,
    compare_enable: Bool32 = 0,
    compare_op: t.CompareOp = .always,
    min_lod: f32 = 0,
    max_lod: f32 = 0,
    border_color: t.BorderColor = .float_transparent_black,
    unnormalized_coordinates: Bool32 = 0,
};

pub const ShaderModuleCreateInfo = extern struct {
    s_type: t.StructureType = .shader_module_create_info,
    next: Next = null,
    flags: Flags = 0,
    /// Size of the code in bytes.
    code_size: usize,
    code: [*]const u32,
};

pub const PipelineCacheCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_cache_create_info,
    next: Next = null,
    flags: Flags = 0,
    initial_data_size: usize = 0,
    initial_data: ?*const anyopaque = null,
};

pub const DescriptorSetLayoutBinding = extern struct {
    binding: u32,
    descriptor_type: t.DescriptorType,
    descriptor_count: u32 = 1,
    stage_flags: Flags,
    immutable_samplers: ?[*]const t.Sampler = null,
};

pub const DescriptorSetLayoutCreateInfo = extern struct {
    s_type: t.StructureType = .descriptor_set_layout_create_info,
    next: Next = null,
    flags: Flags = 0,
    binding_count: u32 = 0,
    bindings: ?[*]const DescriptorSetLayoutBinding = null,
};

pub const DescriptorPoolSize = extern struct { descriptor_type: t.DescriptorType, descriptor_count: u32 };

pub const DescriptorPoolCreateInfo = extern struct {
    s_type: t.StructureType = .descriptor_pool_create_info,
    next: Next = null,
    flags: Flags = 0,
    max_sets: u32,
    pool_size_count: u32,
    pool_sizes: [*]const DescriptorPoolSize,
};

pub const DescriptorSetAllocateInfo = extern struct {
    s_type: t.StructureType = .descriptor_set_allocate_info,
    next: Next = null,
    descriptor_pool: t.DescriptorPool,
    descriptor_set_count: u32,
    set_layouts: [*]const t.DescriptorSetLayout,
};

pub const DescriptorImageInfo = extern struct {
    sampler: t.Sampler,
    image_view: t.ImageView,
    image_layout: t.ImageLayout,
};

pub const DescriptorBufferInfo = extern struct {
    buffer: t.Buffer,
    offset: DeviceSize,
    range: DeviceSize,
};

pub const WriteDescriptorSet = extern struct {
    s_type: t.StructureType = .write_descriptor_set,
    next: Next = null,
    dst_set: t.DescriptorSet,
    dst_binding: u32,
    dst_array_element: u32 = 0,
    descriptor_count: u32 = 1,
    descriptor_type: t.DescriptorType,
    image_info: ?[*]const DescriptorImageInfo = null,
    buffer_info: ?[*]const DescriptorBufferInfo = null,
    texel_buffer_view: ?[*]const t.BufferView = null,
};

pub const PushConstantRange = extern struct { stage_flags: Flags, offset: u32, size: u32 };

pub const PipelineLayoutCreateInfo = extern struct {
    s_type: t.StructureType = .pipeline_layout_create_info,
    next: Next = null,
    flags: Flags = 0,
    set_layout_count: u32 = 0,
    set_layouts: ?[*]const t.DescriptorSetLayout = null,
    push_constant_range_count: u32 = 0,
    push_constant_ranges: ?[*]const PushConstantRange = null,
};
