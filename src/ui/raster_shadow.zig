//! Shadows on the CPU, as the shader draws them: a box's coverage blurred
//! by a Gaussian, exact along x with erf, sampled four times along y.
//! What depends only on the row (the samples along y, the curve of the
//! corners) is found once a row, and erf for eight pixels at once: each
//! lane does the scalar arithmetic, so the pixels are the shader's twin's.
//! Continuous corners (a negative radius) narrow the box where their
//! curve is (`raster_corner.zig`'s `inset`).
const std = @import("std");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const run = @import("raster_lanes.zig");
const corners = @import("raster_corner.zig");

const lanes = run.lanes;
const V = run.V;

fn gaussian(x: f32, sigma: f32) f32 {
    return @exp(-(x * x) / (2 * sigma * sigma)) / (@sqrt(2 * std.math.pi) * sigma);
}

fn erf(x: V) V {
    const s = @select(f32, x < @as(V, @splat(0)), @as(V, @splat(-1)), @as(V, @splat(1)));
    const a = @abs(x);
    var y = @as(V, @splat(1)) + (@as(V, @splat(0.278393)) + (@as(V, @splat(0.230389)) + @as(V, @splat(0.078108)) * (a * a)) * a) * a;
    y *= y;
    return s - s / (y * y);
}

/// One row's four samples along y: where the blurred box's edge curves
/// to, and the Gaussian's weight there.
const Samples = struct {
    curved: [4]f32,
    weight: [4]f32,
    step: f32,
    /// The samples whose terms `Mid` holds.
    kept: [4]bool = @splat(false),
};

/// `corner` is the instance's radius, at most `hw` and `hh` (negative for
/// continuous corners).
fn samples(py: f32, hw: f32, hh: f32, corner_in: f32, sigma: f32) Samples {
    const e: Edge = .of(hw, hh, corner_in);
    const low = py - hh;
    const high = py + hh;
    const start = std.math.clamp(-3 * sigma, low, high);
    const end = std.math.clamp(3 * sigma, low, high);
    var s: Samples = .{ .curved = undefined, .weight = undefined, .step = (end - start) / 4 };
    var y = start + s.step * 0.5;
    for (0..4) |k| {
        s.curved[k] = e.at(@abs(py - y));
        s.weight[k] = gaussian(y, sigma);
        y += s.step;
    }
    return s;
}

/// Where the blurred box's edge curves to, a distance `d` from its
/// middle row.
const Edge = struct {
    hw: f32,
    hh: f32,
    corner: f32,
    cont: bool,
    cc: corners.Corner,

    fn of(hw: f32, hh: f32, corner_in: f32) Edge {
        const cont = corner_in < 0;
        const corner = @abs(corner_in);
        return .{ .hw = hw, .hh = hh, .corner = corner, .cont = cont, .cc = if (cont) .of(hw, hh, corner) else undefined };
    }

    fn at(e: Edge, d: f32) f32 {
        if (e.cont) return e.hw - e.cc.inset(e.hh - d);
        const delta = @min(e.hh - e.corner - d, 0);
        return e.hw - e.corner + @sqrt(@max(0, e.corner * e.corner - delta * delta));
    }
};

/// What `alphaOf` adds for a sample at `curved` (before its weight), kept
/// for a row's columns: every sample clear of the corners has the same
/// `curved` (`Edge.at(0)`), so rows share it. Each column's is what
/// `alphaOf` computes for it, to the bit: its lanes do not depend on one
/// another.
const Mid = struct {
    curved: f32,
    /// The first column, and whether the terms are found yet.
    x0: usize,
    ready: bool = false,
    d: [max_mid + 2 * lanes]f32 = undefined,

    /// Columns `Mid` keeps at most: wider shadows find every term.
    const max_mid = 2048;

    /// Finds the terms of columns [x0, x1), and of the lanes a run of
    /// pixels ending there reads past it.
    fn fill(m: *Mid, sh: Row, x1: usize) void {
        var x = m.x0;
        while (x < x1 + lanes) : (x += lanes) {
            m.d[x - m.x0 ..][0..lanes].* = term(run.centers(x, sh.inv) - @as(V, @splat(sh.cx)), m.curved, sh.k);
        }
        m.ready = true;
    }
};

/// What a sample at `curved` adds for pixels `px`, before its weight.
inline fn term(px: V, curved_s: f32, k: f32) V {
    const half: V = @splat(0.5);
    const kv: V = @splat(k);
    const curved: V = @splat(curved_s);
    const lo = half + half * erf((px - curved) * kv);
    const hi = half + half * erf((px + curved) * kv);
    return hi - lo;
}

