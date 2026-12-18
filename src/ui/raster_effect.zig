//! The CPU renderer's backdrop effects (`effect.zig`): an effect reads the
//! frame around its shape (`backdrop.zig`) and draws the shape from it,
//! with its shader's CPU twin or as it is, smoothed along its edge.
//!
//! An effect is drawn in steps over rows (`Plan`), which threads may share
//! (`raster_effects.zig`), and eight pixels at a time (`raster_lanes.zig`),
//! each lane doing the very arithmetic of one pixel. One drawn as it is
//! reads only the texels its pixels sample (`Backdrop.texelsAt`), and
//! samples them in two steps: along a row of texels for each column of
//! pixels, once per row of texels, then between two such rows per row of
//! pixels, the same products and sums `Backdrop.sample` makes.
//! `backdrop_test.zig` draws effects one pixel at a time, as
//! `Backdrop.sample` does, and compares.
const std = @import("std");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const lanes = @import("raster_lanes.zig");
const effect = @import("effect.zig");
const backdrop = @import("backdrop.zig");

const V = lanes.V;
const n_lanes = lanes.lanes;

comptime {
    std.debug.assert(n_lanes == effect.lanes);
}
const splat = lanes.splat;

/// Per column of pixels: the texels left and right `sample` reads, and
/// the weight between them.
pub const Col = struct { x0: u32, x1: u32, t: f32, rest: f32 };

/// The buffers an effect draws with: the steps share them.
pub const Bufs = struct {
    img: backdrop.Image,
    /// The backdrop's texels, and its rows blurred.
    pix: []f32,
    tmp: []f32,
    cols: []Col,
};

/// A thread's own buffers: a row of pixels (`Steps.read`), and per row
/// of texels a chunk of pixels samples, R, G, B along it at each column
/// (`sample`'s `top` or `bot`).
pub const Own = struct {
    line: []f32,
    along: []f32,
    /// A coarse twin's (`Shader.cpu_coarse`): two rows of its pixels.
    grid: []f32 = &.{},
};

/// About this much work (`Plan.rowsOf`) a chunk of rows.
pub const work_per_chunk = 1 << 10;
/// Rows a chunk of an effect with a coarse twin draws, at least.
const coarse_rows = 16;
/// Rows of texels a chunk of an effect drawn as it is reads, at least.
const shade_texel_rows = 2;

/// The steps of drawing an effect, each over rows: every row of a step
/// before the next.
pub const Step = enum { read, cols, columns, shade };

/// A rounded box's signed distance at pixels `px` of a row (`ay` its
/// term down): `sdRound`'s arithmetic per lane.
const Round = struct {
    r: [4]f32,
    radius: f32,
    hx: f32,
    rad: f32,

    fn of(r: [4]f32, radius: f32) Round {
        const hx = r[2] / 2;
        const hy = r[3] / 2;
        return .{ .r = r, .radius = radius, .hx = hx, .rad = @min(radius, hx, hy) };
    }

    pub fn ay(q: Round, py: f32) f32 {
        const hy = q.r[3] / 2;
        return @abs(py - q.r[1] - hy) - hy + q.rad;
    }

    fn at(q: Round, px: V, ay_s: f32) V {
        const ax = @abs(px - splat(q.r[0]) - splat(q.hx)) - splat(q.hx) + splat(q.rad);
        const ayv = splat(ay_s);
        const mx = @max(ax, splat(0));
        const my = @max(ayv, splat(0));
        return @sqrt(mx * mx + my * my) + @min(@max(ax, ayv), splat(0)) - splat(q.rad);
    }
};

