//! Shaders written once, drawn by every renderer: a small language in
//! Zig's syntax (`parse.zig`), compiled at compile time into HLSL
//! (Direct3D 11), GLSL (OpenGL 3.3, OpenGL ES 3.0 and WebGL 2), Metal,
//! SPIR-V for Vulkan (`spirv.zig`, in builds that may use it) and a CPU
//! twin of Zig code (`cpu.zig`) that draws the same pixels, within
//! rounding, where no GPU draws (the CPU renderer, `ui.Tester`). A shader
//! fills a box, through the renderers' backdrop effects (`effect.zig`):
//!
//!     const waves = ui.shader.compile("waves",
//!         \\uniform time: f32;
//!         \\pub fn fragment(pos: vec2) vec4 {
//!         \\    const v = 0.5 + 0.5 * sin(pos.x / 20 + time);
//!         \\    return vec4(v * 0.2, v * 0.4, v, 1);
//!         \\}
//!     );
//!
//!     _ = ui.shaderBox(c, &waves, .{}, .{ .width = .fill, .height = .{ .px = 120 }, .radius = 12 });
//!     c.end();
//!
//! `fragment` returns the pixel's color, premultiplied, which is drawn
//! over what is under the box; `pos` is the point in the box, in points
//! from its top left corner. A uniform the values leave out is zero, but
//! `time` (the context's clock: the box then draws every frame) and
//! `pointer` (where the pointer is, in the box's points).
//!
//! Errors are compile errors, with the shader's line and column:
//! `shader 'waves':3:24: mismatched types i32 and f32`.
//!
//! The language: `uniform name: type;`, `const name = value;` and
//! functions at the top; types `bool`, `i32`, `u32`, `f32`, `vec2`,
//! `vec3`, `vec4`; `const`/`var` locals, assignments (`+=` and the
//! others, components as `v.xy = ...`), `if`/`else`, `while (c) : (i += 1)`,
//! `for (0..n) |i|`, `break`, `continue`, `return`. Numbers without a type
//! take the one their use needs, as Zig's; conversions are `f32(x)`,
//! `i32(x)`, `u32(x)`; vectors are made as `vec3(v.xy, 1)` or `vec3(0)`,
//! a scalar float mixes with vectors, `.xyzw` and `.rgba` swizzle; ints
//! and uints wrap, `<<` `>>` `&` `|` `^` `~` and `%` are theirs, `mod()`
//! the floats'. Builtins: GLSL's (sin, cos, tan, asin, acos, atan, atan2,
//! sinh, cosh, tanh, exp, exp2, log, log2, pow, sqrt, inversesqrt, abs,
//! sign, floor, ceil, fract, round, trunc, mod, min, max, clamp, mix,
//! step, smoothstep, length, distance, dot, cross, normalize, reflect),
//! and `size()` (the box's, in points), `pixel_scale()`, `pixel()` (the
//! pixel's center in the window's pixels) and `backdrop(p)` (what is
//! drawn under the box at its point `p`, blurred by the effect's blur).
//!
//! Uniforms share the effect's sixteen floats: fifteen are theirs (a
//! vec3 takes three), the last holds the pixels a point. Past fifteen,
//! up to thirty-one, the shader is wide (`effect.Shader.wide`): its
//! effect carries thirty-two floats, four rows more, and the last holds
//! the pixels a point.
const std = @import("std");
const ir = @import("ir.zig");
const check = @import("check.zig");
const emit = @import("emit.zig");
const spirv = @import("spirv.zig");
const effect = @import("../effect.zig");
const types = @import("../types.zig");

pub const Type = ir.Type;
pub const Uniform = ir.UniformInfo;
pub const box = @import("box.zig");

/// A compiled shader: the renderers' effect shader and its uniforms.
pub const Shader = struct {
    effect: effect.Shader,
    uniforms: []const Uniform,

    pub fn uniform(comptime s: *const Shader, comptime name: []const u8) ?Uniform {
        for (s.uniforms) |u| if (std.mem.eql(u8, u.name, name)) return u;
        return null;
    }
};

/// Whether shaders carry SPIR-V (`spirv.zig`): `effect.vulkan`.
const with_spirv = effect.vulkan;

/// How a shader is compiled.
pub const Options = struct {
    /// The fragment's alpha lets the frame drawn so far show through as
    /// it is, sharp, not the blurred backdrop (`effect.Shader.over`): the
    /// shader draws a shape of its own in its box (whose radius, 0,
    /// leaves the shape to it), shadows and halos past it, where `alpha`
    /// 0 leaves the frame as it was.
    over: bool = false,
};

/// Compiles shader `src` at compile time; `name` tells it apart in logs.
pub fn compile(comptime name: []const u8, comptime src: []const u8) Shader {
    return compileWith(name, src, .{});
}

/// `compile` with `opts`.
pub fn compileWith(comptime name: []const u8, comptime src: []const u8, comptime opts: Options) Shader {
    const B = Built(name, src, opts.over);
    return .{
        .effect = .{
            .name = name,
            .cpu = if (opts.over) B.Twin.over else B.Twin.color,
            .cpu_lanes = if (opts.over) B.Lanes.over else B.Lanes.color,
            .hlsl = &B.hlsl,
            .glsl = &B.glsl,
            .msl = &B.msl,
            .spirv = if (with_spirv) &B.Spirv.words else &.{},
            .wide = B.program.wide,
            .over = opts.over,
            .reads = !opts.over or B.reads,
        },
        .uniforms = &B.uniforms,
    };
}

