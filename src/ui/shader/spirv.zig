//! ZSL shaders as SPIR-V for Vulkan, made at compile time (Vulkan has no
//! compiler at run time, and myzig has no C to bring glslang along).
//!
//! The effect pass around a shader is not written again: the plain
//! effect's module (`vk_spv/vk_fx_effect.spv`, a wide shader's
//! `vk_fx_effect_wide.spv`: glslang's output of `vk_fx.glsl`, so of
//! `gl_fx.glsl`'s arithmetic) has an `effect_color` of its own, and the
//! shader's module is that module with its `effect_color` replaced. `spirv_fn.zig` emits the shader's functions
//! and the new `effect_color` (`emit.zig`'s, as SPIR-V); this file reads
//! the plain module (its ids of types, constants, `backdrop_at` and
//! `effect_color`, found by their debug names), gives the new code the
//! types and constants it lacks, and joins the parts:
//!
//!     header (bound raised)
//!     the plain module up to its functions, less names of removed ids
//!     new types and constants
//!     its functions, less its `effect_color`
//!     the new `effect_color`, then the shader's functions
//!
//! Everything is in fixed arrays, no allocator: it runs at compile time,
//! and at run time in tests.
const std = @import("std");
const ir = @import("ir.zig");

/// The plain effect's module, the base of every shader's, as words
/// (decoded once at compile time, for every shader).
pub const base: [base_bytes.len / 4]u32 = blk: {
    @setEvalBranchQuota(100_000);
    var w: [base_bytes.len / 4]u32 = undefined;
    for (&w, 0..) |*x, i| x.* = std.mem.readInt(u32, base_bytes[i * 4 ..][0..4], .little);
    break :blk w;
};
const base_bytes = @embedFile("../vk_spv/vk_fx_effect.spv");

/// A wide shader's base (`effect.Shader.wide`): the same module, its
/// `EffectIn` and set 1 holding eight vec4s of params (`FX_WIDE`).
pub const base_wide: [wide_bytes.len / 4]u32 = blk: {
    @setEvalBranchQuota(100_000);
    var w: [wide_bytes.len / 4]u32 = undefined;
    for (&w, 0..) |*x, i| x.* = std.mem.readInt(u32, wide_bytes[i * 4 ..][0..4], .little);
    break :blk w;
};
const wide_bytes = @embedFile("../vk_spv/vk_fx_effect_wide.spv");

/// An over shader's bases (`effect.Shader.over`): the plain module with
/// `FX_OVER`, whose entry draws `vec4 effect_rgba(EffectIn)` as it is.
pub const base_over: [over_bytes.len / 4]u32 = decode(over_bytes);
const over_bytes = @embedFile("../vk_spv/vk_fx_effect_over.spv");
pub const base_over_wide: [over_wide_bytes.len / 4]u32 = decode(over_wide_bytes);
const over_wide_bytes = @embedFile("../vk_spv/vk_fx_effect_over_wide.spv");

fn decode(comptime bytes: []const u8) [bytes.len / 4]u32 {
    @setEvalBranchQuota(100_000);
    var w: [bytes.len / 4]u32 = undefined;
    for (&w, 0..) |*x, i| x.* = std.mem.readInt(u32, bytes[i * 4 ..][0..4], .little);
    return w;
}

/// The base of a shader's module.
pub fn baseOf(comptime wide: bool, comptime over: bool) []const u32 {
    if (over) return if (wide) &base_over_wide else &base_over;
    return if (wide) &base_wide else &base;
}

