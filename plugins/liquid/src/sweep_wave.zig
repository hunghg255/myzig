//! A page turned behind the wave (`wave.zig`), as the liquid-glass kit
//! turns it (`turnBehindWave` in its glass-sweep.ts): the wave gathers
//! towards where it leaves from and leaves, bending, blurring and
//! colouring the page as it passes, with particles thrown out ahead.
//!
//! The kit holds a picture of the old page over the new one, cut a little
//! behind the front, and its lens reads both pictures. myzig draws both
//! pages, live: the old one whole, and over it the new one where the
//! front has passed, in strips that follow the front's shape (`strips`)
//! within a few points. The lens reads what is drawn under it, and where
//! the kit mixes the two pictures across the front, fades each page
//! towards the other's background as the kit's band fallback does. With
//! one look on both sides (an action's sweep), the wave bends the page
//! that is there, as the kit's does with one picture.
const std = @import("std");
const ui = @import("myzig").ui;
const wave = @import("wave.zig");
const model = @import("wave_model.zig");
const dots = @import("wave_dots.zig");
const tiles = @import("wave_tiles.zig");

/// At most this many strips of the new page.
pub const most_strips = 24;

/// A box of the window (points).
pub const Box = struct { x: f32, y: f32, w: f32, h: f32 };

/// The new page's part of the window, behind the front's own shape, as at
/// most `most_strips` boxes into `out`: their number.
pub fn strips(r: *const wave.Run, f: model.Front, w: f32, h: f32, out: *[most_strips]Box) usize {
    const across = @abs(@sin(f.tilt)) > 0.5;
    // Along the strips' axis u (wave points from the front's middle),
    // the shape's half-width at u.
    const R = f.radius;
    const o_u = if (across) f.ox else f.oy;
    const o_v = if (across) f.oy else f.ox;
    const len_u = if (across) r.vw else r.vh;
    const len_v = if (across) r.vh else r.vw;
    const u_lo = @max(-o_u, -R);
    const u_hi = @min(len_u - o_u, R);
    if (u_hi <= u_lo) return 0;
    const Half = struct {
        fn at(ff: model.Front, u: f64) f64 {
            const q = ff.radius * ff.radius - u * u;
            if (q <= 0) return 0;
            return (ff.spine + @sqrt(q)) / ff.squash;
        }
    };
    // The most a strip's edge may stray from the shape, in wave points:
    // a little more where it would need more strips.
    var tol: f64 = 6;
    while (true) : (tol *= 1.5) {
        var n: usize = 0;
        var a = u_lo;
        var ok = true;
        while (a < u_hi) {
            const ha = Half.at(f, a);
            var b = a;
            while (b < u_hi) {
                const nb = @min(b + 1, u_hi);
                if (@abs(Half.at(f, nb) - ha) > 2 * tol and nb - a > 2 * tol) break;
                b = nb;
            }
            if (b <= a) b = @min(a + 1, u_hi);
            const hm = Half.at(f, (a + b) / 2);
            const v0 = @max(o_v - hm, 0);
            const v1 = @min(o_v + hm, len_v);
            if (v1 > v0) {
                if (n == most_strips) {
                    ok = false;
                    break;
                }
                out[n] = place(r, across, a + o_u, b + o_u, v0, v1, w, h);
                // Strips that span the whole width in a row become one.
                if (n > 0 and v0 <= 0 and v1 >= len_v and joins(out[n - 1], out[n])) {
                    out[n - 1] = merged(out[n - 1], out[n]);
                } else n += 1;
            }
            a = b;
        }
        if (ok) return n;
    }
}

