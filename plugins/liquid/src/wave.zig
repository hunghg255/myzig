//! The wave a `Sweep` turns a page behind: Jakub Antalik's Distortion
//! Waves (libraries.dev/waves, MIT), as the liquid-glass kit draws it
//! (`turnBehindWave` in its glass-sweep.ts). A front that bends and blurs
//! the page as it passes (`wave_lens.zsl`), colour on the front and left
//! on the edges of the window (`wave_paint.zsl`), and particles thrown out
//! ahead of it, all a pure function of one progress number
//! (`wave_model.zig`, `wave_dots.zig`).
//!
//! The wave has a screen of its own, the kit's: the window shrunk so that
//! it has the area of the phone it was tuned on (393 × 852 points), and
//! mirrored for a wave from the top or the right (his goes up from the
//! bottom or across from the left). A ring leaves from what was pressed.
//!
//! The palette is written into the colour's shader (`paint`): one shader
//! for each palette an app uses, compiled with it.
const std = @import("std");
const ui = @import("myzig").ui;
const model = @import("wave_model.zig");
const dots = @import("wave_dots.zig");
const time = @import("sweep_time.zig");
const wave_cpu = @import("wave_cpu.zig");
const cpu_paint = @import("wave_cpu_paint.zig");

pub const Style = model.WaveStyle;
pub const Type = model.WaveType;
pub const Palette = model.Palette;

pub const lens_zsl = ui.shader.compileWith("liquid.wave.lens", @embedFile("wave_lens.zsl"), .{ .over = true });
/// The lens: compiled for the GPUs, written out for the CPU (`wave_cpu.zig`).
pub const lens = wave_cpu.with(&lens_zsl, wave_cpu.lens, true, 1);

/// The colour's shader for palette `p`: `pal(i)`, `pal_count`,
/// `ahead_lab()`, `behind_lab()` and `rim_thickness(s, P)` written out
/// before `wave_paint.zsl`; for the CPU, written out by hand
/// (`wave_cpu_paint.zig`).
pub fn paint(comptime p: Palette) *const ui.shader.Shader {
    return &Paint(p).shader;
}

fn Paint(comptime p: Palette) type {
    return struct {
        const src = prefix(p) ++ @embedFile("wave_paint.zsl");
        const name = blk: {
            @setEvalBranchQuota(1_000_000);
            break :blk std.fmt.comptimePrint("liquid.wave.paint.{x}", .{std.hash.Wyhash.hash(0, prefix(p))});
        };
        // Over the frame (`Shader.over`), reading nothing under it.
        const zsl = ui.shader.compileWith(name, src, .{ .over = true });
        const shader = wave_cpu.with(&zsl, cpu_paint.Paint(p, &zsl).color, false, 2);
    };
}

/// The rim's unevenness and how near white its line leans: the style's
/// defaults, written into the colour's shader.
const rim_uneven = cpu_paint.rim_uneven;
const hair_white = cpu_paint.hair_white;

fn prefix(comptime p: Palette) []const u8 {
    @setEvalBranchQuota(100_000);
    comptime {
        const n = @min(p.colors.len, 9);
        var s: []const u8 = std.fmt.comptimePrint("const pal_count = {d};\nconst rim_uneven = {d:.6};\nconst hair_white = {d:.6};\n", .{ n, rim_uneven, hair_white });
        s = s ++ "fn pal(i: i32) vec3 {\n";
        for (p.colors[0..n], 0..) |c, i| s = s ++ std.fmt.comptimePrint("    if (i == {d}) {{\n        return {s};\n    }}\n", .{ i, vec(dots.oklab(c)) });
        s = s ++ "    return vec3(0);\n}\n";
        s = s ++ std.fmt.comptimePrint("fn ahead_lab() vec3 {{\n    return {s};\n}}\nfn behind_lab() vec3 {{\n    return {s};\n}}\n", .{ vec(dots.oklab(p.ahead)), vec(dots.oklab(p.behind)) });
        // The lumps (WaveRim.lumps), their hashes worked out here.
        s = s ++ "fn rim_thickness(s: f32, per: f32) f32 {\n    var t = 0.08;\n    var ds = 0.0;\n    var k = 0.0;\n";
        for (0..model.LUMPS) |i| {
            const fi: f64 = @floatFromInt(i);
            const a = model.lumpHash(fi, 12.9898, 1.3);
            const b = model.lumpHash(fi, 78.233, 4.1);
            const c = model.lumpHash(fi, 39.425, 2.7);
            s = s ++ std.fmt.comptimePrint(
                \\    ds = s - (per * {d:.9} + clock * {d:.9} * (1 + 2 * pulse));
                \\    ds -= per * floor(ds / per + 0.5);
                \\    k = ds / (per * {d:.9});
                \\    t += {d:.9} * (1 + (0.25 + 0.3 * pulse) * sin(clock * {d:.9} * (1 + pulse) + {d:.6})) * exp(-k * k);
                \\
            , .{ (fi + 0.35 * a) / model.LUMPS, -22 + 44 * b, (0.2 + 0.25 * c) / model.LUMPS, 0.2 + 2.6 * b, 1.1 + 1.2 * a, fi * 2.4 });
        }
        s = s ++ "    return t / 1.0498;\n}\n";
        return s;
    }
}

