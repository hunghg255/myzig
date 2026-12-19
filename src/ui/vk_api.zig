//! Vulkan 1.0, loaded when the first renderer is made: no headers and no
//! libraries at build time. The loader is `libvulkan.so.1` on Linux and
//! `vulkan-1.dll` on Windows; elsewhere `load` fails with `error.Unsupported`.
//!
//! Functions come in the spec's three levels. `Global` ones need nothing
//! (`vkCreateInstance`), `InstanceFns` ones need an instance and `DeviceFns`
//! ones a device, each loaded by its field's name: the first through
//! `vkGetInstanceProcAddr`, the second and third through the previous
//! level's `vkGetDeviceProcAddr`. A field with an optional type may be
//! missing (older loaders); any other missing function is an error.
//!
//! Types are in `vk_types.zig` (handles, enums, flags), `vk_structs.zig` and
//! `vk_pipeline.zig` (structs); this file re-exports them as `types`,
//! `structs` and `pipeline`.
const std = @import("std");
const builtin = @import("builtin");

pub const types = @import("vk_types.zig");
pub const structs = @import("vk_structs.zig");
pub const pipeline = @import("vk_pipeline.zig");
pub const check = types.check;
pub const Error = types.Error;

const t = types;
const s = structs;
const p = pipeline;
const cc = t.call_conv;
const Allocator = ?*const t.AllocationCallbacks;
const Result = t.Result;

/// Functions that need no instance.
pub const Global = struct {
    vkCreateInstance: *const fn (info: *const s.InstanceCreateInfo, alloc: Allocator, out: *t.Instance) callconv(cc) Result,
    vkEnumerateInstanceExtensionProperties: *const fn (layer: ?[*:0]const u8, count: *u32, props: ?*anyopaque) callconv(cc) Result,
    /// Vulkan 1.1; absent on a 1.0 loader, which is a 1.0 instance.
    vkEnumerateInstanceVersion: ?*const fn (out: *u32) callconv(cc) Result = null,
};

pub const InstanceFns = struct {
    vkDestroyInstance: *const fn (instance: t.Instance, alloc: Allocator) callconv(cc) void,
    vkEnumeratePhysicalDevices: *const fn (instance: t.Instance, count: *u32, out: ?[*]t.PhysicalDevice) callconv(cc) Result,
    vkGetPhysicalDeviceProperties: *const fn (pd: t.PhysicalDevice, out: *s.PhysicalDeviceProperties) callconv(cc) void,
    vkGetPhysicalDeviceQueueFamilyProperties: *const fn (pd: t.PhysicalDevice, count: *u32, out: ?[*]s.QueueFamilyProperties) callconv(cc) void,
    vkGetPhysicalDeviceMemoryProperties: *const fn (pd: t.PhysicalDevice, out: *s.PhysicalDeviceMemoryProperties) callconv(cc) void,
    vkGetPhysicalDeviceFormatProperties: *const fn (pd: t.PhysicalDevice, format: t.Format, out: *s.FormatProperties) callconv(cc) void,
    vkCreateDevice: *const fn (pd: t.PhysicalDevice, info: *const s.DeviceCreateInfo, alloc: Allocator, out: *t.Device) callconv(cc) Result,
    vkGetDeviceProcAddr: *const fn (device: t.Device, name: [*:0]const u8) callconv(cc) ?*const anyopaque,
};

