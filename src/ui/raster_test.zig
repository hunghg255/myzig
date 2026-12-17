//! The CPU renderer's basic shapes: rounded boxes, glyphs and clips
//! with rounded corners, pixel by pixel.
const std = @import("std");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const draw = raster.draw;

test "rounded boxes, borders, glyphs and shadows" {
    const gpa = std.testing.allocator;
    const bytes = try gpa.alloc(u8, 40 * 40 * 4);
    defer gpa.free(bytes);
    const out: gpu.Pixels = .{ .bytes = bytes, .width = 40, .height = 40 };
    var texels: [4]u8 = .{ 255, 255, 255, 255 };
    draw(out, &.{
        .{ .rect = .{ 2, 2, 16, 16 }, .color = .{ 1, 0, 0, 1 }, .radius = 4 },
        .{ .rect = .{ 0, 0, 10, 10 }, .color = .{ 0, 0, 1, 1 }, .uv = .{ 0, 0, 1, 1 }, .kind = gpu.Kind.text, .clip = .{ 0, 0, 5, 20 } },
    }, .{ .pixels = &texels, .size = 2 }, .{}, 2, .{ .r = 1, .g = 1, .b = 1 });
    const at = struct {
        fn f(o: gpu.Pixels, x: usize, y: usize) [4]u8 {
            return o.bytes[(y * o.width + x) * 4 ..][0..4].*;
        }
    }.f;
    // The middle of the box is red (BGRA); its rounded corner is not.
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 255 }, at(out, 20, 20));
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, at(out, 4, 34));
    // The glyph is blue where its clip lets it be.
    try std.testing.expectEqual([4]u8{ 255, 0, 0, 255 }, at(out, 2, 2));
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, at(out, 15, 2));
}

test "a clip's rounded corners cut what it clips, only where asked" {
    const gpa = std.testing.allocator;
    const bytes = try gpa.alloc(u8, 40 * 40 * 4);
    defer gpa.free(bytes);
    const out: gpu.Pixels = .{ .bytes = bytes, .width = 40, .height = 40 };
    // A square filling its clip, whose left corners round by 8.
    draw(out, &.{
        .{ .rect = .{ 0, 0, 20, 20 }, .color = .{ 1, 0, 0, 1 }, .clip = .{ 0, 0, 20, 20 }, .clip_round = gpu.clipRound(8, 1 | 8) },
    }, .{ .pixels = &.{}, .size = 0 }, .{}, 2, .{ .r = 1, .g = 1, .b = 1 });
    const at = struct {
        fn f(o: gpu.Pixels, x: usize, y: usize) [4]u8 {
            return o.bytes[(y * o.width + x) * 4 ..][0..4].*;
        }
    }.f;
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, at(out, 0, 0));
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, at(out, 0, 39));
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 255 }, at(out, 39, 0));
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 255 }, at(out, 39, 39));
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 255 }, at(out, 20, 20));
    const unpacked = gpu.clipCorners(gpu.clipRound(8, 1 | 8));
    try std.testing.expectEqual(@as(f32, 8), unpacked.radius);
    try std.testing.expectEqual(@as(u4, 9), unpacked.corners);
}

test "a clip's rounded corners leave the rows between them as no clip draws them" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc11b);
    const rnd = prng.random();
    const w = 90;
    const h = 70;
    const clipped = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(clipped);
    const open = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(open);
    for (0..60) |n| {
        const scale: f32 = if (n % 3 == 0) 1 else if (n % 3 == 1) 1.5 else 2;
        const x = rnd.float(f32) * 20;
        const y = rnd.float(f32) * 15;
        var i: gpu.Instance = .{
            .rect = .{ x, y, 5 + rnd.float(f32) * 30, 5 + rnd.float(f32) * 25 },
            .color = .{ 1, 0.9, rnd.float(f32) * 0.2, if (n % 2 == 0) 1 else 0.6 + rnd.float(f32) * 0.4 },
            .radius = if (n % 5 == 4) -rnd.float(f32) * 8 else rnd.float(f32) * 8,
            .border_width = if (n % 4 == 3) rnd.float(f32) * 3 else 0,
            .border_color = .{ 0.2, 0.9, 0.4, 0.8 },
            .clip = .{ x - 3 + rnd.float(f32) * 6, y - 3 + rnd.float(f32) * 6, x + 10 + rnd.float(f32) * 30, y + 8 + rnd.float(f32) * 25 },
        };
        // As a frame drawn as one job draws it (`raster_sched.fast`).
        const sched = @import("raster_sched.zig");
        sched.drawFast(.{ .bytes = open, .width = w, .height = h }, (&i)[0..1], scale);
        i.clip_round = if (n % 3 == 2) gpu.clipContinuous(1 + rnd.float(f32) * 12, 15) else gpu.clipRound(1 + rnd.float(f32) * 12, @intCast(n % 16));
        sched.drawFast(.{ .bytes = clipped, .width = w, .height = h }, (&i)[0..1], scale);
        // Wherever the clip lets a pixel through whole, it is the same;
        // where it lets half or less through, of a pixel the quad shows
        // in, it is not.
        const inv = 1 / scale;
        const bg = [4]u8{ 0x99, 0x66, 0x33, 0xff };
        for (0..h) |py| for (0..w) |px| {
            const cover = raster.clipCover(&i, raster.centerOf(px, inv), raster.centerOf(py, inv), inv);
            const at = 4 * (py * w + px);
            const was = open[at..][0..4];
            if (cover >= 1) {
                try std.testing.expectEqualSlices(u8, was, clipped[at..][0..4]);
            } else if (cover <= 0.5 and @max(was[0], bg[0]) - @min(was[0], bg[0]) >= 16) {
                try std.testing.expect(!std.mem.eql(u8, was, clipped[at..][0..4]));
            }
        };
    }
}
