//! An over shader's twin drawn coarsely (`effect.Shader.cpu_coarse`), in
//! a frame drawn as one job (`raster_sched.zig`): at every other pixel
//! across and down (its grid), and in between as the mean of the grid's
//! pixels round it, where they agree within `Coarse.tolerance` and the twin
//! marks none of them sharp (`Lanes.sharp`).
//! Eight pixels of a row whose grid does not agree so are drawn by the
//! twin, as `raster_effect.Plan` draws every pixel. The grid itself is
//! found the same way from every other of its own pixels (every fourth
//! of the window's). A twin whose color is smooth comes out within a
//! level or two of it drawn at every pixel, for about a sixteenth of the
//! work where it is.
const std = @import("std");
const gpu = @import("gpu.zig");
const lanes = @import("raster_lanes.zig");
const effect = @import("effect.zig");
const re = @import("raster_effect.zig");

const V = lanes.V;
const n = lanes.lanes;
const splat = lanes.splat;
const V4 = @Vector(4, f32);

/// `effect.coarse`.
pub const coarse: effect.Coarse = .{ .shade = shade, .floats = floats, .rows = 16 };

/// A thread's floats for a plan `aw` pixels across: three rows of the
/// grid, from a column a multiple of eight to one past the last.
fn floats(aw: usize) usize {
    return 3 * rowLen(aw + 7);
}

/// The floats a row of the grid takes, `aw` pixels across from its first
/// column.
fn rowLen(aw: usize) usize {
    return 5 * (std.mem.alignForward(usize, aw / 2 + 6, 2 * n) + 2 * n);
}

/// A row of the grid: premultiplied red, green, blue, alpha, and 1 where
/// sharp, each `len` floats (`rowLen` the five).
const Row = struct {
    planes: [5][]f32,

    fn of(f: []f32) Row {
        const len = f.len / 5;
        var r: Row = undefined;
        inline for (0..5) |c| r.planes[c] = f[c * len ..][0..len];
        return r;
    }

    fn at(r: Row, c: usize, i: usize) V4 {
        return r.planes[c][i..][0..4].*;
    }

    /// Plane `c` at columns `j`, `j + step`, ... (eight).
    fn lanesAt(r: Row, c: usize, j: usize, comptime step: usize) V {
        if (step == 1) return r.planes[c][j..][0..n].*;
        var v: [n]f32 = undefined;
        inline for (0..n) |l| v[l] = r.planes[c][j + step * l];
        return v;
    }
};

/// `Coarse.shade`: rows [y0, y1) of plan `pv`, `grid` a thread's own
/// (`floats`). The grid is the window's even columns and rows, wherever
/// the plan's pixels start, so that a part of the frame drawn again comes
/// out as the whole frame does. The twin draws every other of them, at
/// columns and rows a multiple of four; those between are the mean of
/// the two round them where those agree (as pixels are of the grid's),
/// else the twin's too.
pub fn shade(pv: *const anyopaque, out: gpu.Pixels, y0: usize, y1: usize, grid: []f32) void {
    const p: *const re.Plan = @ptrCast(@alignCast(pv));
    std.debug.assert(p.shader.?.over);
    const len = rowLen(p.a[2] - first(p));
    var k0 = Row.of(grid[0..len]);
    var k1 = Row.of(grid[len..][0..len]);
    const mid = Row.of(grid[2 * len ..][0..len]);
    var y = y0 & ~@as(usize, 3);
    key(p, k0, y);
    while (y < y1) : (y += 4) {
        key(p, k1, y + 4);
        between2(p, mid, k0, k1, y + 2);
        const rows = [4][2]Row{ .{ k0, k0 }, .{ k0, mid }, .{ mid, mid }, .{ mid, k1 } };
        for (rows, 0..) |ab, i| {
            if (y + i >= y0 and y + i < y1) row(p, out, ab[0], ab[1], y + i);
        }
        std.mem.swap(Row, &k0, &k1);
    }
}

/// The first column of the grid: the one a multiple of eight at or left
/// of the plan's, so that the eight pixels `row` decides on together are
/// the same wherever a part of the frame starts.
fn first(p: *const re.Plan) usize {
    return p.a[0] & ~@as(usize, 7);
}

