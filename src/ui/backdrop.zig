//! What a backdrop effect reads of what is under it (`effect.zig`), as
//! every renderer reads it, after mygo's renderers: the pixels of an area
//! around the effect's shape, averaged over squares of `down` pixels a side
//! for large blurs, then blurred by a Gaussian rows then columns, rounded
//! to 8 bits at each step as the GPUs' textures hold them. The GPU
//! renderers do these steps in passes over textures; this is their CPU
//! twin, which the CPU renderer draws effects with.
const std = @import("std");

const blur = @import("backdrop_blur.zig");

/// A frame's pixels: BGRA, premultiplied, `width * 4` bytes a row.
pub const Image = blur.Image;
pub const Span = blur.Span;
/// Floats a blur's `tmp` holds past its texels (its last lanes read there).
pub const pad = blur.pad;

/// The buffers a renderer reads its backdrops into, kept from one to the
/// next and grown as needed.
pub const Scratch = struct {
    pix: std.ArrayList(f32) = .empty,
    tmp: std.ArrayList(f32) = .empty,
    line: std.ArrayList(f32) = .empty,

    pub fn deinit(s: *Scratch, gpa: std.mem.Allocator) void {
        s.pix.deinit(gpa);
        s.tmp.deinit(gpa);
        s.line.deinit(gpa);
    }

    fn get(l: *std.ArrayList(f32), gpa: std.mem.Allocator, n: usize) ![]f32 {
        try l.resize(gpa, @max(l.items.len, n));
        return l.items[0..n];
    }
};