fn vec(comptime v: [3]f64) []const u8 {
    return std.fmt.comptimePrint("vec3({d:.9}, {d:.9}, {d:.9})", .{ v[0], v[1], v[2] });
}

/// A palette from the band's (a + b cos(2π(t/2 + d))), read at seven
/// places, the fringe ahead a pale tint of it and the one behind a deep
/// one (the kit's `paletteOf` with no colours of your own).
pub fn ofBand(comptime b: time.Palette) Palette {
    comptime {
        var colors: [7]model.RGB = undefined;
        for (&colors, 0..) |*c, i| c.* = bandAt(b, @as(f64, @floatFromInt(i)) / 7);
        const done = colors;
        return .{ .colors = &done, .ahead = model.mix(bandAt(b, 0.2), .{ 255, 255, 255 }, 0.45), .behind = model.mix(bandAt(b, 0.7), .{ 0, 0, 0 }, 0.3) };
    }
}

fn bandAt(comptime b: time.Palette, t: f64) model.RGB {
    var o: model.RGB = undefined;
    for (0..3) |i| o[i] = std.math.clamp(b.a[i] + b.b[i] * @cos(2 * std.math.pi * (0.5 * t + b.d[i])), 0, 1) * 255;
    return o;
}

/// A palette of four colours of your own, deep, vivid, light and pale (hex):
/// the wave runs through them, the pale one rides ahead of the front and
/// the deep one trails it (the kit's `paletteOf`).
pub fn ofColors(comptime four: [4]u24) Palette {
    comptime {
        const deep = model.hexToRgb(four[0]);
        const vivid = model.hexToRgb(four[1]);
        const light = model.hexToRgb(four[2]);
        const pale = model.hexToRgb(four[3]);
        const colors = [7]model.RGB{ vivid, light, deep, pale, vivid, model.mix(light, pale, 0.5), model.mix(vivid, deep, 0.5) };
        return .{ .colors = &colors, .ahead = pale, .behind = deep };
    }
}

/// The kit's own palette (`SWEEP.palette`), and the blue of its action
/// button's demo.
pub const kit = ofBand(time.Palette.kit);
pub const blue = ofColors(.{ 0x0b3fb8, 0x0a6cff, 0x5aa9ff, 0xd6e9ff });

/// How a sweep draws its wave: its type (null: as the sweep's side has
/// it, a front from that edge), the colour's shader, numbers of the
/// style over its type's defaults, and whether the page is a light
/// surface (null: by the old page's background, the kit's rule).
pub const Wave = struct {
    type: ?Type = null,
    paint: *const ui.shader.Shader = paint(kit),
    /// The lens's shader: `lens` (tests draw it as compiled, `compiled`).
    lens: *const ui.shader.Shader = &lens,
    tune: ?*const fn (*Style) void = null,
    light: ?bool = null,
};

/// The phone the wave was tuned on, its area in points.
const phone = 393.0 * 852.0;