/// The grid's columns of a row, from `first` to past those `row` reads
/// for the plan's last pixel, in whole sixteens: `key` and `between2`
/// fill every one, as they do in the whole frame, so that what a part
/// reads is what the whole frame does.
fn columns(p: *const re.Plan) usize {
    return std.mem.alignForward(usize, (p.a[2] - first(p)) / 2 + 5, 2 * n);
}

/// The twin at grid columns `j`, `j + step`, ... (eight) of row `y`,
/// written where `want` has a lane.
fn twinAt(p: *const re.Plan, g: Row, y: usize, j: usize, comptime step: usize, want: u8) void {
    const twin = p.shader.?.cpu_lanes.?;
    const steps: V = @floatFromInt(std.simd.iota(u32, n));
    const x = splat(@as(f32, @floatFromInt(first(p) + 2 * j)) + 0.5) + steps * splat(2 * step);
    var alpha: V = splat(0);
    var sharp: u8 = 0;
    const in: effect.Lanes = .{ .x = x, .y = @as(f32, @floatFromInt(y)) + 0.5, .active = 0xff, .rect = p.q.r, .radius = p.q.radius, .params = p.params, .more = p.more, .backdrop = &p.b, .alpha = &alpha, .sharp = &sharp };
    const c = twin(&in);
    const marks: @Vector(n, bool) = @bitCast(sharp);
    const v = [5]V{ c[0] * alpha, c[1] * alpha, c[2] * alpha, alpha, @select(f32, marks, splat(1), splat(0)) };
    const w: [n]bool = @as(@Vector(n, bool), @bitCast(want));
    inline for (0..5) |ch| {
        const a: [n]f32 = v[ch];
        inline for (0..n) |l| {
            if (w[l]) g.planes[ch][j + step * l] = a[l];
        }
    }
}

/// Grid columns `j`, `j + step`, ... (eight) of `g` as the mean of `a`
/// and `b` at them where those agree within the shader's tolerance and
/// neither is sharp; the lanes where they do not.
fn mean(g: Row, j: usize, comptime step: usize, a: Row, ja: usize, b: Row, jb: usize, tol: f32) u8 {
    const sharp = @max(a.lanesAt(4, ja, step), b.lanesAt(4, jb, step));
    var most: V = splat(0);
    var v: [4]V = undefined;
    inline for (0..4) |ch| {
        const pa = a.lanesAt(ch, ja, step);
        const pb = b.lanesAt(ch, jb, step);
        most = @max(most, @abs(pa - pb));
        v[ch] = (pa + pb) * splat(0.5);
    }
    const ok = (sharp == splat(0)) & !(most > splat(tol));
    const w: [n]bool = ok;
    inline for (0..4) |ch| {
        const x: [n]f32 = v[ch];
        inline for (0..n) |l| {
            if (w[l]) g.planes[ch][j + step * l] = x[l];
        }
    }
    inline for (0..n) |l| {
        if (w[l]) g.planes[4][j + step * l] = 0;
    }
    return ~@as(u8, @bitCast(ok));
}

/// Grid row `y` (a multiple of four): the twin at every other column,
/// and those between from them.
fn key(p: *const re.Plan, g: Row, y: usize) void {
    const count = columns(p);
    const tol = p.shader.?.cpu_coarse.?.tolerance;
    var j: usize = 0;
    while (j <= count) : (j += 2 * n) twinAt(p, g, y, j, 2, 0xff);
    j = 1;
    while (j < count) : (j += 2 * n) {
        const left = mean(g, j, 2, g, j - 1, g, j + 1, tol);
        if (left != 0) twinAt(p, g, y, j, 2, left);
    }
}

/// Grid row `y` between rows `a` and `b` of the twin's, four apart.
fn between2(p: *const re.Plan, g: Row, a: Row, b: Row, y: usize) void {
    const count = columns(p);
    const tol = p.shader.?.cpu_coarse.?.tolerance;
    var j: usize = 0;
    while (j < count) : (j += n) {
        const left = mean(g, j, 1, a, j, b, j, tol);
        if (left != 0) twinAt(p, g, y, j, 1, left);
    }
}