pub const Backdrop = struct {
    /// The coarser copies a CPU twin may read (`level`).
    pub const levels = 5;

    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
    down: usize,
    sigma: f32,
    radius: usize,
    w: usize = 0,
    h: usize = 0,
    /// RGBA texels, premultiplied, each channel n/255; then, when a CPU
    /// twin reads them (`effect.Shader.cpu_levels`), its `levels` coarser
    /// copies, one after another (`level`, `levelsLen` floats more).
    pix: []f32 = &.{},

    /// The backdrop of rectangle `r` (x, y, w, h, pixels) blurred by
    /// `blur` pixels (a standard deviation) in a frame of `fw`×`fh`. Large
    /// blurs are found at a fraction of the size, a power of two up to 8
    /// leaving at least 2 texels of blur.
    pub fn of(r: [4]f32, blur_in: f32, fw: usize, fh: usize) Backdrop {
        const amount = @max(blur_in, 0);
        var down: usize = 1;
        while (down < 8 and amount / @as(f32, @floatFromInt(2 * down)) >= 2) down *= 2;
        const df: f32 = @floatFromInt(down);
        const sigma: f32 = if (amount == 0) 0 else @sqrt(@max(amount * amount - df * df / 12, 0)) / df;
        const radius: usize = @min(max_radius, @as(usize, @intFromFloat(@ceil(3 * sigma))));
        const reach: f32 = @floatFromInt(radius * down + down);
        const fwf: f32 = @floatFromInt(fw);
        const fhf: f32 = @floatFromInt(fh);
        return .{
            .x0 = @intFromFloat(std.math.clamp(@floor(r[0] - reach), 0, fwf)),
            .y0 = @intFromFloat(std.math.clamp(@floor(r[1] - reach), 0, fhf)),
            .x1 = @intFromFloat(std.math.clamp(@ceil(r[0] + r[2] + reach), 0, fwf)),
            .y1 = @intFromFloat(std.math.clamp(@ceil(r[1] + r[3] + reach), 0, fhf)),
            .down = down,
            .sigma = sigma,
            .radius = radius,
        };
    }

    /// Its copy `l` (0 is itself, up to `levels`) as a backdrop, which
    /// `sample` and `sampleLanes` read: texels 2^l times as wide, each
    /// the mean of the square of texels under it (the last row and column
    /// repeated where the square runs past them).
    pub fn level(b: *const Backdrop, l: usize) Backdrop {
        var c = b.*;
        var at: usize = 0;
        for (0..l) |i| {
            if (i > 0) at += 4 * c.w * c.h;
            c.w = (c.w + 1) / 2;
            c.h = (c.h + 1) / 2;
            c.down *= 2;
        }
        if (l > 0) c.pix = b.pix[4 * b.w * b.h + at ..][0 .. 4 * c.w * c.h];
        return c;
    }

    /// The floats its `levels` copies take, once its size is set.
    pub fn levelsLen(b: *const Backdrop) usize {
        var w = b.w;
        var h = b.h;
        var n: usize = 0;
        for (0..Backdrop.levels) |_| {
            w = (w + 1) / 2;
            h = (h + 1) / 2;
            n += 4 * w * h;
        }
        return n;
    }

    /// The texels it is made of, across and down.
    pub fn texels(b: *const Backdrop) [2]usize {
        if (b.x1 <= b.x0 or b.y1 <= b.y0) return .{ 0, 0 };
        return .{ (b.x1 - b.x0 + b.down - 1) / b.down, (b.y1 - b.y0 + b.down - 1) / b.down };
    }

    /// Reads the backdrop from `img` (`pix` is the caller's, `deinit`).
    pub fn read(b: *Backdrop, gpa: std.mem.Allocator, img: Image) !void {
        var s: Scratch = .{};
        defer {
            s.tmp.deinit(gpa);
            s.line.deinit(gpa);
        }
        try b.readInto(gpa, &s, img, null);
        b.pix = try s.pix.toOwnedSlice(gpa);
    }

    /// Reads the backdrop from `img` into `s` (`pix` is then `s`'s, until
    /// its next read): all of it, or only the texels `need` (`texelsAt`),
    /// which are then what they are in all of it.
    pub fn readInto(b: *Backdrop, gpa: std.mem.Allocator, s: *Scratch, img: Image, need: ?Span) !void {
        const st: Steps = .of(b, need);
        if (st.out.empty()) return;
        b.pix = try Scratch.get(&s.pix, gpa, 4 * b.w * b.h);
        const tmp = try Scratch.get(&s.tmp, gpa, if (st.blurs()) 4 * b.w * b.h + blur.pad else 0);
        const line = try Scratch.get(&s.line, gpa, st.lineLen(b));
        st.read(b, img, tmp, st.down.r0, st.down.r1, line);
        st.columns(b, tmp, st.out.r0, st.out.r1);
    }

    /// The texels `sample` reads for the centers of pixels `a` (x0, y0,
    /// x1, y1), after `readInto` set the size.
    pub fn texelsAt(b: *const Backdrop, a: [4]usize) Span {
        const size = b.texels();
        if (size[0] == 0 or a[2] <= a[0] or a[3] <= a[1]) return .{ .c0 = 0, .c1 = 0, .r0 = 0, .r1 = 0 };
        const cx = b.span(a[0], a[2], b.x0, size[0]);
        const cy = b.span(a[1], a[3], b.y0, size[1]);
        return .{ .c0 = cx[0], .c1 = cx[1], .r0 = cy[0], .r1 = cy[1] };
    }

    /// The texels [i0, i1) the pixels [p0, p1) sample along an axis:
    /// `sample`'s arithmetic grows with the pixel.
    fn span(b: *const Backdrop, p0: usize, p1: usize, org: usize, n: usize) [2]usize {
        const k: f32 = @floatFromInt(b.down);
        const lo = (@as(f32, @floatFromInt(p0)) + 0.5 - @as(f32, @floatFromInt(org))) / k - 0.5;
        const hi = (@as(f32, @floatFromInt(p1 - 1)) + 0.5 - @as(f32, @floatFromInt(org))) / k - 0.5;
        return .{ clampIndex(@floor(lo), n), clampIndex(@floor(hi) + 1, n) + 1 };
    }

    /// The Gaussian's weights from its middle out, unnormalized.
    pub fn weights(b: *const Backdrop, buf: *[max_radius + 1]f32) []const f32 {
        const n = @min(b.radius, max_radius) + 1;
        for (buf[0..n], 0..) |*w, i| {
            const x: f32 = @floatFromInt(i);
            w.* = if (b.sigma <= 0) 1 else @exp(-(x * x) / (2 * b.sigma * b.sigma));
        }
        return buf[0..n];
    }

    pub fn deinit(b: *Backdrop, gpa: std.mem.Allocator) void {
        gpa.free(b.pix);
        b.pix = &.{};
    }

    /// The backdrop at (x, y), in the frame's pixels: premultiplied RGB,
    /// filtered bilinearly and clamped to its edges.
    pub fn sample(b: *const Backdrop, x: f32, y: f32) [3]f32 {
        const k: f32 = @floatFromInt(b.down);
        const u = (x - @as(f32, @floatFromInt(b.x0))) / k - 0.5;
        const v = (y - @as(f32, @floatFromInt(b.y0))) / k - 0.5;
        const fu = @floor(u);
        const fv = @floor(v);
        const tx = u - fu;
        const ty = v - fv;
        const x0 = clampIndex(fu, b.w);
        const y0 = clampIndex(fv, b.h);
        const x1 = clampIndex(fu + 1, b.w);
        const y1 = clampIndex(fv + 1, b.h);
        var c: [3]f32 = undefined;
        for (0..3) |i| {
            const top = b.pix[4 * (y0 * b.w + x0) + i] * (1 - tx) + b.pix[4 * (y0 * b.w + x1) + i] * tx;
            const bot = b.pix[4 * (y1 * b.w + x0) + i] * (1 - tx) + b.pix[4 * (y1 * b.w + x1) + i] * tx;
            c[i] = top * (1 - ty) + bot * ty;
        }
        return c;
    }

    /// `sample` at `n` points at once: each lane `sample`'s arithmetic,
    /// to the bit (`shader/tests_lanes.zig`).
    pub inline fn sampleLanes(b: *const Backdrop, comptime n: usize, x: @Vector(n, f32), y: @Vector(n, f32)) [3]@Vector(n, f32) {
        const F = @Vector(n, f32);
        const k: F = @splat(@floatFromInt(b.down));
        const half: F = @splat(0.5);
        const one: F = @splat(1);
        const u = (x - @as(F, @splat(@floatFromInt(b.x0)))) / k - half;
        const v = (y - @as(F, @splat(@floatFromInt(b.y0)))) / k - half;
        const fu = @floor(u);
        const fv = @floor(v);
        const tx = u - fu;
        const ty = v - fv;
        const x0 = clampLanes(n, fu, b.w);
        const y0 = clampLanes(n, fv, b.h);
        const x1 = clampLanes(n, fu + one, b.w);
        const y1 = clampLanes(n, fv + one, b.h);
        // Where the four texels start: `sample`'s indices, times four.
        const U = @Vector(n, u32);
        const w: U = @splat(@intCast(b.w));
        const four: U = @splat(4);
        const r0 = y0 * w;
        const r1 = y1 * w;
        const @"i00" = (r0 + x0) * four;
        const @"i01" = (r0 + x1) * four;
        const @"i10" = (r1 + x0) * four;
        const @"i11" = (r1 + x1) * four;
        const rx = one - tx;
        const ry = one - ty;
        if (n == 8) {
            // Each texel's channels across the lanes, then the arithmetic
            // once for all eight. Lanes a texel apart in one row of
            // texels, as a page moved by less than a texel over eight
            // pixels has them, read two runs of nine texels.
            const step = std.simd.iota(u32, 8) * four;
            const down: U = @splat(@intCast(4 * b.w));
            var t00: [3]F = undefined;
            var t01: [3]F = undefined;
            var t10: [3]F = undefined;
            var t11: [3]F = undefined;
            const run = (@"i00" == @as(U, @splat(@"i00"[0])) + step) & (@"i01" == @"i00" + four) & (@"i10" == @"i00" + down) & (@"i11" == @"i10" + four);
            if (@reduce(.And, run)) {
                runs9(b.pix, @"i00"[0], &t00, &t01);
                runs9(b.pix, @"i10"[0], &t10, &t11);
            } else {
                t00 = texels8(b.pix, @"i00");
                t01 = texels8(b.pix, @"i01");
                t10 = texels8(b.pix, @"i10");
                t11 = texels8(b.pix, @"i11");
            }
            var c: [3]F = undefined;
            inline for (0..3) |i| {
                const top = t00[i] * rx + t01[i] * tx;
                const bot = t10[i] * rx + t11[i] * tx;
                c[i] = top * ry + bot * ty;
            }
            return c;
        }
        const C = @Vector(4, f32);
        var out: [3][n]f32 = undefined;
        inline for (0..n) |l| {
            const p00: C = b.pix[@"i00"[l]..][0..4].*;
            const p01: C = b.pix[@"i01"[l]..][0..4].*;
            const p10: C = b.pix[@"i10"[l]..][0..4].*;
            const p11: C = b.pix[@"i11"[l]..][0..4].*;
            const top = p00 * @as(C, @splat(rx[l])) + p01 * @as(C, @splat(tx[l]));
            const bot = p10 * @as(C, @splat(rx[l])) + p11 * @as(C, @splat(tx[l]));
            const c: [4]f32 = top * @as(C, @splat(ry[l])) + bot * @as(C, @splat(ty[l]));
            inline for (0..3) |i| out[i][l] = c[i];
        }
        return .{ out[0], out[1], out[2] };
    }
};

