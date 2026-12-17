//! `raster_picture.zig` draws a picture to the pixels `raster.pictureEach`
//! draws a pixel at a time: stretched and shrunk, with square and round
//! corners, at fractional scales, over what is there.
const std = @import("std");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const lanes = @import("raster_picture.zig");

test "pictures drawn eight pixels at a time are drawn a pixel at a time, to the bit" {
    const gpa = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(7);
    const rnd = prng.random();
    // An atlas of 64 texels a side, premultiplied, some clear.
    const side = 64;
    const atlas = try gpa.alloc(u8, side * side * 4);
    defer gpa.free(atlas);
    for (0..side * side) |k| {
        const a = if (rnd.uintLessThan(u8, 5) == 0) 0 else rnd.int(u8);
        const t = atlas[4 * k ..][0..4];
        t.* = .{ rnd.uintAtMost(u8, a), rnd.uintAtMost(u8, a), rnd.uintAtMost(u8, a), a };
    }
    const pics: raster.Pictures = .{ .pixels = atlas, .size = side };
    const w = 97;
    const h = 61;
    const one = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(one);
    const eight = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(eight);
    const scales = [_]f32{ 1, 1.5, 2, 1.25 };
    for (0..200) |round| {
        const scale = scales[round % scales.len];
        rnd.bytes(one);
        @memcpy(eight, one);
        const x0 = rnd.float(f32) * 30 - 10;
        const y0 = rnd.float(f32) * 20 - 5;
        const ua = rnd.float(f32) * 0.5;
        const va = rnd.float(f32) * 0.5;
        const i: gpu.Instance = .{
            .rect = .{ x0, y0, 5 + rnd.float(f32) * 60, 5 + rnd.float(f32) * 40 },
            .color = .{ 1, 1, 1, if (round % 3 == 0) 0.6 else 1 },
            .uv = .{ ua, va, ua + rnd.float(f32) * 0.5, va + rnd.float(f32) * 0.5 },
            .radius = if (round % 4 == 1) rnd.float(f32) * 12 else 0,
            .kind = gpu.Kind.image,
        };
        try std.testing.expect(lanes.fits(&i));
        const out1: gpu.Pixels = .{ .bytes = one, .width = w, .height = h };
        const out8: gpu.Pixels = .{ .bytes = eight, .width = w, .height = h };
        const b = [4]usize{ rnd.uintLessThan(usize, 20), rnd.uintLessThan(usize, 10), w - rnd.uintLessThan(usize, 20), h - rnd.uintLessThan(usize, 10) };
        raster.pictureEach(out1, &i, pics, scale, b);
        lanes.draw(out8, &i, pics, scale, b);
        try std.testing.expectEqualSlices(u8, one, eight);
    }
}