/// Opcodes used (SPIR-V 1.0).
pub const op = struct {
    pub const name: u16 = 5;
    pub const ext_inst_import: u16 = 11;
    pub const ext_inst: u16 = 12;
    pub const type_void: u16 = 19;
    pub const type_bool: u16 = 20;
    pub const type_int: u16 = 21;
    pub const type_float: u16 = 22;
    pub const type_vector: u16 = 23;
    pub const type_pointer: u16 = 32;
    pub const type_function: u16 = 33;
    pub const constant_true: u16 = 41;
    pub const constant_false: u16 = 42;
    pub const constant: u16 = 43;
    pub const constant_null: u16 = 46;
    pub const function: u16 = 54;
    pub const function_parameter: u16 = 55;
    pub const function_end: u16 = 56;
    pub const function_call: u16 = 57;
    pub const variable: u16 = 59;
    pub const load: u16 = 61;
    pub const store: u16 = 62;
    pub const access_chain: u16 = 65;
    pub const decorate: u16 = 71;
    pub const vector_shuffle: u16 = 79;
    pub const composite_construct: u16 = 80;
    pub const composite_extract: u16 = 81;
    pub const composite_insert: u16 = 82;
    pub const convert_f_to_u: u16 = 109;
    pub const convert_f_to_s: u16 = 110;
    pub const convert_s_to_f: u16 = 111;
    pub const convert_u_to_f: u16 = 112;
    pub const bitcast: u16 = 124;
    pub const s_negate: u16 = 126;
    pub const f_negate: u16 = 127;
    pub const i_add: u16 = 128;
    pub const f_add: u16 = 129;
    pub const i_sub: u16 = 130;
    pub const f_sub: u16 = 131;
    pub const i_mul: u16 = 132;
    pub const f_mul: u16 = 133;
    pub const u_div: u16 = 134;
    pub const s_div: u16 = 135;
    pub const f_div: u16 = 136;
    pub const u_mod: u16 = 137;
    pub const s_rem: u16 = 138;
    pub const f_mod: u16 = 141;
    pub const vector_times_scalar: u16 = 142;
    pub const dot: u16 = 148;
    pub const logical_equal: u16 = 164;
    pub const logical_not_equal: u16 = 165;
    pub const logical_not: u16 = 168;
    pub const select: u16 = 169;
    pub const i_equal: u16 = 170;
    pub const i_not_equal: u16 = 171;
    pub const u_greater_than: u16 = 172;
    pub const s_greater_than: u16 = 173;
    pub const u_greater_than_equal: u16 = 174;
    pub const s_greater_than_equal: u16 = 175;
    pub const u_less_than: u16 = 176;
    pub const s_less_than: u16 = 177;
    pub const u_less_than_equal: u16 = 178;
    pub const s_less_than_equal: u16 = 179;
    pub const f_ord_equal: u16 = 180;
    pub const f_unord_not_equal: u16 = 183;
    pub const f_ord_less_than: u16 = 184;
    pub const f_ord_greater_than: u16 = 186;
    pub const f_ord_less_than_equal: u16 = 188;
    pub const f_ord_greater_than_equal: u16 = 190;
    pub const shift_right_logical: u16 = 194;
    pub const shift_right_arithmetic: u16 = 195;
    pub const shift_left_logical: u16 = 196;
    pub const bitwise_or: u16 = 197;
    pub const bitwise_xor: u16 = 198;
    pub const bitwise_and: u16 = 199;
    pub const not: u16 = 200;
    pub const phi: u16 = 245;
    pub const loop_merge: u16 = 246;
    pub const selection_merge: u16 = 247;
    pub const label: u16 = 248;
    pub const branch: u16 = 249;
    pub const branch_conditional: u16 = 250;
    pub const @"return": u16 = 253;
    pub const return_value: u16 = 254;
    pub const @"unreachable": u16 = 255;
};

pub const storage_function: u32 = 7;

/// Words written into fixed chunks (as `emit.Out`'s text: at compile
/// time, writing into one large array costs in proportion to its size).
pub fn Words(comptime chunks: usize) type {
    return struct {
        const Self = @This();
        pub const chunk = 256;
        buf: [chunks][chunk]u32 = undefined,
        len: usize = 0,
        over: bool = false,

        pub fn put(w: *Self, s_in: []const u32) void {
            if (w.len + s_in.len > chunk * chunks) {
                w.over = true;
                return;
            }
            var s = s_in;
            while (s.len > 0) {
                const at = w.len % chunk;
                const n = @min(chunk - at, s.len);
                @memcpy(w.buf[w.len / chunk][at..][0..n], s[0..n]);
                w.len += n;
                s = s[n..];
            }
        }

        pub fn one(w: *Self, v: u32) void {
            w.put(&.{v});
        }

        /// The words, flat (at run time).
        pub fn slice(w: *const Self) []const u32 {
            const flat: *const [chunk * chunks]u32 = @ptrCast(&w.buf);
            return flat[0..w.len];
        }

        /// The words as an array (at compile time).
        pub fn array(comptime w: *const Self) [w.len]u32 {
            const k = (w.len + chunk - 1) / chunk;
            const flat: [k * chunk]u32 = @bitCast(w.buf[0..k].*);
            return flat[0..w.len].*;
        }
    };
}

/// A shader's whole module.
pub const Out = Words(160);

/// A type or constant of the module: its opcode and operands (less the
/// result id), and its id.
const Entry = struct {
    op: u16,
    n: u8,
    w: [12]u32,
    id: u32,
};