pub const DeviceFns = struct {
    vkDestroyDevice: *const fn (device: t.Device, alloc: Allocator) callconv(cc) void,
    vkGetDeviceQueue: *const fn (device: t.Device, family: u32, index: u32, out: *t.Queue) callconv(cc) void,
    vkQueueSubmit: *const fn (queue: t.Queue, count: u32, submits: [*]const s.SubmitInfo, fence: t.Fence) callconv(cc) Result,
    vkQueueWaitIdle: *const fn (queue: t.Queue) callconv(cc) Result,
    vkDeviceWaitIdle: *const fn (device: t.Device) callconv(cc) Result,

    vkCreateCommandPool: *const fn (device: t.Device, info: *const s.CommandPoolCreateInfo, alloc: Allocator, out: *t.CommandPool) callconv(cc) Result,
    vkDestroyCommandPool: *const fn (device: t.Device, pool: t.CommandPool, alloc: Allocator) callconv(cc) void,
    vkAllocateCommandBuffers: *const fn (device: t.Device, info: *const s.CommandBufferAllocateInfo, out: [*]t.CommandBuffer) callconv(cc) Result,
    vkFreeCommandBuffers: *const fn (device: t.Device, pool: t.CommandPool, count: u32, buffers: [*]const t.CommandBuffer) callconv(cc) void,
    vkBeginCommandBuffer: *const fn (cb: t.CommandBuffer, info: *const s.CommandBufferBeginInfo) callconv(cc) Result,
    vkEndCommandBuffer: *const fn (cb: t.CommandBuffer) callconv(cc) Result,
    vkResetCommandPool: *const fn (device: t.Device, pool: t.CommandPool, flags: t.Flags) callconv(cc) Result,

    vkCreateFence: *const fn (device: t.Device, info: *const s.FenceCreateInfo, alloc: Allocator, out: *t.Fence) callconv(cc) Result,
    vkDestroyFence: *const fn (device: t.Device, fence: t.Fence, alloc: Allocator) callconv(cc) void,
    vkWaitForFences: *const fn (device: t.Device, count: u32, fences: [*]const t.Fence, wait_all: t.Bool32, timeout: u64) callconv(cc) Result,
    vkResetFences: *const fn (device: t.Device, count: u32, fences: [*]const t.Fence) callconv(cc) Result,

    vkCreateBuffer: *const fn (device: t.Device, info: *const s.BufferCreateInfo, alloc: Allocator, out: *t.Buffer) callconv(cc) Result,
    vkDestroyBuffer: *const fn (device: t.Device, buffer: t.Buffer, alloc: Allocator) callconv(cc) void,
    vkGetBufferMemoryRequirements: *const fn (device: t.Device, buffer: t.Buffer, out: *t.MemoryRequirements) callconv(cc) void,
    vkBindBufferMemory: *const fn (device: t.Device, buffer: t.Buffer, memory: t.DeviceMemory, offset: t.DeviceSize) callconv(cc) Result,
    vkCreateImage: *const fn (device: t.Device, info: *const s.ImageCreateInfo, alloc: Allocator, out: *t.Image) callconv(cc) Result,
    vkDestroyImage: *const fn (device: t.Device, image: t.Image, alloc: Allocator) callconv(cc) void,
    vkGetImageMemoryRequirements: *const fn (device: t.Device, image: t.Image, out: *t.MemoryRequirements) callconv(cc) void,
    vkBindImageMemory: *const fn (device: t.Device, image: t.Image, memory: t.DeviceMemory, offset: t.DeviceSize) callconv(cc) Result,
    vkAllocateMemory: *const fn (device: t.Device, info: *const s.MemoryAllocateInfo, alloc: Allocator, out: *t.DeviceMemory) callconv(cc) Result,
    vkFreeMemory: *const fn (device: t.Device, memory: t.DeviceMemory, alloc: Allocator) callconv(cc) void,
    vkMapMemory: *const fn (device: t.Device, memory: t.DeviceMemory, offset: t.DeviceSize, size: t.DeviceSize, flags: t.Flags, out: *?*anyopaque) callconv(cc) Result,
    vkUnmapMemory: *const fn (device: t.Device, memory: t.DeviceMemory) callconv(cc) void,
    vkFlushMappedMemoryRanges: *const fn (device: t.Device, count: u32, ranges: [*]const s.MappedMemoryRange) callconv(cc) Result,
    vkCreateImageView: *const fn (device: t.Device, info: *const s.ImageViewCreateInfo, alloc: Allocator, out: *t.ImageView) callconv(cc) Result,
    vkDestroyImageView: *const fn (device: t.Device, view: t.ImageView, alloc: Allocator) callconv(cc) void,
    vkCreateSampler: *const fn (device: t.Device, info: *const s.SamplerCreateInfo, alloc: Allocator, out: *t.Sampler) callconv(cc) Result,
    vkDestroySampler: *const fn (device: t.Device, sampler: t.Sampler, alloc: Allocator) callconv(cc) void,

    vkCreateShaderModule: *const fn (device: t.Device, info: *const s.ShaderModuleCreateInfo, alloc: Allocator, out: *t.ShaderModule) callconv(cc) Result,
    vkDestroyShaderModule: *const fn (device: t.Device, module: t.ShaderModule, alloc: Allocator) callconv(cc) void,
    vkCreateDescriptorSetLayout: *const fn (device: t.Device, info: *const s.DescriptorSetLayoutCreateInfo, alloc: Allocator, out: *t.DescriptorSetLayout) callconv(cc) Result,
    vkDestroyDescriptorSetLayout: *const fn (device: t.Device, layout: t.DescriptorSetLayout, alloc: Allocator) callconv(cc) void,
    vkCreateDescriptorPool: *const fn (device: t.Device, info: *const s.DescriptorPoolCreateInfo, alloc: Allocator, out: *t.DescriptorPool) callconv(cc) Result,
    vkDestroyDescriptorPool: *const fn (device: t.Device, pool: t.DescriptorPool, alloc: Allocator) callconv(cc) void,
    vkResetDescriptorPool: *const fn (device: t.Device, pool: t.DescriptorPool, flags: t.Flags) callconv(cc) Result,
    vkAllocateDescriptorSets: *const fn (device: t.Device, info: *const s.DescriptorSetAllocateInfo, out: [*]t.DescriptorSet) callconv(cc) Result,
    vkUpdateDescriptorSets: *const fn (device: t.Device, write_count: u32, writes: ?[*]const s.WriteDescriptorSet, copy_count: u32, copies: ?*const anyopaque) callconv(cc) void,
    vkCreatePipelineLayout: *const fn (device: t.Device, info: *const s.PipelineLayoutCreateInfo, alloc: Allocator, out: *t.PipelineLayout) callconv(cc) Result,
    vkDestroyPipelineLayout: *const fn (device: t.Device, layout: t.PipelineLayout, alloc: Allocator) callconv(cc) void,
    vkCreateGraphicsPipelines: *const fn (device: t.Device, cache: t.PipelineCache, count: u32, infos: [*]const p.GraphicsPipelineCreateInfo, alloc: Allocator, out: [*]t.Pipeline) callconv(cc) Result,
    vkDestroyPipeline: *const fn (device: t.Device, pipeline: t.Pipeline, alloc: Allocator) callconv(cc) void,
    vkCreatePipelineCache: *const fn (device: t.Device, info: *const s.PipelineCacheCreateInfo, alloc: Allocator, out: *t.PipelineCache) callconv(cc) Result,
    vkDestroyPipelineCache: *const fn (device: t.Device, cache: t.PipelineCache, alloc: Allocator) callconv(cc) void,
    vkGetPipelineCacheData: *const fn (device: t.Device, cache: t.PipelineCache, size: *usize, data: ?*anyopaque) callconv(cc) Result,
    vkCreateRenderPass: *const fn (device: t.Device, info: *const p.RenderPassCreateInfo, alloc: Allocator, out: *t.RenderPass) callconv(cc) Result,
    vkDestroyRenderPass: *const fn (device: t.Device, pass: t.RenderPass, alloc: Allocator) callconv(cc) void,
    vkCreateFramebuffer: *const fn (device: t.Device, info: *const p.FramebufferCreateInfo, alloc: Allocator, out: *t.Framebuffer) callconv(cc) Result,
    vkDestroyFramebuffer: *const fn (device: t.Device, fb: t.Framebuffer, alloc: Allocator) callconv(cc) void,

    vkCmdBeginRenderPass: *const fn (cb: t.CommandBuffer, info: *const p.RenderPassBeginInfo, contents: t.SubpassContents) callconv(cc) void,
    vkCmdEndRenderPass: *const fn (cb: t.CommandBuffer) callconv(cc) void,
    vkCmdBindPipeline: *const fn (cb: t.CommandBuffer, point: t.PipelineBindPoint, pipeline: t.Pipeline) callconv(cc) void,
    vkCmdBindDescriptorSets: *const fn (cb: t.CommandBuffer, point: t.PipelineBindPoint, layout: t.PipelineLayout, first: u32, count: u32, sets: [*]const t.DescriptorSet, dyn_count: u32, dyn_offsets: ?[*]const u32) callconv(cc) void,
    vkCmdBindVertexBuffers: *const fn (cb: t.CommandBuffer, first: u32, count: u32, buffers: [*]const t.Buffer, offsets: [*]const t.DeviceSize) callconv(cc) void,
    vkCmdPushConstants: *const fn (cb: t.CommandBuffer, layout: t.PipelineLayout, stages: t.Flags, offset: u32, size: u32, values: *const anyopaque) callconv(cc) void,
    vkCmdSetViewport: *const fn (cb: t.CommandBuffer, first: u32, count: u32, viewports: [*]const t.Viewport) callconv(cc) void,
    vkCmdSetScissor: *const fn (cb: t.CommandBuffer, first: u32, count: u32, scissors: [*]const t.Rect2D) callconv(cc) void,
    vkCmdDraw: *const fn (cb: t.CommandBuffer, vertices: u32, instances: u32, first_vertex: u32, first_instance: u32) callconv(cc) void,
    vkCmdPipelineBarrier: *const fn (
        cb: t.CommandBuffer,
        src_stages: t.Flags,
        dst_stages: t.Flags,
        dependency: t.Flags,
        memory_count: u32,
        memory: ?[*]const p.MemoryBarrier,
        buffer_count: u32,
        buffer: ?[*]const p.BufferMemoryBarrier,
        image_count: u32,
        image: ?[*]const p.ImageMemoryBarrier,
    ) callconv(cc) void,
    vkCmdCopyBuffer: *const fn (cb: t.CommandBuffer, src: t.Buffer, dst: t.Buffer, count: u32, regions: [*]const t.BufferCopy) callconv(cc) void,
    vkCmdCopyBufferToImage: *const fn (cb: t.CommandBuffer, src: t.Buffer, dst: t.Image, layout: t.ImageLayout, count: u32, regions: [*]const t.BufferImageCopy) callconv(cc) void,
    vkCmdCopyImageToBuffer: *const fn (cb: t.CommandBuffer, src: t.Image, layout: t.ImageLayout, dst: t.Buffer, count: u32, regions: [*]const t.BufferImageCopy) callconv(cc) void,
    vkCmdClearColorImage: *const fn (cb: t.CommandBuffer, image: t.Image, layout: t.ImageLayout, color: *const t.ClearColorValue, count: u32, ranges: [*]const t.ImageSubresourceRange) callconv(cc) void,
    vkCmdBlitImage: *const fn (cb: t.CommandBuffer, src: t.Image, src_layout: t.ImageLayout, dst: t.Image, dst_layout: t.ImageLayout, count: u32, regions: [*]const t.ImageBlit, filter: t.Filter) callconv(cc) void,
};

