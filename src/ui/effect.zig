//! Backdrop effects (`Style.effect`): a box that draws from what is drawn
//! under it, frosted glass and the like, under its own children. Paint
//! marks where the effect draws in paint order (`gpu.Kind.effect`), and
//! each renderer, at the mark, reads what it drew so far around the shape,
//! blurs it (`backdrop.zig`: averaged down for large blurs, then a Gaussian
//! along rows and columns), and draws the box from it, with the effect's
//! shader or as it is, before drawing on. The CPU renderer runs the
//! shader's CPU twin (`Shader.cpu`); the GPUs run its HLSL, GLSL or Metal
//! source, which they compile once. Vulkan has no compiler at run time: it
//! runs SPIR-V made ahead of time (`Shader.spirv`: ZSL shaders make theirs
//! at compile time, `shader/spirv.zig`; hand-written GLSL compiles through
//! `vk_effect.glsl`), or draws the effect without its shader.
//!
//!     const frost: ui.Effect = .{ .blur = 12 };
//!     _ = c.open(.{ .effect = &frost, .radius = 16, .padding = .all(12) }, null);
//!
//! A shader is a function of the pixel, its shape and the blurred
//! backdrop, which it samples anywhere (a lens bends what shows through):
//!
//!     HLSL, GLSL:  float3 effect_color(EffectIn i)  (vec3 in GLSL)
//!     Metal:       float3 effect_color(EffectIn i, texture2d<float> backdrop)
//!
//! where `EffectIn` holds `p` (the pixel's center, in the frame's pixels),
//! `rect` (x, y, w, h) and `radius` of the shape in pixels, and `params`
//! (four float4s, eight for a `Shader.wide` one); `backdrop_at(i, p)`
//! (Metal: `backdrop_at(i, backdrop, p)`) samples the backdrop there,
//! premultiplied, as `Input.sample` does.
const std = @import("std");
const builtin = @import("builtin");
const options = @import("build_options");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const Backdrop = @import("backdrop.zig").Backdrop;

pub const Effect = struct {
    /// How much what is under the box blurs: a standard deviation, in
    /// points (CSS's backdrop-filter: blur()).
    blur: f32 = 0,
    /// What the box draws from the blurred backdrop; null shows it as it is.
    shader: ?*const Shader = null,
    /// The shader's parameters, as it reads them.
    params: [4][4]f32 = @splat(.{ 0, 0, 0, 0 }),
    /// A wide shader's (`Shader.wide`) parameters 16 to 31, its
    /// `params[4..8]`; others ignore them.
    more: [4][4]f32 = @splat(.{ 0, 0, 0, 0 }),
};

pub const Shader = struct {
    /// Tells shaders apart: each renderer compiles one once.
    name: []const u8,
    /// The CPU twin: the effect's color (premultiplied, opaque) at a pixel.
    cpu: *const fn (in: *const Input) [3]f32,
    /// The CPU twin at `lanes` pixels of a row at once, each lane `cpu`'s
    /// color to the bit (0 where the lane is not `Lanes.active`), or null
    /// to run `cpu` a pixel at a time. ZSL shaders have one.
    cpu_lanes: ?*const fn (in: *const Lanes) [3]@Vector(lanes, f32) = null,
    /// Set, the shader draws a shape of its own in its box, which may be
    /// larger than the shape: shadows, halos, droplets, several bodies
    /// melted into one. Its alpha lets the frame drawn so far show
    /// through as it is, sharp, where other shaders lay their color over
    /// the blurred backdrop. Its HLSL, GLSL and Metal have an
    /// `effect_rgba` (`float4 effect_rgba(EffectIn i)`) adapted to the
    /// effect entry, the same for every shader: `effect_cover` takes its
    /// alpha, `effect_color` its color, not premultiplied. Its
    /// `cpu_lanes` returns that color, rounded, and writes the alpha to
    /// `Lanes.alpha`. Its SPIR-V starts from `vk_fx_effect_over.spv`.
    /// ZSL shaders are over through `ui.shader.compileWith(..., .{ .over
    /// = true })`.
    over: bool = false,
    /// Whether its CPU twin reads the backdrop (`Lanes.backdrop`). An
    /// over shader that does not (a ZSL one without `backdrop(p)`) is drawn
    /// on the CPU without reading what is under its box, where the frame is
    /// drawn as one job (`cpu_frame`): its twin's color is blended over the
    /// frame as it is.
    reads: bool = true,
    hlsl: []const u8 = "",
    glsl: []const u8 = "",
    msl: []const u8 = "",
    /// The shader for Vulkan, a fragment module as words. ZSL shaders
    /// (`ui.shader.compile`) fill it at compile time in builds that may
    /// draw with Vulkan; hand-written GLSL compiles ahead of time through
    /// `vk_effect.glsl` (its header has the command):
    /// `effect.spirv(@embedFile("tint.spv"))`. Empty draws the effect
    /// there without its shader; other renderers ignore it.
    spirv: []const u32 = &.{},
    /// Whether it reads eight float4s of params, not four (`Effect.more`
    /// after `params`): its effect's mark takes four rows more, and the
    /// GPUs compile it with `FX_WIDE` defined (Vulkan's SPIR-V declares
    /// `vec4 params[8]`). A ZSL shader is wide when its uniforms take more
    /// than fifteen floats.
    wide: bool = false,
    /// How the CPU renderer draws a frame with this shader's effect: as one
    /// job its cores share (`raster_sched.zig`, a `raster_sched.OneJob`).
    /// Only apps with a shader carry that code; leave it as it is.
    cpu_frame: ?*const anyopaque = one_job,
    /// What makes the backdrop's coarser copies its CPU twin reads
    /// (`Backdrop.level`), for wide blurs at a few readings: `levels`, or
    /// null for none. The GPUs ignore it.
    cpu_levels: ?*const Levels = null,
    /// How the CPU draws an over shader's twin (`over`, `cpu_lanes`, both
    /// needed):
    /// `coarse`, at every other pixel across and down, and in between
    /// from them where they agree within a level or two and the twin
    /// marks none of them sharp (`Lanes.sharp`); or null, at every pixel.
    /// For shaders whose color is mostly smooth over wide areas. Only a
    /// frame drawn as one job (`cpu_frame`) draws it so; the GPUs ignore
    /// it.
    cpu_coarse: ?*const Coarse = null,
};

