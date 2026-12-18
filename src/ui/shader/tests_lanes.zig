//! The CPU twin eight pixels at a time (`cpu_lanes.zig`) against the twin
//! a pixel at a time (`cpu.zig`), to the bit: every test shader, every
//! part of the language, over random backdrops, boxes, scales, uniforms
//! and lanes; and the backdrop sampled eight points at a time
//! (`Backdrop.sampleLanes`) against `sample`. A lane broken on purpose
//! fails the comparison.
const std = @import("std");
const testing = std.testing;
const shader = @import("shader.zig");
const effect = @import("../effect.zig");
const Backdrop = @import("../backdrop.zig").Backdrop;
const shaders = @import("tests_shaders.zig");
const spirv_tests = @import("tests_spirv.zig");

const n = effect.lanes;
const LF = @Vector(n, f32);
const LanesFn = *const fn (in: *const effect.Lanes) [3]LF;

const all = shaders.all ++ [_]*const shader.Shader{ &spirv_tests.all_parts, &spirv_tests.flow };

/// A backdrop of random texels, `down` pixels each, from (x0, y0).
fn randomBackdrop(gpa: std.mem.Allocator, rand: std.Random) !Backdrop {
    const w = rand.intRangeAtMost(usize, 1, 40);
    const h = rand.intRangeAtMost(usize, 1, 30);
    const down: usize = @as(usize, 1) << rand.intRangeAtMost(u2, 0, 3);
    const x0 = rand.intRangeAtMost(usize, 0, 20);
    const y0 = rand.intRangeAtMost(usize, 0, 20);
    var b: Backdrop = .{ .x0 = x0, .y0 = y0, .x1 = x0 + w * down, .y1 = y0 + h * down, .down = down, .sigma = 0, .radius = 0, .w = w, .h = h };
    b.pix = try gpa.alloc(f32, 4 * w * h);
    for (b.pix) |*p| p.* = @as(f32, @floatFromInt(rand.int(u8))) / 255;
    return b;
}

/// Each uniform of `s` random, of a size its loops end with; the last
/// float the pixels a point.
fn randomParams(comptime s: *const shader.Shader, rand: std.Random, scale: f32) [8][4]f32 {
    var out: [8][4]f32 = @splat(@splat(0));
    const flat: []f32 = @as(*[32]f32, @ptrCast(&out));
    for (s.uniforms) |u| {
        const at = u.offset;
        switch (u.ty) {
            .f32, .vec2, .vec3, .vec4 => for (0..u.ty.width()) |k| {
                flat[at + k] = rand.float(f32) * 4 - 2;
            },
            .i32 => flat[at] = @bitCast(rand.intRangeAtMost(i32, -3, 12)),
            .u32 => flat[at] = @bitCast(rand.int(u32)),
            .bool => flat[at] = if (rand.boolean()) 1 else 0,
            else => unreachable,
        }
    }
    flat[if (s.effect.wide) 31 else 15] = scale;
    return out;
}

/// Compares `lanes` with `s.effect.cpu` a pixel at a time, over random
/// pixels: error.TestUnexpectedResult at the first bit apart.
fn compare(comptime s: *const shader.Shader, lanes: LanesFn, rand: std.Random, rounds: usize) !void {
    const gpa = testing.allocator;
    for (0..rounds) |_| {
        var b = try randomBackdrop(gpa, rand);
        defer b.deinit(gpa);
        const scales = [_]f32{ 1, 1.5, 2, 1.25 };
        const scale = scales[rand.intRangeLessThan(usize, 0, scales.len)];
        const params = randomParams(s, rand, scale);
        const rect: [4]f32 = .{ rand.float(f32) * 30, rand.float(f32) * 30, rand.float(f32) * 90 + 1, rand.float(f32) * 70 + 1 };
        for (0..8) |_| {
            var x: [n]f32 = undefined;
            const x0 = rand.float(f32) * 140 - 10;
            for (&x, 0..) |*v, l| v.* = x0 + @as(f32, @floatFromInt(l));
            const y = rand.float(f32) * 110 - 10;
            const active: u8 = if (rand.boolean()) 0xff else rand.int(u8);
            const in: effect.Lanes = .{ .x = x, .y = y, .active = active, .rect = rect, .radius = 0, .params = params[0..4], .more = params[4..8], .backdrop = &b };
            const v = lanes(&in);
            const got: [3][n]f32 = .{ v[0], v[1], v[2] };
            for (0..n) |l| {
                var want: [3]f32 = .{ 0, 0, 0 };
                if (active >> @intCast(l) & 1 != 0) {
                    const one: effect.Input = .{ .p = .{ x[l], y }, .rect = rect, .radius = 0, .params = params[0..4], .more = params[4..8], .backdrop = &b };
                    want = s.effect.cpu(&one);
                }
                for (0..3) |ch| {
                    if (@as(u32, @bitCast(want[ch])) != @as(u32, @bitCast(got[ch][l]))) {
                        std.debug.print("shader {s}: lane {d} channel {d}: {d} for {d}\n", .{ s.effect.name, l, ch, got[ch][l], want[ch] });
                        return error.TestUnexpectedResult;
                    }
                }
            }
        }
    }
}

