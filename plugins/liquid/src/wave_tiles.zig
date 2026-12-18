//! Where on the window the wave's colour (`wave_paint.zsl`) can show: on
//! the front, within its lead ahead and its tail behind, and on the
//! edges the front has reached. The window is cut into tiles, each kept
//! when some point of it may be coloured, from bounds of the shader's
//! field over the tile; the kept ones are drawn as boxes, a row of tiles
//! side by side one box, rows alike one box. The colour reads nothing
//! under it, so the boxes draw what one over the window draws.
const std = @import("std");
const wave = @import("wave.zig");
const model = @import("wave_model.zig");
const cpu_paint = @import("wave_cpu_paint.zig");

/// A box of the window (points).
pub const Box = struct { x: f32, y: f32, w: f32, h: f32 };

/// At most this many boxes.
pub const most = 96;
/// A tile's side, in points.
const side = 32.0;

/// The boxes the colour may show in, for a window `w` × `h` (points),
/// into `out`: their number.
pub fn boxes(r: *const wave.Run, f: model.Front, w: f32, h: f32, out: *[most]Box) usize {
    const st = r.style;
    const glow = f.glow > 0;
    const rim = f.rim > 0;
    if (!glow and !rim) return 0;
    const vw: f32 = @floatCast(r.vw);
    const vh: f32 = @floatCast(r.vh);
    const corner: f32 = @floatCast(st.cornerRadius);
    const lumps: cpu_paint.Rim = .of(cpu_paint.perimeter(vw, vh, corner), @floatCast(f.time), @floatCast(st.rimPulse));
    const widest = @max(st.rimWidth * 2.2 * (1 + 1.9 * cpu_paint.rim_uneven), st.hairlineWidth * 0.5 + 0.75);
    const rw: f32 = @floatCast(st.rimWidth);
    const hair: f32 = @floatCast(st.hairlineWidth * 0.5 + 0.75);
    const near = @min(widest, @max(lumps.reach(@floatCast(st.rimWidth)), st.hairlineWidth * 0.5 + 0.75)) + st.cornerRadius + 1;
    const lip = @max(f.squash, 1);
    const g_lo = @min(f.squash, 1);
    const g_hi = lip;
    const swell = @abs(f.swell);
    const cols: usize = @intFromFloat(@ceil(w / side));
    const rows: usize = @intFromFloat(@ceil(h / side));
    const cs = @cos(f.tilt);
    const sn = @sin(f.tilt);
    var n: usize = 0;
    for (0..rows) |j| {
        const y0: f32 = @as(f32, @floatFromInt(j)) * side;
        const y1: f32 = @min(y0 + side, h);
        var run_start: ?usize = null;
        for (0..cols + 1) |i| {
            const shows = i < cols and blk: {
                const x0: f32 = @as(f32, @floatFromInt(i)) * side;
                const x1: f32 = @min(x0 + side, w);
                // The tile in the wave's points.
                const a = toWave(r, x0, y0, w, h);
                const b = toWave(r, x1, y1, w, h);
                const wx0 = @min(a[0], b[0]);
                const wx1 = @max(a[0], b[0]);
                const wy0 = @min(a[1], b[1]);
                const wy1 = @max(a[1], b[1]);
                const cx = (wx0 + wx1) / 2 - f.ox;
                const cy = (wy0 + wy1) / 2 - f.oy;
                const hd = std.math.hypot(wx1 - wx0, wy1 - wy0) / 2;
                const qx = cs * cx + sn * cy;
                const qy = -sn * cx + cs * cy;
                const vx = @max(@abs(qx * f.squash) - f.spine, 0);
                const l = @sqrt(vx * vx + qy * qy);
                const l_lo = @max(l - lip * hd, 0);
                const l_hi = l + lip * hd;
                const R = f.radius;
                const d_lo = if (l_lo < 1) -std.math.inf(f64) else (l_lo - R) / (if (l_lo >= R) g_hi else g_lo) - swell;
                const d_hi = (l_hi - R) / (if (l_hi >= R) g_lo else g_hi) + swell;
                if (glow and d_hi > -1.3 * st.tail - 1 and d_lo < st.lead + 1) break :blk true;
                if (!rim or d_lo >= 0.5 * st.lead + 1) break :blk false;
                if (corner > 0) {
                    const inset = @min(@min(wx0, wy0), @min(r.vw - wx1, r.vh - wy1));
                    break :blk inset < near;
                }
                // Square corners: each edge near the tile, as thick as
                // the rim is along it there.
                const x0f: f32 = @floatCast(wx0);
                const x1f: f32 = @floatCast(wx1);
                const y0f: f32 = @floatCast(wy0);
                const y1f: f32 = @floatCast(wy1);
                const hx = vw / 2;
                const top = if (x1f <= hx) lumps.mostIn(lumps.per + x0f - hx, lumps.per + x1f - hx) else if (x0f >= hx) lumps.mostIn(x0f - hx, x1f - hx) else @max(lumps.mostIn(lumps.per + x0f - hx, lumps.per), lumps.mostIn(0, x1f - hx));
                const sides = [4][2]f32{
                    .{ y0f, top },
                    .{ vw - x1f, lumps.mostIn(hx + y0f, hx + y1f) },
                    .{ vh - y1f, lumps.mostIn(hx + vh + vw - x1f, hx + vh + vw - x0f) },
                    .{ x0f, lumps.mostIn(1.5 * vw + 2 * vh - y1f, 1.5 * vw + 2 * vh - y0f) },
                };
                for (sides) |e| {
                    const reach = @max(@min(widest, 2.8 * rw * e[1]), hair) + 1;
                    if (e[0] < reach) break :blk true;
                }
                break :blk false;
            };
            if (shows) {
                if (run_start == null) run_start = i;
                continue;
            }
            const s0 = run_start orelse continue;
            run_start = null;
            const x0: f32 = @as(f32, @floatFromInt(s0)) * side;
            const x1: f32 = @min(@as(f32, @floatFromInt(i)) * side, w);
            const box: Box = .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
            // As a box just above, when it is the same across: that one longer.
            var grown = false;
            for (out[0..n]) |*o| if (o.x == box.x and o.w == box.w and o.y + o.h == box.y) {
                o.h += box.h;
                grown = true;
                break;
            };
            if (grown) continue;
            if (n == most) {
                // Too many: the whole window.
                out[0] = .{ .x = 0, .y = 0, .w = w, .h = h };
                return 1;
            }
            out[n] = box;
            n += 1;
        }
    }
    return n;
}

fn toWave(r: *const wave.Run, x: f32, y: f32, w: f32, h: f32) [2]f64 {
    const k: f64 = r.k;
    const px: f64 = if (r.flip_x) w - x else x;
    const py: f64 = if (r.flip_y) h - y else y;
    return .{ px / k, py / k };
}
