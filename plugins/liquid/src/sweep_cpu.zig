//! The CPU twin of the lean's shader (`sweep_lean.zsl`), written out by
//! hand: the same steps, eight pixels at a time, with its field read from
//! a table by distance (`sweep_radial.zig`) where the compiled twin works
//! out its exponentials a lane at a time. Where the page is blurred by two
//! and a half points or more, the shader's sixteen readings on a spiral
//! are two readings of the backdrop's coarser copies, which spread as far
//! (`ui.Backdrop.level`). The GPUs run the shader as compiled; this draws
//! within a level of it but where the blur is wide, smoother there.
const std = @import("std");
const ui = @import("myzig").ui;
const m = @import("sweep_math.zig");
const radial = @import("sweep_radial.zig");

const V = m.V;
const s = m.s;
const Lanes = ui.effect.Lanes;

/// Uniform `name` of shader `sh` at `in`: its first float's index.
fn at(comptime sh: *const ui.shader.Shader, comptime name: []const u8) usize {
    return (comptime sh.uniform(name) orelse @compileError("no uniform " ++ name)).offset;
}

fn param(in: *const Lanes, i: usize) f32 {
    return if (i < 16) in.params[i / 4][i % 4] else in.more[(i - 16) / 4][i % 4];
}

/// The shader `sh` with its CPU twin `lanes`.
pub fn with(comptime sh: *const ui.shader.Shader, comptime lanes: fn (*const Lanes) [3]V) ui.shader.Shader {
    var e = sh.effect;
    e.cpu_lanes = &lanes;
    e.cpu_levels = ui.effect.levels;
    return .{ .effect = e, .uniforms = sh.uniforms };
}

