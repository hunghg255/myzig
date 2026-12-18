//! The CPU twin of the wave's lens (`wave_lens.zsl`), written out by
//! hand, and what it shares with the colour's (`wave_cpu_paint.zig`):
//! the front's field, eight pixels at a time, with what is the same for
//! the whole frame worked out once a frame (`Frame`) where the compiled
//! twin works out every step a lane at a time.
//!
//! The lens reads the page as the shader does where it is sharp. Where
//! it is blurred, the shader's sixteen readings on a spiral are five on
//! a cross, or two of the backdrop's coarser copies where the spiral is
//! two and a half points wide or more (`ui.Backdrop.level`), as the
//! lean's twin (`sweep_cpu.zig`) reads them. The GPUs run the shader as
//! compiled.
//!
//! Not ours: the shader's steps are Distortion Waves 0.1.0's by Jakub
//! Antalik (MIT; see wave_model.zig for the notice).
const std = @import("std");
const ui = @import("myzig").ui;
const m = @import("sweep_math.zig");
const wm = @import("wave_math.zig");
const cpu = @import("sweep_cpu.zig");

const V = m.V;
const B = m.B;
const s = m.s;
const Lanes = ui.effect.Lanes;

pub inline fn sel(c: B, a: V, b: V) V {
    return @select(f32, c, a, b);
}

/// Uniform `name` of shader `sh` at `in`.
pub fn uni(comptime sh: *const ui.shader.Shader, in: *const Lanes, comptime name: []const u8) f32 {
    return cpu.param(in, comptime cpu.at(sh, name));
}

pub fn uniAt(comptime sh: *const ui.shader.Shader, in: *const Lanes, comptime name: []const u8, comptime i: usize) f32 {
    return cpu.param(in, comptime cpu.at(sh, name) + i);
}

/// The shader `sh` with its CPU twin `lanes`, reading the backdrop's
/// coarser copies when `levels`, its color dithered by up to `dithers`
/// levels from one pixel to the next.
pub fn with(comptime sh: *const ui.shader.Shader, comptime lanes: fn (*const Lanes) [3]V, comptime levels: bool, comptime dithers: f32) ui.shader.Shader {
    var e = sh.effect;
    e.cpu_lanes = &lanes;
    e.cpu_levels = if (levels) ui.effect.levels else null;
    // Mostly smooth: drawn at every other pixel where it is.
    e.cpu_coarse = ui.effect.coarseWithin(dithers);
    return .{ .effect = e, .uniforms = sh.uniforms };
}

/// What `make` works out of an effect's params, once a frame for each
/// thread: again only when the params change.
pub fn Frame(comptime D: type, comptime make: fn (*const Lanes) D) type {
    return struct {
        threadlocal var key: @Vector(32, u32) = @splat(0xffff_ffff);
        threadlocal var val: D = undefined;

        pub fn of(in: *const Lanes) *const D {
            const a: @Vector(16, u32) = @bitCast(in.params.*);
            const b: @Vector(16, u32) = @bitCast(in.more.*);
            const now = std.simd.join(a, b);
            if (!@reduce(.And, now == key)) {
                val = make(in);
                key = now;
            }
            return &val;
        }
    };
}