/// An effect ready to draw over pixels `a`.
pub const Plan = struct {
    i: *const gpu.Instance,
    a: [4]usize,
    b: backdrop.Backdrop,
    st: backdrop.Steps,
    q: Round,
    shader: ?*const effect.Shader,
    params: *const [4][4]f32,
    more: *const [4][4]f32,
    scale: f32,

    /// The plan of effect `i`, or null when it draws nothing.
    pub fn of(out: gpu.Pixels, i: *const gpu.Instance, rows: []const [4]f32, scale: f32, a: [4]usize) ?Plan {
        const row: usize = @intFromFloat(i.uv[0]);
        _ = effect.blockOf(rows, row) orelse return null;
        const r: [4]f32 = .{ i.rect[0] * scale, i.rect[1] * scale, i.rect[2] * scale, i.rect[3] * scale };
        var p: Plan = .{
            .i = i,
            .a = a,
            .b = .of(r, rows[row][0] * scale, out.width, out.height),
            .st = undefined,
            .q = .of(r, i.radius * scale),
            .shader = effect.shaderOf(rows, row),
            .params = effect.paramsOf(rows, row),
            .more = effect.moreOf(rows, row),
            .scale = scale,
        };
        if (p.b.texels()[0] == 0) return null;
        // A shader samples anywhere; the backdrop as it is, only under it.
        const need: ?backdrop.Span = if (p.shader == null) p.b.texelsAt(a) else null;
        p.st = .of(&p.b, need);
        if (p.st.out.empty()) return null;
        // A shader that reads nothing under it: no texels to read.
        if (!p.reads()) {
            const none: backdrop.Span = .{ .c0 = 0, .c1 = 0, .r0 = 0, .r1 = 0 };
            p.st = .{ .down = none, .across = none, .out = p.st.out };
        }
        return p;
    }

    /// Whether it reads the backdrop: all but over shaders that do not
    /// (`Shader.reads`).
    fn reads(p: *const Plan) bool {
        const sh = p.shader orelse return true;
        return sh.reads;
    }

    /// The floats each buffer takes (`own`: a thread's).
    pub fn sizes(p: *const Plan) struct { pix: usize, tmp: usize, cols: usize, own: usize } {
        const n = 4 * p.b.w * p.b.h;
        const flat = p.shader == null;
        const aw = p.a[2] - p.a[0];
        // A chunk's rows of pixels sample at most these rows of texels.
        const texel_rows = p.rowsOf(.shade).per / p.b.down + 4;
        return .{
            // Its texels, then the copies its twin reads.
            .pix = if (p.reads()) n + p.levelsLen() else 0,
            .tmp = if (p.st.blurs()) n + backdrop.pad else 0,
            .cols = if (flat) aw else 0,
            // Lanes read past a row's last pixel: room for them.
            .own = p.st.lineLen(&p.b) + (if (flat) texel_rows * 3 * aw + n_lanes else 0) + if (p.coarse() != null) 2 * gridLen(aw + 1) else 0,
        };
    }

    /// Its shader's `cpu_coarse`, where it is drawn so.
    fn coarse(p: *const Plan) ?*const effect.Coarse {
        const sh = p.shader orelse return null;
        if (!sh.over or sh.cpu_lanes == null) return null;
        return sh.cpu_coarse;
    }

    /// The floats a row of a coarse twin's pixels takes, `aw` pixels
    /// across from an even column (`raster_coarse.zig`).
    pub fn gridLen(aw: usize) usize {
        return 5 * (std.mem.alignForward(usize, aw / 2 + 2, n_lanes) + n_lanes);
    }

    /// What makes the backdrop's copies its shader's twin reads, if any.
    fn levels(p: *const Plan) ?*const effect.Levels {
        const sh = p.shader orelse return null;
        if (!sh.reads) return null;
        return sh.cpu_levels;
    }

    /// The floats its backdrop's copies take: none unless its twin reads
    /// them.
    fn levelsLen(p: *const Plan) usize {
        const l = p.levels() orelse return 0;
        return l.len(&p.b);
    }

    /// The step after which the backdrop's texels are what it reads.
    fn ready(p: *const Plan) Step {
        return if (p.st.blurs()) .columns else .read;
    }

    /// The thread's own buffers in `f`, `sizes().own` floats.
    pub fn own(p: *const Plan, f: []f32) Own {
        const line = p.st.lineLen(&p.b);
        if (p.coarse() != null) return .{ .line = f[0..line], .along = &.{}, .grid = f[line..][0 .. 2 * gridLen(p.a[2] - p.a[0] + 1)] };
        return .{ .line = f[0..line], .along = if (p.shader != null) &.{} else f[line..] };
    }

    /// The rows a step goes over, in chunks of `per`.
    pub fn rowsOf(p: *const Plan, s: Step) struct { r0: usize, r1: usize, per: usize, work: usize } {
        const st = &p.st;
        const aw = p.a[2] - p.a[0];
        const flat = p.shader == null;
        const work: usize = switch (s) {
            .read => (st.down.c1 - st.down.c0) * p.b.down * p.b.down + (st.across.c1 -| st.across.c0) * st.nw,
            .cols => if (flat) aw else 0,
            .columns => if (st.blurs()) (st.out.c1 - st.out.c0) * st.nw else 0,
            .shade => aw * @as(usize, if (flat) 3 else 16),
        };
        if (work == 0) return .{ .r0 = 0, .r1 = 0, .per = 1, .work = 0 };
        const rr: [2]usize = switch (s) {
            .read => .{ st.down.r0, st.down.r1 },
            .cols => .{ 0, 1 },
            .columns => .{ st.out.r0, st.out.r1 },
            .shade => .{ p.a[1], p.a[3] },
        };
        var per = @max(1, work_per_chunk / work);
        // Drawn as it is, a chunk samples along the rows of texels it
        // reads, as the chunks before and after it may.
        if (s == .shade and flat) per = @max(per, shade_texel_rows * p.b.down);
        // A coarse twin's chunk draws a row of its grid more than its own
        // (`raster_coarse.zig`): rows enough for that to be little.
        if (s == .shade and p.coarse() != null) per = std.mem.alignForward(usize, @max(per, coarse_rows), 2);
        // Its copies' rows come from whole squares of its own.
        if (s == p.ready() and p.levels() != null) per = std.mem.alignForward(usize, per, 1 << backdrop.Backdrop.levels);
        return .{ .r0 = rr[0], .r1 = rr[1], .per = per, .work = work };
    }

    /// Does step `s` over rows [r0, r1); `own` is the thread's.
    /// `p.b.pix` is `bufs.pix`.
    pub fn run(p: *const Plan, s: Step, bufs: *const Bufs, out: gpu.Pixels, r0: usize, r1: usize, mine: Own) void {
        switch (s) {
            .read => p.st.read(&p.b, bufs.img, bufs.tmp, r0, r1, mine.line),
            .cols => p.sampleCols(bufs.cols),
            .columns => p.st.columns(&p.b, bufs.tmp, r0, r1),
            .shade => p.shade(out, bufs, r0, r1, mine),
        }
        if (p.levels()) |l| if (s == p.ready()) l.build(&p.b, r0, r1);
    }

    /// Per column of pixels: `sample`'s texels across and the weight
    /// between them.
    fn sampleCols(p: *const Plan, cols: []Col) void {
        const k: f32 = @floatFromInt(p.b.down);
        const fx0: f32 = @floatFromInt(p.b.x0);
        for (cols[0 .. p.a[2] - p.a[0]], p.a[0]..) |*c, x| {
            const u = (@as(f32, @floatFromInt(x)) + 0.5 - fx0) / k - 0.5;
            const fu = @floor(u);
            const t = u - fu;
            c.* = .{ .x0 = @intCast(backdrop.clampIndex(fu, p.b.w)), .x1 = @intCast(backdrop.clampIndex(fu + 1, p.b.w)), .t = t, .rest = 1 - t };
        }
    }

    /// A row of texels sampled along at each column of pixels, into `dst`.
    fn alongRow(p: *const Plan, cols: []const Col, row: []const f32, dst: []f32) void {
        const aw = p.a[2] - p.a[0];
        for (cols[0..aw], 0..) |c, xi| {
            const p0: @Vector(4, f32) = row[4 * c.x0 ..][0..4].*;
            const p1: @Vector(4, f32) = row[4 * c.x1 ..][0..4].*;
            const v: [4]f32 = p0 * @as(@Vector(4, f32), @splat(c.rest)) + p1 * @as(@Vector(4, f32), @splat(c.t));
            inline for (0..3) |ch| dst[ch * aw + xi] = v[ch];
        }
    }

    /// How much of the pixels from `px` (their centers) the effect
    /// covers: its edge smoothed, times its clip's cover.
    pub inline fn coverAt(p: *const Plan, px: V, ay: f32, py: f32) V {
        const cov = @max(splat(0), @min(splat(0.5) - p.q.at(px, ay), splat(1)));
        if (p.i.clip_round <= 0) return cov * splat(1);
        return cov * clipCovers(p.i, px, py, 1 / p.scale);
    }

    /// Rows [y0, y1) drawn: with the shader's CPU twin, a pixel at a
    /// time, or as the backdrop is, bilinearly sampled, the rows of texels
    /// they read sampled along (into `mine.along`) first.
    fn shade(p: *const Plan, out: gpu.Pixels, bufs: *const Bufs, y0: usize, y1: usize, mine: Own) void {
        if (p.coarse()) |c| return c(p, out, y0, y1, mine.grid);
        const a = p.a;
        const aw = a[2] - a[0];
        const k: f32 = @floatFromInt(p.b.down);
        const fy0: f32 = @floatFromInt(p.b.y0);
        const stride = 3 * aw;
        var first: usize = 0;
        if (p.shader == null) {
            first = backdrop.clampIndex(@floor((@as(f32, @floatFromInt(y0)) + 0.5 - fy0) / k - 0.5), p.b.h);
            const last = backdrop.clampIndex(@floor((@as(f32, @floatFromInt(y1 - 1)) + 0.5 - fy0) / k - 0.5) + 1, p.b.h);
            std.debug.assert((last - first + 1) * stride <= mine.along.len);
            for (first..last + 1) |j| {
                p.alongRow(bufs.cols, p.b.pix[4 * j * p.b.w ..][0 .. 4 * p.b.w], mine.along[(j - first) * stride ..][0..stride]);
            }
        }
        for (y0..y1) |y| {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            const v = (py - fy0) / k - 0.5;
            const fv = @floor(v);
            const ty = v - fv;
            const ay = p.q.ay(py);
            var x = a[0];
            while (x < a[2]) : (x += n_lanes) {
                // Lanes past the last pixel compute what is not kept.
                const n: usize = @min(n_lanes, a[2] - x);
                const xi = x - a[0];
                const px = lanes.centers(x, 1);
                const cov = p.coverAt(px, ay, py);
                var c: [3]V = @splat(splat(0));
                // The shader's alpha, for `Shader.over`.
                var alpha: V = splat(1);
                if (p.shader) |sh| {
                    if (sh.cpu_lanes) |twin| {
                        // The lanes drawn a pixel at a time below: in the row, covered.
                        const in_row: u8 = @bitCast(std.simd.iota(u8, n_lanes) < @as(@Vector(n_lanes, u8), @splat(@intCast(n))));
                        const keep = in_row & @as(u8, @bitCast(!(cov <= splat(0))));
                        if (keep != 0) {
                            const in: effect.Lanes = .{ .x = px, .y = py, .active = keep, .rect = p.q.r, .radius = p.q.radius, .params = p.params, .more = p.more, .backdrop = &p.b, .alpha = &alpha };
                            c = twin(&in);
                        }
                    } else {
                        var each: [3][n_lanes]f32 = @splat(@splat(0));
                        const covs: [n_lanes]f32 = cov;
                        const pxs: [n_lanes]f32 = px;
                        for (0..n) |l| if (!(covs[l] <= 0)) {
                            const in: effect.Input = .{ .p = .{ pxs[l], py }, .rect = p.q.r, .radius = p.q.radius, .params = p.params, .more = p.more, .backdrop = &p.b };
                            const e = sh.cpu(&in);
                            inline for (0..3) |ch| each[ch][l] = e[ch];
                        };
                        inline for (0..3) |ch| c[ch] = each[ch];
                    }
                } else {
                    const top = mine.along[(backdrop.clampIndex(fv, p.b.h) - first) * stride ..];
                    const bot = mine.along[(backdrop.clampIndex(fv + 1, p.b.h) - first) * stride ..];
                    inline for (0..3) |ch| {
                        const t: V = top[ch * aw + xi ..][0..n_lanes].*;
                        const u: V = bot[ch * aw + xi ..][0..n_lanes].*;
                        c[ch] = t * splat(1 - ty) + u * splat(ty);
                    }
                }
                const ca = cov * alpha;
                lanes.blendRun(out.bytes, (y * out.width + x) * 4, .{ c[2] * ca, c[1] * ca, c[0] * ca, ca }, n);
            }
        }
    }
};

/// `raster.clipCover` at each of pixels `px` of row `py`.
noinline fn clipCovers(i: *const gpu.Instance, px: V, py: f32, inv: f32) V {
    var clip: [n_lanes]f32 = undefined;
    const pa: [n_lanes]f32 = px;
    for (&clip, pa) |*c, x| c.* = raster.clipCover(i, x * inv, py * inv, inv);
    return clip;
}