/// The lean's twin.
pub fn Lean(comptime sh: *const ui.shader.Shader) type {
    return struct {
        fn u(in: *const Lanes, comptime name: []const u8) f32 {
            return param(in, comptime at(sh, name));
        }

        const cross = [_][2]f32{ .{ 0.5, 0.5 }, .{ -0.5, 0.5 }, .{ 0.5, -0.5 }, .{ -0.5, -0.5 } };

        /// The page blurred by `r` pixels (two and a half points or
        /// more) at `sx`, `sy`, in lanes `wide` (others keep `col`): read
        /// from the backdrop's coarser copies (`ui.Backdrop.level`), two
        /// of them a lane, weighed to look as the shader's sixteen
        /// readings on a spiral of radius r do. Those spread by 0.234 r²
        /// a side; a smooth blur that spreads by 0.325 r² comes nearest
        /// to them on the GPUs.
        fn levels(in: *const Lanes, col: [3]V, sx: V, sy: V, r: V, wide: m.B) [3]V {
            // Copy l, read between its texels, spreads by (4^l - 1/3) / 4:
            // the two around 4^l = v, mixed.
            const v = s(1.3) * r * r + s(1);
            const bits: @Vector(m.n, i32) = @bitCast(v);
            const top: @Vector(m.n, i32) = @splat(levels_n - 1);
            const l0 = @min(top, ((bits >> @splat(23)) - @as(@Vector(m.n, i32), @splat(127))) >> @splat(1));
            const area: V = @bitCast((l0 + l0 + @as(@Vector(m.n, i32), @splat(127))) << @splat(23));
            const t = m.clamp((v / area - s(1)) * s(1.0 / 3.0), 0, 1);
            var out = col;
            var left = wide;
            while (@reduce(.Or, left)) {
                const all: [m.n]i32 = l0;
                const l = all[std.simd.firstTrue(left).?];
                const these = left & (l0 == @as(@Vector(m.n, i32), @splat(l)));
                const lo = in.backdrop.level(@intCast(l));
                const hi = in.backdrop.level(@intCast(l + 1));
                const a = lo.sampleLanes(m.n, sx, sy);
                const b = hi.sampleLanes(m.n, sx, sy);
                inline for (0..3) |i| out[i] = @select(f32, these, a[i] + (b[i] - a[i]) * t, out[i]);
                left = left & !these;
            }
            return out;
        }

        const levels_n: i32 = @typeInfo(@FieldType(Lanes, "backdrop")).pointer.child.levels;

        /// The backdrop at the lanes' own pixels: `sampleLanes` there,
        /// read straight from its texels where they are the pixels (all
        /// eight in it), which is what sampling gives at their centers.
        fn here(in: *const Lanes) [3]V {
            const b = in.backdrop;
            const x: [m.n]f32 = in.x;
            const fx0: f32 = @floatFromInt(b.x0);
            const fy0: f32 = @floatFromInt(b.y0);
            const fw: f32 = @floatFromInt(b.w);
            const fh: f32 = @floatFromInt(b.h);
            if (b.down != 1 or x[0] - 0.5 < fx0 or x[m.n - 1] - 0.5 - fx0 >= fw or in.y - 0.5 < fy0 or in.y - 0.5 - fy0 >= fh)
                return b.sampleLanes(m.n, in.x, @splat(in.y));
            const first: usize = @intFromFloat(x[0] - 0.5 - fx0);
            const j: usize = @intFromFloat(in.y - 0.5 - fy0);
            const row = b.pix[4 * (j * b.w + first) ..][0 .. 4 * m.n];
            var out: [3][m.n]f32 = undefined;
            inline for (0..m.n) |l| inline for (0..3) |c| {
                out[c][l] = row[4 * l + c];
            };
            return .{ out[0], out[1], out[2] };
        }

        /// The field lane by lane, where there is no table.
        fn fieldAt(f: radial.Field, dist: V) [4]V {
            const d: [m.n]f32 = dist;
            var out: [4][m.n]f32 = undefined;
            for (d, 0..) |x, l| {
                const v = f.at(x);
                for (0..4) |c| out[c][l] = v[c];
            }
            return .{ out[0], out[1], out[2], out[3] };
        }

        /// How much of the lean shows around what is left as it is: 0
        /// inside it, 1 a point past its edge (the shader's rounded box).
        fn kept(in: *const Lanes, px: V, py: V, half_w: f32) V {
            const k0 = comptime at(sh, "keep");
            const r = u(in, "keep_r");
            const qx = @abs(px - s(param(in, k0))) - s(half_w - r);
            const qy = @abs(py - s(param(in, k0 + 1))) - s(param(in, k0 + 3) - r);
            const ox = @max(qx, s(0));
            const oy = @max(qy, s(0));
            const sd = @sqrt(ox * ox + oy * oy) + @min(@max(qx, qy), s(0)) - s(r);
            return m.smoothstep(-0.5, 0.5, sd);
        }

        pub fn color(in: *const Lanes) [3]V {
            const k = param(in, 15);
            const on = m.lanesOf(in.active);
            const px = (in.x - s(in.rect[0])) * s(1 / k);
            const py = s((in.y - in.rect[1]) / k);
            const o0 = u(in, "o");
            const o1 = param(in, comptime at(sh, "o") + 1);
            const dx = px - s(o0);
            const dy = py - s(o1);
            const dist = @sqrt(dx * dx + dy * dy);
            const has = dist > s(0.001);
            const inv = s(1) / dist;
            const dirx = @select(f32, has, dx * inv, s(0));
            const diry = @select(f32, has, dy * inv, s(0));
            const span = u(in, "span");
            const f: radial.Field = .of(span, u(in, "gather"), u(in, "haze"), u(in, "front"), u(in, "ring"), u(in, "haze_px"));
            const within = s(1) - m.smoothstep(0.6 * f.reach, f.reach, dist);
            if (@reduce(.And, (within <= s(0)) | !on)) return m.finish(in.active, here(in));
            const field = if (radial.of(f)) |t| t.read(dist) else fieldAt(f, dist);
            const mx = dirx * field[0];
            const my = diry * field[0];
            const blur = field[1];
            var shown = field[3];
            const keep_z = param(in, comptime at(sh, "keep") + 2);
            if (keep_z > 0) shown *= kept(in, px, py, keep_z);
            const live = (shown > s(0)) & on;
            if (!@reduce(.Or, live)) return m.finish(in.active, here(in));
            // Where to read, in the frame's pixels.
            const sx = in.x + mx * s(k);
            const sy = s(in.y) + my * s(k);
            const r = blur * s(k);
            const few = (r >= s(0.4 * k)) & live;
            const many = (blur >= s(2.5)) & live;
            // The copies give what the wide blur shows: the sharp page
            // only where it blurs less.
            var col: [3]V = @splat(s(0));
            if (!@reduce(.And, many | !live)) col = in.backdrop.sampleLanes(m.n, sx, sy);
            if (@reduce(.Or, few & !many)) {
                var acc = col;
                for (cross) |o| {
                    const c = in.backdrop.sampleLanes(m.n, sx + s(o[0]) * r, sy + s(o[1]) * r);
                    inline for (0..3) |i| acc[i] += c[i];
                }
                inline for (0..3) |i| col[i] = @select(f32, few & !many, acc[i] * s(0.2), col[i]);
            }
            if (@reduce(.Or, many)) col = levels(in, col, sx, sy, r, many);
            const split = field[2] * s(k);
            const splits = (split > s(0.3 * k)) & live;
            if (@reduce(.Or, splits)) {
                const red = in.backdrop.sampleLanes(m.n, sx + dirx * split, sy + diry * split);
                const blue = in.backdrop.sampleLanes(m.n, sx - dirx * split, sy - diry * split);
                col[0] = @select(f32, splits, red[0], col[0]);
                col[2] = @select(f32, splits, blue[2], col[2]);
            }
            const sh_ = @select(f32, live, shown, s(0));
            // Where every lane shows the lean whole, what is under adds 0.
            if (@reduce(.And, (sh_ == s(1)) | !on)) return m.finish(in.active, col);
            const under = here(in);
            var out: [3]V = undefined;
            inline for (0..3) |i| out[i] = col[i] * sh_ + under[i] * (s(1) - sh_);
            return m.finish(in.active, out);
        }
    };
}