/// A wave, set at the start of a turn: its style, its screen and source.
pub const Run = struct {
    style: Style,
    light: bool,
    /// The wave's screen is the window's points over `k`, mirrored.
    k: f32,
    vw: f64,
    vh: f64,
    flip_x: bool,
    flip_y: bool,
    src: model.Rect,

    /// The run for a window `w` × `h` (points), from side `from` (null:
    /// a ring from `under`, what was pressed).
    pub fn of(wv: Wave, from: time.Side, ring: ?ui.Rect, w: f32, h: f32, old_bg: ui.Color) Run {
        const t: Type = wv.type orelse if (ring != null) .center else switch (from) {
            .top, .bottom => .vertical,
            .left, .right => .horizontal,
        };
        const flip_x = t == .horizontal and from == .right;
        const flip_y = t == .vertical and from == .top;
        const k: f32 = std.math.clamp(@sqrt(w * h / phone), 0.6, 2.2);
        const kd: f64 = k;
        const W: f64 = w;
        const H: f64 = h;
        var base = model.defaultStyle(t);
        if (wv.tune) |f| f(&base);
        base.cornerRadius = 0;
        // The line and the particles grow with the square root of the scale.
        base.hairlineWidth /= @sqrt(kd);
        base.particleSize /= @sqrt(kd);
        const light = wv.light orelse onLight(old_bg);
        const style = if (light) model.lightStyle(base) else base;
        var css: model.Rect = undefined;
        if (t == .center) {
            const r = ring orelse ui.Rect{ .x = w / 2 - 29 * k, .y = h / 2 - 29 * k, .w = 58 * k, .h = 58 * k };
            const x: f64 = if (flip_x) W - r.x - r.w else r.x;
            const y: f64 = if (flip_y) H - r.y - r.h else r.y;
            css = .{ .x = x, .y = y, .w = r.w, .h = r.h };
        } else if (t == .horizontal) {
            const long = H - 48 * kd;
            css = .{ .x = -20 * kd, .y = (H - long) / 2, .w = 40 * kd, .h = long };
        } else {
            const long = W - 48 * kd;
            css = .{ .x = (W - long) / 2, .y = H - 20 * kd, .w = long, .h = 40 * kd };
        }
        return .{
            .style = style,
            .light = light,
            .k = k,
            .vw = W / kd,
            .vh = H / kd,
            .flip_x = flip_x,
            .flip_y = flip_y,
            .src = .{ .x = css.x / kd, .y = css.y / kd, .w = css.w / kd, .h = css.h / kd },
        };
    }

    /// Seconds for the whole of it.
    pub fn duration(r: *const Run) f32 {
        return @floatCast(model.duration(r.style));
    }

    /// The front `t` seconds in.
    pub fn front(r: *const Run, t: f32) model.Front {
        return model.waveFront(t / r.duration(), r.src, r.vw, r.vh, r.style, null);
    }

    /// The wave's point at a box point, for a box at the window's (x0, y0):
    /// (p.x × map[0] + map[1], p.y × map[2] + map[3]).
    pub fn map(r: *const Run, x0: f32, y0: f32, w: f32, h: f32) [4]f32 {
        const ik = 1 / r.k;
        return .{
            if (r.flip_x) -ik else ik,
            if (r.flip_x) (w - x0) * ik else x0 * ik,
            if (r.flip_y) -ik else ik,
            if (r.flip_y) (h - y0) * ik else y0 * ik,
        };
    }

    /// The window's point of a wave point.
    pub fn toWindow(r: *const Run, x: f64, y: f64, w: f32, h: f32) ui.Point {
        const k: f32 = r.k;
        const px: f32 = @as(f32, @floatCast(x)) * k;
        const py: f32 = @as(f32, @floatCast(y)) * k;
        return .{ .x = if (r.flip_x) w - px else px, .y = if (r.flip_y) h - py else py };
    }
};

/// Whether a colour is a light surface: Distortion Waves' own rule
/// (onLightSurface in its capture.ts), its relative luminance over 0.3.
pub fn onLight(c: ui.Color) bool {
    const lin = struct {
        fn f(x: f32) f32 {
            return if (x <= 0.04045) x / 12.92 else std.math.pow(f32, (x + 0.055) / 1.055, 2.4);
        }
    }.f;
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) > 0.3;
}

