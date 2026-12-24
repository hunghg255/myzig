//! A checked program's expressions as SPIR-V (`spirv_fn.zig` emits the
//! statements around them): each an id, of the node's type. They compute
//! what `emit.zig`'s text does in GLSL, glslang's instructions for it,
//! and where GLSL leaves a result undefined, the CPU twin's (`ops.zig`):
//! shifts take five bits, `%` truncates (OpSRem). `&&` and `||` skip
//! their right side as GLSL does (a selection and an OpPhi); a scalar
//! float spreads to the vector it meets; math builtins are GLSL.std.450's.
const std = @import("std");
const ir = @import("ir.zig");
const lex = @import("lex.zig");
const spirv = @import("spirv.zig");
const Fn = @import("spirv_fn.zig").Fn;

const op = spirv.op;
const Error = spirv.Error;

/// GLSL.std.450's instructions used.
const std450 = struct {
    const round_even = 2;
    const trunc = 3;
    const f_abs = 4;
    const s_abs = 5;
    const f_sign = 6;
    const s_sign = 7;
    const floor = 8;
    const ceil = 9;
    const fract = 10;
    const sin = 13;
    const cos = 14;
    const tan = 15;
    const asin = 16;
    const acos = 17;
    const atan = 18;
    const sinh = 19;
    const cosh = 20;
    const tanh = 21;
    const atan2 = 25;
    const pow = 26;
    const exp = 27;
    const log = 28;
    const exp2 = 29;
    const log2 = 30;
    const sqrt = 31;
    const inverse_sqrt = 32;
    const f_min = 37;
    const u_min = 38;
    const s_min = 39;
    const f_max = 40;
    const u_max = 41;
    const s_max = 42;
    const f_clamp = 43;
    const u_clamp = 44;
    const s_clamp = 45;
    const f_mix = 46;
    const step = 48;
    const smooth_step = 49;
    const length = 66;
    const distance = 67;
    const cross = 68;
    const normalize = 69;
    const reflect = 71;
};

pub fn float(e: *Fn, v: f32) u32 {
    return e.m.global(op.constant, &.{ e.ty(.f32), @bitCast(v) });
}

pub fn int(e: *Fn, t: ir.Type, v: u32) u32 {
    return e.m.global(op.constant, &.{ e.ty(t), v });
}

fn boolean(e: *Fn, v: bool) u32 {
    return e.m.global(if (v) op.constant_true else op.constant_false, &.{e.ty(.bool)});
}

/// Scalar `v` as a vector of type `t`.
pub fn splat(e: *Fn, t: ir.Type, v: u32) u32 {
    const w = t.width();
    const all = [4]u32{ v, v, v, v };
    return e.m.result(op.composite_construct, e.ty(t), all[0..w]);
}

/// `EffectIn`'s member `k` (p, rect, radius, params) of type `t`.
pub fn field(e: *Fn, k: u32, t: ir.Type) u32 {
    const at = e.m.result(op.access_chain, e.ptr(t), &.{ e.in, int(e, .i32, k) });
    return e.m.result(op.load, e.ty(t), &.{at});
}

/// `params[k]`.
fn param4(e: *Fn, k: u32) u32 {
    const at = e.m.result(op.access_chain, e.ptr(.vec4), &.{ e.in, int(e, .i32, 3), int(e, .i32, k) });
    return e.m.result(op.load, e.ty(.vec4), &.{at});
}

/// Float `at` of the params (sixteen, or a wide shader's thirty-two).
fn paramFloat(e: *Fn, at: u32) u32 {
    return e.m.result(op.composite_extract, e.ty(.f32), &.{ param4(e, at / 4), at % 4 });
}

/// Pixels a point: `params[3].w` (a wide shader's `params[7].w`).
pub fn scale(e: *Fn) u32 {
    return paramFloat(e, e.p.scaleAt());
}

/// `backdrop_at(i, p)`, through the function's vec2 variable.
pub fn backdropAt(e: *Fn, p: u32) u32 {
    e.m.inst(op.store, &.{ e.tmp, p });
    return e.m.result(op.function_call, e.ty(.vec3), &.{ e.m.backdrop, e.in, e.tmp });
}