/// The front's numbers both shaders take, as the frame has them.
pub const Front = struct {
    map: [4]f32,
    /// Pixels a point.
    k: f32,
    ox: f32,
    oy: f32,
    cs: f32,
    sn: f32,
    spine: f32,
    radius: f32,
    squash: f32,
    clock: f32,
    swell: f32,
    ring: bool,
    hold: f32,

    pub fn of(comptime sh: *const ui.shader.Shader, in: *const Lanes) Front {
        const tilt = uni(sh, in, "tilt");
        return .{
            .map = .{ uniAt(sh, in, "map", 0), uniAt(sh, in, "map", 1), uniAt(sh, in, "map", 2), uniAt(sh, in, "map", 3) },
            .k = cpu.param(in, 31),
            .ox = uniAt(sh, in, "o", 0),
            .oy = uniAt(sh, in, "o", 1),
            .cs = @cos(tilt),
            .sn = @sin(tilt),
            .spine = uni(sh, in, "spine"),
            .radius = uni(sh, in, "radius"),
            .squash = uni(sh, in, "squash"),
            .clock = uni(sh, in, "clock"),
            .swell = uni(sh, in, "swell"),
            .ring = uni(sh, in, "ring") > 0.5,
            .hold = uni(sh, in, "hold"),
        };
    }

    /// The wave's points of the lanes' pixels.
    pub fn point(f: *const Front, in: *const Lanes) [2]V {
        const bx = (in.x - s(in.rect[0])) / s(f.k);
        const by = (s(in.y) - s(in.rect[1])) / s(f.k);
        return .{ bx * s(f.map[0]) + s(f.map[1]), by * s(f.map[2]) + s(f.map[3]) };
    }

    /// The front's field at wave points p (fieldAt), but its bend.
    pub fn field(f: *const Front, p: [2]V) Field {
        const rx = p[0] - s(f.ox);
        const ry = p[1] - s(f.oy);
        const qx = s(f.cs) * rx + s(f.sn) * ry;
        const qy = -s(f.sn) * rx + s(f.cs) * ry;
        const mx = qx * s(f.squash);
        const vx = @max(@abs(mx) - s(f.spine), s(0));
        const l = @max(@sqrt(vx * vx + qy * qy), s(0.001));
        const sign = sel(qx > s(0), s(1), sel(qx < s(0), s(-1), s(0)));
        const gx = vx * sign * s(f.squash) / l;
        const gy = qy / l;
        const g = @max(@sqrt(gx * gx + gy * gy), s(0.001));
        return .{ .rx = rx, .ry = ry, .qx = qx, .qy = qy, .mx = mx, .l = l, .gx = gx, .gy = gy, .g = g };
    }

    /// How far below `radius` the front's own shape is at p (the
    /// shaders' `shape`).
    pub fn shape(f: *const Front, x: V, y: V) V {
        const rx = x - s(f.ox);
        const ry = y - s(f.oy);
        const qx = s(f.cs) * rx + s(f.sn) * ry;
        const qy = -s(f.sn) * rx + s(f.cs) * ry;
        const vx = @max(@abs(qx * s(f.squash)) - s(f.spine), s(0));
        return @sqrt(vx * vx + qy * qy);
    }

    /// The swell's bend, and the turn round the source for a ring.
    pub fn bend(f: *const Front, fl: Field) struct { bend: V, turn: V } {
        const c = f.clock;
        if (f.ring) {
            const turn = wm.atan2(fl.qy, fl.qx);
            return .{ .bend = s(0.62) * m.sin(s(2) * turn + s(c * 1.1)) + s(0.38) * m.sin(s(3) * turn - s(c * 1.5) + s(1.7)), .turn = turn };
        }
        const sa = fl.mx * s(0.0058);
        return .{ .bend = s(0.62) * m.sin(sa + s(c * 1.1)) + s(0.38) * m.sin(sa * s(2.1) - s(c * 1.5) + s(1.7)), .turn = s(0) };
    }

    /// How much the source's surroundings are left alone (`hold`).
    pub fn held(f: *const Front, fl: Field) V {
        if (!(f.hold > 0)) return s(1);
        const r = @sqrt(fl.rx * fl.rx + fl.ry * fl.ry);
        return m.smoothstep(f.hold * 0.9, f.hold * 1.8, r);
    }
};

pub const Field = struct { rx: V, ry: V, qx: V, qy: V, mx: V, l: V, gx: V, gy: V, g: V };

/// The shaders' `dither` at the lanes' pixels.
pub fn dither(in: *const Lanes) V {
    const d = in.x * s(0.06711056) + s(in.y * 0.00583715);
    const a = s(52.9829189) * (d - @floor(d));
    return a - @floor(a) - s(0.5);
}

pub fn len(x: V, y: V) V {
    return @sqrt(x * x + y * y);
}

const lens_sh = &@import("wave.zig").lens_zsl;

const Lens = struct {
    f: Front,
    energy: f32,
    gravity: f32,
    amplitude: f32,
    lens_width: f32,
    aberration: f32,
    blur: f32,
    blur_ahead: f32,
    blur_behind: f32,
    cover: bool,
    old_bg: [3]f32,
    new_bg: [3]f32,
    /// How far ahead of the front and behind it the lens can own a
    /// pixel without its pull or two pages: past these, less than
    /// `least`.
    ahead: f32,
    behind: f32,

    fn make(in: *const Lanes) Lens {
        const u = struct {
            fn f(i: *const Lanes, comptime name: []const u8) f32 {
                return uni(lens_sh, i, name);
            }
        }.f;
        const z: Lens = .{
            .f = .of(lens_sh, in),
            .energy = u(in, "energy"),
            .gravity = u(in, "gravity"),
            .amplitude = u(in, "amplitude"),
            .lens_width = u(in, "lens_width"),
            .aberration = u(in, "aberration"),
            .blur = u(in, "blur"),
            .blur_ahead = u(in, "blur_ahead"),
            .blur_behind = u(in, "blur_behind"),
            .cover = u(in, "cover") > 0.5,
            .old_bg = .{ uniAt(lens_sh, in, "old_bg", 0), uniAt(lens_sh, in, "old_bg", 1), uniAt(lens_sh, in, "old_bg", 2) },
            .new_bg = .{ uniAt(lens_sh, in, "new_bg", 0), uniAt(lens_sh, in, "new_bg", 1), uniAt(lens_sh, in, "new_bg", 2) },
            .ahead = 0,
            .behind = 0,
        };
        return z.reach();
    }

    /// Where the swell moves the page by less than 0.039 points and the
    /// blur is less than 0.015: there the lens owns less than `least`.
    fn reach(z: Lens) Lens {
        var o = z;
        const r = lensReach(z.energy, z.amplitude, z.blur, z.lens_width, z.blur_ahead, z.blur_behind);
        o.ahead = r[0];
        o.behind = r[1];
        return o;
    }
};

