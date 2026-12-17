//! The CPU twin of the lean's shader (`sweep_lean.zsl`), written out by
//! hand: the same steps, eight pixels at a time, with exp as a polynomial
//! (`sweep_math.zig`) where the compiled twin runs it a lane at a time, and
//! where the page is blurred by two and a half points or more, its sixteen
//! readings taken at every other pixel. The GPUs run the shader as
//! compiled; this draws within a level of it but where the blur is wide.
const std = @import("std");
const ui = @import("myzig").ui;
const m = @import("sweep_math.zig");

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
    return .{ .effect = e, .uniforms = sh.uniforms };
}

/// The lean's twin.
pub fn Lean(comptime sh: *const ui.shader.Shader) type {
    return struct {
        fn u(in: *const Lanes, comptime name: []const u8) f32 {
            return param(in, comptime at(sh, name));
        }

        const spiral = [_][2]f32{
            .{ -0.184342, 0.168873 },  .{ 0.030907, -0.352200 }, .{ 0.263465, 0.343637 },
            .{ -0.492358, -0.087085 }, .{ 0.471669, -0.300048 }, .{ -0.158963, 0.591380 },
            .{ -0.304875, -0.586985 }, .{ 0.664207, 0.242548 },  .{ -0.693251, 0.286187 },
            .{ 0.335057, -0.716057 },  .{ 0.248181, 0.791142 },  .{ -0.749312, -0.434203 },
            .{ 0.880356, -0.193582 },  .{ -0.537950, 0.765252 }, .{ -0.124476, -0.960211 },
        };
        const cross = [_][2]f32{ .{ 0.5, 0.5 }, .{ -0.5, 0.5 }, .{ 0.5, -0.5 }, .{ -0.5, -0.5 } };

        /// The sixteen readings' mean at the even lanes, two readings to
        /// a call, and at the odd lanes the mean of the lanes either side
        /// (the last, its left one's): where the page is blurred by two and
        /// a half points or more it is smooth over a pixel or two.
        fn wide(in: *const Lanes, col: [3]V, sx: V, sy: V, r: V) [3]V {
            const even = [8]i32{ 0, 2, 4, 6, 0, 2, 4, 6 };
            const ex = @shuffle(f32, sx, undefined, even);
            const ey = @shuffle(f32, sy, undefined, even);
            const er = @shuffle(f32, r, undefined, even);
            var acc: [3]V = undefined;
            inline for (0..3) |i| acc[i] = @shuffle(f32, col[i], s(0), [8]i32{ 0, 2, 4, 6, -1, -1, -1, -1 });
            comptime var k = 0;
            inline while (k < spiral.len) : (k += 2) {
                const b = if (k + 1 < spiral.len) spiral[k + 1] else [2]f32{ 0, 0 };
                const ox: V = .{ spiral[k][0], spiral[k][0], spiral[k][0], spiral[k][0], b[0], b[0], b[0], b[0] };
                const oy: V = .{ spiral[k][1], spiral[k][1], spiral[k][1], spiral[k][1], b[1], b[1], b[1], b[1] };
                const got = in.backdrop.sampleLanes(m.n, ex + ox * er, ey + oy * er);
                inline for (0..3) |i| acc[i] += if (k + 1 < spiral.len) got[i] else @shuffle(f32, got[i], s(0), [8]i32{ 0, 1, 2, 3, -1, -1, -1, -1 });
            }
            var out: [3]V = undefined;
            inline for (0..3) |i| {
                // Lanes 0 to 3 and 4 to 7 hold halves of the sums.
                const mean = (acc[i] + @shuffle(f32, acc[i], undefined, [8]i32{ 4, 5, 6, 7, 0, 1, 2, 3 })) / s(16);
                const next = @shuffle(f32, mean, undefined, [8]i32{ 1, 2, 3, 3, 0, 0, 0, 0 });
                const mid = (mean + next) * s(0.5);
                out[i] = @shuffle(f32, mean, mid, [8]i32{ 0, -1, 1, -2, 2, -3, 3, 3 });
            }
            return out;
        }

        fn add(acc: *[3]V, c: [3]V) void {
            inline for (0..3) |i| acc[i] += c[i];
        }

        pub fn color(in: *const Lanes) [3]V {
            const k = param(in, 15);
            const on = m.lanesOf(in.active);
            const px = (in.x - s(in.rect[0])) / s(k);
            const py = s((in.y - in.rect[1]) / k);
            const o0 = u(in, "o");
            const o1 = param(in, comptime at(sh, "o") + 1);
            const dx = px - s(o0);
            const dy = py - s(o1);
            const dist = @sqrt(dx * dx + dy * dy);
            const has = dist > s(0.001);
            const dirx = @select(f32, has, dx / dist, s(0));
            const diry = @select(f32, has, dy / dist, s(0));
            const span = u(in, "span");
            const reach = u(in, "reach");
            const within = s(1) - m.smoothstep(0.6 * reach, reach, dist);
            if (@reduce(.And, (within <= s(0)) | !on)) return m.finish(in.active, in.backdrop.sampleLanes(m.n, in.x, @splat(in.y)));
            const scale = u(in, "scale");
            const ring = u(in, "ring");
            const near = m.exp(-dist / s(0.45 * span));
            const pull = s(u(in, "gather") * 0.16) * near;
            var mx = dx * pull;
            var my = dy * pull;
            var blur = s(u(in, "haze") * 16 * scale) * near * near * m.smoothstep(48, 48 + 0.22 * span, dist);
            const uu = (dist - s(u(in, "front"))) / s(u(in, "width"));
            const crest = m.exp(-uu * uu);
            const tu = (uu + s(2.6)) / s(1.4);
            const trough = m.exp(-tu * tu);
            const push = (crest * s(22) - trough * s(8)) * s(ring * scale);
            mx -= dirx * push;
            my -= diry * push;
            const wu = (uu * s(0.5) + s(0.2)) / s(0.9);
            blur += s(14 * scale * ring) * m.exp(-wu * wu);
            mx *= within;
            my *= within;
            blur *= within;
            const shown = m.smoothstep(0.2, 1.2, @sqrt(mx * mx + my * my) + blur);
            const live = (shown > s(0)) & on;
            if (!@reduce(.Or, live)) return m.finish(in.active, in.backdrop.sampleLanes(m.n, in.x, @splat(in.y)));
            // Where to read, in the frame's pixels.
            const sx = in.x + mx * s(k);
            const sy = s(in.y) + my * s(k);
            var col = in.backdrop.sampleLanes(m.n, sx, sy);
            const r = blur * s(k);
            const few = (r >= s(0.4 * k)) & live;
            if (@reduce(.Or, few)) {
                const many = (blur >= s(2.5)) & live;
                var acc5 = col;
                var acc16 = col;
                if (@reduce(.Or, many)) acc16 = wide(in, col, sx, sy, r);
                if (@reduce(.Or, few & !many)) {
                    for (cross) |o| add(&acc5, in.backdrop.sampleLanes(m.n, sx + s(o[0]) * r, sy + s(o[1]) * r));
                }
                inline for (0..3) |i| {
                    const soft = @select(f32, many, acc16[i], acc5[i] / s(5));
                    col[i] = @select(f32, few, soft, col[i]);
                }
            }
            const split = crest * s(ring * 2 * scale) * within * s(k);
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
            const here = in.backdrop.sampleLanes(m.n, in.x, @splat(in.y));
            var out: [3]V = undefined;
            inline for (0..3) |i| out[i] = col[i] * sh_ + here[i] * (s(1) - sh_);
            return m.finish(in.active, out);
        }
    };
}
