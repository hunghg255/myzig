//! An over shader's twin drawn coarsely (`effect.Shader.cpu_coarse`), in
//! a frame drawn as one job (`raster_sched.zig`): at every other pixel
//! across and down (its grid), and in between as the mean of the grid's
//! pixels round it, where they agree within `tolerance` and the twin
//! marks none of them sharp (`Lanes.sharp`).
//! Eight pixels of a row whose grid does not agree so are drawn by the
//! twin, as `raster_effect.Plan` draws every pixel. The grid's own pixels
//! are the twin's, so a twin whose color is smooth comes out within a
//! level or two of it drawn at every pixel, for about a quarter of the
//! work.
const std = @import("std");
const gpu = @import("gpu.zig");
const lanes = @import("raster_lanes.zig");
const effect = @import("effect.zig");
const re = @import("raster_effect.zig");

const V = lanes.V;
const n = lanes.lanes;
const splat = lanes.splat;
const V4 = @Vector(4, f32);

/// How far apart the four grid pixels round a pixel may be, in any of
/// their premultiplied channels, for it to be drawn from them.
const tolerance: f32 = 3.0 / 255.0;

/// `effect.coarse`.
pub const coarse: effect.Coarse = .{ .shade = shade, .floats = floats, .rows = 16 };

/// A thread's floats for a plan `aw` pixels across: two rows of the grid,
/// from an even column to one past the last.
fn floats(aw: usize) usize {
    return 2 * rowLen(aw + 1);
}

/// The floats a row of the grid takes, `aw` pixels across from its first
/// column.
fn rowLen(aw: usize) usize {
    return 5 * (std.mem.alignForward(usize, aw / 2 + 2, n) + n);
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
};

/// `Coarse.shade`: rows [y0, y1) of plan `pv`, `grid` a thread's own
/// (`floats`). The grid is the window's even columns and rows, wherever
/// the plan's pixels start, so that a part of the frame drawn again comes
/// out as the whole frame does.
pub fn shade(pv: *const anyopaque, out: gpu.Pixels, y0: usize, y1: usize, grid: []f32) void {
    const p: *const re.Plan = @ptrCast(@alignCast(pv));
    std.debug.assert(p.shader.?.over);
    const half = rowLen(p.a[2] - first(p));
    var g0 = Row.of(grid[0..half]);
    var g1 = Row.of(grid[half..][0..half]);
    var y = y0 & ~@as(usize, 1);
    fill(p, g0, y);
    if (y < y0) {
        fill(p, g1, y + 2);
        row(p, out, g0, g1, y0);
        std.mem.swap(Row, &g0, &g1);
        y += 2;
    }
    while (y < y1) : (y += 2) {
        fill(p, g1, y + 2);
        row(p, out, g0, g0, y);
        if (y + 1 < y1) row(p, out, g0, g1, y + 1);
        std.mem.swap(Row, &g0, &g1);
    }
}

/// The first column of the grid: the even one at or left of the plan's.
fn first(p: *const re.Plan) usize {
    return p.a[0] & ~@as(usize, 1);
}

/// The twin at the grid's pixels of row `y`, from `first` to one past
/// the plan's last.
fn fill(p: *const re.Plan, g: Row, y: usize) void {
    const twin = p.shader.?.cpu_lanes.?;
    const x0 = first(p);
    const count = (p.a[2] - x0) / 2 + 2;
    const py = @as(f32, @floatFromInt(y)) + 0.5;
    var i: usize = 0;
    while (i < count) : (i += n) {
        const steps: V = @floatFromInt(std.simd.iota(u32, n));
        const x = splat(@as(f32, @floatFromInt(x0 + 2 * i)) + 0.5) + steps * splat(2);
        var alpha: V = splat(0);
        var sharp: u8 = 0;
        const in: effect.Lanes = .{ .x = x, .y = py, .active = 0xff, .rect = p.q.r, .radius = p.q.radius, .params = p.params, .more = p.more, .backdrop = &p.b, .alpha = &alpha, .sharp = &sharp };
        const c = twin(&in);
        inline for (0..3) |ch| g.planes[ch][i..][0..n].* = c[ch] * alpha;
        g.planes[3][i..][0..n].* = alpha;
        const marks: @Vector(n, bool) = @bitCast(sharp);
        g.planes[4][i..][0..n].* = @select(f32, marks, splat(1), splat(0));
    }
}

/// Row `y` drawn: from grid rows `a` and `b` round it (the same row for
/// one of the grid's own).
fn row(p: *const re.Plan, out: gpu.Pixels, a: Row, b: Row, y: usize) void {
    const twin = p.shader.?.cpu_lanes.?;
    const py = @as(f32, @floatFromInt(y)) + 0.5;
    const ay = p.q.ay(py);
    const x0 = first(p);
    var x = x0;
    while (x < p.a[2]) : (x += n) {
        const at0 = (x - x0) / 2;
        const how = agree(a, b, at0);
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
fn agree(a: Row, b: Row, at0: usize) enum { clear, agree, differ } {
    const sharp = @max(@max(a.at(4, at0), a.at(4, at0 + 1)), @max(b.at(4, at0), b.at(4, at0 + 1)));
    if (@reduce(.Max, sharp) != 0) return .differ;
    var most: V4 = @splat(0);
    var alpha: V4 = @splat(0);
    inline for (0..4) |ch| {
        const p0 = a.at(ch, at0);
        const p1 = a.at(ch, at0 + 1);
        const q0 = b.at(ch, at0);
        const q1 = b.at(ch, at0 + 1);
        const hi = @max(@max(p0, p1), @max(q0, q1));
        const lo = @min(@min(p0, p1), @min(q0, q1));
        most = @max(most, hi - lo);
        if (ch == 3) alpha = hi;
    }
    if (@reduce(.Max, alpha) <= 0) return .clear;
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
