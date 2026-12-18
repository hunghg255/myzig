//! wave_model — the timeline of the wave a `Sweep` turns a page behind:
//! where its front, its colour, its edges and its particles are at each
//! moment, a pure function of one progress number.
//!
//! Not ours: Distortion Waves 0.1.0 by Jakub Antalik (libraries.dev/waves),
//! github.com/Jakubantalik/Libraries.dev, packages/distortion-waves/src/model.ts,
//! as the liquid-glass kit carries it (glass-wave-model.ts, as of 10 December
//! 2026, 2ac798e: the look for a light surface), ported line for line from
//! TypeScript to Zig. Numbers are f64, as JavaScript's are. The particles
//! and the colour are in `wave_dots.zig`.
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

pub const WaveType = enum { vertical, horizontal, center };
pub const RGB = [3]f64;

/// Up to nine colours, and the fringes ahead of the front and behind it.
pub const Palette = struct {
    colors: []const RGB,
    /// The fringe riding ahead of the front.
    ahead: RGB,
    /// The fringe trailing behind it.
    behind: RGB,
};

pub const PaletteName = enum { colorful, green, ocean, sunset, mono };

pub const palettes = struct {
    pub const colorful: Palette = .{
        .colors = &.{ .{ 255, 201, 21 }, .{ 126, 196, 255 }, .{ 180, 40, 230 }, .{ 235, 100, 160 }, .{ 255, 176, 122 }, .{ 154, 160, 255 }, .{ 127, 217, 238 } },
        .ahead = .{ 255, 122, 182 },
        .behind = .{ 90, 190, 255 },
    };
    pub const green: Palette = .{
        .colors = &.{ .{ 53, 186, 0 }, .{ 140, 235, 90 }, .{ 0, 196, 110 }, .{ 190, 250, 130 }, .{ 40, 160, 60 }, .{ 110, 225, 160 }, .{ 90, 210, 40 } },
        .ahead = .{ 196, 255, 120 },
        .behind = .{ 0, 150, 70 },
    };
    pub const ocean: Palette = .{
        .colors = &.{ .{ 40, 120, 255 }, .{ 90, 200, 255 }, .{ 20, 80, 200 }, .{ 120, 230, 240 }, .{ 60, 150, 255 }, .{ 150, 180, 255 }, .{ 0, 180, 220 } },
        .ahead = .{ 150, 230, 255 },
        .behind = .{ 30, 70, 220 },
    };
    pub const sunset: Palette = .{
        .colors = &.{ .{ 255, 140, 60 }, .{ 255, 90, 120 }, .{ 255, 200, 80 }, .{ 240, 70, 90 }, .{ 255, 170, 120 }, .{ 220, 90, 200 }, .{ 255, 120, 80 } },
        .ahead = .{ 255, 220, 120 },
        .behind = .{ 200, 60, 160 },
    };
    pub const mono: Palette = .{
        .colors = &.{ .{ 240, 240, 245 }, .{ 200, 205, 215 }, .{ 255, 255, 255 }, .{ 170, 175, 190 }, .{ 225, 228, 235 }, .{ 190, 195, 205 }, .{ 245, 245, 250 } },
        .ahead = .{ 255, 255, 255 },
        .behind = .{ 160, 165, 180 },
    };
};