fn place(r: *const wave.Run, across: bool, a0: f64, a1: f64, b0: f64, b1: f64, w: f32, h: f32) Box {
    const p0 = if (across) r.toWindow(a0, b0, w, h) else r.toWindow(b0, a0, w, h);
    const p1 = if (across) r.toWindow(a1, b1, w, h) else r.toWindow(b1, a1, w, h);
    const x0 = std.math.clamp(@min(p0.x, p1.x), 0, w);
    const x1 = std.math.clamp(@max(p0.x, p1.x), 0, w);
    const y0 = std.math.clamp(@min(p0.y, p1.y), 0, h);
    const y1 = std.math.clamp(@max(p0.y, p1.y), 0, h);
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

fn joins(a: Box, b: Box) bool {
    return a.x == b.x and a.w == b.w and (@abs(a.y + a.h - b.y) < 0.01 or @abs(b.y + b.h - a.y) < 0.01) or
        a.y == b.y and a.h == b.h and (@abs(a.x + a.w - b.x) < 0.01 or @abs(b.x + b.w - a.x) < 0.01);
}

fn merged(a: Box, b: Box) Box {
    const x0 = @min(a.x, b.x);
    const y0 = @min(a.y, b.y);
    return .{ .x = x0, .y = y0, .w = @max(a.x + a.w, b.x + b.w) - x0, .h = @max(a.y + a.h, b.y + b.h) - y0 };
}

/// Whether the lens and the colour are drawn over the whole window, not
/// only where they can show: tests hold the boxes to it.
pub var whole = false;

/// The lens over the window while it moves, blurs or fades anything,
/// the colour where it may show (`wave_tiles.zig`), and the particles.
pub fn over(c: *ui.Context, r: *const wave.Run, f: model.Front, wv: wave.Wave, two: bool, old_bg: ui.Color, new_bg: ui.Color) void {
    const w = c.size.w;
    const h = c.size.h;
    var lv = wave.lensValues(r, f, r.map(0, 0, w, h), two, old_bg, new_bg);
    if (lv.energy != 0 or lv.gravity != 0 or lv.cover != 0) {
        const b = if (whole) tiles.Box{ .x = 0, .y = 0, .w = w, .h = h } else lensBox(r, f, lv, w, h);
        lv.map = r.map(b.x, b.y, w, h);
        var st: ui.Style = .{ .absolute = true, .offset = .{ .x = b.x, .y = b.y }, .width = .{ .px = b.w }, .height = .{ .px = b.h } };
        st.effect = wave.lensEffect(c, wv.lens, lv);
        _ = c.leaf(st, .none, "liquid.wave.lens");
    }
    var boxes: [tiles.most]tiles.Box = undefined;
    var n = tiles.boxes(r, f, w, h, &boxes);
    if (whole and (f.glow > 0 or f.rim > 0)) {
        boxes[0] = .{ .x = 0, .y = 0, .w = w, .h = h };
        n = 1;
    }
    _ = c.open(.{ .absolute = true, .width = .{ .px = w }, .height = .{ .px = h } }, "liquid.wave.paint");
    for (boxes[0..n], 0..) |b, i| {
        c.keyed(i);
        _ = c.leaf(.{
            .absolute = true,
            .offset = .{ .x = b.x, .y = b.y },
            .width = .{ .px = b.w },
            .height = .{ .px = b.h },
            .effect = wave.paintEffect(c, wv.paint, wave.paintValues(r, f, r.map(b.x, b.y, w, h))),
        }, .none, null);
    }
    c.end();
    particles(c, r, f);
}

/// The lens's box: the window while it pulls, else what is near enough
/// the front for the lens to own any of it (as its CPU
/// twin works it out, `wave_cpu.lensReach`) and as far round it as the
/// lens reads.
fn lensBox(r: *const wave.Run, f: model.Front, lv: wave.LensValues, w: f32, h: f32) tiles.Box {
    const all: tiles.Box = .{ .x = 0, .y = 0, .w = w, .h = h };
    if (lv.gravity != 0) return all;
    const reach = @import("wave_cpu.zig").lensReach(lv.energy, lv.amplitude, lv.blur, lv.lens_width, lv.blur_ahead, lv.blur_behind);
    // Two pages fade into one another within 60 of the front.
    const ahead = if (lv.cover != 0) @max(reach[0], 61) else reach[0];
    const l_hi = f.radius + @max(f.squash, 1) * (ahead + @abs(f.swell));
    const X = (f.spine + l_hi) / f.squash;
    const Y = l_hi;
    const cs = @abs(@cos(f.tilt));
    const sn = @abs(@sin(f.tilt));
    // What it reads round a pixel: the swell, its split, the blur's spiral.
    const reads = lv.energy * lv.amplitude * (1 + lv.aberration) + 2.07 * lv.energy * lv.blur;
    const ex = cs * X + sn * Y + reads;
    const ey = sn * X + cs * Y + reads;
    const a = r.toWindow(f.ox - ex, f.oy - ey, w, h);
    const b = r.toWindow(f.ox + ex, f.oy + ey, w, h);
    // A few pixels more for the coarser copies the CPU reads.
    const x0 = std.math.clamp(@floor(@min(a.x, b.x)) - 4, 0, w);
    const y0 = std.math.clamp(@floor(@min(a.y, b.y)) - 4, 0, h);
    const x1 = std.math.clamp(@ceil(@max(a.x, b.x)) + 4, 0, w);
    const y1 = std.math.clamp(@ceil(@max(a.y, b.y)) + 4, 0, h);
    if (x1 <= x0 or y1 <= y0) return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

/// The particles: dots of `size` wave points, white on a dark surface and
/// near-black on a light one.
fn particles(c: *ui.Context, r: *const wave.Run, f: model.Front) void {
    var all: [dots.most]dots.Particle = undefined;
    const n = dots.makeParticles(r.style, &all);
    const ink: ui.Color = if (r.light) .{ .r = 0.05, .g = 0.05, .b = 0.05 } else .white;
    const k = r.k;
    for (all[0..n], 0..) |p, i| {
        const spot = dots.particleAt(p, f, r.src, r.style);
        if (spot.a <= 0.002) continue;
        const at = r.toWindow(spot.x, spot.y, c.size.w, c.size.h);
        const d: f32 = @as(f32, @floatCast(p.size)) * k;
        c.keyed(i);
        _ = c.leaf(.{
            .absolute = true,
            .offset = .{ .x = at.x - d / 2, .y = at.y - d / 2 },
            .width = .{ .px = d },
            .height = .{ .px = d },
            .radius = d / 2,
            .background = ink.alpha(@floatCast(@min(spot.a, 0.999))),
        }, .none, null);
    }
}
