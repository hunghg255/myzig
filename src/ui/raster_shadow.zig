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
    drawShadow(false, out, i, scale, b, cover);
}

/// `shadow`, but rows nothing cuts drawn in mirror image about the
/// shadow's middle where its columns allow (`Mirror`, `raster_sched.fast`).
pub fn shadowMirrored(out: gpu.Pixels, i: *const gpu.Instance, scale: f32, b: [4]usize, cover: ?Cover) void {
    drawShadow(true, out, i, scale, b, cover);
}

inline fn drawShadow(comptime mirrored: bool, out: gpu.Pixels, i: *const gpu.Instance, scale: f32, b: [4]usize, cover: ?Cover) void {
    const hw = i.rect[2] * 0.5;
    const hh = i.rect[3] * 0.5;
    const r = std.math.sign(i.radius) * @min(@abs(i.radius), @min(hw, hh));
    const sigma = @max(i.border_width, 0.25);
    const sh: Row = .{ .i = i, .cx = i.rect[0] + hw, .k = @sqrt(@as(f32, 0.5)) / sigma, .inv = 1 / scale };
    const cy = i.rect[1] + hh;
    var mid: Mid = .{ .curved = Edge.of(hw, hh, r).at(0), .x0 = b[0] };
    const keep = b[2] - b[0] <= Mid.max_mid;
    const mirror: ?Mirror = if (mirrored and i.clip_round <= 0) .of(sh.cx, scale, sh.inv, b[0], b[2]) else null;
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
        if (mirrored and hole[0] == b[2]) if (mirror) |mr| {
            sh.drawMirrored(out, s, m, mr, wy, y, b[0], b[2]);
            continue;
        };
        sh.draw(out, s, m, wy, y, b[0], hole[0]);
        sh.draw(out, s, m, wy, y, hole[1], b[2]);
    }
}

/// A shadow's columns in mirror image about its middle: the centers of
/// columns `x` and `m - x` lie the very same distance either side of it
/// (checked bit for bit), for `x` from `lo` to the middle. At -px, the
/// erf `term` finds are those at px negated (`erf` is odd to the bit), so
/// a run of eight right of the middle gives the run left of it too.
const Mirror = struct {
    m: usize,
    lo: usize,

    fn of(cx: f32, scale: f32, inv: f32, x0: usize, x1: usize) ?Mirror {
        const mf = 2 * cx * scale - 1;
        if (!(mf >= 0 and mf < 1 << 24) or mf != @round(mf)) return null;
        const m: usize = @intFromFloat(mf);
        const lo = @max(x0, (m + 1) -| x1);
        // Columns left of the middle (the middle one, if any, mirrors itself).
        for (lo..@max(lo, @min(m - m / 2, x1))) |x| {
            if (m - x >= x1) return null;
            if (raster.centerOf(x, inv) - cx != -(raster.centerOf(m - x, inv) - cx)) return null;
        }
        return .{ .m = m, .lo = lo };
    }
};

const Cover = @import("raster_fill.zig").Cover;

