//! The steps of `backdrop.zig`'s blur, a texel's channels and several
//! texels at once: each lane does the very arithmetic the step does for
//! one channel of one texel, in the same order, so they come out the same
//! (`backdrop_test.zig` holds the steps one channel at a time and compares
//! them). Each step works on a range of texels (`Span`): what the next
//! step reads of it.
const std = @import("std");

/// A frame's pixels: BGRA, premultiplied, `width * 4` bytes a row.
pub const Image = struct {
    bytes: []u8,
    width: usize,
    height: usize,
};

/// Texels [c0, c1) across, rows [r0, r1) down.
pub const Span = struct {
    c0: usize,
    c1: usize,
    r0: usize,
    r1: usize,

    pub fn empty(s: Span) bool {
        return s.c1 <= s.c0 or s.r1 <= s.r0;
    }

    /// The span grown by `by` texels across (`across`) or down, within
    /// `w`×`h` texels: what a blur of that radius reads.
    pub fn grown(s: Span, by: usize, across: bool, w: usize, h: usize) Span {
        var g = s;
        if (across) {
            g.c0 = s.c0 -| by;
            g.c1 = @min(s.c1 + by, w);
        } else {
            g.r0 = s.r0 -| by;
            g.r1 = @min(s.r1 + by, h);
        }
        return g;
    }
};

const V4 = @Vector(4, f32);
/// Four texels, RGBA each.
const wide = 4;
const W = @Vector(4 * wide, f32);

inline fn load(comptime T: type, s: []const f32, at: usize) T {
    return s[at..][0..@typeInfo(T).vector.len].*;
}

inline fn store(comptime T: type, d: []f32, at: usize, v: T) void {
    d[at..][0..@typeInfo(T).vector.len].* = v;
}

/// `backdrop.texel` in each lane.
inline fn texel(comptime T: type, v: T) T {
    const s: T = @splat(255);
    return @round(@max(@as(T, @splat(0)), @min(v, @as(T, @splat(1)))) * s) / s;
}

/// Pixels as RGBA channels n/255 (`out` holds 4 a pixel).
fn channels(out: []f32, px: []const u8) void {
    const n = px.len / 4;
    var q: usize = 0;
    while (q + wide <= n) : (q += wide) {
        const v: @Vector(4 * wide, u8) = px[4 * q ..][0 .. 4 * wide].*;
        const rgba = @shuffle(u8, v, undefined, [_]i32{ 2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15 });
        const f: W = @floatFromInt(rgba);
        store(W, out, 4 * q, f / @as(W, @splat(255)));
    }
    while (q < n) : (q += 1) {
        const p = px[4 * q ..][0..4];
        const f: V4 = @floatFromInt(@as(@Vector(4, u8), .{ p[2], p[1], p[0], p[3] }));
        store(V4, out, 4 * q, f / @as(V4, @splat(255)));
    }
}

/// The texels `s` of `pix` (`w` a row, RGBA): the pixels of `img` from
/// (`x0`, `y0`) averaged over squares of `k` a side, those past `x1`, `y1`
/// as the last. `line` holds a row of pixels, `(s.c1 - s.c0) * k * 4`.
pub fn downsample(pix: []f32, w: usize, img: Image, org: [4]usize, k: usize, s: Span, line: []f32) void {
    const x0, const y0, const x1, const y1 = org;
    const inv = 1 / @as(f32, @floatFromInt(k * k));
    const px0 = x0 + s.c0 * k;
    const span = (s.c1 - s.c0) * k;
    const real = @min(x0 + s.c1 * k, x1) - px0;
    // A texel a pixel: n/255 is what averaging one and rounding it to 8
    // bits give, to the bit, so it is read straight into place.
    const one = k == 1;
    for (s.r0..s.r1) |j| {
        const acc = pix[4 * (j * w + s.c0) ..][0 .. 4 * (s.c1 - s.c0)];
        const into = if (one) acc else line;
        if (!one) @memset(acc, 0);
        for (0..k) |dy| {
            const y = @min(y0 + j * k + dy, y1 - 1);
            channels(into[0 .. 4 * real], img.bytes[4 * (y * img.width + px0) ..][0 .. 4 * real]);
            const last: V4 = load(V4, into, 4 * (real - 1));
            for (real..span) |q| store(V4, into, 4 * q, last);
            if (one) break;
            for (0..s.c1 - s.c0) |i| {
                var c: V4 = load(V4, acc, 4 * i);
                for (0..k) |dx| c += load(V4, line, 4 * (i * k + dx));
                store(V4, acc, 4 * i, c);
            }
        }
        if (!one) for (0..acc.len / 4) |i| store(V4, acc, 4 * i, texel(V4, load(V4, acc, 4 * i) * @as(V4, @splat(inv))));
    }
}