fn uniform(e: *Fn, u: ir.Uniform) u32 {
    const m = e.m;
    switch (u.ty) {
        // Their bits, as the app set them (`shader.zig`).
        .i32, .u32 => return m.result(op.bitcast, e.ty(u.ty), &.{paramFloat(e, u.offset)}),
        .bool => return m.result(op.f_unord_not_equal, e.ty(.bool), &.{ paramFloat(e, u.offset), float(e, 0) }),
        .f32 => return paramFloat(e, u.offset),
        else => {
            const w = u.ty.width();
            if (u.offset / 4 == (u.offset + w - 1) / 4) {
                const v = param4(e, u.offset / 4);
                var sel: [4]u32 = undefined;
                for (0..w) |k| sel[k] = (u.offset + @as(u32, @intCast(k))) % 4;
                return shuffle(e, u.ty, v, v, sel[0..w]);
            }
            var parts: [4]u32 = undefined;
            for (0..w) |k| parts[k] = paramFloat(e, u.offset + @as(u32, @intCast(k)));
            return m.result(op.composite_construct, e.ty(u.ty), parts[0..w]);
        },
    }
}

fn shuffle(e: *Fn, t: ir.Type, a: u32, b: u32, sel: []const u32) u32 {
    var ops: [6]u32 = undefined;
    ops[0] = a;
    ops[1] = b;
    @memcpy(ops[2..][0..sel.len], sel);
    return e.m.result(op.vector_shuffle, e.ty(t), ops[0 .. 2 + sel.len]);
}

/// Components of `v` (`swizzle` node `n`).
pub fn swizzle(e: *Fn, n: ir.Node, v: u32) u32 {
    if (n.d == 1) return e.m.result(op.composite_extract, e.ty(.f32), &.{ v, n.c & 3 });
    var sel: [4]u32 = undefined;
    for (0..n.d) |k| sel[k] = (n.c >> @intCast(2 * k)) & 3;
    return shuffle(e, n.ty, v, v, sel[0..n.d]);
}

fn literal(e: *Fn, n: ir.Node) u32 {
    const s = e.p.text(n.str);
    return switch (n.ty) {
        .bool => boolean(e, s[0] == 't'),
        .f32, .lit_float => float(e, if (std.mem.indexOfAny(u8, s, ".eE") != null and !(s.len > 1 and (s[1] == 'x' or s[1] == 'X')))
            std.fmt.parseFloat(f32, s) catch 0
        else
            @floatFromInt(lex.intValue(s).?)),
        else => int(e, if (n.ty == .u32) .u32 else .i32, @truncate(lex.intValue(s).?)),
    };
}

/// `a op b`, of result type `t` (for comparisons, `b`'s type): `a`
/// spread to a vector already if `b` is one, `b` of type `tb` (a scalar
/// float spreads here to `t`'s vector).
pub fn arith(e: *Fn, o: ir.Op, t: ir.Type, a: u32, tb: ir.Type, b_in: u32) u32 {
    const m = e.m;
    var b = b_in;
    const ty: ir.Type = if (o.isCompare()) tb else t;
    if (!o.isCompare() and t.isVec() and tb == .f32) b = splat(e, t, b);
    const rt = e.ty(if (o.isCompare()) .bool else t);
    if (ty.isFloat()) {
        const code: u16 = switch (o) {
            .add => op.f_add,
            .sub => op.f_sub,
            .mul => op.f_mul,
            .div => op.f_div,
            .eq => op.f_ord_equal,
            .ne => op.f_unord_not_equal,
            .lt => op.f_ord_less_than,
            .le => op.f_ord_less_than_equal,
            .gt => op.f_ord_greater_than,
            .ge => op.f_ord_greater_than_equal,
            else => unreachable,
        };
        return m.result(code, rt, &.{ a, b });
    }
    if (ty == .bool) return m.result(if (o == .eq) op.logical_equal else op.logical_not_equal, rt, &.{ a, b });
    const signed = ty == .i32;
    // Five bits of the shift, as Direct3D and the CPU twin take it.
    if (o == .shl or o == .shr) b = m.result(op.bitwise_and, e.ty(tb), &.{ b, int(e, tb, 31) });
    if (o == .div or o == .rem) return divide(e, o == .div, signed, tb, a, b);
    const code: u16 = switch (o) {
        .add => op.i_add,
        .sub => op.i_sub,
        .mul => op.i_mul,
        .bit_and => op.bitwise_and,
        .bit_or => op.bitwise_or,
        .bit_xor => op.bitwise_xor,
        .shl => op.shift_left_logical,
        .shr => if (signed) op.shift_right_arithmetic else op.shift_right_logical,
        .eq => op.i_equal,
        .ne => op.i_not_equal,
        .lt => if (signed) op.s_less_than else op.u_less_than,
        .le => if (signed) op.s_less_than_equal else op.u_less_than_equal,
        .gt => if (signed) op.s_greater_than else op.u_greater_than,
        .ge => if (signed) op.s_greater_than_equal else op.u_greater_than_equal,
        else => unreachable,
    };
    return m.result(code, rt, &.{ a, b });
}