/// How the CPU draws an effect whose shader is `Shader.cpu_coarse`.
pub const Coarse = struct {
    /// Rows [y0, y1) of the effect (a `raster_effect.Plan`), with `grid`
    /// a thread's own `floats(aw)` floats.
    shade: *const fn (plan: *const anyopaque, out: gpu.Pixels, y0: usize, y1: usize, grid: []f32) void,
    /// The floats a thread takes for an effect `aw` pixels across.
    floats: *const fn (aw: usize) usize,
    /// Rows a chunk of the effect goes over at least.
    rows: usize,
    /// How far apart the grid's pixels round a pixel may be, in any of
    /// their premultiplied channels, for it to be drawn from them: 3
    /// levels, and the twin's own dither on top (`coarseWithin`).
    tolerance: f32 = 3.0 / 255.0,
};
/// `Shader.cpu_coarse` for a twin drawn at every other pixel.
pub const coarse: *const Coarse = &@import("raster_coarse.zig").coarse;

/// `coarse` for a twin that dithers its color by up to `dither` levels
/// from one pixel to the next: the grid's pixels round a pixel may be
/// that much further apart, as the mean between them drops the dither.
pub fn coarseWithin(comptime dither: f32) *const Coarse {
    return comptime blk: {
        var c = @import("raster_coarse.zig").coarse;
        c.tolerance += dither / 255.0;
        const out = c;
        break :blk &out;
    };
}

/// How the CPU renderer makes a backdrop's coarser copies: the floats
/// they take, and their rows from rows of the backdrop's texels.
pub const Levels = struct {
    len: *const fn (b: *const Backdrop) usize,
    build: *const fn (b: *const Backdrop, r0: usize, r1: usize) void,
};
/// `Shader.cpu_levels` for a twin that reads the backdrop's copies.
pub const levels: *const Levels = &@import("backdrop_levels.zig").levels;

/// `Shader.cpu_frame`, where the CPU renderer draws apps' windows (not on
/// macOS but in tests: the Tester draws there, without it).
const one_job: ?*const anyopaque = if (builtin.os.tag == .macos and !builtin.is_test) null else @ptrCast(&@import("raster_sched.zig").draw);

/// The first `Shader.cpu_frame` of the frame's effects, if any.
pub fn oneJob(instances: []const gpu.Instance, rows: []const [4]f32) ?*const anyopaque {
    for (instances) |*i| if (i.kind == gpu.Kind.effect) {
        const s = shaderOf(rows, @intFromFloat(i.uv[0])) orelse continue;
        if (s.cpu_frame) |f| return f;
    };
    return null;
}

/// Whether shaders carry SPIR-V: only builds that may draw with Vulkan
/// (`-Dvulkan=true` on Linux) and tests, so other apps neither make it nor
/// hold it. Write `.spirv = if (ui.effect.vulkan) effect.spirv(@embedFile(
/// "x.spv")) else &.{}` for a shader of your own, as the glass plugin does.
pub const vulkan = builtin.is_test or (builtin.os.tag == .linux and @hasDecl(options, "vulkan") and options.vulkan);

