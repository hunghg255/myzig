//! Pictures decoded for the atlas (`images.zig`): their size from their
//! header, their pixels by the system's decoder or myzig's PNG one,
//! scaled down to what is kept, on a thread for a large one.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const png_decode = @import("png_decode.zig");

const portable = build_options.portable or builtin.os.tag != .macos;
const imageio = if (portable) void else @import("image.zig");

/// The longest side a picture keeps.
pub const max_side: u32 = 1024;
/// Whether large pictures may decode on threads: browsers have none.
pub const threads = !builtin.single_threaded;

/// A picture's size in pixels.
pub const Dims = struct { w: u32, h: u32 };

/// A picture decoded and scaled down, kept so packing it again is a copy.
pub const Decoded = struct {
    /// Its own size in pixels.
    width: u32,
    height: u32,
    /// The scaled pixels, `w` × `h`.
    w: u32,
    h: u32,
    bgra: []u8,
};

/// A decode on a thread: a copy of the bytes in, the pixels out (in
/// `std.heap.smp_allocator`, copied to the atlas's allocator when in).
pub const Job = struct {
    key: u64,
    side: u32,
    dims: Dims,
    bytes: []u8,
    thread: ?std.Thread = null,
    done: std.atomic.Value(bool) = .init(false),
    result: ?Decoded = null,

    fn run(j: *Job) void {
        j.result = load(std.heap.smp_allocator, j.bytes, j.side) catch null;
        j.done.store(true, .release);
    }

    /// Waits for the thread, and takes what it made, in `gpa`.
    pub fn take(j: *Job, gpa: std.mem.Allocator) ?Decoded {
        defer j.stop();
        if (j.thread) |t| t.join();
        j.thread = null;
        var d = j.result orelse return null;
        d.bgra = gpa.dupe(u8, d.bgra) catch return null;
        return d;
    }

    /// Waits for the thread, and frees what it made.
    pub fn stop(j: *Job) void {
        if (!threads) return;
        if (j.thread) |t| t.join();
        j.thread = null;
        if (j.result) |r| std.heap.smp_allocator.free(r.bgra);
        j.result = null;
    }

    pub fn start(j: *Job) bool {
        j.thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, run, .{j}) catch return false;
        return true;
    }
};

const Raw = struct { width: u32, height: u32, bgra: []u8 };

/// A picture's size from its header (PNG, JPEG, GIF, BMP), without
/// decoding it; null for other formats or a header that makes no sense.
pub fn headerDims(b: []const u8) ?Dims {
    if (b.len >= 24 and std.mem.eql(u8, b[0..8], "\x89PNG\r\n\x1a\n") and std.mem.eql(u8, b[12..16], "IHDR"))
        return sane(std.mem.readInt(u32, b[16..20], .big), std.mem.readInt(u32, b[20..24], .big));
    if (b.len >= 10 and std.mem.eql(u8, b[0..4], "GIF8"))
        return sane(std.mem.readInt(u16, b[6..8], .little), std.mem.readInt(u16, b[8..10], .little));
    if (b.len >= 26 and b[0] == 'B' and b[1] == 'M')
        return sane(@abs(std.mem.readInt(i32, b[18..22], .little)), @abs(std.mem.readInt(i32, b[22..26], .little)));
    if (b.len >= 4 and b[0] == 0xFF and b[1] == 0xD8) {
        var i: usize = 2;
        while (i + 9 < b.len) {
            if (b[i] != 0xFF) return null;
            const m = b[i + 1];
            if (m == 0xFF) {
                i += 1;
                continue;
            }
            if (m == 0xD8 or m == 0x01 or (m >= 0xD0 and m <= 0xD7)) {
                i += 2;
                continue;
            }
            const len = std.mem.readInt(u16, b[i + 2 ..][0..2], .big);
            // A start of frame (not DHT, JPG or DAC): its height, then width.
            if (m >= 0xC0 and m <= 0xCF and m != 0xC4 and m != 0xC8 and m != 0xCC)
                return sane(std.mem.readInt(u16, b[i + 7 ..][0..2], .big), std.mem.readInt(u16, b[i + 5 ..][0..2], .big));
            i += 2 + len;
        }
    }
    return null;
}