/// `a / b` or `a % b` of integers, with the CPU twin's results (`ops.zig`)
/// where SPIR-V's are undefined: all ones by zero, and the least integer
/// by -1 wraps.
fn divide(e: *Fn, quotient: bool, signed: bool, ty: ir.Type, a: u32, b: u32) u32 {
    const m = e.m;
    const t = e.ty(ty);
    const ones = int(e, ty, 0xffffffff);
    const zero = m.result(op.i_equal, e.ty(.bool), &.{ b, int(e, ty, 0) });
    var by = m.result(op.select, t, &.{ zero, int(e, ty, 1), b });
    if (!signed) {
        const r = m.result(if (quotient) op.u_div else op.u_mod, t, &.{ a, by });
        return m.result(op.select, t, &.{ zero, ones, r });
    }
    const minus = m.result(op.i_equal, e.ty(.bool), &.{ b, ones });
    by = m.result(op.select, t, &.{ minus, int(e, ty, 1), by });
    var r = m.result(if (quotient) op.s_div else op.s_rem, t, &.{ a, by });
    if (quotient) r = m.result(op.select, t, &.{ minus, m.result(op.i_sub, t, &.{ int(e, ty, 0), a }), r });
    return m.result(op.select, t, &.{ zero, ones, r });
}

fn binary(e: *Fn, n: ir.Node) Error!u32 {
    const m = e.m;
    if (n.op == .@"and" or n.op == .@"or") {
        // The right side only where it decides, as GLSL evaluates it.
        const a = try expr(e, n.a);
        const from = e.block_label;
        const right = m.id();
        const merge = m.id();
        m.inst(op.selection_merge, &.{ merge, 0 });
        e.leave(op.branch_conditional, if (n.op == .@"and") &.{ a, right, merge } else &.{ a, merge, right });
        e.label(right);
        const b = try expr(e, n.b);
        const end = e.block_label;
        e.leave(op.branch, &.{merge});
        e.label(merge);
        return m.result(op.phi, e.ty(.bool), &.{ a, from, b, end });
    }
    const ta = e.p.nodes[n.a].ty;
    const tb = e.p.nodes[n.b].ty;
    var a = try expr(e, n.a);
    const b = try expr(e, n.b);
    // A scalar float on the left spreads to the right's vector.
    if (ta == .f32 and tb.isVec()) a = splat(e, tb, a);
    if (n.op.isCompare()) return arith(e, n.op, .bool, a, tb, b);
    return arith(e, n.op, n.ty, a, tb, b);
}

fn convert(e: *Fn, from: ir.Type, to: ir.Type, v: u32) u32 {
    const m = e.m;
    if (from == to) return v;
    const rt = e.ty(to);
    if (from == .bool) {
        const one = if (to == .f32) float(e, 1) else int(e, to, 1);
        const zero = if (to == .f32) float(e, 0) else int(e, to, 0);
        return m.result(op.select, rt, &.{ v, one, zero });
    }
    const code: u16 = switch (to) {
        .f32 => if (from == .i32) op.convert_s_to_f else op.convert_u_to_f,
        .i32 => if (from == .f32) op.convert_f_to_s else op.bitcast,
        .u32 => if (from == .f32) op.convert_f_to_u else op.bitcast,
        else => unreachable,
    };
    return m.result(code, rt, &.{v});
}

pub fn expr(e: *Fn, i: u16) Error!u32 {
    const n = e.p.nodes[i];
    const m = e.m;
    switch (n.tag) {
        .lit => return literal(e, n),
        .local => return m.result(op.load, e.ty(n.ty), &.{e.vars[e.base + n.a]}),
        .uniform => return uniform(e, e.p.uniforms[n.a]),
        .unary => {
            const a = try expr(e, n.a);
            const code: u16 = switch (n.op) {
                .neg => if (n.ty.isFloat()) op.f_negate else op.s_negate,
                .not => op.logical_not,
                else => op.not,
            };
            return m.result(code, e.ty(n.ty), &.{a});
        },
        .binary => return binary(e, n),
        .builtin => return builtin(e, n),
        .user_call => {
            var args: [ir.max_params + 2]u32 = undefined;
            args[0] = e.fns[n.c];
            args[1] = e.in;
            for (e.p.args(&n), 0..) |a, k| args[2 + k] = try expr(e, a);
            return m.result(op.function_call, e.ty(n.ty), args[0 .. 2 + n.b]);
        },
        .construct => {
            const list = e.p.args(&n);
            if (list.len == 1 and e.p.nodes[list[0]].ty == .f32) return splat(e, n.ty, try expr(e, list[0]));
            var parts: [4]u32 = undefined;
            for (list, 0..) |a, k| parts[k] = try expr(e, a);
            return m.result(op.composite_construct, e.ty(n.ty), parts[0..list.len]);
        },
        .convert => return convert(e, e.p.nodes[n.a].ty, n.ty, try expr(e, n.a)),
        .swizzle => return swizzle(e, n, try expr(e, n.a)),
        .splat => return splat(e, n.ty, try expr(e, n.a)),
        else => unreachable,
    }
}