/// The palettes on a light surface: the same hues less their pale tints.
pub const light_palettes = struct {
    pub const colorful: Palette = .{
        .colors = &.{ .{ 255, 186, 0 }, .{ 70, 160, 255 }, .{ 180, 40, 230 }, .{ 235, 90, 150 }, .{ 255, 140, 80 }, .{ 120, 110, 255 }, .{ 40, 190, 220 } },
        .ahead = .{ 235, 90, 150 },
        .behind = .{ 70, 160, 255 },
    };
    pub const green: Palette = .{
        .colors = &.{ .{ 53, 186, 0 }, .{ 40, 160, 60 }, .{ 0, 196, 110 }, .{ 90, 210, 40 }, .{ 0, 150, 70 }, .{ 60, 200, 120 }, .{ 70, 180, 20 } },
        .ahead = .{ 53, 186, 0 },
        .behind = .{ 0, 150, 70 },
    };
    pub const ocean: Palette = .{
        .colors = &.{ .{ 40, 120, 255 }, .{ 20, 80, 200 }, .{ 60, 150, 255 }, .{ 0, 140, 220 }, .{ 30, 70, 220 }, .{ 90, 130, 255 }, .{ 0, 160, 230 } },
        .ahead = .{ 60, 150, 255 },
        .behind = .{ 30, 70, 220 },
    };
    pub const sunset: Palette = .{
        .colors = &.{ .{ 255, 140, 60 }, .{ 255, 90, 120 }, .{ 240, 150, 40 }, .{ 240, 70, 90 }, .{ 255, 120, 80 }, .{ 220, 90, 200 }, .{ 235, 100, 60 } },
        .ahead = .{ 255, 140, 60 },
        .behind = .{ 200, 60, 160 },
    };
    pub const mono: Palette = .{
        .colors = &.{ .{ 150, 154, 162 }, .{ 120, 124, 134 }, .{ 175, 178, 186 }, .{ 105, 109, 118 }, .{ 140, 144, 152 }, .{ 165, 168, 176 }, .{ 128, 132, 140 } },
        .ahead = .{ 175, 178, 186 },
        .behind = .{ 100, 104, 112 },
    };
};

pub fn mix(a: RGB, b: RGB, t: f64) RGB {
    return .{ a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t };
}

/// One colour, lighter ahead of the front and deeper behind it
/// (DistortionWavePalette.single). Comptime: the palette is a slice.
pub fn singlePalette(comptime c: RGB) Palette {
    const colors = [_]RGB{ c, mix(c, .{ 255, 255, 255 }, 0.25), c, mix(c, .{ 0, 0, 0 }, 0.15) };
    return .{ .colors = &colors, .ahead = mix(c, .{ 255, 255, 255 }, 0.45), .behind = mix(c, .{ 0, 0, 0 }, 0.3) };
}

/// One colour for a light surface: no pale tint ahead of the front.
pub fn lightSinglePalette(comptime c: RGB) Palette {
    const colors = [_]RGB{ c, mix(c, .{ 255, 255, 255 }, 0.1), c, mix(c, .{ 0, 0, 0 }, 0.15) };
    return .{ .colors = &colors, .ahead = c, .behind = mix(c, .{ 0, 0, 0 }, 0.3) };
}

/// A palette's light-surface version: a built-in palette's own light
/// one; any other palette as it is.
pub fn lightPalette(p: *const Palette) *const Palette {
    inline for (@typeInfo(PaletteName).@"enum".field_names) |name| {
        if (p == &@field(palettes, name)) return &@field(light_palettes, name);
    }
    return p;
}

/// How the wave changes on a light surface: its colour 40% fainter, the
/// lens's blur about a third, its trail behind the front half as long.
pub const LIGHT = struct {
    pub const colour = 0.6;
    pub const blur = 0.35;
    pub const trail = 0.5;
};

/// The style for a light surface (see `LIGHT`), with its palette's light
/// version.
pub fn lightStyle(s: WaveStyle) WaveStyle {
    var o = s;
    o.strength *= LIGHT.colour;
    o.rimStrength *= LIGHT.colour;
    o.hairlineOpacity *= LIGHT.colour;
    o.gatherGlow *= LIGHT.colour;
    o.blur *= LIGHT.blur;
    o.blurBehind *= LIGHT.trail;
    if (s.palette == &palettes.mono or s.palette == &light_palettes.mono) o.hairlineOpacity = 0;
    o.palette = lightPalette(s.palette);
    return o;
}

pub fn hexToRgb(hex: u24) RGB {
    return .{ @floatFromInt((hex >> 16) & 255), @floatFromInt((hex >> 8) & 255), @floatFromInt(hex & 255) };
}