/// How far ahead of the front and behind it (wave points, by the
/// field's distance) the lens can own `least` of a pixel, without its
/// pull or two pages: where the swell moves the page by 0.039 points or
/// more, or the blur is 0.015 or more.
pub fn lensReach(energy: f32, amplitude: f32, blur: f32, lens_width: f32, blur_ahead: f32, blur_behind: f32) [2]f32 {
    const lift = @log(@max(energy * amplitude / 0.039, 1));
    const blurs = @log(@max(energy * blur / 0.015, 1));
    return .{
        @max(lens_width * 0.85 * @sqrt(lift), blur_ahead * @sqrt(blurs)) * 1.01 + 1,
        @max(lens_width * 1.5 * @sqrt(lift), blur_behind * @sqrt(blurs)) * 1.01 + 1,
    };
}

/// Less than this of a pixel changes it by less than half a level:
/// the lens leaves it.
const least = 0.0019;

const LensFrame = Frame(Lens, Lens.make);

/// The page blurred at pixels (x, y) by a spiral `r` pixels wide in
/// lanes `few` (a cross under a point wide, the coarser copies from a
/// point on) and `many` (the coarser copies), sharp in the others.
inline fn soft(in: *const Lanes, x: V, y: V, r: V, few: B, many: B) [3]V {
    const k = s(cpu.param(in, 31));
    const cross = few & (r < k);
    const wide = many | (few & !cross);
    var col: [3]V = @splat(s(0));
    if (!@reduce(.And, wide)) col = in.backdrop.sampleLanes(m.n, x, y);
    if (@reduce(.Or, cross)) {
        var acc = col;
        for (cpu.cross) |o| {
            const c = in.backdrop.sampleLanes(m.n, x + s(o[0]) * r, y + s(o[1]) * r);
            inline for (0..3) |i| acc[i] += c[i];
        }
        inline for (0..3) |i| col[i] = sel(cross, acc[i] * s(0.2), col[i]);
    }
    if (@reduce(.Or, wide)) col = cpu.levels(in, col, x, y, r, wide);
    return col;
}

