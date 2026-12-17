//! The band of a page turn as pictures: its colour and how much it hides of
//! the page, with the veil and the dusk, worked out on a coarse grid (a
//! texel every `along_cell` points along the travel and `across_cell`
//! across) and drawn stretched, the renderers' bilinear sampling filling
//! in between. Everything in it is smooth at that scale, so the pictures
//! show what the band's shader (glimm's, as the liquid-glass kit runs it)
//! shows at every pixel, within two levels, worked out at one point in 64.
//!
//! The pages are cut on a straight line, and either side of it the veil
//! fades towards the other page's background: two pictures, one each
//! side of the cut, each clipped to its side.
//!
//! Ported from the liquid-glass kit (MIT, Bilal Abdullah Gürşen), its band
//! (glass-sweep.ts, FRAGMENT), which is glimm's (glimm.dev, MIT, Noman
//! Ijaz): the same numbers, a palette band from a side, without the kit's
//! own four-colour wake, edge colour and ring.
const std = @import("std");
const ui = @import("myzig").ui;
const m = @import("sweep_math.zig");
const time = @import("sweep_time.zig");

const V = m.V;
const s = m.s;

/// Points between texels along the travel and across it.
pub const along_cell: f32 = 4;
pub const across_cell: f32 = 16;

/// The band at one moment, in the numbers the shader took.
pub const Field = struct {
    progress: f32,
    alpha: f32,
    clock: f32,
    tint: f32,
    center: f32,
    curve: f32,
    tight: f32,
    at: f32,
    swell: f32,
    dusk: f32,
    origin: [2]f32,
    from: time.Side,
    pal_a: [3]f32,
    pal_b: [3]f32,
    pal_d: [3]f32,
    zone: f32,
    old_bg: [3]f32,
    new_bg: [3]f32,
    /// The window, in points.
    w: f32,
    h: f32,

    /// What the band does at points `px`, `py` (the window's): its
    /// premultiplied color, how much of the page it hides, and the old
    /// page's share there (1 ahead of the band, 0 behind).
    pub fn eval(f: *const Field, px: V, py: V) struct { c: [3]V, a: V, old: V } {
        const sideways = f.from == .left or f.from == .right;
        const sx = px / s(f.w);
        const sy = py / s(f.h);
        const uvy = s(1) - sy;
        var across = sx;
        var axis = sy;
        var unit = f.h;
        var shape = f.h / f.w;
        if (sideways) {
            across = sy;
            axis = sx;
            unit = f.w;
            shape = f.w / f.h;
        }
        if (f.from == .bottom or f.from == .right) axis = s(1) - axis;
        const c0 = (across - s(f.center)) / s(0.5);
        const cc = m.clamp(c0, -1, 1);
        const lag = s(f.curve) * cc * cc;
        const ahead = axis - s(f.at) + lag;
        const bend = s(2 * f.curve) * cc / s(0.5) * (s(1) - m.smoothstep(1, 1.5, @abs(c0))) * s(shape);
        const d = ahead / @sqrt(s(1) + bend * bend);

        var old: V = s(1);
        if (f.zone > 0) {
            const v = m.clamp((ahead * s(unit) + s(f.zone)) / s(2 * f.zone), 0, 1);
            old = v * v * (s(3) - s(2) * v);
        }
        const band = m.exp(-d * d * s(f.tight));
        const slope = s(-2 * f.tight) * d * band;
        const behind = @max(-d, s(0));
        const trail = m.smoothstep(0, 0.08, behind) * (s(1) - m.smoothstep(0.12, 0.65, behind)) * s(0.10);
        const halo = m.exp(d * d * s(-2.5)) * s(0.2 * f.progress * (1 - f.progress));
        const intensity = m.clamp(@max(band, trail) + halo * (s(1) - band), 0, 1);
        const entry = 0.2 + 0.8 * (4 * f.progress * (1 - f.progress));
        const body = intensity * s(f.alpha * entry);

        // n = normalize(0, -slope 0.18, 1).
        const ny0 = -slope * s(0.18);
        const nz = s(1) / @sqrt(ny0 * ny0 + s(1));
        const ny = ny0 * nz;
        const ripple = m.sin(across * s(12) + uvy * s(3) + s(f.clock * 0.4)) * s(0.015);
        const t = ny * s(0.08) + uvy * s(0.9) + across * s(0.16) + ripple + s(f.tint);
        const spread = 0.5 + 0.5 * 0.84432792550201;
        const fr = s(1) - m.clamp(nz, 0, 1);
        const fresnel = fr * fr * fr;
        const x1 = m.clamp(ny * s(0.260131) + nz * s(0.951278), 0, 1);
        const x2 = x1 * x1;
        const x4 = x2 * x2;
        const x8 = x4 * x4;
        const x16 = x8 * x8;
        const spec = x16 * x16 * x16 * x16 * x16;
        const high = band * s(f.alpha * entry * f.swell);
        var a = @min(body + (fresnel * s(0.4) + spec * s(0.9)) * high, s(1));
        // Where the band adds less than a thousandth: the page as it is.
        const plain = body < s(0.001);
        if (f.dusk > 0) {
            const ox = px - s(f.origin[0]);
            const oy = py - s(f.origin[1]);
            const near = m.exp(-@sqrt(ox * ox + oy * oy) / s(0.45 * @min(f.w, f.h)));
            a = a + (s(1) - a) * s(f.dusk) * (s(1) - near);
        }
        var c: [3]V = undefined;
        inline for (0..3) |i| {
            const col = s(f.pal_a[i]) + s(f.pal_b[i]) * (m.cosTurns(s(0.5) * t + s(f.pal_d[i])) * s(spread));
            const emit = (col * fresnel * s(0.55) + spec * s(1.1)) * high;
            c[i] = col * body + emit;
            if (f.dusk <= 0) c[i] = @select(f32, plain, s(0), c[i]);
        }
        if (f.dusk <= 0) a = @select(f32, plain, s(0), a);
        return .{ .c = c, .a = a, .old = old };
    }
};

