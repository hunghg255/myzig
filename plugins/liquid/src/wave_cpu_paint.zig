//! The CPU twin of the wave's colour (`wave_paint.zsl`), written out by
//! hand for each palette: the shader's steps, eight pixels at a time,
//! leaving at once the pixels it has no colour for (most of the window),
//! with the rim's thickness tabled along the edge once a frame
//! (`wave_cpu.Frame`), and left where its edge is too thin to show
//! there. The GPUs run the shader as compiled.
//!
//! Not ours: the shader's steps are Distortion Waves 0.1.0's by Jakub
//! Antalik (MIT; see wave_model.zig for the notice).
const std = @import("std");
const ui = @import("myzig").ui;
const m = @import("sweep_math.zig");
const wm = @import("wave_math.zig");
const wc = @import("wave_cpu.zig");
const model = @import("wave_model.zig");
const dots = @import("wave_dots.zig");

const V = m.V;
const B = m.B;
const s = m.s;
const sel = wc.sel;
const Lanes = ui.effect.Lanes;
const pi = std.math.pi;

/// The rim's unevenness and how near white its line leans, as the shader
/// has them (`wave.zig`).
pub const rim_uneven = 1.0;
pub const hair_white = 0.95;

/// Each lump's place along the edge and its drift (shares of the edge
/// and points a second), width (a share) and depth, and its breath.
const Lump = struct { at: f32, drift: f32, width: f32, depth: f32, rate: f32, phase: f32 };

const lumps = blk: {
    @setEvalBranchQuota(100_000);
    var out: [model.LUMPS]Lump = undefined;
    for (&out, 0..) |*l, i| {
        const fi: f64 = @floatFromInt(i);
        const a = model.lumpHash(fi, 12.9898, 1.3);
        const b = model.lumpHash(fi, 78.233, 4.1);
        const c = model.lumpHash(fi, 39.425, 2.7);
        l.* = .{ .at = @floatCast((fi + 0.35 * a) / model.LUMPS), .drift = @floatCast(-22 + 44 * b), .width = @floatCast((0.2 + 0.25 * c) / model.LUMPS), .depth = @floatCast(0.2 + 2.6 * b), .rate = @floatCast(1.1 + 1.2 * a), .phase = @floatCast(fi * 2.4) };
    }
    break :blk out;
};

/// Points along the edge the rim's thickness is tabled at, a frame.
pub const table_n = 512;

/// The rim's lumps at a time (WaveRim.lumps): its thickness along the
/// edge, tabled, and the most it is anywhere.
pub const Rim = struct {
    per: f32,
    table: [table_n + 1]f32,
    most: f32,

    /// The lumps along an edge `per` long, at `clock` seconds.
    pub fn of(per: f32, clock: f32, pulse: f32) Rim {
        var at: [model.LUMPS]f32 = undefined;
        var wide: [model.LUMPS]f32 = undefined;
        var deep: [model.LUMPS]f32 = undefined;
        for (lumps, 0..) |l, i| {
            at[i] = per * l.at + clock * l.drift * (1 + 2 * pulse);
            wide[i] = per * l.width;
            deep[i] = l.depth * (1 + (0.25 + 0.3 * pulse) * @sin(clock * l.rate * (1 + pulse) + l.phase));
        }
        var r: Rim = .{ .per = per, .table = undefined, .most = 0 };
        for (&r.table, 0..) |*o, j| {
            const e = per * @as(f32, @floatFromInt(j)) / table_n;
            var th: f32 = 0.08;
            for (0..model.LUMPS) |i| {
                var ds = e - at[i];
                ds -= per * @floor(ds / per + 0.5);
                const k = ds / wide[i];
                th += deep[i] * @exp(-k * k);
            }
            // As the shader has it: unevenness 1, at least 0.04.
            o.* = @max(1 + (th / 1.0498 - 1) * rim_uneven, 0.04);
            r.most = @max(r.most, o.*);
        }
        // Between the table's points the thickness strays a little.
        r.most *= 1.02;
        return r;
    }

    /// The most it is between `e0` and `e1` along the edge.
    pub fn mostIn(r: *const Rim, e0: f32, e1: f32) f32 {
        const k = table_n / r.per;
        const j0: usize = @intFromFloat(std.math.clamp(@floor(e0 * k), 0, table_n));
        const j1: usize = @intFromFloat(std.math.clamp(@ceil(e1 * k), 0, table_n));
        var most: f32 = 0;
        for (r.table[j0 .. @max(j0, j1) + 1]) |v| most = @max(most, v);
        return most * 1.02;
    }

    /// How far in from the edge the rim shows: past it, less than the
    /// shader's least (0.0005).
    pub fn reach(r: *const Rim, rim_width: f32) f32 {
        return 2.8 * rim_width * r.most;
    }
};

