//! Frames with backdrop effects drawn as one job the cores share
//! (`raster_sched.zig`) against the same frames drawn part by part, each
//! effect between them: the same pixels, to the bit, over random quads,
//! shadows, effects (blurred, with a shader or as they are, clipped),
//! scales and parts of the frame.
const std = @import("std");
const testing = std.testing;
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const effect = @import("effect.zig");
const shaders = @import("shader/tests_shaders.zig");

fn rf(r: std.Random, lo: f32, hi: f32) f32 {
    return lo + r.float(f32) * (hi - lo);
}

/// A random frame: boxes and shadows, then an effect, over and over,
/// each effect over what those before it drew.
fn frame(gpa: std.mem.Allocator, rnd: std.Random, list: *std.ArrayList(gpu.Instance), wide: bool) !void {
    var rows: std.ArrayList([4]f32) = .empty;
    defer rows.deinit(gpa);
    const n = 2 + rnd.uintLessThan(usize, 9);
    for (0..n) |_| {
        for (0..rnd.uintLessThan(usize, 5)) |_| {
            const r: [4]f32 = .{ rf(rnd, -20, 300), rf(rnd, -20, 180), rf(rnd, 1, 120), rf(rnd, 1, 60) };
            const shadow = rnd.uintLessThan(u8, 3) == 0;
            try list.append(gpa, .{
                .rect = if (shadow and rnd.boolean()) .{ @round(r[0] * 4) / 4, r[1], @round(r[2] * 4) / 4, r[3] } else r,
                .color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), if (rnd.boolean()) 1 else rnd.float(f32) },
                .radius = rf(rnd, 0, 20),
                .border_width = if (shadow) rf(rnd, 0.5, 14) else 0,
                .kind = if (shadow) gpu.Kind.shadow else gpu.Kind.quad,
            });
        }
        const e: effect.Effect = .{
            .blur = if (rnd.uintLessThan(u8, 4) == 0) 0 else rf(rnd, 0, 24),
            .shader = if (rnd.boolean()) &shaders.lens.effect else null,
            .params = .{ .{ 0.6, 0.2, 0.4, 0.8 }, .{ 1, 0, 0, 0 }, @splat(0), @splat(0) },
        };
        const row = rows.items.len;
        try rows.appendSlice(gpa, &effect.encode(&e));
        const x = rf(rnd, -30, 300);
        const y = rf(rnd, -30, 180);
        var i: gpu.Instance = .{ .rect = .{ x, y, rf(rnd, 10, if (wide) 220 else 120), rf(rnd, 10, 120) }, .color = @splat(0), .radius = rf(rnd, 0, 30), .uv = .{ @floatFromInt(row), 0, 0, 0 }, .kind = gpu.Kind.effect };
        if (rnd.uintLessThan(u8, 4) == 0) i.clip = .{ x + rf(rnd, 0, 20), y + rf(rnd, 0, 20), x + rf(rnd, 40, 200), y + rf(rnd, 30, 100) };
        try list.append(gpa, i);
    }
    try gpu.appendRows(gpa, list, rows.items);
}

test "a frame with effects drawn as one job is the frame drawn part by part" {
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5c4ed);
    const rnd = prng.random();
    const w = 420;
    const h = 260;
    const one = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(one);
    const parts = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(parts);
    var list: std.ArrayList(gpu.Instance) = .empty;
    defer list.deinit(gpa);
    for (0..40) |round| {
        list.clearRetainingCapacity();
        try frame(gpa, rnd, &list, round % 3 == 0);
        const scale: f32 = switch (round % 4) {
            0 => 1,
            1 => 1.5,
            else => 2,
        };
        // What was there before: a part draws over it.
        for (one, 0..) |*b, k| b.* = @truncate(k *% 2654435761 >> 13);
        @memcpy(parts, one);
        const whole = round % 2 == 0;
        const x0 = rnd.uintLessThan(usize, w / 2);
        const y0 = rnd.uintLessThan(usize, h / 2);
        const part: [4]usize = if (whole) .{ 0, 0, w, h } else .{ x0, y0, x0 + 1 + rnd.uintLessThan(usize, w - x0), y0 + 1 + rnd.uintLessThan(usize, h - y0) };
        const clear: @import("types.zig").Color = .{ .r = 0.1, .g = 0.2, .b = 0.3 };
        raster.drawPart(.{ .bytes = one, .width = w, .height = h }, list.items, .{ .pixels = &.{}, .size = 0 }, .{}, scale, clear, part);
        raster.drawPartByPart(.{ .bytes = parts, .width = w, .height = h }, list.items, .{ .pixels = &.{}, .size = 0 }, .{}, scale, clear, part);
        try testing.expectEqualSlices(u8, parts, one);
    }
}
