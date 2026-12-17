//! The coarser copies of a backdrop that a shader's CPU twin may read
//! (`Shader.cpu_levels`, `Backdrop.level`): each texel of copy `l` the
//! mean of four of copy `l - 1`, for wide blurs at a few readings where
//! the GPUs take many. Only effects whose shader asks for them make them.
const std = @import("std");
const backdrop = @import("backdrop.zig");

const V4 = @Vector(4, f32);

/// `effect.levels`: what only apps with a twin that reads the copies carry.
pub const levels: @import("effect.zig").Levels = .{ .len = backdrop.Backdrop.levelsLen, .build = build };

/// Makes the copies' rows that rows [r0, r1) of `b`'s texels give, once
/// those are read: `r0` a multiple of 2^`Backdrop.levels`, and `r1` too
/// unless it is the last row.
pub fn build(b: *const backdrop.Backdrop, r0: usize, r1: usize) void {
    if (b.w == 0 or r1 <= r0) return;
    var src = b.level(0);
    for (1..backdrop.Backdrop.levels + 1) |l| {
        const dst = b.level(l);
        const j0 = r0 >> @intCast(l);
        const j1 = @min((r1 + (@as(usize, 1) << @intCast(l)) - 1) >> @intCast(l), dst.h);
        for (j0..j1) |j| {
            const a = src.pix[4 * src.w * (2 * j) ..][0 .. 4 * src.w];
            const c = src.pix[4 * src.w * @min(2 * j + 1, src.h - 1) ..][0 .. 4 * src.w];
            const out = dst.pix[4 * dst.w * j ..][0 .. 4 * dst.w];
            for (0..dst.w) |i| {
                const x1 = @min(2 * i + 1, src.w - 1);
                const sum = ld(a, 2 * i) + ld(a, x1) + ld(c, 2 * i) + ld(c, x1);
                out[4 * i ..][0..4].* = sum * @as(V4, @splat(0.25));
            }
        }
        src = dst;
    }
}

inline fn ld(row: []const f32, i: usize) V4 {
    return row[4 * i ..][0..4].*;
}

test "each copy's texel is the mean of four of the one before, built in parts as whole" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1e7e1);
    const rnd = prng.random();
    for ([_][2]usize{ .{ 1, 1 }, .{ 37, 70 }, .{ 64, 33 }, .{ 101, 97 } }) |size| {
        var b: backdrop.Backdrop = .{ .x0 = 0, .y0 = 0, .x1 = size[0], .y1 = size[1], .down = 1, .sigma = 0, .radius = 0 };
        b.w = size[0];
        b.h = size[1];
        const n = 4 * b.w * b.h;
        const pix = try gpa.alloc(f32, n + b.levelsLen());
        defer gpa.free(pix);
        for (pix[0..n]) |*f| f.* = rnd.float(f32);
        b.pix = pix;
        build(&b, 0, b.h);
        var parts = b;
        parts.pix = try gpa.dupe(f32, pix);
        defer gpa.free(parts.pix);
        @memset(parts.pix[n..], 0);
        const step = @as(usize, 1) << backdrop.Backdrop.levels;
        var r: usize = 0;
        while (r < b.h) : (r += step) build(&parts, r, @min(r + step, b.h));
        try std.testing.expectEqualSlices(f32, pix, parts.pix);
        for (1..backdrop.Backdrop.levels + 1) |l| {
            const src = b.level(l - 1);
            const dst = b.level(l);
            try std.testing.expectEqual((src.w + 1) / 2, dst.w);
            try std.testing.expectEqual(dst.down, src.down * 2);
            for (0..dst.h) |j| for (0..dst.w) |i| for (0..4) |ch| {
                var sum: f32 = 0;
                for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |o| {
                    const x = @min(2 * i + o[0], src.w - 1);
                    const y = @min(2 * j + o[1], src.h - 1);
                    sum += src.pix[4 * (y * src.w + x) + ch];
                }
                try std.testing.expectApproxEqAbs(sum / 4, dst.pix[4 * (j * dst.w + i) + ch], 1e-6);
            };
        }
    }
}
