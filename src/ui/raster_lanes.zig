//! The CPU renderer's pixels, eight at a time: each lane does the very
//! arithmetic `raster.zig` does for one pixel, so they come out the same.
const std = @import("std");
const raster = @import("raster.zig");

pub const lanes = 8;
pub const V = @Vector(lanes, f32);
const W = @Vector(lanes, u32);

pub inline fn splat(x: f32) V {
    return @splat(x);
}

/// The centers' x in points of the pixels from column `x`.
pub inline fn centers(x: usize, inv: f32) V {
    return (splat(@floatFromInt(x)) + std.simd.iota(f32, lanes) + splat(0.5)) * splat(inv);
}

/// `raster.ditherAt` for the pixels from column `x` of row `y`.
pub inline fn dither(x: usize, y: usize) V {
    const U = @Vector(lanes, u32);
    const xv: U = (@as(U, @splat(@intCast(x & 7))) + std.simd.iota(u32, lanes)) & @as(U, @splat(7));
    const yv: U = @splat(@intCast(y & 7));
    const one: U = @splat(1);
    var b: U = @splat(0);
    inline for (0..3) |k| {
        const sh: @Vector(lanes, u5) = @splat(k);
        b = (b << @as(@Vector(lanes, u5), @splat(2))) | ((((xv ^ yv) >> sh) & one) << @as(@Vector(lanes, u5), @splat(1))) | ((yv >> sh) & one);
    }
    const f: V = @floatFromInt(b);
    return ((f + splat(0.5)) / splat(64) - splat(0.5)) * splat(1.0 / 255.0);
}

/// `@memset` of pixels, eight at a store (`@memset` of words is stored
/// one at a time).
pub fn fillWords(d: []align(1) u32, v: u32) void {
    var x: usize = 0;
    while (x + lanes <= d.len) : (x += lanes) d[x..][0..lanes].* = @as(W, @splat(v));
    while (x < d.len) : (x += 1) d[x] = v;
}

/// Blends `n` (up to `lanes`) pixels from byte `at` as `raster.blend`
/// does: `src` is what it takes, premultiplied, in BGRA order.
pub inline fn blendRun(bytes: []u8, at: usize, src: [4]V, n: usize) void {
    if (n < lanes) {
        const b: [lanes]f32 = src[0];
        const g: [lanes]f32 = src[1];
        const r: [lanes]f32 = src[2];
        const a: [lanes]f32 = src[3];
        for (0..n) |l| raster.blend(bytes, at + l * 4, r[l], g[l], b[l], a[l]);
        return;
    }
    const keep = src[3] <= splat(0);
    if (@reduce(.And, keep)) return;
    const px: *align(1) [lanes]u32 = @ptrCast(bytes[at..][0 .. lanes * 4]);
    const d: W = px.*;
    const inv = splat(1) - src[3];
    var result: W = @splat(0);
    inline for (0..4) |ch| {
        const shift: @Vector(lanes, u5) = @splat(ch * 8);
        const dv: V = @floatFromInt((d >> shift) & @as(W, @splat(0xff)));
        const v = @min(splat(255), src[ch] * splat(255) + dv * inv + splat(0.5));
        // Through i32 (v is in [0, 255.5]): the same value, a single
        // instruction where the CPU converts no unsigned lanes.
        const u: W = @bitCast(@as(@Vector(lanes, i32), @intFromFloat(v)));
        result |= u << shift;
    }
    px.* = @select(u32, keep, d, result);
}

fn smoothstep(e0: V, e1: V, x: V) V {
    const t = @max(splat(0), @min((x - e0) / (e1 - e0), splat(1)));
    return t * t * (splat(3) - splat(2) * t);
}

/// What a row of a quad needs, as `raster.quad` finds it.
pub const QuadRow = struct {
    inv: f32,
    cx: f32,
    py: f32,
    hw: f32,
    hh: f32,
    r: f32,
    bw: f32,
    has_border: bool,
    c: [4]f32,
    bc: [4]f32,
};

/// The pixels [x0, x1) of a quad's row through its edges, corners and
/// border, where no clip rounds its corners (the general path of
/// `raster.quad`, whose cut is then 1).
pub fn quadEdges(bytes: []u8, row: usize, x0: usize, x1: usize, q: QuadRow) void {
    edges(false, bytes, row, x0, x1, q);
}

/// `quadEdges`, but a run of lanes between the corners, where the pixel is
/// the same all along, takes the first such run's (`raster_sched.fast`).
pub fn quadEdgesFlat(bytes: []u8, row: usize, x0: usize, x1: usize, q: QuadRow) void {
    edges(true, bytes, row, x0, x1, q);
}