fn ext(e: *Fn, t: ir.Type, inst: u32, args: []const u32) u32 {
    var ops: [5]u32 = undefined;
    ops[0] = e.m.ext;
    ops[1] = inst;
    @memcpy(ops[2..][0..args.len], args);
    return e.m.result(op.ext_inst, e.ty(t), ops[0 .. 2 + args.len]);
}

fn builtin(e: *Fn, n: ir.Node) Error!u32 {
    const b: ir.Builtin = @fromBackingInt(@intCast(n.c));
    const m = e.m;
    switch (b) {
        .size => {
            const r = field(e, 1, .vec4);
            const zw = shuffle(e, .vec2, r, r, &.{ 2, 3 });
            return m.result(op.f_div, e.ty(.vec2), &.{ zw, splat(e, .vec2, scale(e)) });
        },
        .pixel_scale => return scale(e),
        .pixel => return field(e, 0, .vec2),
        .backdrop => {
            const at = try expr(e, e.p.args(&n)[0]);
            const r = field(e, 1, .vec4);
            const corner = shuffle(e, .vec2, r, r, &.{ 0, 1 });
            const off = m.result(op.vector_times_scalar, e.ty(.vec2), &.{ at, scale(e) });
            const c = backdropAt(e, m.result(op.f_add, e.ty(.vec2), &.{ corner, off }));
            return m.result(op.composite_construct, e.ty(.vec4), &.{ c, float(e, 1) });
        },
        else => {},
    }
    const list = e.p.args(&n);
    var a: [3]u32 = undefined;
    for (list, 0..) |x, k| a[k] = try expr(e, x);
    const args = a[0..list.len];
    const gen = e.p.nodes[list[0]].ty;
    const t = n.ty;
    if (gen.isInt()) {
        const signed = gen == .i32;
        return switch (b) {
            .abs => if (signed) ext(e, t, std450.s_abs, args) else args[0],
            .sign => if (signed) ext(e, t, std450.s_sign, args) else blk: {
                const pos = m.result(op.u_greater_than, e.ty(.bool), &.{ args[0], int(e, .u32, 0) });
                break :blk m.result(op.select, e.ty(.u32), &.{ pos, int(e, .u32, 1), int(e, .u32, 0) });
            },
            .min => ext(e, t, if (signed) std450.s_min else std450.u_min, args),
            .max => ext(e, t, if (signed) std450.s_max else std450.u_max, args),
            .clamp => ext(e, t, if (signed) std450.s_clamp else std450.u_clamp, args),
            else => unreachable,
        };
    }
    return switch (b) {
        .mod => m.result(op.f_mod, e.ty(t), args),
        .dot => if (gen.isVec()) m.result(op.dot, e.ty(.f32), args) else m.result(op.f_mul, e.ty(.f32), args),
        else => ext(e, t, switch (b) {
            .sin => std450.sin,
            .cos => std450.cos,
            .tan => std450.tan,
            .asin => std450.asin,
            .acos => std450.acos,
            .atan => std450.atan,
            .sinh => std450.sinh,
            .cosh => std450.cosh,
            .tanh => std450.tanh,
            .exp => std450.exp,
            .exp2 => std450.exp2,
            .log => std450.log,
            .log2 => std450.log2,
            .sqrt => std450.sqrt,
            .inversesqrt => std450.inverse_sqrt,
            .abs => std450.f_abs,
            .sign => std450.f_sign,
            .floor => std450.floor,
            .ceil => std450.ceil,
            .fract => std450.fract,
            .round => std450.round_even,
            .trunc => std450.trunc,
            .normalize => std450.normalize,
            .pow => std450.pow,
            .atan2 => std450.atan2,
            .min => std450.f_min,
            .max => std450.f_max,
            .step => std450.step,
            .clamp => std450.f_clamp,
            .mix => std450.f_mix,
            .smoothstep => std450.smooth_step,
            .length => std450.length,
            .distance => std450.distance,
            .cross => std450.cross,
            .reflect => std450.reflect,
            else => unreachable,
        }, args),
    };
}