/// What a shadow's rows share.
const Row = struct {
    i: *const gpu.Instance,
    cx: f32,
    k: f32,
    inv: f32,

    /// Pixels [x0, x1) of row `y` (`wy` its center), `s` its samples.
    fn draw(sh: Row, out: gpu.Pixels, s: Samples, mid: ?*const Mid, wy: f32, y: usize, x0: usize, x1: usize) void {
        const plain = sh.i.clip_round <= 0;
        const row = y * out.width * 4;
        // The same for every run of pixels: x moves by eight.
        const dither = run.dither(x0, y);
        var x = x0;
        while (x < x1) : (x += lanes) {
            const wx = run.centers(x, sh.inv);
            const av = alphaOf(wx - @as(V, @splat(sh.cx)), s, sh.k, mid, x);
            if (plain and x + lanes <= x1) {
                // No clip to cut it: alpha * c[3] * 1, as `pixels`.
                sh.plainRun(out, av, dither, row, x);
                continue;
            }
            sh.pixels(out, av, wx, wy, y, x, x1);
        }
    }

    /// Pixels [x, min(x + 8, x1)) of row `y`, of alpha `av`, a pixel at a
    /// time (clipped, or at the row's end).
    fn pixels(sh: Row, out: gpu.Pixels, av: V, wx: V, wy: f32, y: usize, x: usize, x1: usize) void {
        const c = sh.i.color;
        const row = y * out.width * 4;
        const alpha: [lanes]f32 = av;
        const wxs: [lanes]f32 = wx;
        for (0..@min(lanes, x1 - x)) |l| {
            const a = raster.ditherAlpha(alpha[l] * c[3] * raster.clipCover(sh.i, wxs[l], wy, sh.inv), raster.ditherAt(x + l, y));
            raster.blend(out.bytes, row + (x + l) * 4, c[0] * a, c[1] * a, c[2] * a, a);
        }
    }

    /// Eight pixels from `x` of alpha `av`, unclipped, as `draw` blends them.
    inline fn plainRun(sh: Row, out: gpu.Pixels, av: V, dither: V, row: usize, x: usize) void {
        const c = sh.i.color;
        const raw = av * @as(V, @splat(c[3]));
        const zero: V = @splat(0);
        const a = @select(f32, raw > zero, @max(zero, @min(raw + dither, @as(V, @splat(1)))), zero);
        run.blendRun(out.bytes, row + x * 4, .{ @as(V, @splat(c[2])) * a, @as(V, @splat(c[1])) * a, @as(V, @splat(c[0])) * a, a }, lanes);
    }

    /// Pixels [x0, x1) of row `y`, unclipped, as `draw` draws them: runs
    /// of eight right of the middle, each with the run left of it that
    /// mirrors it (`Mirror`), and the columns left over on their own.
    fn drawMirrored(sh: Row, out: gpu.Pixels, s: Samples, mid: ?*const Mid, mr: Mirror, wy: f32, y: usize, x0: usize, x1: usize) void {
        const right = mr.m / 2 + 1;
        // Runs whose mirrors are all from `mr.lo` on.
        const g = if (right >= x1 or mr.m + 1 < right + mr.lo) 0 else @min((x1 - right) / lanes, (mr.m + 1 - right - mr.lo) / lanes);
        if (g == 0) return sh.draw(out, s, mid, wy, y, x0, x1);
        const end = right + g * lanes;
        const left = mr.m + 1 - end;
        sh.draw(out, s, mid, wy, y, x0, left);
        sh.draw(out, s, mid, wy, y, mr.m + 1 - right, right);
        sh.draw(out, s, mid, wy, y, end, x1);
        const row = y * out.width * 4;
        const dither_r = run.dither(right, y);
        const dither_l = run.dither(left, y);
        const rev = comptime blk: {
            var v: [lanes]i32 = undefined;
            for (&v, 0..) |*e, l| e.* = lanes - 1 - l;
            break :blk v;
        };
        const half: V = @splat(0.5);
        const kv: V = @splat(sh.k);
        var x = right;
        while (x < end) : (x += lanes) {
            const xl = mr.m - (x + lanes - 1);
            const px = run.centers(x, sh.inv) - @as(V, @splat(sh.cx));
            var ar: V = @splat(0);
            var al: V = @splat(0);
            for (0..4) |j| {
                var dr: V = undefined;
                var dl: V = undefined;
                const kept = mid != null and s.kept[j];
                if (kept) {
                    const m = mid.?;
                    dr = m.d[x - m.x0 ..][0..lanes].*;
                    const l: V = m.d[xl - m.x0 ..][0..lanes].*;
                    dl = @shuffle(f32, l, undefined, rev);
                } else {
                    // `term`'s erf, and the mirrors' from them.
                    const curved: V = @splat(s.curved[j]);
                    const em = erf((px - curved) * kv);
                    const ep = erf((px + curved) * kv);
                    dr = (half + half * ep) - (half + half * em);
                    dl = (half + half * -em) - (half + half * -ep);
                }
                const w = @as(V, @splat(s.weight[j]));
                const st = @as(V, @splat(s.step));
                ar += dr * w * st;
                al += dl * w * st;
            }
            sh.plainRun(out, ar, dither_r, row, x);
            sh.plainRun(out, @shuffle(f32, al, undefined, rev), dither_l, row, xl);
        }
    }
};

test "shadows in mirror image about their middle are what the per-pixel path draws" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x3177);
    const rnd = prng.random();
    const w = 360;
    const h = 220;
    const a = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(a);
    const b = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(b);
    for (0..60) |_| {
        // Boxes on a quarter-point grid, so their middles fall on or
        // between pixels: their columns mirror one another, some cut by
        // the frame's edges. A clip with corners far away takes the
        // per-pixel path, unmirrored.
        var plain: [12]gpu.Instance = undefined;
        var cut: [12]gpu.Instance = undefined;
        const scale: f32 = switch (rnd.uintLessThan(u8, 4)) {
            0 => 1,
            1, 2 => 2,
            else => 1.5,
        };
        for (&plain, &cut) |*p, *q| {
            const quarter = struct {
                fn f(r: std.Random, lo: f32, hi: f32) f32 {
                    return @round((lo + r.float(f32) * (hi - lo)) * 4) / 4;
                }
            }.f;
            p.* = .{
                .rect = .{ quarter(rnd, -40, 200), quarter(rnd, -20, 120), quarter(rnd, 1, 120), quarter(rnd, 1, 80) },
                .color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), 0.1 + rnd.float(f32) * 0.9 },
                .radius = if (rnd.boolean()) quarter(rnd, 0, 30) else -quarter(rnd, 0, 30),
                .border_width = 0.5 + rnd.float(f32) * 16,
                .kind = gpu.Kind.shadow,
            };
            q.* = p.*;
            q.clip_round = gpu.clipRound(8, 15);
        }
        // The fast way (`raster_sched.fast`), and the per-pixel one.
        const sched = @import("raster_sched.zig");
        sched.drawFast(.{ .bytes = a, .width = w, .height = h }, &plain, scale);
        sched.drawFast(.{ .bytes = b, .width = w, .height = h }, &cut, scale);
        try std.testing.expectEqualSlices(u8, b, a);
    }
}