/// Row `y` drawn: from grid rows `a` and `b` round it (the same row for
/// one of the grid's own).
fn row(p: *const re.Plan, out: gpu.Pixels, a: Row, b: Row, y: usize) void {
    const twin = p.shader.?.cpu_lanes.?;
    const py = @as(f32, @floatFromInt(y)) + 0.5;
    const ay = p.q.ay(py);
    const x0 = first(p);
    const tol = p.shader.?.cpu_coarse.?.tolerance;
    var x = x0;
    while (x < p.a[2]) : (x += n) {
        const at0 = (x - x0) / 2;
        const how = agree(a, b, at0, tol);
        // Nothing round them: nothing to draw.
        if (how == .clear) continue;
        const left: usize = @min(n, p.a[2] - x);
        const px = lanes.centers(x, 1);
        // Lanes left of the plan's first pixel (`first`) draw nothing.
        const ix = std.simd.iota(u8, n);
        const from: u8 = @intCast(@min(n, p.a[0] - @min(p.a[0], x)));
        const in_row: u8 = @bitCast((ix < @as(@Vector(n, u8), @splat(@intCast(left)))) & (ix >= @as(@Vector(n, u8), @splat(from))));
        const cov = @select(f32, @as(@Vector(n, bool), @bitCast(in_row)), p.coverAt(px, ay, py), splat(0));
        const keep = in_row & @as(u8, @bitCast(!(cov <= splat(0))));
        if (keep == 0) continue;
        var src: [4]V = undefined;
        if (how == .agree) {
            // The mean of the grid's pixels round each.
            inline for (0..4) |ch| {
                const top = between(a.planes[ch][at0..]);
                const bot = between(b.planes[ch][at0..]);
                src[ch] = (top + bot) * splat(0.5) * cov;
            }
        } else {
            var alpha: V = splat(1);
            const in: effect.Lanes = .{ .x = px, .y = py, .active = keep, .rect = p.q.r, .radius = p.q.radius, .params = p.params, .more = p.more, .backdrop = &p.b, .alpha = &alpha };
            const c = twin(&in);
            const ca = cov * alpha;
            inline for (0..3) |ch| src[ch] = c[ch] * ca;
            src[3] = ca;
        }
        lanes.blendRun(out.bytes, (y * out.width + x) * 4, .{ src[2], src[1], src[0], src[3] }, left);
    }
}

/// How the grid's pixels round eight pixels from grid column `at0` are:
/// all clear, none sharp; agreeing, none sharp; or neither.
fn agree(a: Row, b: Row, at0: usize, tolerance: f32) enum { clear, agree, differ } {
    const sharp = @max(@max(a.at(4, at0), a.at(4, at0 + 1)), @max(b.at(4, at0), b.at(4, at0 + 1)));
    if (@reduce(.Max, sharp) != 0) return .differ;
    // Clear first: most of a wave's box is.
    const alpha = @max(@max(a.at(3, at0), a.at(3, at0 + 1)), @max(b.at(3, at0), b.at(3, at0 + 1)));
    if (@reduce(.Max, alpha) <= 0) return .clear;
    var most: V4 = @splat(0);
    inline for (0..4) |ch| {
        const p0 = a.at(ch, at0);
        const p1 = a.at(ch, at0 + 1);
        const q0 = b.at(ch, at0);
        const q1 = b.at(ch, at0 + 1);
        const hi = @max(@max(p0, p1), @max(q0, q1));
        const lo = @min(@min(p0, p1), @min(q0, q1));
        most = @max(most, hi - lo);
    }
    return if (@reduce(.Max, most) > tolerance) .differ else .agree;
}

/// Eight pixels from five grid pixels: each grid pixel, then the mean of
/// it and the next.
inline fn between(g: []const f32) V {
    const here: V = g[0..n].*;
    const next: V = g[1..][0..n].*;
    const mid = (here + next) * splat(0.5);
    return @shuffle(f32, here, mid, [n]i32{ 0, -1, 1, -2, 2, -3, 3, -4 });
}
