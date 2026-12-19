//! The Vulkan renderer's pipeline cache (`vk.zig`), kept in a file between
//! runs: the driver compiles the pipelines' shaders once, and later runs
//! hand it what it compiled. A file is used only when its header is the
//! device's (Vulkan's `VkPipelineCacheHeaderVersionOne`: its size, version
//! 1, the vendor and device ids and the driver's cache UUID); anything
//! else, a missing, short or foreign file, starts an empty cache, as a new
//! driver or another GPU must. Saved whole, through a temporary file
//! renamed over the old one, so a run cut short never leaves half a file.
const std = @import("std");
const vk = @import("vk_api.zig");

const t = vk.types;
const s = vk.structs;

/// `VkPipelineCacheHeaderVersionOne`'s size.
pub const header_size = 16 + t.uuid_size;
/// Files larger are not read: a driver's cache of a handful of pipelines
/// is far smaller.
const max_size = 64 << 20;

/// Whether `data` begins with the header of a cache of the device `props`
/// describes.
pub fn valid(data: []const u8, props: *const s.PhysicalDeviceProperties) bool {
    if (data.len < header_size) return false;
    const len = std.mem.readInt(u32, data[0..4], .little);
    const version = std.mem.readInt(u32, data[4..8], .little);
    if (len < header_size or len > data.len or version != 1) return false;
    if (std.mem.readInt(u32, data[8..12], .little) != props.vendor_id) return false;
    if (std.mem.readInt(u32, data[12..16], .little) != props.device_id) return false;
    return std.mem.eql(u8, data[16..header_size], &props.pipeline_cache_uuid);
}

fn io() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

/// A pipeline cache for the device, with the pipelines of the file at
/// `path` when it holds the device's; `.null_handle` (no cache) if the
/// driver cannot make one.
pub fn create(gpa: std.mem.Allocator, d: *const vk.DeviceFns, device: t.Device, props: *const s.PhysicalDeviceProperties, path: ?[]const u8) t.PipelineCache {
    const data: ?[]u8 = if (path) |p| std.Io.Dir.cwd().readFileAlloc(io(), p, gpa, .limited(max_size)) catch null else null;
    defer if (data) |b| gpa.free(b);
    const initial: []const u8 = if (data) |b| (if (valid(b, props)) b else &.{}) else &.{};
    var info: s.PipelineCacheCreateInfo = .{ .initial_data_size = initial.len, .initial_data = initial.ptr };
    var cache: t.PipelineCache = .null_handle;
    if (d.vkCreatePipelineCache(device, &info, null, &cache) == .success) return cache;
    // A driver that rejects the data still makes an empty cache.
    info = .{};
    if (d.vkCreatePipelineCache(device, &info, null, &cache) == .success) return cache;
    return .null_handle;
}

/// Writes the cache's data to `path` (its directory made if missing),
/// when the driver keeps anything in it.
pub fn save(gpa: std.mem.Allocator, d: *const vk.DeviceFns, device: t.Device, cache: t.PipelineCache, path: []const u8) !void {
    if (cache == .null_handle) return;
    var size: usize = 0;
    try vk.check(d.vkGetPipelineCacheData(device, cache, &size, null));
    // A header and nothing after (lavapipe keeps nothing): no file.
    if (size <= header_size or size > max_size) return;
    const data = try gpa.alloc(u8, size);
    defer gpa.free(data);
    try vk.check(d.vkGetPipelineCacheData(device, cache, &size, data.ptr));
    const dir = std.Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |parent| dir.createDirPath(io(), parent) catch {};
    const tmp = try std.fmt.allocPrint(gpa, "{s}.tmp", .{path});
    defer gpa.free(tmp);
    try dir.writeFile(io(), .{ .sub_path = tmp, .data = data[0..size] });
    dir.rename(tmp, dir, path, io()) catch |e| {
        dir.deleteFile(io(), tmp) catch {};
        return e;
    };
}

test "a cache file is used only with the device's header" {
    var props: s.PhysicalDeviceProperties = undefined;
    props.vendor_id = 0x10005;
    props.device_id = 0;
    props.pipeline_cache_uuid = "0123456789abcdef".*;
    var data: [header_size + 4]u8 = undefined;
    std.mem.writeInt(u32, data[0..4], header_size, .little);
    std.mem.writeInt(u32, data[4..8], 1, .little);
    std.mem.writeInt(u32, data[8..12], 0x10005, .little);
    std.mem.writeInt(u32, data[12..16], 0, .little);
    @memcpy(data[16..header_size], "0123456789abcdef");
    try std.testing.expect(valid(&data, &props));
    try std.testing.expect(!valid(data[0 .. header_size - 1], &props));
    // Another driver's build, another device, another version.
    props.pipeline_cache_uuid[15] = 'g';
    try std.testing.expect(!valid(&data, &props));
    props.pipeline_cache_uuid[15] = 'f';
    std.mem.writeInt(u32, data[12..16], 7, .little);
    try std.testing.expect(!valid(&data, &props));
    std.mem.writeInt(u32, data[12..16], 0, .little);
    std.mem.writeInt(u32, data[4..8], 2, .little);
    try std.testing.expect(!valid(&data, &props));
    std.mem.writeInt(u32, data[4..8], 1, .little);
    // A header claiming more than the file has.
    std.mem.writeInt(u32, data[0..4], 64, .little);
    try std.testing.expect(!valid(&data, &props));
}
