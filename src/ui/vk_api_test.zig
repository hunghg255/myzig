//! `vk_api.zig` against a real driver (Mesa's lavapipe in the container):
//! instance, physical device, graphics queue family, device and queue.
//! Skipped where there is no Vulkan loader or no device.
const std = @import("std");
const vk = @import("vk_api.zig");

test {
    std.testing.refAllDecls(vk);
    std.testing.refAllDecls(vk.types);
    std.testing.refAllDecls(vk.structs);
    std.testing.refAllDecls(vk.pipeline);
}

test "vk_api: layouts of the structs the driver reads" {
    const st = vk.structs;
    try std.testing.expectEqual(@as(usize, 504), @sizeOf(st.PhysicalDeviceLimits));
    try std.testing.expectEqual(@as(usize, 824), @sizeOf(st.PhysicalDeviceProperties));
    try std.testing.expectEqual(@as(usize, 520), @sizeOf(st.PhysicalDeviceMemoryProperties));
    try std.testing.expectEqual(@as(usize, 220), @sizeOf(st.PhysicalDeviceFeatures));
}

test "vk_api: instance, device and queue on the first driver" {
    const gpa = std.testing.allocator;
    const global = vk.load() catch return error.SkipZigTest;

    const app: vk.structs.ApplicationInfo = .{ .application_name = "myzig-test" };
    const info: vk.structs.InstanceCreateInfo = .{ .application_info = &app };
    var instance: vk.types.Instance = .null_handle;
    vk.check(global.vkCreateInstance(&info, null, &instance)) catch return error.SkipZigTest;
    const inst = try vk.loadInstance(instance);
    defer inst.vkDestroyInstance(instance, null);

    var count: u32 = 0;
    try vk.check(inst.vkEnumeratePhysicalDevices(instance, &count, null));
    if (count == 0) return error.SkipZigTest;
    const devices = try gpa.alloc(vk.types.PhysicalDevice, count);
    defer gpa.free(devices);
    try vk.check(inst.vkEnumeratePhysicalDevices(instance, &count, devices.ptr));

    var props: vk.structs.PhysicalDeviceProperties = undefined;
    inst.vkGetPhysicalDeviceProperties(devices[0], &props);
    try std.testing.expect(props.api_version >= vk.types.api_version_1_0);
    try std.testing.expect(props.device_name[0] != 0);
    try std.testing.expect(props.limits.max_push_constants_size >= 128);

    var mem: vk.structs.PhysicalDeviceMemoryProperties = undefined;
    inst.vkGetPhysicalDeviceMemoryProperties(devices[0], &mem);
    try std.testing.expect(mem.memory_type_count > 0);
    var fmt: vk.structs.FormatProperties = undefined;
    inst.vkGetPhysicalDeviceFormatProperties(devices[0], .r8g8b8a8_unorm, &fmt);
    try std.testing.expect(fmt.optimal_tiling_features & vk.types.FormatFeatureFlags.color_attachment != 0);

    var families: u32 = 0;
    inst.vkGetPhysicalDeviceQueueFamilyProperties(devices[0], &families, null);
    const props_list = try gpa.alloc(vk.structs.QueueFamilyProperties, families);
    defer gpa.free(props_list);
    inst.vkGetPhysicalDeviceQueueFamilyProperties(devices[0], &families, props_list.ptr);
    const family: u32 = for (props_list[0..families], 0..) |f, i| {
        if (f.queue_flags & vk.types.QueueFlags.graphics != 0) break @intCast(i);
    } else return error.SkipZigTest;

    const priority: f32 = 1;
    const queue_info: vk.structs.DeviceQueueCreateInfo = .{
        .queue_family_index = family,
        .queue_count = 1,
        .queue_priorities = @ptrCast(&priority),
    };
    const device_info: vk.structs.DeviceCreateInfo = .{
        .queue_create_info_count = 1,
        .queue_create_infos = @ptrCast(&queue_info),
    };
    var device: vk.types.Device = .null_handle;
    try vk.check(inst.vkCreateDevice(devices[0], &device_info, null, &device));
    const dev = try vk.loadDevice(&inst, device);
    defer dev.vkDestroyDevice(device, null);

    var queue: vk.types.Queue = .null_handle;
    dev.vkGetDeviceQueue(device, family, 0, &queue);
    try std.testing.expect(queue != .null_handle);
    try vk.check(dev.vkQueueWaitIdle(queue));
    try vk.check(dev.vkDeviceWaitIdle(device));
}