fn sane(w: u32, h: u32) ?Dims {
    if (w == 0 or h == 0 or w > 1 << 15 or h > 1 << 15) return null;
    return .{ .w = w, .h = h };
}

/// Decodes and scales a picture to keep, `side` pixels long at most.
pub fn load(gpa: std.mem.Allocator, bytes: []const u8, side: u32) !Decoded {
    if (!portable) {
        const f = try imageio.decodeFit(gpa, bytes, side);
        return .{ .width = f.width, .height = f.height, .w = f.w, .h = f.h, .bgra = f.bgra };
    }
    const d = try decode(gpa, bytes);
    const scaled = fit(gpa, d.bgra, d.width, d.height, side) catch |e| {
        gpa.free(d.bgra);
        return e;
    };
    if (scaled.bgra.ptr != d.bgra.ptr) gpa.free(d.bgra);
    return .{ .width = d.width, .height = d.height, .w = scaled.w, .h = scaled.h, .bgra = scaled.bgra };
}

fn decode(gpa: std.mem.Allocator, bytes: []const u8) !Raw {
    if (!portable) {
        const d = try imageio.decode(gpa, bytes);
        return .{ .width = d.width, .height = d.height, .bgra = d.bgra };
    }
    // On Windows, the system's decoder first: PNG the same to the pixel,
    // eight times faster than myzig's; JPEG, GIF, BMP, WebP besides.
    if (builtin.os.tag == .windows and !build_options.portable) {
        if (@import("../windows/wic.zig").decode(gpa, bytes)) |w| {
            return .{ .width = w.width, .height = w.height, .bgra = w.bgra };
        } else |_| {}
    }
    const d = try png_decode.decode(gpa, bytes);
    return .{ .width = d.width, .height = d.height, .bgra = d.bgra };
}

const Scaled = struct { w: u32, h: u32, bgra: []u8 };

/// The picture within `side`, averaging the pixels each new one covers.
pub fn fit(gpa: std.mem.Allocator, bgra: []u8, w: u32, h: u32, side: u32) !Scaled {
    const longest = @max(w, h);
    if (longest <= side) return .{ .w = w, .h = h, .bgra = bgra };
    const nw = @max(1, w * side / longest);
    const nh = @max(1, h * side / longest);
    const out = try gpa.alloc(u8, nw * nh * 4);
    for (0..nh) |y| {
        const sy0 = y * h / nh;
        const sy1 = @max(sy0 + 1, (y + 1) * h / nh);
        for (0..nw) |x| {
            const sx0 = x * w / nw;
            const sx1 = @max(sx0 + 1, (x + 1) * w / nw);
            var acc: [4]u32 = .{ 0, 0, 0, 0 };
            for (sy0..sy1) |sy| for (sx0..sx1) |sx| {
                const p = bgra[(sy * w + sx) * 4 ..][0..4];
                for (0..4) |k| acc[k] += p[k];
            };
            const n: u32 = @intCast((sy1 - sy0) * (sx1 - sx0));
            for (0..4) |k| out[(y * nw + x) * 4 + k] = @intCast(acc[k] / n);
        }
    }
    return .{ .w = nw, .h = nh, .bgra = out };
}

test "a picture's size comes from its header" {
    const gpa = std.testing.allocator;
    var px: [3 * 2 * 4]u8 = @splat(0);
    const png = try @import("png.zig").encode(gpa, .{ .bytes = &px, .width = 3, .height = 2 });
    defer gpa.free(png);
    try std.testing.expectEqual(Dims{ .w = 3, .h = 2 }, headerDims(png).?);
    // A JPEG: SOI, an APP0 segment, then a baseline start of frame.
    const jpeg = [_]u8{ 0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xC0, 0, 11, 8, 0x01, 0xE0, 0x02, 0x80, 3, 0, 0, 0 };
    try std.testing.expectEqual(Dims{ .w = 640, .h = 480 }, headerDims(&jpeg).?);
    const gif = "GIF89a\x10\x00\x20\x00";
    try std.testing.expectEqual(Dims{ .w = 16, .h = 32 }, headerDims(gif).?);
    try std.testing.expect(headerDims("not a picture") == null);
}