/// A SPIR-V file's bytes (`@embedFile`) as the aligned words
/// `Shader.spirv` takes (glslangValidator writes them little-endian, as
/// the CPUs Vulkan runs on are).
pub fn spirv(comptime bytes: []const u8) []const u32 {
    if (bytes.len % 4 != 0) @compileError("SPIR-V is whole 4-byte words");
    const Bytes = struct {
        const data align(4) = bytes[0..bytes.len].*;
    };
    return @as([*]const u32, @ptrCast(&Bytes.data))[0 .. bytes.len / 4];
}

/// What a shader's CPU twin gets for a pixel.
pub const Input = struct {
    /// The pixel's center, in the frame's pixels.
    p: [2]f32,
    /// The shape (x, y, w, h) and its corners' radius, in pixels.
    rect: [4]f32,
    radius: f32,
    params: *const [4][4]f32,
    /// A wide shader's params 16 to 31 (`Effect.more`); zero for others.
    more: *const [4][4]f32 = &no_params,
    backdrop: *const Backdrop,

    /// The blurred backdrop at (x, y), in the frame's pixels.
    pub fn sample(in: *const Input, x: f32, y: f32) [3]f32 {
        return in.backdrop.sample(x, y);
    }
};

/// Pixels `Shader.cpu_lanes` draws at once.
pub const lanes = 8;

/// What `Shader.cpu_lanes` gets: pixels of a row, as `Input` for each.
pub const Lanes = struct {
    /// The pixels' centers across, and the row's down, in the frame's pixels.
    x: @Vector(lanes, f32),
    y: f32,
    /// The lanes to draw, a bit each (bit l: lane l).
    active: u8,
    rect: [4]f32,
    radius: f32,
    params: *const [4][4]f32,
    more: *const [4][4]f32 = &no_params,
    backdrop: *const Backdrop,
    /// Where an over shader (`Shader.over`) writes its alpha.
    alpha: ?*@Vector(lanes, f32) = null,
    /// Where a coarse twin (`Shader.cpu_coarse`) marks the lanes, a bit
    /// each, near which its color changes faster than every other pixel
    /// shows: those drawn at every pixel round them.
    sharp: ?*u8 = null,
};

/// Rows of an effect's mark: the blur and the shader (its address, in
/// three exact parts), then its parameters; a wide shader's (`Shader.wide`)
/// take `wide_rows` more, its `Effect.more`.
pub const rows_per_effect = 5;
pub const wide_rows = 4;

const no_params: [4][4]f32 = @splat(@splat(0));

pub fn encode(e: *const Effect) [rows_per_effect][4]f32 {
    const a: usize = if (e.shader) |s| @intFromPtr(s) else 0;
    const w: u64 = a;
    var out: [rows_per_effect][4]f32 = undefined;
    out[0] = .{ e.blur, @floatFromInt(w & 0xffffff), @floatFromInt((w >> 24) & 0xffffff), @floatFromInt(w >> 48) };
    for (e.params, 1..) |p, k| out[k] = p;
    return out;
}

/// The shader of the effect whose rows start at `row`, if it has one.
pub fn shaderOf(rows: []const [4]f32, row: usize) ?*const Shader {
    if (row + rows_per_effect > rows.len) return null;
    const r = rows[row];
    const w: u64 = @as(u64, @intFromFloat(r[1])) | @as(u64, @intFromFloat(r[2])) << 24 | @as(u64, @intFromFloat(r[3])) << 48;
    if (w == 0) return null;
    return @ptrFromInt(@as(usize, @intCast(w)));
}

/// Whether the effect whose rows start at `row` has a wide shader.
pub fn wideAt(rows: []const [4]f32, row: usize) bool {
    const s = shaderOf(rows, row) orelse return false;
    return s.wide;
}

/// How many rows the effect at `row` takes, or null when `rows` hold
/// fewer: a renderer draws it only then.
pub fn blockOf(rows: []const [4]f32, row: usize) ?usize {
    if (row + rows_per_effect > rows.len) return null;
    const n: usize = if (wideAt(rows, row)) rows_per_effect + wide_rows else rows_per_effect;
    return if (row + n > rows.len) null else n;
}

pub fn paramsOf(rows: []const [4]f32, row: usize) *const [4][4]f32 {
    return @ptrCast(rows[row + 1 ..][0..4]);
}

/// A wide shader's params 16 to 31 (zero for others), once `blockOf`
/// said its rows are there.
pub fn moreOf(rows: []const [4]f32, row: usize) *const [4][4]f32 {
    if (!wideAt(rows, row)) return &no_params;
    return @ptrCast(rows[row + rows_per_effect ..][0..wide_rows]);
}