inline fn edges(comptime flats: bool, bytes: []u8, row: usize, x0: usize, x1: usize, q: QuadRow) void {
    const qy_s = @abs(q.py) - q.hh + q.r;
    // Where `qx` is at most `qy` and 0, the distance is `qy`'s alone (no
    // lane of `mx`, nor of `max(qx, qy)`, then differs): the pixel is the
    // same all along, found once.
    const lim = splat(@min(qy_s, 0));
    var same: ?[4]V = null;
    var fill: ?u32 = null;
    var x = x0;
    while (x < x1) : (x += lanes) {
        const pxl = centers(x, q.inv) - splat(q.cx);
        // raster.roundedBox, lane by lane.
        const qx = @abs(pxl) - splat(q.hw) + splat(q.r);
        const flat = flats and @reduce(.And, qx <= lim);
        if (flat) if (same) |src| {
            const n = @min(lanes, x1 - x);
            // Opaque, it is what blending gives over any pixel.
            if (fill) |px| {
                fillWords(@as([*]align(1) u32, @ptrCast(bytes[row + x * 4 ..].ptr))[0..n], px);
            } else blendRun(bytes, row + x * 4, src, n);
            continue;
        };
        const qy = splat(qy_s);
        const mx = @max(qx, splat(0));
        const my = @max(qy, splat(0));
        const len = @sqrt(mx * mx + my * my);
        const sd = len + @min(@max(qx, qy), splat(0)) - splat(q.r);
        const grad = splat(1);
        const aa = @max(grad * splat(q.inv), splat(0.0001)) * splat(0.5);
        const coverage = splat(1) - smoothstep(-aa, aa, sd);
        // Fill and border mix premultiplied (raster.zig's shadeQuad).
        const t = if (q.has_border) smoothstep(splat(-q.bw) - aa, splat(-q.bw) + aa, sd) else splat(0);
        const fa = splat(q.c[3]) * (splat(1) - t) * coverage;
        const ba = splat(q.bc[3]) * t * coverage;
        var col: [3]V = undefined;
        for (0..3) |k| col[k] = splat(q.c[k]) * fa + splat(q.bc[k]) * ba;
        const src: [4]V = .{ col[2], col[1], col[0], fa + ba };
        if (flat) {
            same = src;
            if (@reduce(.And, src[3] == splat(1))) {
                var px: [lanes * 4]u8 = @splat(0);
                blendRun(&px, 0, src, lanes);
                fill = @bitCast(px[0..4].*);
            }
        }
        blendRun(bytes, row + x * 4, src, @min(lanes, x1 - x));
    }
}

test "quads and shadows drawn lanes at a time are what the per-pixel path draws" {
    const gpu = @import("gpu.zig");
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1a9e5);
    const rnd = prng.random();
    const w = 300;
    const h = 200;
    const a = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(a);
    const b = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(b);
    for (0..60) |_| {
        var plain: [24]gpu.Instance = undefined;
        var cut: [24]gpu.Instance = undefined;
        for (&plain, &cut) |*p, *q| {
            const f = struct {
                fn f(r: std.Random, lo: f32, hi: f32) f32 {
                    return lo + r.float(f32) * (hi - lo);
                }
            }.f;
            p.* = .{
                .rect = .{ f(rnd, -10, 150), f(rnd, -10, 100), f(rnd, 0.5, 90), f(rnd, 0.5, 70) },
                .color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), if (rnd.boolean()) 1 else rnd.float(f32) },
                .border_color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), rnd.float(f32) },
                .radius = f(rnd, 0, 25),
                .border_width = if (rnd.boolean()) 0 else f(rnd, 0, 8),
                .kind = if (rnd.boolean()) gpu.Kind.quad else gpu.Kind.shadow,
            };
            // Corners rounded so far away that they cut nothing: each pixel
            // takes the per-pixel path, and must come out the same.
            q.* = p.*;
            // A clip whose rounded ends lie far left and right, rounded by
            // half its height: no row lies between its corners, and every
            // pixel of the frame is let through whole.
            q.clip_round = gpu.clipRound(500, 15);
            q.clip = .{ -1000, -20, 1000, 200 };
        }
        raster.draw(.{ .bytes = a, .width = w, .height = h }, &plain, .{ .pixels = &.{}, .size = 0 }, .{}, 2, .{ .r = 0.2, .g = 0.5, .b = 0.9 });
        raster.draw(.{ .bytes = b, .width = w, .height = h }, &cut, .{ .pixels = &.{}, .size = 0 }, .{}, 2, .{ .r = 0.2, .g = 0.5, .b = 0.9 });
        try std.testing.expectEqualSlices(u8, b, a);
    }
}

test "a quad's row between its corners, the same all along, is what the per-pixel path draws" {
    const gpu = @import("gpu.zig");
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x9111);
    const rnd = prng.random();
    const w = 320;
    const h = 160;
    const a = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(a);
    const b = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(b);
    for (0..80) |_| {
        // Pills and boxes whose corners take most of their height, as
        // stripes: whole rows go through their corners' arcs.
        var plain: [16]gpu.Instance = undefined;
        var cut: [16]gpu.Instance = undefined;
        for (&plain, &cut) |*p, *q| {
            const ht = 0.5 + rnd.float(f32) * 30;
            const r = if (rnd.boolean()) ht / 2 else rnd.float(f32) * ht;
            p.* = .{
                .rect = .{ rnd.float(f32) * 60 - 10, rnd.float(f32) * 70 - 5, 1 + rnd.float(f32) * 150, ht },
                .color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), if (rnd.boolean()) 1 else rnd.float(f32) },
                .border_color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), if (rnd.boolean()) 1 else rnd.float(f32) },
                .radius = r,
                .border_width = if (rnd.boolean()) 0 else rnd.float(f32) * 4,
                .kind = gpu.Kind.quad,
            };
            q.* = p.*;
            // A clip whose rounded ends lie far left and right, rounded by
            // half its height: no row lies between its corners, and every
            // pixel of the frame is let through whole.
            q.clip_round = gpu.clipRound(500, 15);
            q.clip = .{ -1000, -20, 1000, 200 };
        }
        const scale: f32 = if (rnd.boolean()) 2 else 1 + rnd.float(f32) * 2;
        // The fast way (`raster_sched.fast`), and the per-pixel one.
        const sched = @import("raster_sched.zig");
        sched.drawFast(.{ .bytes = a, .width = w, .height = h }, &plain, scale);
        sched.drawFast(.{ .bytes = b, .width = w, .height = h }, &cut, scale);
        try std.testing.expectEqualSlices(u8, b, a);
    }
}