/// The lens's twin.
pub fn lens(in: *const Lanes) [3]V {
    @setEvalBranchQuota(10000);
    const z = LensFrame.of(in);
    const f = &z.f;
    const on = m.lanesOf(in.active);
    const p = f.point(in);
    const fl = f.field(p);
    const rough = (fl.l - s(f.radius)) / fl.g;
    if (z.gravity == 0) {
        // Two pages fade into one another only where |d| < 60.
        const fade: f32 = if (z.cover) 61 else 0;
        const sw_ = s(@abs(f.swell));
        const near = (rough - sw_ < s(@max(z.ahead, fade))) & (rough + sw_ > s(-@max(z.behind, fade))) & on;
        if (!@reduce(.Or, near)) return clear(in);
    }
    // Without its swell, blur or two pages (a pull alone), d picks only
    // what is multiplied by naught: the swell's bend is left out.
    const calm = z.energy == 0 and !z.cover;
    const d = if (calm) rough else rough + s(f.swell) * f.bend(fl).bend;
    const n0x = fl.gx / fl.g;
    const n0y = fl.gy / fl.g;
    const nx = s(f.cs) * n0x - s(f.sn) * n0y;
    const ny = s(f.sn) * n0x + s(f.cs) * n0y;
    const held = f.held(fl);
    const ahead = d > s(0);
    const lw = sel(ahead, s(z.lens_width * 0.85), s(z.lens_width * 1.5));
    const u = d / lw;
    const lift = if (calm) s(0) else m.exp(-u * u);
    const r = @max(len(fl.rx, fl.ry), s(1));
    const sw = s(z.energy * z.amplitude) * lift * held;
    const swx = nx * sw;
    const swy = ny * sw;
    const inx = fl.rx / r;
    const iny = fl.ry / r;
    var pull = s(0);
    var pull2 = s(0);
    if (z.gravity != 0) {
        pull = s(z.gravity) * m.exp(-r * s(1.0 / 900.0)) * held;
        pull2 = s(z.gravity) * m.exp(-r * s(1.0 / 240.0)) * held;
    }
    const sx = p[0] - swx + inx * pull;
    const sy = p[1] - swy + iny * pull;
    const spx = (swx - inx * pull2) * s(z.aberration);
    const spy = (swy - iny * pull2) * s(z.aberration);
    const ba = sel(ahead, s(z.blur_ahead), s(z.blur_behind));
    const bu = d / ba;
    const rb = if (calm) s(0) else s(z.energy * z.blur) * m.exp(-bu * bu) * held;
    const mix_old = if (z.cover) m.smoothstep(-60, 60, d) else s(1);
    const moved = @max(m.smoothstep(0.03, 0.4, len(sx - p[0], sy - p[1])), m.smoothstep(0.03, 0.4, len(spx, spy)));
    var own = @max(moved, m.smoothstep(0, 0.6, rb));
    if (z.cover) own = @max(own, m.smoothstep(0, 0.1, mix_old) * (s(1) - m.smoothstep(0.9, 1, mix_old)));
    const live = (own >= s(least)) & on;
    if (!@reduce(.Or, live)) return clear(in);

    // In the frame's pixels.
    const k = f.k;
    const px = s(in.rect[0]) + (sx - s(f.map[1])) / s(f.map[0]) * s(k);
    const py = s(in.rect[1]) + (sy - s(f.map[3])) / s(f.map[2]) * s(k);
    const sigma = rb * s(1 / @abs(f.map[0]));
    const rr = sigma * s(2.07 * k);
    const blurred = (sigma >= s(0.2)) & live;
    const many = (rr >= s(2.5 * k)) & blurred;
    const few = blurred & !many;
    if (in.sharp) |to| {
        // The page bent or split but blurred by less than a pixel or two
        // is about as sharp as the page: drawn at every pixel round it,
        // whatever its color here.
        const sharp = live & (rr < s(1.5 * k));
        to.* = @bitCast(sharp);
        if (@reduce(.And, sharp | !live)) return clear(in);
    }
    var col = soft(in, px, py, rr, few, many);
    const far = (spx * spx + spy * spy >= s(0.0625)) & live;
    if (@reduce(.Or, far)) {
        // The shader's five readings, weighed by the spectrum. Where the
        // page is blurred widely, the four off the middle read the
        // coarser copies chosen once.
        const dx = spx * s(k / f.map[0]);
        const dy = spy * s(k / f.map[2]);
        const wide = many & far;
        const xs = [4]V{ px - dx, px - dx * s(0.5), px + dx * s(0.5), px + dx };
        const ys = [4]V{ py - dy, py - dy * s(0.5), py + dy * s(0.5), py + dy };
        var at: [4][3]V = @splat(@splat(s(0)));
        if (!@reduce(.And, wide | !far)) {
            inline for (0..4) |i| at[i] = soft(in, xs[i], ys[i], rr, few & far, @splat(false));
        }
        if (@reduce(.Or, wide)) at = cpu.levelsAt(4, in, at, xs, ys, rr, wide);
        const r_ = at[0][0] * s(0.571) + at[1][0] * s(0.343) + col[0] * s(0.086);
        const g_ = at[1][1] * s(0.206) + col[1] * s(0.588) + at[2][1] * s(0.206);
        const b_ = col[2] * s(0.086) + at[2][2] * s(0.343) + at[3][2] * s(0.571);
        col = .{ sel(far, r_, col[0]), sel(far, g_, col[1]), sel(far, b_, col[2]) };
    }
    if (z.cover) {
        const inside = f.shape(sx, sy) < s(f.radius);
        inline for (0..3) |i| {
            const a = sel(inside, col[i], s(z.new_bg[i]));
            const b = sel(inside, s(z.old_bg[i]), col[i]);
            col[i] = a + (b - a) * mix_old;
        }
    }
    const nz = dither(in) * s(1.0 / 255.0);
    inline for (0..3) |i| col[i] += nz;
    // Over what is under it (`Shader.over`): its color, and how much of
    // the pixel it owns.
    const lit = live & (own > s(0));
    if (in.alpha) |to| to.* = sel(lit, @min(own, s(1)), s(0));
    inline for (0..3) |i| col[i] = sel(lit, col[i], s(0));
    return m.finish(@bitCast(lit), col);
}

/// Nothing at any of `in`'s pixels (`Shader.over`).
pub fn clear(in: *const Lanes) [3]V {
    if (in.alpha) |to| to.* = s(0);
    return @splat(s(0));
}