/// The red, green and blue of the texels from floats `at` of `pix`, a
/// lane each: eight RGBA texels turned into three rows of eight.
inline fn texels8(pix: []const f32, at: @Vector(8, u32)) [3]@Vector(8, f32) {
    const Q = @Vector(4, f32);
    const E = @Vector(8, f32);
    var a: [4]E = undefined;
    inline for (0..4) |l| {
        const lo: Q = pix[at[l]..][0..4].*;
        const hi: Q = pix[at[l + 4]..][0..4].*;
        a[l] = @shuffle(f32, lo, hi, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    }
    // Rows l and l + 4 in each half: r g b a. Interleave, then gather.
    const t0 = @shuffle(f32, a[0], a[1], [8]i32{ 0, -1, 1, -2, 4, -5, 5, -6 });
    const t1 = @shuffle(f32, a[0], a[1], [8]i32{ 2, -3, 3, -4, 6, -7, 7, -8 });
    const t2 = @shuffle(f32, a[2], a[3], [8]i32{ 0, -1, 1, -2, 4, -5, 5, -6 });
    const t3 = @shuffle(f32, a[2], a[3], [8]i32{ 2, -3, 3, -4, 6, -7, 7, -8 });
    // Lanes 0..3 from the low halves, 4..7 from the high ones.
    const r = @shuffle(f32, t0, t2, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    const g = @shuffle(f32, t0, t2, [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 });
    const b = @shuffle(f32, t1, t3, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    return .{ r, g, b };
}

/// The red, green and blue of nine RGBA texels side by side from float
/// `at` of `pix`: the first eight a lane each into `a`, the last eight
/// into `b`, as `texels8` reads them.
inline fn runs9(pix: []const f32, at: u32, a: *[3]@Vector(8, f32), b: *[3]@Vector(8, f32)) void {
    const E = @Vector(8, f32);
    const v0: E = pix[at..][0..8].*;
    const v1: E = pix[at + 8 ..][0..8].*;
    const v2: E = pix[at + 16 ..][0..8].*;
    const v3: E = pix[at + 24 ..][0..8].*;
    const last: @Vector(4, f32) = pix[at + 32 ..][0..4].*;
    const v4: E = @shuffle(f32, last, undefined, [8]i32{ 0, 1, 2, 3, 0, 1, 2, 3 });
    // Red and green, then blue and alpha, of texels 0..3 and 4..7.
    const rg0 = @shuffle(f32, v0, v1, [8]i32{ 0, 4, -1, -5, 1, 5, -2, -6 });
    const rg1 = @shuffle(f32, v2, v3, [8]i32{ 0, 4, -1, -5, 1, 5, -2, -6 });
    const ba0 = @shuffle(f32, v0, v1, [8]i32{ 2, 6, -3, -7, 3, 7, -4, -8 });
    const ba1 = @shuffle(f32, v2, v3, [8]i32{ 2, 6, -3, -7, 3, 7, -4, -8 });
    a[0] = @shuffle(f32, rg0, rg1, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    a[1] = @shuffle(f32, rg0, rg1, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
    a[2] = @shuffle(f32, ba0, ba1, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    inline for (0..3) |c| b[c] = @shuffle(f32, a[c], v4, [8]i32{ 1, 2, 3, 4, 5, 6, 7, -1 - @as(i32, c) });
}

/// `clampIndex` of each lane.
inline fn clampLanes(comptime n: usize, v: @Vector(n, f32), size: usize) @Vector(n, u32) {
    const last: u32 = @intCast(size - 1);
    const c = @max(@as(@Vector(n, f32), @splat(0)), @min(v, @as(@Vector(n, f32), @splat(@floatFromInt(last)))));
    // From 0 to `last`: as an i32, the same whole number.
    const i: @Vector(n, i32) = @intFromFloat(c);
    return @bitCast(i);
}

/// The most texels a blur reaches each way (three standard deviations of
/// 8 texels after downsampling, with room).
pub const max_radius = 64;

/// Reading a backdrop in steps, each over rows of texels apart from one
/// another (so on several threads at once), every row of a step before
/// the next: `read` (average) the texels `down` and blur them along rows
/// (`across`) into `tmp`, then blur `columns` of `out` back: columns read
/// rows around theirs, which read texels around theirs.
pub const Steps = struct {
    down: Span,
    across: Span,
    out: Span,
    wbuf: [max_radius + 1]f32 = undefined,
    nw: usize = 1,

    /// The steps that read the texels `need` of `b` (null: all), whose
    /// size it sets.
    pub fn of(b: *Backdrop, need: ?Span) Steps {
        const size = b.texels();
        b.w = size[0];
        b.h = size[1];
        const all: Span = .{ .c0 = 0, .c1 = b.w, .r0 = 0, .r1 = b.h };
        const out = need orelse all;
        if (b.radius == 0 or out.empty()) return .{ .down = out, .across = .{ .c0 = 0, .c1 = 0, .r0 = 0, .r1 = 0 }, .out = out };
        const across = out.grown(b.radius, false, b.w, b.h);
        var st: Steps = .{ .down = across.grown(b.radius, true, b.w, b.h), .across = across, .out = out };
        st.nw = b.weights(&st.wbuf).len;
        return st;
    }

    pub fn blurs(st: *const Steps) bool {
        return st.nw > 1;
    }

    /// The floats `read` takes for a row of pixels (`line`).
    pub fn lineLen(st: *const Steps, b: *const Backdrop) usize {
        return 4 * (st.down.c1 - st.down.c0) * b.down;
    }

    /// Averages rows [r0, r1) of `down` into `b.pix`, then blurs them
    /// along into `tmp`: a row's blur reads only its own texels.
    pub fn read(st: *const Steps, b: *const Backdrop, img: Image, tmp: []f32, r0: usize, r1: usize, line: []f32) void {
        var s = st.down;
        s.r0 = r0;
        s.r1 = r1;
        if (s.empty()) return;
        blur.downsample(b.pix, b.w, img, .{ b.x0, b.y0, b.x1, b.y1 }, b.down, s, line);
        if (!st.blurs()) return;
        var a = st.across;
        a.r0 = r0;
        a.r1 = r1;
        blur.rows(tmp, b.pix, b.w, a, st.wbuf[0..st.nw]);
    }

    /// Blurs rows [r0, r1) of `out` down columns from `tmp` into `b.pix`.
    pub fn columns(st: *const Steps, b: *const Backdrop, tmp: []const f32, r0: usize, r1: usize) void {
        if (!st.blurs() or r1 <= r0) return;
        var s = st.out;
        s.r0 = r0;
        s.r1 = r1;
        blur.columns(b.pix, tmp, b.w, b.h, s, st.wbuf[0..st.nw]);
    }
};

pub fn clampIndex(v: f32, n: usize) usize {
    // Through 32 bits: the same index, without 64-bit conversions.
    const last: u32 = @intCast(n - 1);
    return @as(u32, @intFromFloat(std.math.clamp(v, 0, @as(f32, @floatFromInt(last)))));
}

/// `v` as an 8-bit channel of a texture holds it.
pub fn texel(v: f32) f32 {
    return @round(std.math.clamp(v, 0, 1) * 255) / 255;
}

test "a backdrop blurs what is under it: stripes to gray" {
    const gpa = std.testing.allocator;
    const w = 64;
    const bytes = try gpa.alloc(u8, w * w * 4);
    defer gpa.free(bytes);
    for (0..w) |y| for (0..w) |x| {
        const v: u8 = if (x % 4 < 2) 0 else 255;
        bytes[(y * w + x) * 4 ..][0..4].* = .{ v, v, v, 255 };
    };
    var b = Backdrop.of(.{ 16, 16, 32, 32 }, 6, w, w);
    try b.read(gpa, .{ .bytes = bytes, .width = w, .height = w });
    defer b.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), b.down);
    const c = b.sample(32, 32);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), c[0], 0.05);
}