/// The shadow's alpha at `px` (from the box's center) for eight pixels;
/// `mid` holds the terms of its columns from `at` at `mid.curved`.
inline fn alphaOf(px: V, s: Samples, k: f32, mid: ?*const Mid, at: usize) V {
    var alpha: V = @splat(0);
    for (0..4) |j| {
        const d: V = blk: {
            if (mid) |m| if (s.kept[j]) break :blk m.d[at - m.x0 ..][0..lanes].*;
            break :blk term(px, s.curved[j], k);
        };
        alpha += d * @as(V, @splat(s.weight[j])) * @as(V, @splat(s.step));
    }
    return alpha;
}

/// The shadow's alpha at (px, py) from the center of its box, half `hw`
/// by `hh`, corners `r` (negative: continuous), blurred by `sigma`: one
/// pixel of `shadow`.
pub fn alphaAt(px: f32, py: f32, hw: f32, hh: f32, r: f32, sigma: f32) f32 {
    const s = samples(py, hw, hh, r, sigma);
    const a: [lanes]f32 = alphaOf(@splat(px), s, @sqrt(@as(f32, 0.5)) / sigma, null, 0);
    return a[0];
}

/// Draws the shadow `i` in `b`, but where `cover` (the opaque box drawn
/// next, which casts it) sets the pixels whatever is under them.
pub fn shadow(out: gpu.Pixels, i: *const gpu.Instance, scale: f32, b: [4]usize, cover: ?Cover) void {
    const hw = i.rect[2] * 0.5;
    const hh = i.rect[3] * 0.5;
    const r = std.math.sign(i.radius) * @min(@abs(i.radius), @min(hw, hh));
    const sigma = @max(i.border_width, 0.25);
    const sh: Row = .{ .i = i, .cx = i.rect[0] + hw, .k = @sqrt(@as(f32, 0.5)) / sigma, .inv = 1 / scale };
    const cy = i.rect[1] + hh;
    var mid: Mid = .{ .curved = Edge.of(hw, hh, r).at(0), .x0 = b[0] };
    const keep = b[2] - b[0] <= Mid.max_mid;
    for (b[1]..b[3]) |y| {
        const wy = raster.centerOf(y, sh.inv);
        var s = samples(wy - cy, hw, hh, r, sigma);
        const hole = if (cover) |cv| cv.span(b[0], b[2], y) else .{ b[2], b[2] };
        if (keep) for (s.curved, &s.kept) |c, *k| {
            k.* = c == mid.curved;
        };
        const shared = std.mem.indexOfScalar(bool, &s.kept, true) != null;
        if (shared and !mid.ready) mid.fill(sh, b[2]);
        const m: ?*const Mid = if (shared) &mid else null;
        sh.draw(out, s, m, wy, y, b[0], hole[0]);
        sh.draw(out, s, m, wy, y, hole[1], b[2]);
    }
}

const Cover = @import("raster_fill.zig").Cover;

/// What a shadow's rows share.
const Row = struct {
    i: *const gpu.Instance,
    cx: f32,
    k: f32,
    inv: f32,

    /// Pixels [x0, x1) of row `y` (`wy` its center), `s` its samples.
    fn draw(sh: Row, out: gpu.Pixels, s: Samples, mid: ?*const Mid, wy: f32, y: usize, x0: usize, x1: usize) void {
        const c = sh.i.color;
        const plain = sh.i.clip_round <= 0;
        const row = y * out.width * 4;
        var x = x0;
        while (x < x1) : (x += lanes) {
            const wx = run.centers(x, sh.inv);
            const av = alphaOf(wx - @as(V, @splat(sh.cx)), s, sh.k, mid, x);
            if (plain and x + lanes <= x1) {
                // No clip to cut it: alpha * c[3] * 1, as below.
                const raw = av * @as(V, @splat(c[3]));
                const zero: V = @splat(0);
                const a = @select(f32, raw > zero, @max(zero, @min(raw + run.dither(x, y), @as(V, @splat(1)))), zero);
                run.blendRun(out.bytes, row + x * 4, .{ @as(V, @splat(c[2])) * a, @as(V, @splat(c[1])) * a, @as(V, @splat(c[0])) * a, a }, lanes);
                continue;
            }
            const alpha: [lanes]f32 = av;
            const wxs: [lanes]f32 = wx;
            for (0..@min(lanes, x1 - x)) |l| {
                const a = raster.ditherAlpha(alpha[l] * c[3] * raster.clipCover(sh.i, wxs[l], wy, sh.inv), raster.ditherAt(x + l, y));
                raster.blend(out.bytes, row + (x + l) * 4, c[0] * a, c[1] * a, c[2] * a, a);
            }
        }
    }
};