/// All the params of the effect at `row`: four float4s, or eight for a
/// wide shader, as the GPUs upload them.
pub fn allParamsOf(rows: []const [4]f32, row: usize) []const [4]f32 {
    const n: usize = if (wideAt(rows, row)) 4 + wide_rows else 4;
    return rows[row + 1 ..][0..n];
}

/// Paints a box's effect mark, in place of its background.
pub fn paint(p: anytype, e: *const Effect, st: *const types.Style, rect4: [4]f32, clip4: [4]f32) void {
    const c = p.c;
    const row: u32 = @intCast(p.rows.items.len);
    p.rows.appendSlice(c.alloc(), &encode(e)) catch return;
    if (e.shader) |s| if (s.wide) p.rows.appendSlice(c.alloc(), &e.more) catch return;
    p.out.append(c.gpa, .{
        .rect = rect4,
        .color = .{ 0, 0, 0, 0 },
        .radius = st.radius,
        .uv = .{ @floatFromInt(row), 0, 0, 0 },
        .kind = gpu.Kind.effect,
        .clip = clip4,
    }) catch {};
}

/// Opens a blurred layer over `rect4` (the box grown by its blur's reach):
/// what follows until `endLayer` draws into it.
pub fn beginLayer(p: anytype, sigma: f32, rect4: [4]f32, clip4: [4]f32) void {
    const reach = 3 * sigma;
    p.out.append(p.c.gpa, .{
        .rect = .{ rect4[0] - reach, rect4[1] - reach, rect4[2] + 2 * reach, rect4[3] + 2 * reach },
        .color = .{ 0, 0, 0, 0 },
        .border_width = sigma,
        .kind = gpu.Kind.layer,
        .clip = clip4,
    }) catch {};
}

pub fn endLayer(p: anytype, sigma: f32, rect4: [4]f32, clip4: [4]f32) void {
    const reach = 3 * sigma;
    p.out.append(p.c.gpa, .{
        .rect = .{ rect4[0] - reach, rect4[1] - reach, rect4[2] + 2 * reach, rect4[3] + 2 * reach },
        .color = .{ 0, 0, 0, 0 },
        .border_width = sigma,
        .kind = gpu.Kind.layer_end,
        .clip = clip4,
    }) catch {};
}

test "SPIR-V bytes become its words" {
    const w = spirv(&.{ 0x03, 0x02, 0x23, 0x07, 1, 0, 0, 0 });
    try std.testing.expectEqualSlices(u32, &.{ 0x07230203, 1 }, w);
}

test "an effect's shader rides in its rows" {
    const S = struct {
        fn color(_: *const Input) [3]f32 {
            return .{ 1, 0, 0 };
        }
        const shader: Shader = .{ .name = "red", .cpu = color };
    };
    const e: Effect = .{ .blur = 4, .shader = &S.shader, .params = .{ .{ 1, 2, 3, 4 }, @splat(0), @splat(0), .{ 0, 0, 0, 9 } } };
    const rows = encode(&e);
    try std.testing.expectEqual(&S.shader, shaderOf(&rows, 0).?);
    try std.testing.expectEqual(@as(f32, 9), paramsOf(&rows, 0)[3][3]);
    try std.testing.expect(shaderOf(&encode(&.{}), 0) == null);
    try std.testing.expectEqual(@as(?usize, rows_per_effect), blockOf(&rows, 0));
    try std.testing.expectEqual(@as(f32, 0), moreOf(&rows, 0)[3][3]);
}

test "a wide shader's effect takes four rows more, its params 16 to 31" {
    const S = struct {
        fn color(_: *const Input) [3]f32 {
            return .{ 1, 0, 0 };
        }
        const shader: Shader = .{ .name = "wide", .cpu = color, .wide = true };
    };
    const e: Effect = .{ .shader = &S.shader, .params = @splat(.{ 1, 1, 1, 1 }), .more = .{ @splat(2), @splat(3), @splat(4), .{ 0, 0, 0, 7 } } };
    var rows: [rows_per_effect + wide_rows][4]f32 = undefined;
    rows[0..rows_per_effect].* = encode(&e);
    rows[rows_per_effect..].* = e.more;
    try std.testing.expectEqual(@as(?usize, rows_per_effect + wide_rows), blockOf(&rows, 0));
    try std.testing.expect(blockOf(rows[0..rows_per_effect], 0) == null);
    try std.testing.expectEqual(@as(f32, 7), moreOf(&rows, 0)[3][3]);
    try std.testing.expectEqual(@as(usize, 8), allParamsOf(&rows, 0).len);
}