/// The wave's numbers, the kit's names (lengths in points, times in seconds).
pub const WaveStyle = struct {
    type: WaveType,
    // Timing
    anticipation: f64,
    travel: f64,
    launchGap: f64,
    linger: f64,
    rimFade: f64,
    returnSpeed: f64,
    /// The front's travel curve, as CSS cubic-bezier(); null is (0.22, 1, 0.36, 1).
    ease: ?[4]f64 = null,
    // Gravity
    pull: f64,
    inhale: f64,
    gatherGlow: f64,
    gatherDots: f64,
    // Swell
    amplitude: f64,
    lensWidth: f64,
    aberration: f64,
    swell: f64,
    // Progressive blur
    blur: f64,
    blurAhead: f64,
    blurBehind: f64,
    // Colour on the front
    lead: f64,
    tail: f64,
    strength: f64,
    // Colour on the edges
    rimWidth: f64,
    rimUnevenness: f64,
    rimStrength: f64,
    rimSoftness: f64,
    cornerRadius: f64,
    rimPulse: f64,
    hairlineWidth: f64,
    hairlineOpacity: f64,
    hairlineWhite: f64,
    hairlineLinger: f64,
    hairlineFade: f64,
    // Touch
    orientation: f64,
    // Particles
    particleCount: f64,
    particleSize: f64,
    particleReach: f64,
    particleFlight: f64,
    particleGap: f64,
    particleLife: f64,
    particleSpread: f64,
    // Colour
    palette: *const Palette,
};

/// The tuned defaults for a type, as DistortionWaveStyle(type:).
pub fn defaultStyle(t: WaveType) WaveStyle {
    var base: WaveStyle = .{
        .type = t,
        .anticipation = 0.5,
        .travel = 2.28,
        .launchGap = 0,
        .linger = -0.35,
        .rimFade = 3.03,
        .returnSpeed = 1.45,
        .pull = 24,
        .inhale = 56,
        .gatherGlow = 0.33,
        .gatherDots = 1,
        .amplitude = 34,
        .lensWidth = 150,
        .aberration = 0.78,
        .swell = 22,
        .blur = 18,
        .blurAhead = 90,
        .blurBehind = 240,
        .lead = 130,
        .tail = 300,
        .strength = 0.92,
        .rimWidth = 14,
        .rimUnevenness = 1,
        .rimStrength = 0.82,
        .rimSoftness = 343,
        .cornerRadius = 62,
        .rimPulse = 0.6,
        .hairlineWidth = 1.5,
        .hairlineOpacity = 0.9,
        .hairlineWhite = 0.95,
        .hairlineLinger = 0.47,
        .hairlineFade = 3,
        .orientation = 0.5,
        .particleCount = 64,
        .particleSize = 1.8,
        .particleReach = 150,
        .particleFlight = 30,
        .particleGap = 24,
        .particleLife = 2.19,
        .particleSpread = 1,
        .palette = &palettes.colorful,
    };
    if (t != .center) return base;
    base.anticipation = 0.25;
    base.travel = 3.43;
    base.rimFade = 2.51;
    base.hairlineLinger = 0.96;
    base.strength = 0.6;
    base.rimStrength = 0.6;
    base.aberration = 0;
    base.gatherGlow = 0;
    base.gatherDots = 0;
    base.particleCount = 89;
    base.particleLife = 3.93;
    base.particleSpread = 0.64;
    base.palette = &palettes.green;
    base.cornerRadius = 48;
    base.pull = 14.4;
    base.inhale = 33.6;
    base.amplitude = 20.4;
    base.lensWidth = 90;
    base.swell = 13.2;
    base.blur = 10.8;
    base.blurAhead = 54;
    base.blurBehind = 144;
    base.lead = 78;
    base.tail = 180;
    base.rimSoftness = 205.8;
    base.particleReach = 90;
    base.particleFlight = 18;
    base.particleGap = 11;
    return base;
}

/// Seconds for the whole of it, by when the swell has settled, the edges
/// have cleared and the last dot has faded.
pub fn duration(s: WaveStyle) f64 {
    return s.anticipation + @max(@max(s.travel * 0.6, s.linger + s.rimFade), @max(s.linger + s.hairlineLinger + s.hairlineFade, s.particleLife));
}