threadlocal var rim_key: [3]f32 = @splat(std.math.nan(f32));
threadlocal var rim_val: Rim = undefined;

/// The lumps for a frame, worked out once a thread: every box of the
/// colour has the same.
fn rimFor(per: f32, clock: f32, pulse: f32) *const Rim {
    const key = [3]f32{ per, clock, pulse };
    if (!std.mem.eql(f32, &key, &rim_key)) {
        rim_val = .of(per, clock, pulse);
        rim_key = key;
    }
    return &rim_val;
}

/// The edge's length round an area `w` × `h` with corners of `corner`
/// (perimeter_at's).
pub fn perimeter(w: f32, h: f32, corner: f32) f32 {
    return 4 * (@max(w / 2 - corner, 0) + @max(h / 2 - corner, 0) + 0.5 * pi * corner);
}

/// The colour's twin for palette `p`, the uniforms of shader `sh`.
pub fn Paint(comptime p: model.Palette, comptime sh: *const ui.shader.Shader) type {
    return struct {
        const count = @min(p.colors.len, 9);
        const pal = blk: {
            @setEvalBranchQuota(100_000);
            var out: [count][3]f32 = undefined;
            for (&out, p.colors[0..count]) |*o, c| o.* = lab(c);
            break :blk out;
        };
        const ahead_lab = blk: {
            @setEvalBranchQuota(100_000);
            break :blk lab(p.ahead);
        };
        const behind_lab = blk: {
            @setEvalBranchQuota(100_000);
            break :blk lab(p.behind);
        };

        fn lab(c: model.RGB) [3]f32 {
            const v = dots.oklab(c);
            return .{ @floatCast(v[0]), @floatCast(v[1]), @floatCast(v[2]) };
        }

        const Z = struct {
            f: wc.Front,
            half: [2]f32,
            area: [2]f32,
            glow: f32,
            clear_radius: f32,
            hair_clear: f32,
            rim: f32,
            lead: f32,
            tail: f32,
            strength: f32,
            rim_width: f32,
            rim_softness: f32,
            corner: f32,
            pulse: f32,
            hair_w: f32,
            hair_o: f32,
            light: f32,
            near: f32,
            // The edge (perimeter_at's).
            ex: f32,
            ey: f32,
            arc: f32,
            per: f32,
            rim_lumps: Rim,
            /// How far in the rim and its line can show.
            reach: f32,

            fn make(in: *const Lanes) Z {
                const u = struct {
                    fn f(i: *const Lanes, comptime name: []const u8) f32 {
                        return wc.uni(sh, i, name);
                    }
                }.f;
                var z: Z = undefined;
                z.f = .of(sh, in);
                z.area = .{ wc.uniAt(sh, in, "area", 0), wc.uniAt(sh, in, "area", 1) };
                z.half = .{ z.area[0] * 0.5, z.area[1] * 0.5 };
                inline for (.{ "glow", "clear_radius", "hair_clear", "rim", "lead", "tail", "strength", "rim_width", "rim_softness", "corner", "pulse", "hair_w", "hair_o", "light" }) |name|
                    @field(z, name) = u(in, name);
                z.near = @max(z.rim_width * 2.2 * (1 + 1.9 * rim_uneven), z.hair_w * 0.5 + 0.75);
                const r = z.corner;
                z.ex = @max(z.half[0] - r, 0);
                z.ey = @max(z.half[1] - r, 0);
                z.arc = 0.5 * pi * r;
                z.per = 4 * (z.ex + z.ey + z.arc);
                z.rim_lumps = rimFor(z.per, z.f.clock, z.pulse).*;
                z.reach = @min(z.near, @max(z.rim_lumps.reach(z.rim_width), z.hair_w * 0.5 + 0.75));
                return z;
            }
        };

        const Cache = wc.Frame(Z, Z.make);

        fn paletteAt(u_: V) [3]V {
            const n: f32 = count;
            const x = (u_ - @floor(u_)) * s(n);
            const i = @min(@floor(x), s(n - 1));
            const j = sel(i + s(1) == s(n), s(0), i + s(1));
            var t = x - @floor(x);
            t = t * t * (s(3) - s(2) * t);
            var a: [3]V = @splat(s(0));
            var b: [3]V = @splat(s(0));
            inline for (pal, 0..) |c, idx| {
                const at_i = i == s(idx);
                const at_j = j == s(idx);
                inline for (0..3) |ch| {
                    a[ch] = sel(at_i, s(c[ch]), a[ch]);
                    b[ch] = sel(at_j, s(c[ch]), b[ch]);
                }
            }
            var out: [3]V = undefined;
            inline for (0..3) |ch| out[ch] = m.mix(a[ch], b[ch], t);
            return out;
        }

        fn toSrgb(c: [3]V) [3]V {
            var l = c[0] + s(0.3963377774) * c[1] + s(0.2158037573) * c[2];
            var mm = c[0] - s(0.1055613458) * c[1] - s(0.0638541728) * c[2];
            var ss = c[0] - s(0.0894841775) * c[1] - s(1.2914855480) * c[2];
            l = l * l * l;
            mm = mm * mm * mm;
            ss = ss * ss * ss;
            const lin = [3]V{
                m.clamp(s(4.0767416621) * l - s(3.3077115913) * mm + s(0.2309699292) * ss, 0, 1),
                m.clamp(s(-1.2684380046) * l + s(2.6097574011) * mm - s(0.3413193965) * ss, 0, 1),
                m.clamp(s(-0.0041960863) * l - s(0.7034186147) * mm + s(1.7076147010) * ss, 0, 1),
            };
            var out: [3]V = undefined;
            inline for (0..3) |i| out[i] = sel(lin[i] >= s(0.0031308), wm.pow(lin[i], 1.0 / 2.4) * s(1.055) - s(0.055), lin[i] * s(12.92));
            return out;
        }

        fn bell(x: V, at: f32, w: f32) V {
            const t = (x - s(at)) * s(1 / w);
            return m.exp(-t * t);
        }

        /// Where along the edge point c (from the middle) is.
        fn along(z: *const Z, cx: V, cy: V) V {
            const ex = s(z.ex);
            const ey = s(z.ey);
            const arc = s(z.arc);
            const ax = @abs(cx);
            const ay = @abs(cy);
            const right = cx >= s(0);
            const up = cy < s(0);
            var side_hit = (s(z.half[0]) - ax) < (s(z.half[1]) - ay);
            side_hit = (ax > ex) | (side_hit & !(ay > ey));
            const side = sel(right, ex + arc + (cy + ey), s(3) * ex + s(3) * arc + s(2) * ey + (ey - cy));
            const top = sel(up, sel(right, cx, s(z.per) + cx), ex + s(2) * arc + s(2) * ey + (ex - cx));
            var out = sel(side_hit, side, top);
            const corner = (ax > ex) & (ay > ey);
            if (@reduce(.Or, corner)) {
                const vx = cx - sel(right, ex, -ex);
                const vy = cy - sel(up, -ey, ey);
                const c1 = right & up;
                const c2 = right & !up;
                const c3 = !right & !up;
                const ya = sel(c1, vx, sel(c2, vy, sel(c3, -vx, -vy)));
                const xa = sel(c1, -vy, sel(c2, vx, sel(c3, vy, -vx)));
                const base = sel(c1, ex, sel(c2, ex + arc + s(2) * ey, sel(c3, s(3) * ex + s(2) * arc + s(2) * ey, s(3) * ex + s(3) * arc + s(4) * ey)));
                const a = m.clamp(wm.atan2(ya, xa), 0, 0.5 * pi);
                out = sel(corner, base + s(z.corner) * a, out);
            }
            return out;
        }

        /// The rim's thickness at `e` along the edge (rim_thickness),
        /// read from the frame's table.
        fn thickness(z: *const Z, e: V) V {
            const u = m.clamp(e * s(table_n / z.per), 0, table_n);
            const i = @min(@floor(u), s(table_n - 1));
            const f = u - i;
            const idx: [m.n]f32 = i;
            var a: [m.n]f32 = undefined;
            var b: [m.n]f32 = undefined;
            for (idx, 0..) |x, l| {
                const j: usize = @intFromFloat(x);
                a[l] = z.rim_lumps.table[j];
                b[l] = z.rim_lumps.table[j + 1];
            }
            const av: V = a;
            const bv: V = b;
            return av + (bv - av) * f;
        }

        pub fn color(in: *const Lanes) [3]V {
            const z = Cache.of(in);
            const f = &z.f;
            const on = m.lanesOf(in.active);
            const pt = f.point(in);
            const fl = f.field(pt);
            const g = fl.g;
            const rough = (fl.l - s(f.radius)) / g;
            const swell = @abs(f.swell);
            // Edge distance (edge_sdf, inside).
            const cx = pt[0] - s(z.half[0]);
            const cy = pt[1] - s(z.half[1]);
            const cr = @min(z.corner, @min(z.half[0], z.half[1]));
            const qx = @abs(cx) - s(z.half[0] - cr);
            const qy = @abs(cy) - s(z.half[1] - cr);
            const sdf = wc.len(@max(qx, s(0)), @max(qy, s(0))) + @min(@max(qx, qy), s(0)) - s(cr);
            const inset = @max(-sdf, s(0));
            const near = (inset < s(z.reach)) & @as(B, @splat(z.rim > 0));
            const banded = @as(B, @splat(z.glow > 0)) & (rough - s(swell) < s(z.lead)) & (rough + s(swell) > s(-1.3 * z.tail));
            const rimmed = near & (rough - s(swell) < s(0.5 * z.lead));
            if (!@reduce(.Or, (banded | rimmed) & on)) return wc.clear(in);
            // The hairline is thinner than every other pixel.
            if (in.sharp) |to| if (z.hair_w > 0) {
                to.* = @bitCast(rimmed & on & (inset < s(z.hair_w * 0.5 + 3)));
            };

            const bn = f.bend(fl);
            const d = rough + s(f.swell) * bn.bend;
            const held = f.held(fl);
            const c = f.clock;
            const al = fl.qx * s(0.0068);
            var band_a = s(0);
            if (@reduce(.Or, banded)) {
                const lobes = if (f.ring)
                    s(0.5) + s(0.5) * m.sin(s(2) * bn.turn + s(c * 1.4)) * m.cos(bn.turn - s(c * 0.7) + s(1.2))
                else
                    s(0.5) + s(0.5) * m.sin(al * s(1.3) + s(c * 1.4)) * m.cos(al * s(0.6) - s(c * 0.7) + s(1.2));
                const k = s(1) - d / s(z.lead);
                const front = k * k * k * (k * (k * s(6) - s(15)) + s(10));
                const behind = wm.pow(s(1) - m.clamp(-d / (s(z.tail) * m.mix(s(0.6), s(1.3), lobes)), 0, 1), 2.3);
                band_a = sel(d >= s(0), front, behind);
                band_a *= s(z.glow * z.strength) * m.mix(s(0.6), s(1), m.exp(-inset * s(1.0 / 140.0))) * held;
                band_a = sel(banded & (d < s(z.lead)), band_a, s(0));
            }
            var rim_a = s(0);
            var hair_a = s(0);
            var shimmer = s(0.5);
            var thick = s(1);
            if (@reduce(.Or, rimmed & on)) {
                const e = along(z, cx, cy);
                thick = thickness(z, e);
                const hk = inset / (s(z.rim_width) * thick);
                const hug = m.exp(-hk * hk);
                const reached = s(1) - m.smoothstep(-z.lead * 0.7, z.lead * 0.5, d);
                const kept = m.smoothstep(-z.rim_softness, z.rim_softness, d + (s(f.radius - z.clear_radius)) / g);
                shimmer = s(0.5) + s(0.5) * m.sin(s(c * 3.4) - e / s(z.per) * s(4 * pi));
                rim_a = hug * reached * kept * s(z.rim) * m.mix(s(1), s(0.7) + s(0.3) * shimmer, s(z.pulse));
                if (z.hair_w > 0) {
                    const line = s(1) - m.smoothstep(z.hair_w * 0.5, z.hair_w * 0.5 + 0.75, inset);
                    const hair_kept = m.smoothstep(-z.rim_softness, z.rim_softness, d + s(f.radius - z.hair_clear) / g);
                    hair_a = line * reached * hair_kept * s(z.rim * z.hair_o) * m.mix(s(0.5), s(1), m.smoothstep(0.1, 1.5, thick)) * m.mix(s(1), s(0.55) + s(0.45) * shimmer, s(z.pulse));
                }
                rim_a = sel(near, rim_a, s(0));
                hair_a = sel(near, hair_a, s(0));
            }
            const a = s(1) - (s(1) - band_a) * (s(1) - rim_a);
            const total = s(1) - (s(1) - a) * (s(1) - hair_a);
            const shows = (total > s(0.0005)) & on;
            if (!@reduce(.Or, shows)) return wc.clear(in);

            var flow = s(0.62 + c * 0.13) + d * s(0.0015);
            flow += if (f.ring) bn.turn * s(1.0 / (2.0 * pi)) else al * s(0.2) + s(0.05) * m.sin(fl.qy * s(0.009) + s(c));
            var lb = paletteAt(flow);
            const w_ahead = s(0.5) * bell(d, 30, 50);
            const w_behind = s(0.5) * bell(d, -84, 72);
            inline for (0..3) |i| {
                lb[i] = m.mix(lb[i], s(ahead_lab[i]), w_ahead);
                lb[i] = m.mix(lb[i], s(behind_lab[i]), w_behind);
            }
            lb[1] *= s(1.22);
            lb[2] *= s(1.22);
            if (z.light < 1) {
                const w = s(0.7 * (1 - z.light)) * bell(d, -8, 26);
                lb = .{ m.mix(lb[0], s(0.99), w), m.mix(lb[1], s(0), w), m.mix(lb[2], s(0), w) };
            }
            var rgb: [3]V = undefined;
            if (@reduce(.Or, ((rim_a > s(0)) | (hair_a > s(0))) & shows)) {
                const around = wm.atan2(cy / s(z.area[1]), cx / s(z.area[0]));
                var rl = paletteAt(around * s(1.0 / (2.0 * pi)) + s(c * (0.12 + 0.25 * z.pulse)) + inset * s(0.0012));
                rl[1] *= s(1.1);
                rl[2] *= s(1.1);
                const wr = rim_a / (rim_a + band_a + s(0.0001));
                inline for (0..3) |i| lb[i] = m.mix(lb[i], rl[i], wr);
                rgb = toSrgb(lb);
                if (@reduce(.Or, hair_a > s(0))) {
                    const rs = toSrgb(rl);
                    const ink = 1 + (0.05 - 1) * z.light;
                    const hw = s(hair_white) * (s(0.5) + s(0.5) * shimmer);
                    const has = hair_a > s(0);
                    inline for (0..3) |i| {
                        const hair = m.mix(rs[i], s(ink), hw);
                        rgb[i] = sel(has, (rgb[i] * (a * (s(1) - hair_a)) + hair * hair_a) / total, rgb[i]);
                    }
                }
            } else rgb = toSrgb(lb);
            const noise = wc.dither(in) * s(2.0 / 255.0);
            const over = sel(shows, m.clamp(total + noise, 0, 1), s(0));
            // Over what is under it (`Shader.over`): its color, and the
            // alpha it is laid on with.
            const lit = on & (over > s(0));
            if (in.alpha) |to| to.* = sel(lit, over, s(0));
            var out: [3]V = undefined;
            inline for (0..3) |i| out[i] = sel(lit, m.clamp(rgb[i] + noise, 0, 1), s(0));
            return m.finish(@bitCast(lit), out);
        }
    };
}