/// The lens's values for a front, over a box at the window's (x0, y0).
pub fn lensValues(r: *const Run, f: model.Front, mp: [4]f32, two: bool, old_bg: ui.Color, new_bg: ui.Color) LensValues {
    const st = r.style;
    const acting = f.energy > 0;
    return .{
        .map = mp,
        .o = .{ @floatCast(f.ox), @floatCast(f.oy) },
        .tilt = @floatCast(f.tilt),
        .spine = @floatCast(f.spine),
        .radius = @floatCast(f.radius),
        .squash = @floatCast(f.squash),
        .clock = @floatCast(f.time),
        .swell = @floatCast(f.swell),
        .ring = if (f.ring) 1 else 0,
        .hold = @floatCast(f.hold),
        .energy = @floatCast(f.energy),
        .gravity = @floatCast(f.gravity),
        .amplitude = @floatCast(st.amplitude),
        .lens_width = @floatCast(st.lensWidth),
        .aberration = @floatCast(st.aberration),
        .blur = if (acting) @floatCast(@max(st.blur, 7)) else 0,
        .blur_ahead = @floatCast(st.blurAhead),
        .blur_behind = @floatCast(st.blurBehind),
        .cover = if (two and f.launched and !f.hasCleared) 1 else 0,
        .old_bg = .{ old_bg.r, old_bg.g, old_bg.b },
        .new_bg = .{ new_bg.r, new_bg.g, new_bg.b },
    };
}

pub const LensValues = struct {
    map: [4]f32,
    o: [2]f32,
    tilt: f32,
    spine: f32,
    radius: f32,
    squash: f32,
    clock: f32,
    swell: f32,
    ring: f32,
    hold: f32,
    energy: f32,
    gravity: f32,
    amplitude: f32,
    lens_width: f32,
    aberration: f32,
    blur: f32,
    blur_ahead: f32,
    blur_behind: f32,
    cover: f32,
    old_bg: [3]f32,
    new_bg: [3]f32,
};

/// The colour's values for a front.
pub fn paintValues(r: *const Run, f: model.Front, mp: [4]f32) PaintValues {
    const st = r.style;
    return .{
        .map = mp,
        .area = .{ @floatCast(r.vw), @floatCast(r.vh) },
        .o = .{ @floatCast(f.ox), @floatCast(f.oy) },
        .tilt = @floatCast(f.tilt),
        .spine = @floatCast(f.spine),
        .radius = @floatCast(f.radius),
        .squash = @floatCast(f.squash),
        .clock = @floatCast(f.time),
        .swell = @floatCast(f.swell),
        .ring = if (f.ring) 1 else 0,
        .hold = @floatCast(f.hold),
        .glow = @floatCast(f.glow),
        .clear_radius = @floatCast(f.clearRadius),
        .hair_clear = @floatCast(f.hairClearRadius),
        .rim = @floatCast(f.rim),
        .lead = @floatCast(st.lead),
        .tail = @floatCast(st.tail),
        .strength = @floatCast(st.strength),
        .rim_width = @floatCast(st.rimWidth),
        .rim_softness = @floatCast(st.rimSoftness),
        .corner = @floatCast(st.cornerRadius),
        .pulse = @floatCast(st.rimPulse),
        .hair_w = @floatCast(st.hairlineWidth),
        .hair_o = @floatCast(st.hairlineOpacity),
        .light = if (r.light) 1 else 0,
    };
}

pub const PaintValues = struct {
    map: [4]f32,
    area: [2]f32,
    o: [2]f32,
    tilt: f32,
    spine: f32,
    radius: f32,
    squash: f32,
    clock: f32,
    swell: f32,
    ring: f32,
    hold: f32,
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
};

/// An effect of the lens's shader `sh` (`lens`, or as compiled) with `v`.
pub fn lensEffect(c: *ui.Context, sh: *const ui.shader.Shader, v: LensValues) *const ui.Effect {
    const e = c.alloc().create(ui.Effect) catch unreachable;
    const all = ui.shader.params(&lens, v, c.scale);
    e.* = .{ .shader = &sh.effect, .params = all[0..4].*, .more = all[4..8].* };
    return e;
}

/// An effect of the colour's shader `sh` (any palette's: they share their
/// uniforms) with `v`, for this frame.
pub fn paintEffect(c: *ui.Context, sh: *const ui.shader.Shader, v: PaintValues) *const ui.Effect {
    const e = c.alloc().create(ui.Effect) catch unreachable;
    const all = ui.shader.params(paint(kit), v, c.scale);
    e.* = .{ .shader = &sh.effect, .params = all[0..4].* };
    if (all.len > 4) e.more = all[4..8].*;
    return e;
}

/// The shaders as compiled, their CPU twins too: for tests.
pub const compiled = struct {
    pub const lens: ui.shader.Shader = lens_zsl;
    pub fn paint(comptime p: Palette) *const ui.shader.Shader {
        return &Paint(p).zsl;
    }
};

test {
    _ = model;
    _ = dots;
    _ = @import("wave_math.zig");
}
