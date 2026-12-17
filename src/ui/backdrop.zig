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
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
    down: usize,
    sigma: f32,
    radius: usize,
    w: usize = 0,
    h: usize = 0,
    /// RGBA texels, premultiplied, each channel n/255.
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
};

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