fn Built(comptime name: []const u8, comptime src: []const u8, comptime over: bool) type {
    return struct {
        const program: ir.Program = blk: {
            @setEvalBranchQuota(200_000_000);
            var p: ir.Program = undefined;
            check.compile(&p, src) catch {
                const lc = ir.lineCol(src, p.err.at);
                @compileError(std.fmt.comptimePrint("shader '{s}':{d}:{d}: {s}", .{ name, lc[0], lc[1], p.err.text() }));
            };
            p.over = over;
            break :blk p;
        };
        /// Whether it reads the backdrop (`backdrop(p)`).
        const reads = blk: {
            @setEvalBranchQuota(1_000_000);
            for (program.nodes[1..program.n_nodes]) |n| {
                if (n.tag == .builtin and @as(ir.Builtin, @fromBackingInt(@intCast(n.c))) == .backdrop) break :blk true;
            }
            break :blk false;
        };
        const hlsl = Text(.hlsl).out.array();
        const glsl = Text(.glsl).out.array();
        const msl = Text(.msl).out.array();
        const Twin = @import("cpu.zig").Twin(&program);
        const Lanes = @import("cpu_lanes.zig").Twin(&program);
        const uniforms = blk: {
            var list: [program.n_uniforms]Uniform = undefined;
            for (program.uniforms[0..program.n_uniforms], &list) |u, *out| {
                out.* = .{ .name = program.text(u.name), .ty = u.ty, .offset = u.offset };
            }
            break :blk list;
        };

        const Spirv = struct {
            const out: spirv.Out = o: {
                @setEvalBranchQuota(400_000_000);
                var m: spirv.Module = undefined;
                var o: spirv.Out = .{};
                if (spirv.build(&program, spirv.baseOf(program.wide, program.over), &m, &o)) |e| @compileError("shader '" ++ name ++ "': SPIR-V: " ++ e);
                break :o o;
            };
            const words = out.array();
        };

        fn Text(comptime d: emit.Dialect) type {
            return struct {
                const out: emit.Out = o: {
                    @setEvalBranchQuota(200_000_000);
                    var o: emit.Out = .{};
                    emit.emit(&program, d, &o);
                    if (o.over) @compileError("shader '" ++ name ++ "' is too long");
                    break :o o;
                };
            };
        }
    };
}

/// Compiles `src` at run time (for tests of the compiler): the error's
/// message, with line and column, in `msg`, or null.
pub fn checkSource(p: *ir.Program, src: []const u8, msg: []u8) ?[]const u8 {
    check.compile(p, src) catch {
        const lc = ir.lineCol(src, p.err.at);
        return std.fmt.bufPrint(msg, "{d}:{d}: {s}", .{ lc[0], lc[1], p.err.text() }) catch msg;
    };
    return null;
}

/// The params of shader `s`, as `params` packs them: four float4s, or
/// eight for a wide one (`effect.Shader.wide`: the effect's `params`,
/// then its `more`).
pub fn Params(comptime s: *const Shader) type {
    return [if (s.effect.wide) 8 else 4][4]f32;
}

/// The effect's parameters for shader `s` with `values` (a struct whose
/// fields are uniforms: numbers, arrays or vectors of floats, `ui.Color`
/// for vec3 and vec4, `ui.Point` for vec2), at `scale` pixels a point,
/// which take the last float.
pub fn params(comptime s: *const Shader, values: anytype, scale: f32) Params(s) {
    const Values = @TypeOf(values);
    var out: Params(s) = @splat(@splat(0));
    const flat: []f32 = @as(*[out.len * 4]f32, @ptrCast(&out));
    inline for (@typeInfo(Values).@"struct".field_names) |field| {
        const u = comptime s.uniform(field) orelse
            @compileError("shader '" ++ s.effect.name ++ "' has no uniform '" ++ field ++ "'");
        set(u, flat, @field(values, field));
    }
    flat[flat.len - 1] = scale;
    return out;
}

/// Sets uniform `u` in `flat` (the params' floats) to `v`.
pub fn set(comptime u: Uniform, flat: []f32, v: anytype) void {
    const V = @TypeOf(v);
    const at = u.offset;
    switch (u.ty) {
        .f32 => flat[at] = number(v),
        .bool => flat[at] = if (v) 1 else 0,
        // Integers ride as their bits: every value exact.
        .i32 => flat[at] = @bitCast(@as(i32, @intCast(v))),
        .u32 => flat[at] = @bitCast(@as(u32, @intCast(v))),
        .vec2, .vec3, .vec4 => {
            const n = comptime u.ty.width();
            if (V == types.Color) {
                const c = [4]f32{ v.r, v.g, v.b, v.a };
                inline for (0..n) |k| flat[at + k] = c[k];
            } else if (V == types.Point) {
                if (n != 2) @compileError("a point sets a vec2: '" ++ u.name ++ "'");
                flat[at] = v.x;
                flat[at + 1] = v.y;
            } else {
                inline for (0..n) |k| flat[at + k] = number(v[k]);
            }
        },
        else => unreachable,
    }
}

fn number(v: anytype) f32 {
    return switch (@typeInfo(@TypeOf(v))) {
        .float, .comptime_float => @floatCast(v),
        .int, .comptime_int => @floatFromInt(v),
        else => @compileError("a uniform's number, not a " ++ @typeName(@TypeOf(v))),
    };
}