/// CSS cubic-bezier(), solved by halving as the Swift easing does.
pub fn bezierEase(x1: f64, y1: f64, x2: f64, y2: f64, x: f64) f64 {
    const b = struct {
        fn f(s: f64, a: f64, c: f64) f64 {
            const r = 1 - s;
            return 3 * r * r * s * a + 3 * r * s * s * c + s * s * s;
        }
    }.f;
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    var lo: f64 = 0;
    var hi: f64 = 1;
    for (0..24) |_| {
        const s = (lo + hi) / 2;
        if (b(s, x1, x2) < x) lo = s else hi = s;
    }
    return b((lo + hi) / 2, y1, y2);
}

/// The front's travel curve: the style's own, or the default.
fn frontEasing(s: WaveStyle, x: f64) f64 {
    const e = s.ease orelse return bezierEase(0.22, 1, 0.36, 1, x);
    return bezierEase(std.math.clamp(e[0], 0, 1), e[1], std.math.clamp(e[2], 0, 1), e[3], x);
}

fn rimEasing(x: f64) f64 {
    return bezierEase(0.42, 0, 0.58, 1, x);
}

pub fn smooth(a: f64, b: f64, x: f64) f64 {
    const t = @min(@max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
}

pub const Rect = struct { x: f64, y: f64, w: f64, h: f64 };
pub const Point = struct { x: f64, y: f64 };

/// Where the wave is (WaveFront).
pub const Front = struct {
    ox: f64 = 0,
    oy: f64 = 0,
    tilt: f64 = 0,
    spine: f64 = 0,
    radius: f64 = 0,
    moved: f64 = 0,
    squash: f64 = 1,
    time: f64 = 0,
    energy: f64 = 0,
    swell: f64 = 0,
    width: f64 = 0,
    height: f64 = 0,
    gravity: f64 = 0,
    glow: f64 = 0,
    clearRadius: f64 = 0,
    hairClearRadius: f64 = 0,
    rim: f64 = 0,
    sparkle: f64 = 0,
    flying: f64 = 0,
    launched: bool = false,
    hasCleared: bool = false,
    ring: bool = false,
    sideways: bool = false,
    hold: f64 = 0,
};

pub const COVER_ZONE = 60.0;
const ARC_SQUASH = 1.4;
const RELEASE = 0.22;
const GATHERED_GLOW = 0.5;
const OVERSHOOT = 100.0;
const MAX_TILT = 0.45;
const SETTLE_START = 0.2;
const SETTLE_END = 0.55;

/// Where the wave is at `progress`, 0–1 of its duration (WaveFront.init).
pub fn waveFront(progress: f64, source: Rect, width: f64, height: f64, style: WaveStyle, focus: ?Point) Front {
    const dur = duration(style);
    const t = @min(@max(progress, 0), 1) * dur;
    const sinceLaunch = t - style.anticipation;
    const gathered = smooth(0, @max(style.anticipation, 0.001), t);
    const x = @min(@max(sinceLaunch / style.travel, 0), 1);
    const moved = frontEasing(style, x);

    const ring = style.type == .center;
    const sideways = style.type == .horizontal;
    const fullSquash: f64 = if (ring) 1 else ARC_SQUASH;
    const midX = source.x + source.w / 2;
    const midY = source.y + source.h / 2;
    const startRadius = @min(source.w, source.h) / 2;
    const length = if (sideways) source.h else source.w;
    const startSpine = if (ring) 0 else @max(0, length / 2 - startRadius);
    const turned: f64 = if (sideways) std.math.pi / 2.0 else 0;
    const ax = @cos(turned);
    const ay = @sin(turned);

    var lean: f64 = 0;
    if (!ring) if (focus) |fc| {
        const off = if (sideways) fc.y - midY else fc.x - midX;
        lean = @min(@max(off / @max(length / 2, 1), -1), 1);
    };
    const fullShift = ((lean * length) / 2) * style.orientation;
    const fullLean = lean * style.orientation * MAX_TILT;
    const fullTilt = turned + fullLean;
    const opening = smooth(0, 0.45, moved);

    const cs = @cos(fullTilt);
    const sn = @sin(fullTilt);
    var reach: f64 = 0;
    // The four corners of the area.
    for (0..4) |i| {
        const dx = (if (i & 1 != 0) width else 0) - midX - fullShift * ax;
        const dy = (if (i & 2 != 0) height else 0) - midY - fullShift * ay;
        reach = @max(reach, std.math.hypot((cs * dx + sn * dy) * fullSquash, -sn * dx + cs * dy));
    }
    const crossed = reach + (style.swell + COVER_ZONE) * fullSquash;
    const settling = 1 - smooth(SETTLE_START, SETTLE_END, x);
    const launchRadius = startRadius + @max(style.launchGap, 0);
    const radius = if (sinceLaunch < 0) launchRadius + style.inhale * (1 - gathered) else launchRadius + (crossed + OVERSHOOT - launchRadius) * moved;
    const gatheredGlow = @min(GATHERED_GLOW * @max(style.gatherGlow, 0), 1);
    const clearStart = startRadius - style.rimSoftness;
    const clearEnd = reach + (style.rimSoftness + style.swell) * fullSquash;
    var f: Front = .{};
    // The lean toward the press is in place as the front leaves the source.
    const facing = smooth(0, 0.1, moved);
    f.ox = midX + fullShift * facing * ax;
    f.oy = midY + fullShift * facing * ay;
    f.tilt = turned + fullLean * facing;
    f.spine = startSpine * (1 - opening);
    f.radius = radius;
    f.moved = moved;
    f.squash = 1 + (fullSquash - 1) * smooth(0, 0.5, moved);
    f.time = t;
    f.energy = smooth(0, 0.05, x) * settling;
    f.swell = style.swell * smooth(0, 0.3, moved);
    f.width = width;
    f.height = height;
    f.gravity = style.pull * gathered * (1 - smooth(0, RELEASE, sinceLaunch));
    f.glow = if (sinceLaunch < 0) gatheredGlow * gathered else (gatheredGlow + (1 - gatheredGlow) * smooth(0, 0.07, x)) * settling;
    f.clearRadius = clearStart + (clearEnd - clearStart) * rimEasing((sinceLaunch - style.linger) / @max(style.rimFade, 0.01));
    f.hairClearRadius = clearStart + (clearEnd - clearStart) * rimEasing((sinceLaunch - style.linger - style.hairlineLinger) / @max(style.hairlineFade, 0.01));
    f.rim = style.rimStrength * smooth(0, 0.1, x) * (1 - smooth(0.9, 1, t / dur));
    f.sparkle = smooth(0, @max(style.anticipation, 0.001) * 0.35, t);
    f.flying = @max(sinceLaunch, 0);
    f.launched = sinceLaunch > 0;
    f.hasCleared = radius > crossed;
    f.ring = ring;
    f.sideways = sideways;
    f.hold = if (ring) startRadius else 0;
    return f;
}

/// The lumps on the edges (WaveRim.lumps).
pub const LUMPS = 7;

pub fn lumpHash(i: f64, a: f64, b: f64) f64 {
    const v = @sin(i * a + b) * 43758.5453;
    return v - @floor(v);
}

/// Centre, length and depth of each lump at `time`.
pub fn rimLumps(time: f64, width: f64, height: f64, cornerRadius: f64, pulse: f64) [LUMPS][3]f64 {
    const ex = @max(width / 2 - cornerRadius, 0);
    const ey = @max(height / 2 - cornerRadius, 0);
    const perimeter = 4 * (ex + ey + 0.5 * std.math.pi * cornerRadius);
    var out: [LUMPS][3]f64 = undefined;
    for (0..LUMPS) |k| {
        const i: f64 = @floatFromInt(k);
        const a = lumpHash(i, 12.9898, 1.3);
        const b = lumpHash(i, 78.233, 4.1);
        const c = lumpHash(i, 39.425, 2.7);
        const centre = (perimeter * (i + 0.35 * a)) / LUMPS + time * (-22 + 44 * b) * (1 + 2 * pulse);
        const len = (perimeter / LUMPS) * (0.2 + 0.25 * c);
        const breath = (0.25 + 0.3 * pulse) * @sin(time * (1.1 + 1.2 * a) * (1 + pulse) + i * 2.4);
        out[k] = .{ centre, len, (0.2 + 2.6 * b) * (1 + breath) };
    }
    return out;
}

test {
    _ = @import("wave_dots.zig");
}
