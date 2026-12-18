//! An over shader drawn coarsely (`raster_coarse.zig`) against it drawn at
//! every pixel: within a few levels, at the edges too, where the grid
//! does not agree; and a part of the frame drawn again is the whole
//! frame's pixels there, wherever the part starts: the grid is the
//! window's.
const std = @import("std");
const testing = std.testing;
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const effect = @import("effect.zig");
const shaders = @import("shader/tests_shaders.zig");
const shader = @import("shader/shader.zig");
const types = @import("types.zig");

const coarse_melt: effect.Shader = s: {
    var s = shaders.melt.effect;
    s.cpu_coarse = effect.coarse;
    break :s s;
};

const w = 300;
const h = 200;

/// Stripes a little apart in color and a box, then two drops over them,
/// `sh` their shader: smooth inside the drops but at the box.
fn frame(gpa: std.mem.Allocator, list: *std.ArrayList(gpu.Instance), sh: *const effect.Shader, at: [2]f32, blur: f32) !void {
    for (0..30) |i| {
        const f: f32 = @floatFromInt(i);
        try list.append(gpa, .{ .rect = .{ f * 10, 0, 10, h }, .color = .{ 0.2 + f * 0.02, 0.5, 0.8 - f * 0.015, 1 }, .kind = gpu.Kind.quad });
    }
    try list.append(gpa, .{ .rect = .{ 40, 60, 120, 50 }, .color = .{ 0.9, 0.8, 0.2, 1 }, .radius = 12, .kind = gpu.Kind.quad });
    const e: effect.Effect = .{
        .blur = blur,
        .shader = sh,
        .params = shader.params(&shaders.melt, .{ .k = 10, .gap = 22, .tint = types.Color{ .r = 0.9, .g = 0.6, .b = 0.3, .a = 0.4 } }, 1),
    };
    var rows: [effect.rows_per_effect][4]f32 = effect.encode(&e);
    try list.append(gpa, .{ .rect = .{ at[0], at[1], 170, 110 }, .color = @splat(0), .uv = .{ 0, 0, 0, 0 }, .kind = gpu.Kind.effect });
    try gpu.appendRows(gpa, list, &rows);
}

fn draw(gpa: std.mem.Allocator, out: []u8, sh: *const effect.Shader, at: [2]f32, blur: f32, part: [4]usize) !void {
    var list: std.ArrayList(gpu.Instance) = .empty;
    defer list.deinit(gpa);
    try frame(gpa, &list, sh, at, blur);
    const clear: types.Color = .{ .r = 0.1, .g = 0.2, .b = 0.3 };
    raster.drawPart(.{ .bytes = out, .width = w, .height = h }, list.items, .{ .pixels = &.{}, .size = 0 }, .{}, 1, clear, part);
}

test "an over shader drawn coarsely is within a few levels of it drawn at every pixel" {
    const gpa = testing.allocator;
    const fine = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(fine);
    const rough = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(rough);
    // At odd and even pixels: the grid is the window's, not the box's.
    for ([_][2]f32{ .{ 60, 40 }, .{ 61.5, 43.25 }, .{ 63, 47 } }) |at| {
        try draw(gpa, fine, &shaders.melt.effect, at, 10, .{ 0, 0, w, h });
        try draw(gpa, rough, &coarse_melt, at, 10, .{ 0, 0, w, h });
        var sum: u64 = 0;
        var worst: u8 = 0;
        for (fine, rough) |a, b| {
            const d = if (a > b) a - b else b - a;
            sum += d;
            worst = @max(worst, d);
        }
        // Where the grid agrees, its mean is within the tolerance (3
        // levels) and a level of rounding; elsewhere the twin's own.
        try testing.expect(worst <= 5);
        try testing.expect(sum * 4 < fine.len);
        // And drawn coarsely at all: not the same pixels.
        try testing.expect(sum > 0);
    }
}

test "a part of a coarsely drawn frame drawn again is the whole frame's pixels" {
    const gpa = testing.allocator;
    const whole = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(whole);
    const again = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(again);
    const at: [2]f32 = .{ 61, 42 };
    // No blur: the drops read the frame 3 pixels from them, and a pixel
    // is drawn from the grid's 10 pixels round it and the 7 next to it,
    // so a part's pixels `margin` from its edges read only what the part
    // drew again.
    try draw(gpa, whole, &coarse_melt, at, 0, .{ 0, 0, w, h });
    const margin = 16;
    var prng: std.Random.DefaultPrng = .init(0xc0a5e);
    const rnd = prng.random();
    for (0..32) |_| {
        @memcpy(again, whole);
        const x0 = 64 + rnd.uintLessThan(usize, 100);
        const y0 = 44 + rnd.uintLessThan(usize, 60);
        const part: [4]usize = .{ x0, y0, x0 + 3 * margin + rnd.uintLessThan(usize, w - x0 - 3 * margin), y0 + 3 * margin + rnd.uintLessThan(usize, h - y0 - 3 * margin) };
        // Inside the drops' box: the part's first column and row are not the
        // box's. Scribbled over: the part draws every pixel of it again.
        for (part[1]..part[3]) |y| @memset(again[(y * w + part[0]) * 4 .. (y * w + part[2]) * 4], 0x5a);
        try draw(gpa, again, &coarse_melt, at, 0, part);
        for (part[1] + margin..part[3] - margin) |y| {
            const a = (y * w + part[0] + margin) * 4;
            const b = (y * w + part[2] - margin) * 4;
            try testing.expectEqualSlices(u8, whole[a..b], again[a..b]);
        }
    }
}