/// Which page a picture lies over: the band over the old page and the new,
/// as while the page leans in, or one side of the cut.
pub const Part = enum { all, new, old };

/// A picture of the band: its corner at `x0`, `y0` and its size `bw` ×
/// `bh` (the window's points), worked out where it shows, within `x_lo`
/// to `x_hi` and `y_lo` to `y_hi`; elsewhere clear.
pub const Picture = struct {
    field: *const Field,
    part: Part,
    x0: f32,
    y0: f32,
    bw: f32,
    bh: f32,
    x_lo: f32,
    x_hi: f32,
    y_lo: f32,
    y_hi: f32,

    /// The texels (index from, to) whose centers lie within a texel of
    /// `lo` to `hi`, of `n` from `start`, `cell` apart.
    fn span(start: f32, cell: f32, lo: f32, hi: f32, n: usize) [2]usize {
        const nf: f32 = @floatFromInt(n);
        const a = std.math.clamp(@floor((lo - start) / cell - 1.5), 0, nf);
        const b = std.math.clamp(@ceil((hi - start) / cell + 0.5), a, nf);
        return .{ @intFromFloat(a), @intFromFloat(b) };
    }

    pub fn render(p: Picture, gpa: std.mem.Allocator, out: []u8, w: usize, h: usize, base: ui.Transform) !void {
        _ = gpa;
        _ = base;
        const f = p.field;
        const iota: V = std.simd.iota(f32, m.n);
        const cx = p.bw / @as(f32, @floatFromInt(w));
        const cy = p.bh / @as(f32, @floatFromInt(h));
        const cols = span(p.x0, cx, p.x_lo, p.x_hi, w);
        const rows = span(p.y0, cy, p.y_lo, p.y_hi, h);
        for (rows[0]..rows[1]) |j| {
            const py = s(p.y0 + (@as(f32, @floatFromInt(j)) + 0.5) * cy);
            var i: usize = cols[0];
            while (i < cols[1]) : (i += m.n) {
                const px = s(p.x0) + (s(@floatFromInt(i)) + iota + s(0.5)) * s(cx);
                const e = f.eval(px, py);
                var c = e.c;
                var a = e.a;
                switch (p.part) {
                    .all => {},
                    // Behind the cut the new page fades towards the old
                    // one's background, ahead of it the old towards the new.
                    .new => {
                        inline for (0..3) |k| c[k] += s(f.old_bg[k]) * e.old * (s(1) - a);
                        a = s(1) - (s(1) - e.old) * (s(1) - a);
                    },
                    .old => {
                        inline for (0..3) |k| c[k] += s(f.new_bg[k]) * (s(1) - e.old) * (s(1) - a);
                        a = s(1) - e.old * (s(1) - a);
                    },
                }
                const bq: [m.n]f32 = c[2];
                const gq: [m.n]f32 = c[1];
                const rq: [m.n]f32 = c[0];
                const aq: [m.n]f32 = a;
                for (0..@min(m.n, cols[1] - i)) |l| {
                    const o = out[4 * (j * w + i + l) ..][0..4];
                    o.* = .{ byte(bq[l]), byte(gq[l]), byte(rq[l]), byte(aq[l]) };
                }
            }
        }
    }
};

fn byte(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255));
}
