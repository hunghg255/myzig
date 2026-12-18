//! wave_dots — the particles of the wave a `Sweep` turns a page behind,
//! and its colours in OKLab: the rest of Distortion Waves' timeline
//! (`wave_model.zig` has the front).
//!
//! Not ours: Distortion Waves 0.1.0 by Jakub Antalik (libraries.dev/waves),
//! packages/distortion-waves/src/model.ts, as the liquid-glass kit carries
//! it (glass-wave-model.ts), ported line for line from TypeScript to Zig.
//!
//! MIT License. Copyright (c) 2026 Jakub Antalik.
//! Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
//! associated documentation files (the "Software"), to deal in the Software without restriction,
//! including without limitation the rights to use, copy, modify, merge, publish, distribute,
//! sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
//! furnished to do so, subject to the following conditions: The above copyright notice and this
//! permission notice shall be included in all copies or substantial portions of the Software.
//! THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT
//! NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
//! NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
//! DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//! OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
const std = @import("std");
const model = @import("wave_model.zig");

const Front = model.Front;
const Rect = model.Rect;
const WaveStyle = model.WaveStyle;
const smooth = model.smooth;
const RGB = model.RGB;

const FAN = 0.22;
const BOW = 0.3;

fn pHash(i: f64, n: f64, salt: f64) f64 {
    const v = @sin(i * 12.9898 + n * 78.233 + salt * 37.719) * 43758.5453;
    return v - @floor(v);
}

pub const Particle = struct {
    index: f64,
    column: f64,
    heading: f64,
    pace: f64,
    drift: f64,
    sway: f64,
    swayRate: f64,
    twinkleRate: f64,
    phase: f64,
    life: f64,
    size: f64,
    brightness: f64,
    hop: f64,
    hopOffset: f64,
};

/// The most particles a style may have.
pub const most = 128;

/// The style's particles, into `out` (at most `most`): how many.
pub fn makeParticles(style: WaveStyle, out: []Particle) usize {
    const count: usize = @intFromFloat(@min(@max(@round(style.particleCount), 0), @as(f64, @floatFromInt(out.len))));
    for (0..count) |k| {
        const i: f64 = @floatFromInt(k + 1);
        const scatter = struct {
            fn f(ii: f64, step: f64) f64 {
                return @mod(ii * step, 1);
            }
        }.f;
        const small = scatter(i, 0.5497004779);
        out[k] = .{
            .index = i,
            .column = (scatter(i, 0.7548776662) * 2 - 1) * 0.92,
            .heading = scatter(i, 0.7548776662) * 2 * std.math.pi,
            .pace = 0.35 + 0.72 * @sqrt(scatter(i, 0.8191725134)),
            .drift = 15 + 50 * scatter(i, 0.6710436067),
            .sway = 3 + 11 * scatter(i, 0.4142135624),
            .swayRate = 2.5 + 3.5 * scatter(i, 0.7320508076),
            .twinkleRate = 8 + 12 * scatter(i, 0.2360679775),
            .phase = scatter(i, 0.6180339887) * 2 * std.math.pi,
            .life = style.particleLife * (0.4 + 0.6 * scatter(i, 0.6457513111)),
            .size = style.particleSize * (0.55 + 0.45 * small * small),
            .brightness = 0.3 + 0.7 * scatter(i, 0.6055512755),
            .hop = 0.16 + 0.14 * scatter(i, 0.1231056256),
            .hopOffset = scatter(i, 0.472135955),
        };
    }
    return count;
}

/// A particle's place and opacity.
pub const Spot = struct { x: f64, y: f64, a: f64 };

/// A particle's place and opacity at this point of the wave.
pub fn particleAt(p: Particle, front: Front, source: Rect, style: WaveStyle) Spot {
    const twinkle = 0.5 + 0.5 * @sin(front.time * p.twinkleRate + p.phase);
    const glint = p.brightness * (0.7 + 0.3 * twinkle);
    const spread = @min(@max(style.particleSpread, 0), 1);
    const midX = source.x + source.w / 2;
    const midY = source.y + source.h / 2;
    if (!front.launched) {
        const hops = front.time / p.hop + p.hopOffset;
        const count = @floor(hops);
        const along = hops - count;
        const hopping = smooth(0, 0.25, along) * (1 - smooth(0.55, 1, along));
        const ending = 1 - smooth(style.anticipation * 0.75, style.anticipation, front.time);
        const a = front.sparkle * hopping * ending * glint * style.gatherDots;
        if (front.ring) {
            const angle = pHash(p.index, count, 1) * 2 * std.math.pi;
            const nearest = @min(source.w, source.h) / 2 + style.particleGap + style.particleFlight;
            const away = nearest + @max(style.particleReach - nearest, 0) * pHash(p.index, count, 2);
            const d = away - style.particleFlight * along * along;
            return .{ .x = midX + @cos(angle) * d, .y = midY + @sin(angle) * d, .a = a };
        }
        const half = (if (front.sideways) source.h else source.w) / 2;
        const face = (if (front.sideways) source.w else source.h) / 2;
        const x = (pHash(p.index, count, 1) * 2 - 1) * (half + 24);
        const nearest = style.particleGap + style.particleFlight;
        const away = nearest + @max(style.particleReach - nearest, 0) * pHash(p.index, count, 2);
        const corner = @min(source.w, source.h) / 2;
        // From `far` off the source's face to the face itself.
        const far = face + away;
        const landing = @min(@max(x, -half + corner), half - corner);
        const startX = if (front.sideways) midX + far else midX + x;
        const startY = if (front.sideways) midY + x else midY - far;
        const dx = (if (front.sideways) midX + face else midX + landing) - startX;
        const dy = (if (front.sideways) midY + landing else midY - face) - startY;
        const len = @max(std.math.hypot(dx, dy), 1);
        const travelled = style.particleFlight * along * along;
        return .{ .x = startX + (dx / len) * travelled, .y = startY + (dy / len) * travelled, .a = a };
    }
    const burning = 1 - smooth(p.life * 0.55, p.life, front.flying);
    const a = burning * glint;
    const swaying = p.sway * @sin(p.swayRate * front.flying + p.phase) * @min(front.flying / 0.25, 1);
    if (front.ring) {
        const edge = @min(source.w, source.h) / 2;
        const d = edge + ((front.radius - edge) * p.pace + p.drift * front.flying) * spread;
        const dx = @cos(p.heading);
        const dy = @sin(p.heading);
        return .{ .x = front.ox + dx * d - dy * swaying, .y = front.oy + dy * d + dx * swaying, .a = a };
    }
    const start = @min(source.w, source.h) / 2;
    const widening = 1 + FAN * front.moved * p.pace * spread;
    const xx = ((p.column * (if (front.sideways) source.h else source.w)) / 2) * widening + swaying;
    const h = (start + (front.radius - start) * p.pace * spread) * (1 - BOW * p.column * p.column) + p.drift * front.flying * spread;
    const cs = @cos(front.tilt);
    const sn = @sin(front.tilt);
    return .{ .x = front.ox + cs * xx + sn * h, .y = front.oy + sn * xx - cs * h, .a = a };
}

/// sRGB 0–255 to OKLab.
pub fn oklab(c: RGB) [3]f64 {
    const lin = struct {
        fn f(v: f64) f64 {
            const x = v / 255;
            return if (x <= 0.04045) x / 12.92 else std.math.pow(f64, (x + 0.055) / 1.055, 2.4);
        }
    }.f;
    const r = lin(c[0]);
    const g = lin(c[1]);
    const b = lin(c[2]);
    const l = std.math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = std.math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = std.math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return .{ 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s };
}