pub const Error = error{Spirv};

/// The plain module read, and what the shader adds to it.
pub const Module = struct {
    words: []const u32,
    n_words: usize = 0,
    next: u32 = 0,
    /// `GLSL.std.450`'s import.
    ext: u32 = 0,
    /// The first function's first word.
    fn_start: usize = 0,
    /// `effect_color`: its words, id, type and parameter (kept).
    color_start: usize = 0,
    color_end: usize = 0,
    color: u32 = 0,
    color_type: u32 = 0,
    color_param: u32 = 0,
    /// `backdrop_at(EffectIn, vec2)`, by pointers as glslang passes them.
    backdrop: u32 = 0,
    /// Pointer (Function) to `EffectIn`.
    effect_ptr: u32 = 0,
    /// Ids the old `effect_color` defined, which no longer exist.
    dead: [64]u32 = undefined,
    n_dead: usize = 0,
    reg: [512]Entry = undefined,
    n_reg: usize = 0,
    /// New types and constants.
    globals: Words(8) = .{},
    /// New functions.
    code: Words(150) = .{},
    err: []const u8 = "",

    pub fn word(m: *const Module, i: usize) u32 {
        return m.words[i];
    }

    fn fail(m: *Module, msg: []const u8) Error {
        if (m.err.len == 0) m.err = msg;
        return error.Spirv;
    }

    /// Reads the plain module `words`.
    pub fn init(m: *Module, words: []const u32) Error!void {
        m.* = .{ .words = words };
        if (words.len < 5) return m.fail("not SPIR-V");
        m.n_words = words.len;
        if (m.word(0) != 0x07230203) return m.fail("not SPIR-V");
        m.next = m.word(3);
        var i: usize = 5;
        var in_color = false;
        while (i < m.n_words) {
            const head = m.word(i);
            const len: usize = head >> 16;
            const code: u16 = @truncate(head);
            if (len == 0 or i + len > m.n_words) return m.fail("a broken instruction");
            switch (code) {
                op.ext_inst_import => if (m.starts(i + 2, len - 2, "GLSL.std.450\x00")) {
                    m.ext = m.word(i + 1);
                },
                op.name => {
                    // An over shader's base has `effect_rgba` in its place.
                    if (m.starts(i + 2, len - 2, "effect_color(") or m.starts(i + 2, len - 2, "effect_rgba(")) m.color = m.word(i + 1);
                    if (m.starts(i + 2, len - 2, "backdrop_at(")) m.backdrop = m.word(i + 1);
                },
                op.type_void, op.type_bool, op.type_int, op.type_float, op.type_vector, op.type_pointer, op.type_function, op.constant, op.constant_true, op.constant_false => {
                    if (len - 2 > 12) return m.fail("a type of too many operands");
                    // A constant's type comes before its id; a type has none.
                    const at: usize = if (isConstant(code)) 2 else 1;
                    var e: Entry = .{ .op = code, .n = @intCast(len - 2), .w = @splat(0), .id = m.word(i + at) };
                    for (0..len - 2) |k| e.w[k] = m.word(if (k == 0 and at == 2) i + 1 else i + 2 + k);
                    try m.register(e);
                },
                op.function => {
                    if (m.fn_start == 0) m.fn_start = i;
                    if (m.word(i + 2) == m.color and m.color != 0) {
                        in_color = true;
                        m.color_start = i;
                        m.color_type = m.word(i + 4);
                    }
                },
                op.function_parameter => if (in_color and m.color_param == 0) {
                    m.color_param = m.word(i + 2);
                    m.effect_ptr = m.word(i + 1);
                },
                op.function_end => if (in_color) {
                    in_color = false;
                    m.color_end = i + 1;
                },
                else => {},
            }
            // Ids the old `effect_color`'s body defines.
            if (in_color and code != op.function and code != op.function_parameter) {
                if (resultAt(code)) |at| {
                    if (m.n_dead == m.dead.len) return m.fail("effect_color is too long");
                    m.dead[m.n_dead] = m.word(i + at);
                    m.n_dead += 1;
                }
            }
            i += len;
        }
        if (m.ext == 0 or m.color == 0 or m.backdrop == 0 or m.color_end == 0 or m.effect_ptr == 0)
            return m.fail("the plain effect's module lacks GLSL.std.450, effect_color or backdrop_at (names stripped?)");
    }

    /// Whether the string of `n` words at word `at` starts with `prefix`.
    fn starts(m: *const Module, at: usize, n: usize, prefix: []const u8) bool {
        if (prefix.len > n * 4) return false;
        for (prefix, 0..) |ch, k| {
            if (@as(u8, @truncate(m.word(at + k / 4) >> @intCast(8 * (k % 4)))) != ch) return false;
        }
        return true;
    }

    fn register(m: *Module, e: Entry) Error!void {
        if (m.n_reg == m.reg.len) return m.fail("too many types and constants");
        m.reg[m.n_reg] = e;
        m.n_reg += 1;
    }

    /// A new id.
    pub fn id(m: *Module) u32 {
        m.next += 1;
        return m.next - 1;
    }

    /// The id of the type or constant `code` of `operands`, declared
    /// among the new globals if the module has none.
    pub fn global(m: *Module, code: u16, operands: []const u32) u32 {
        for (m.reg[0..m.n_reg]) |e| {
            if (e.op == code and e.n == operands.len and std.mem.eql(u32, e.w[0..e.n], operands)) return e.id;
        }
        var e: Entry = .{ .op = code, .n = @intCast(operands.len), .w = @splat(0), .id = m.id() };
        @memcpy(e.w[0..operands.len], operands);
        m.register(e) catch return 0;
        m.globals.one(@as(u32, @intCast(operands.len + 2)) << 16 | code);
        if (isConstant(code)) {
            m.globals.put(&.{ operands[0], e.id });
            m.globals.put(operands[1..]);
        } else {
            m.globals.one(e.id);
            m.globals.put(operands);
        }
        return e.id;
    }

    pub fn pointer(m: *Module, ty: u32) u32 {
        return m.global(op.type_pointer, &.{ storage_function, ty });
    }

    /// An instruction of the new functions: `code` with `operands`.
    pub fn inst(m: *Module, code: u16, operands: []const u32) void {
        m.code.one(@as(u32, @intCast(operands.len + 1)) << 16 | code);
        m.code.put(operands);
    }

    /// An instruction of result type `ty` and a new result id: the id.
    pub fn result(m: *Module, code: u16, ty: u32, operands: []const u32) u32 {
        const r = m.id();
        m.code.one(@as(u32, @intCast(operands.len + 3)) << 16 | code);
        m.code.put(&.{ ty, r });
        m.code.put(operands);
        return r;
    }

    fn isDead(m: *const Module, x: u32) bool {
        for (m.dead[0..m.n_dead]) |d| if (d == x) return true;
        return false;
    }

    /// The whole module into `out`.
    pub fn finish(m: *const Module, out: *Out) Error!void {
        out.put(&.{ m.word(0), m.word(1), m.word(2), m.next, m.word(4) });
        var i: usize = 5;
        while (i < m.fn_start) {
            const len: usize = m.word(i) >> 16;
            const code: u16 = @truncate(m.word(i));
            const dead = (code == op.name or code == op.decorate) and m.isDead(m.word(i + 1));
            if (!dead) m.copy(out, i, len);
            i += len;
        }
        out.put(m.globals.slice());
        m.copy(out, m.fn_start, m.color_start - m.fn_start);
        m.copy(out, m.color_end, m.n_words - m.color_end);
        out.put(m.code.slice());
        if (out.over or m.globals.over or m.code.over) return error.Spirv;
    }

    fn copy(m: *const Module, out: *Out, at: usize, n: usize) void {
        out.put(m.words[at..][0..n]);
    }
};

fn isConstant(code: u16) bool {
    return code == op.constant or code == op.constant_true or code == op.constant_false or code == op.constant_null;
}

/// Where an instruction's result id is (its word), if it has one: those
/// a function's body holds.
fn resultAt(code: u16) ?usize {
    return switch (code) {
        op.label => 1,
        op.store, op.branch, op.branch_conditional, op.selection_merge, op.loop_merge, op.@"return", op.return_value, op.@"unreachable", op.function_end => null,
        // Kill (252) and the rest without a result.
        252 => null,
        else => 2,
    };
}

/// Compiles checked program `p` into `out`, on the plain module `words`
/// (`base`): null, or what failed.
pub fn build(p: *const ir.Program, words: []const u32, m: *Module, out: *Out) ?[]const u8 {
    m.init(words) catch return m.err;
    @import("spirv_fn.zig").emit(p, m) catch return if (m.err.len > 0) m.err else "too long";
    m.finish(out) catch return "the shader is too long";
    return null;
}
