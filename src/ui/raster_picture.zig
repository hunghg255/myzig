//! The CPU renderer's pictures eight pixels at a time: `raster.picture`'s
//! steps for a picture with square or round corners, no border and no
//! rounded clip, each lane's arithmetic the same as its, so the pixels
//! are the same to the bit (`raster_picture_test.zig`). A picture that
//! fills the window, as one stretched from a few texels, costs a fraction
//! of what it did a pixel at a time.
const std = @import("std");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");

const n = 8;
const V = @Vector(n, f32);
const I = @Vector(n, i32);
const U = @Vector(n, u32);

inline fn s(v: f32) V {
    return @splat(v);
}

/// Whether `draw` draws instance `i` as `raster.picture` does.
pub fn fits(i: *const gpu.Instance) bool {
    return i.radius >= 0 and i.clip_round <= 0 and i.border_width <= 0;
}

/// `raster.tap` at each lane.
fn tap(size: u32, u: V) struct { t0: U, t1: U, w: V } {
    const sz: f32 = @floatFromInt(size);
    const f = u * s(sz) - s(0.5);
    const f0 = @floor(f);
    const max: I = @splat(@as(i32, @intCast(size)) - 1);
    const zero: I = @splat(0);
    const k: I = @intFromFloat(f0);
    return .{
        .t0 = @intCast(@min(@max(k, zero), max)),
        .t1 = @intCast(@min(@max(k + @as(I, @splat(1)), zero), max)),
        .w = f - f0,
    };
}

/// The picture of instance `i` (`fits`) over pixels `b`, blended.
pub fn draw(out: gpu.Pixels, i: *const gpu.Instance, p: raster.Pictures, scale: f32, b: [4]usize) void {
    if (p.size == 0) return;
    const inv = 1 / scale;
    const hw = i.rect[2] * 0.5;
    const hh = i.rect[3] * 0.5;
    const r = @min(i.radius, @min(hw, hh));
    const aa = @max(1 * inv, 0.0001) * 0.5;
    const size: f32 = @floatFromInt(p.size);
    const words: []align(1) const u32 = std.mem.bytesAsSlice(u32, p.pixels);
    const stride: U = @splat(p.size);
    for (b[1]..b[3]) |y| {
        const wy = raster.centerOf(y, inv);
        const ty = (wy - i.rect[1]) / i.rect[3];
        const v = i.uv[1] + (i.uv[3] - i.uv[1]) * ty;
        const fv = v * size - 0.5;
        const fv0 = @floor(fv);
        const ky: i64 = @intFromFloat(fv0);
        const maxi: i64 = @as(i64, p.size) - 1;
        const y0: u32 = @intCast(std.math.clamp(ky, 0, maxi));
        const y1: u32 = @intCast(std.math.clamp(ky + 1, 0, maxi));
        const wyt = fv - fv0;
        const py = wy - i.rect[1] - hh;
        const qy = @abs(py) - hh + r;
        const row = y * out.width * 4;
        var x = b[0];
        while (x < b[2]) : (x += n) {
            const m: usize = @min(n, b[2] - x);
            const xs: V = @as(V, @floatFromInt(@as(U, @splat(@intCast(x))) + std.simd.iota(u32, n)));
            const wx = (xs + s(0.5)) * s(inv);
            const tx = (wx - s(i.rect[0])) / s(i.rect[2]);
            // `raster.roundedBox`, the gradient's length 1.
            const qx = @abs(wx - s(i.rect[0]) - s(hw)) - s(hw) + s(r);
            const mx = @max(qx, s(0));
            const my = @max(s(qy), s(0));
            const len = @sqrt(mx * mx + my * my);
            const d = len + @min(@max(qx, s(qy)), s(0)) - s(r);
            const t = std.math.clamp((d - s(-aa)) / s(aa - -aa), s(0), s(1));
            const edge = t * t * (s(3) - s(2) * t);
            const k = (s(1) - edge) * s(i.color[3]) * s(1);
            const u = s(i.uv[0]) + s(i.uv[2] - i.uv[0]) * tx;
            const tu = tap(p.size, u);
            const w = [4]V{ (s(1) - tu.w) * s(1 - wyt), tu.w * s(1 - wyt), (s(1) - tu.w) * s(wyt), tu.w * s(wyt) };
            var c: [4]V = @splat(s(0));
            const t0: [n]u32 = tu.t0;
            const t1: [n]u32 = tu.t1;
            if (@reduce(.And, tu.t0 == s32(t0[0])) and @reduce(.And, tu.t1 == s32(t1[0]))) {
                // Stretched: the eight pixels read the same four texels.
                const at = [4]u32{ y0 * p.size + t0[0], y0 * p.size + t1[0], y1 * p.size + t0[0], y1 * p.size + t1[0] };
                for (at, w) |a, wq| {
                    const t4 = unit(words[a]);
                    inline for (0..4) |ch| c[ch] += s(t4[ch]) * wq;
                }
            } else {
                const at = [4]U{ s32(y0) * stride + tu.t0, s32(y0) * stride + tu.t1, s32(y1) * stride + tu.t0, s32(y1) * stride + tu.t1 };
                for (at, w) |a, wq| {
                    var texel: [4][n]f32 = undefined;
                    const idx: [n]u32 = a;
                    for (idx, 0..) |ix, l| {
                        const t4 = unit(words[ix]);
                        inline for (0..4) |ch| texel[ch][l] = t4[ch];
                    }
                    inline for (0..4) |ch| c[ch] += @as(V, texel[ch]) * wq;
                }
            }
            blend(out.bytes[row + x * 4 ..], m, k, c);
        }
    }
}

/// `raster.blend` of `c` times `k` at the first `m` of eight pixels, but
/// where `k` or the alpha is not above 0.
fn blend(bytes: []u8, m: usize, k: V, c: [4]V) void {
    const a = c[3] * k;
    const lane = std.simd.iota(u32, n) < s32(@intCast(m));
    const keep = lane & !(k <= s(0)) & !(a <= s(0));
    if (!@reduce(.Or, keep)) return;
    var dst: [n]u32 = undefined;
    if (m == n) {
        dst = @as(*align(1) const [n]u32, @ptrCast(bytes[0 .. 4 * n])).*;
    } else @memcpy(std.mem.sliceAsBytes(&dst)[0 .. 4 * m], bytes[0 .. 4 * m]);
    const d: U = dst;
    const rest = s(1) - a;
    var res: U = @splat(0);
    inline for (0..4) |ch| {
        const dv: V = @floatFromInt((d >> @splat(8 * ch)) & s32(0xff));
        const sv = if (ch == 3) a else c[ch] * k;
        const v = @min(s(255), sv * s(255) + dv * rest + s(0.5));
        // Through i32 (v is in [0, 255.5]): the same value, one instruction.
        const b: U = @bitCast(@as(@Vector(n, i32), @intFromFloat(v)));
        res |= b << @splat(8 * ch);
    }
    const out: [n]u32 = @select(u32, keep, res, d);
    if (m == n) {
        @as(*align(1) [n]u32, @ptrCast(bytes[0 .. 4 * n])).* = out;
    } else @memcpy(bytes[0 .. 4 * m], std.mem.sliceAsBytes(&out)[0 .. 4 * m]);
}

/// A texel's channels as `raster.samplePicture` reads them: n / 255.
inline fn unit(word: u32) @Vector(4, f32) {
    const b: @Vector(4, u8) = @bitCast(word);
    return @as(@Vector(4, f32), @floatFromInt(b)) / @as(@Vector(4, f32), @splat(255));
}

inline fn s32(v: u32) U {
    return @splat(v);
}