pub const LoadError = error{Unsupported};

/// Whether this OS can have a Vulkan loader (false on macOS and the web).
pub const supported = builtin.os.tag == .linux or builtin.os.tag == .windows;

const GetInstanceProc = *const fn (instance: t.Instance, name: [*:0]const u8) callconv(cc) ?*const anyopaque;

extern "kernel32" fn LoadLibraryW(path: [*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(module: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*const anyopaque;

var get_instance_proc: ?GetInstanceProc = null;
var global_fns: Global = undefined;

/// Opens the Vulkan loader and returns the global functions, or
/// `error.Unsupported` where there is no loader (the OS, or none installed).
/// Safe to call again: the loader is opened once.
pub fn load() LoadError!*const Global {
    if (get_instance_proc != null) return &global_fns;
    const get: GetInstanceProc = switch (builtin.os.tag) {
        .linux => blk: {
            const lib = std.c.dlopen("libvulkan.so.1", .{ .NOW = true }) orelse return error.Unsupported;
            break :blk @ptrCast(@alignCast(std.c.dlsym(lib, "vkGetInstanceProcAddr") orelse return error.Unsupported));
        },
        .windows => blk: {
            const lib = LoadLibraryW(std.unicode.utf8ToUtf16LeStringLiteral("vulkan-1.dll")) orelse return error.Unsupported;
            break :blk @ptrCast(@alignCast(GetProcAddress(lib, "vkGetInstanceProcAddr") orelse return error.Unsupported));
        },
        else => return error.Unsupported,
    };
    fill(&global_fns, struct {
        get: GetInstanceProc,
        fn lookup(self: @This(), name: [*:0]const u8) ?*const anyopaque {
            return self.get(.null_handle, name);
        }
    }{ .get = get }) catch return error.Unsupported;
    get_instance_proc = get;
    return &global_fns;
}

/// Loads the instance-level functions of `instance`.
pub fn loadInstance(instance: t.Instance) LoadError!InstanceFns {
    var fns: InstanceFns = undefined;
    const get = get_instance_proc orelse return error.Unsupported;
    fill(&fns, struct {
        get: GetInstanceProc,
        instance: t.Instance,
        fn lookup(self: @This(), name: [*:0]const u8) ?*const anyopaque {
            return self.get(self.instance, name);
        }
    }{ .get = get, .instance = instance }) catch return error.Unsupported;
    return fns;
}

/// Loads the device-level functions of `device`, created from `instance_fns`.
pub fn loadDevice(instance_fns: *const InstanceFns, device: t.Device) LoadError!DeviceFns {
    var fns: DeviceFns = undefined;
    fill(&fns, struct {
        get: @TypeOf(instance_fns.vkGetDeviceProcAddr),
        device: t.Device,
        fn lookup(self: @This(), name: [*:0]const u8) ?*const anyopaque {
            return self.get(self.device, name);
        }
    }{ .get = instance_fns.vkGetDeviceProcAddr, .device = device }) catch return error.Unsupported;
    return fns;
}

/// Sets each field of `out` from `lookup.lookup(name)`; an optional field is
/// null when missing, any other missing function is `error.Missing` (and is
/// logged).
fn fill(out: anytype, lookup: anytype) error{Missing}!void {
    const T = @typeInfo(@TypeOf(out)).pointer.child;
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        const F = @FieldType(T, name);
        const sym = lookup.lookup(name);
        if (@typeInfo(F) == .optional) {
            @field(out, name) = @ptrCast(@alignCast(sym));
        } else {
            @field(out, name) = @ptrCast(@alignCast(sym orelse {
                std.log.info("myzig: Vulkan lacks {s}", .{name});
                return error.Missing;
            }));
        }
    }
}