test "every test shader eight pixels at a time is the twin a pixel at a time, to the bit" {
    var prng = std.Random.DefaultPrng.init(17);
    inline for (all) |s| try compare(s, s.effect.cpu_lanes.?, prng.random(), 40);
}

/// The lens's lanes, but lane 5's red one bit off where it is drawn.
fn broken(in: *const effect.Lanes) [3]LF {
    var c = shaders.lens.effect.cpu_lanes.?(in);
    if (in.active & (1 << 5) != 0) c[0][5] = @bitCast(@as(u32, @bitCast(c[0][5])) ^ 1);
    return c;
}

test "a lane one bit off fails the comparison" {
    var prng = std.Random.DefaultPrng.init(3);
    try testing.expectError(error.TestUnexpectedResult, compare(&shaders.lens, broken, prng.random(), 4));
}

test "the backdrop sampled eight points at a time is sampled a point at a time" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(23);
    const rand = prng.random();
    const odd = [_]f32{ std.math.nan(f32), std.math.inf(f32), -std.math.inf(f32), -1e9, 1e9, -0.0 };
    for (0..200) |round| {
        var b = try randomBackdrop(gpa, rand);
        defer b.deinit(gpa);
        var x: [n]f32 = undefined;
        var y: [n]f32 = undefined;
        for (0..n) |l| {
            x[l] = rand.float(f32) * 400 - 50;
            y[l] = rand.float(f32) * 300 - 50;
        }
        if (round % 4 == 3) x[round % n] = odd[round % odd.len];
        if (round % 5 == 4) y[(round + 3) % n] = odd[(round + 1) % odd.len];
        const v = b.sampleLanes(n, x, y);
        const got: [3][n]f32 = .{ v[0], v[1], v[2] };
        for (0..n) |l| {
            const want = b.sample(x[l], y[l]);
            for (0..3) |ch| try testing.expectEqual(@as(u32, @bitCast(want[ch])), @as(u32, @bitCast(got[ch][l])));
        }
    }
}

test "the backdrop sampled at lanes a texel apart (read as runs) is sampled a point at a time" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(29);
    const rand = prng.random();
    for (0..200) |_| {
        var b = try randomBackdrop(gpa, rand);
        defer b.deinit(gpa);
        const k: f32 = @floatFromInt(b.down);
        // Mostly inside the backdrop, some lanes past its edges.
        const x0 = rand.float(f32) * 420 - 60;
        const y0 = rand.float(f32) * 320 - 60;
        var x: [n]f32 = undefined;
        for (0..n) |l| x[l] = x0 + k * @as(f32, @floatFromInt(l));
        const v = b.sampleLanes(n, x, @splat(y0));
        const got: [3][n]f32 = .{ v[0], v[1], v[2] };
        for (0..n) |l| {
            const want = b.sample(x[l], y0);
            for (0..3) |ch| try testing.expectEqual(@as(u32, @bitCast(want[ch])), @as(u32, @bitCast(got[ch][l])));
        }
    }
}