/// The weights' sum, as the blur divides by it.
pub fn sumOf(wt: []const f32) f32 {
    var sum = wt[0];
    for (1..wt.len) |o| sum += 2 * wt[o];
    return sum;
}

/// Blurs the texels `s` of `src` along rows into `dst` (`w`×`h`, RGBA),
/// clamping at the rows' ends: reads `s` grown by the radius across.
pub fn rows(dst: []f32, src: []const f32, w: usize, s: Span, wt: []const f32) void {
    const rad = wt.len - 1;
    const sum = sumOf(wt);
    for (s.r0..s.r1) |j| {
        const line = src[4 * j * w ..][0 .. 4 * w];
        const out = dst[4 * j * w ..][0 .. 4 * w];
        var i = s.c0;
        while (i < s.c1) : (i += 1) {
            // Four texels at once where no tap is clamped.
            while (i >= rad and i + wide + rad <= w and i + wide <= s.c1) : (i += wide) {
                var c: W = load(W, line, 4 * i) * @as(W, @splat(wt[0]));
                for (1..rad + 1) |o| c += (load(W, line, 4 * (i - o)) + load(W, line, 4 * (i + o))) * @as(W, @splat(wt[o]));
                store(W, out, 4 * i, texel(W, c / @as(W, @splat(sum))));
            }
            if (i >= s.c1) break;
            var c: V4 = load(V4, line, 4 * i) * @as(V4, @splat(wt[0]));
            for (1..rad + 1) |o| {
                const a = if (i >= o) i - o else 0;
                const b = @min(i + o, w - 1);
                c += (load(V4, line, 4 * a) + load(V4, line, 4 * b)) * @as(V4, @splat(wt[o]));
            }
            store(V4, out, 4 * i, texel(V4, c / @as(V4, @splat(sum))));
        }
    }
}

/// Blurs the texels `s` of `src` down columns into `dst` (`w`×`h`, RGBA),
/// clamping at the columns' ends: reads `s` grown by the radius down.
pub fn columns(dst: []f32, src: []const f32, w: usize, h: usize, s: Span, wt: []const f32) void {
    for (s.r0..s.r1) |i| column(dst[4 * i * w ..][0 .. 4 * w], src, w, h, i, s.c0, s.c1, wt);
}

/// Row `i` of `columns`, texels [c0, c1), into `row` (a row's texels).
/// Its last lanes may read past the row (`pad` floats past `src`'s last).
fn column(row: []f32, src: []const f32, w: usize, h: usize, i: usize, c0: usize, c1: usize, wt: []const f32) void {
    const rad = wt.len - 1;
    const sum = sumOf(wt);
    var x = c0;
    while (x < c1) : (x += wide) {
        var c: W = load(W, src, 4 * (i * w + x)) * @as(W, @splat(wt[0]));
        for (1..rad + 1) |o| {
            const a = if (i >= o) i - o else 0;
            const b = @min(i + o, h - 1);
            c += (load(W, src, 4 * (a * w + x)) + load(W, src, 4 * (b * w + x))) * @as(W, @splat(wt[o]));
        }
        const v = texel(W, c / @as(W, @splat(sum)));
        if (x + wide <= c1) {
            store(W, row, 4 * x, v);
        } else {
            const a: [4 * wide]f32 = v;
            for (0..c1 - x) |q| store(V4, row, 4 * (x + q), a[4 * q ..][0..4].*);
        }
    }
}

/// Floats past the texels `columns` reads.
pub const pad = 4 * wide;
