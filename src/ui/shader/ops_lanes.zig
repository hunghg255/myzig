//! `ops.zig` for eight pixels at once (`cpu_lanes.zig`): a value is four
//! components, each a vector of eight lanes, one lane a pixel. Each lane
//! does the very arithmetic `ops.zig` does for one pixel, in the same
//! order, so it gives the same bits: adds, products, quotients, square
//! roots, floors, comparisons, minimums and maximums are exact per lane.
//! What is not plain IEEE arithmetic (sin, exp, pow, rounding to even,
//! integer division, float to integer conversions) runs `ops.zig`'s own
//! code, a lane at a time.
const std = @import("std");
const ir = @import("ir.zig");
const ops = @import("ops.zig");

pub const n = 8;
/// One component across the lanes.
pub const L = @Vector(n, u32);
pub const LF = @Vector(n, f32);
const LI = @Vector(n, i32);
/// A value: its four components, as `ops.V` holds them.
pub const W = [4]L;
/// Lanes, a bit each (bit l: lane l).
pub const Mask = u8;
pub const all: Mask = 0xff;

pub inline fn bools(m: Mask) @Vector(n, bool) {
    return @bitCast(m);
}

pub inline fn maskOf(b: @Vector(n, bool)) Mask {
    return @bitCast(b);
}

/// The lanes whose component 0 is not zero: `ops`'s `v[0] != 0`.
pub inline fn truth(w: W) Mask {
    return maskOf(w[0] != @as(L, @splat(0)));
}

pub inline fn select(m: Mask, a: W, b: W) W {
    var r: W = undefined;
    inline for (0..4) |k| r[k] = @select(u32, bools(m), a[k], b[k]);
    return r;
}

pub inline fn f(x: L) LF {
    return @bitCast(x);
}

pub inline fn u(x: LF) L {
    return @bitCast(x);
}

inline fn fs(w: W) [4]LF {
    return .{ f(w[0]), f(w[1]), f(w[2]), f(w[3]) };
}

inline fn us(x: [4]LF) W {
    return .{ u(x[0]), u(x[1]), u(x[2]), u(x[3]) };
}

/// A value the same in every lane.
pub inline fn uniform(v: ops.V) W {
    var r: W = undefined;
    inline for (0..4) |k| r[k] = @splat(v[k]);
    return r;
}

pub inline fn scalar(x: LF) W {
    return .{ u(x), u(x), u(x), u(x) };
}

pub inline fn boolean(m: Mask) W {
    const b = @select(u32, bools(m), @as(L, @splat(1)), @as(L, @splat(0)));
    return .{ b, b, b, b };
}

pub inline fn splat(w: W) W {
    return .{ w[0], w[0], w[0], w[0] };
}

/// Lane `l` of `w`, as `ops` holds a value.
pub inline fn lane(w: W, l: usize) ops.V {
    return .{ w[0][l], w[1][l], w[2][l], w[3][l] };
}

inline fn put(w: *W, l: usize, v: ops.V) void {
    inline for (0..4) |k| w[k][l] = v[k];
}

/// The sum of `x`'s first `c` components, as `ops.sum` adds them.
inline fn sum(x: [4]LF, comptime c: u8) LF {
    var t = x[0];
    inline for (1..c) |k| t += x[k];
    return t;
}

inline fn mulAll(a: [4]LF, b: [4]LF) [4]LF {
    var r: [4]LF = undefined;
    inline for (0..4) |k| r[k] = a[k] * b[k];
    return r;
}

pub inline fn convert(comptime from: ir.Type, comptime to: ir.Type, w: W) W {
    if (from == to) return w;
    return switch (to) {
        .f32 => switch (from) {
            .i32 => scalar(@floatFromInt(@as(LI, @bitCast(w[0])))),
            .u32, .bool => scalar(@floatFromInt(w[0])),
            else => unreachable,
        },
        .i32, .u32 => switch (from) {
            .f32 => blk: {
                var r: L = undefined;
                inline for (0..n) |l| r[l] = ops.toInt(f(w[0])[l], to);
                break :blk .{ r, r, r, r };
            },
            .i32, .u32, .bool => w,
            else => unreachable,
        },
        else => unreachable,
    };
}

pub inline fn unary(comptime op: ir.Op, comptime ty: ir.Type, a: W) W {
    var r: W = undefined;
    inline for (0..4) |k| r[k] = switch (op) {
        .neg => if (comptime ty.isFloat()) u(-f(a[k])) else @as(L, @splat(0)) -% a[k],
        .not => a[k] ^ @as(L, @splat(1)),
        .bit_not => ~a[k],
        else => unreachable,
    };
    return r;
}

/// `a op b`, of types `ta` and `tb`, as `ops.binary`.
pub inline fn binary(comptime op: ir.Op, comptime ta: ir.Type, comptime tb: ir.Type, a_in: W, b_in: W) W {
    const a = if (ta == .f32 and comptime tb.isVec()) splat(a_in) else a_in;
    const b = if (tb == .f32 and comptime ta.isVec()) splat(b_in) else b_in;
    if (comptime ta.isFloat()) {
        const x = fs(a);
        const y = fs(b);
        var r: [4]LF = undefined;
        switch (op) {
            .add, .sub, .mul, .div => inline for (0..4) |k| {
                r[k] = switch (op) {
                    .add => x[k] + y[k],
                    .sub => x[k] - y[k],
                    .mul => x[k] * y[k],
                    .div => x[k] / y[k],
                    else => unreachable,
                };
            },
            .eq => return boolean(maskOf(x[0] == y[0])),
            .ne => return boolean(maskOf(x[0] != y[0])),
            .lt => return boolean(maskOf(x[0] < y[0])),
            .le => return boolean(maskOf(x[0] <= y[0])),
            .gt => return boolean(maskOf(x[0] > y[0])),
            .ge => return boolean(maskOf(x[0] >= y[0])),
            else => unreachable,
        }
        return us(r);
    }
    if (ta == .bool) return switch (op) {
        .eq => boolean(maskOf(a[0] == b[0])),
        .ne => boolean(maskOf(a[0] != b[0])),
        else => unreachable,
    };
    const signed = ta == .i32;
    const x = a[0];
    const y = b[0];
    const xi: LI = @bitCast(x);
    const yi: LI = @bitCast(y);
    const sh: @Vector(n, u5) = @truncate(y & @as(L, @splat(31)));
    const r: L = switch (op) {
        .add => x +% y,
        .sub => x -% y,
        .mul => x *% y,
        .div, .rem => blk: {
            // Zero, and the signed edge, as `ops` checks: a lane at a time.
            var q: L = undefined;
            inline for (0..n) |l| q[l] = ops.binary(op, ta, tb, @splat(x[l]), @splat(y[l]))[0];
            break :blk q;
        },
        .bit_and => x & y,
        .bit_or => x | y,
        .bit_xor => x ^ y,
        .shl => x << sh,
        .shr => if (signed) @bitCast(xi >> sh) else x >> sh,
        .eq => return boolean(maskOf(x == y)),
        .ne => return boolean(maskOf(x != y)),
        .lt => return boolean(maskOf(if (signed) xi < yi else x < y)),
        .le => return boolean(maskOf(if (signed) xi <= yi else x <= y)),
        .gt => return boolean(maskOf(if (signed) xi > yi else x > y)),
        .ge => return boolean(maskOf(if (signed) xi >= yi else x >= y)),
        else => unreachable,
    };
    return .{ r, r, r, r };
}

/// `ops.math` itself, a lane at a time.
inline fn eachLane(comptime b: ir.Builtin, comptime ty: ir.Type, args: anytype) W {
    var r: W = undefined;
    inline for (0..n) |l| {
        var vals: [args.len]ops.V = undefined;
        inline for (args, 0..) |a, i| vals[i] = lane(a, l);
        put(&r, l, ops.math(b, ty, &vals));
    }
    return r;
}

/// A builtin of the math, args of type `ty`, as `ops.math`.
pub inline fn math(comptime b: ir.Builtin, comptime ty: ir.Type, args: anytype) W {
    const c = comptime ty.width();
    if (comptime ty.isInt()) return eachLane(b, ty, args);
    switch (b) {
        .sin, .cos, .tan, .asin, .acos, .atan, .sinh, .cosh, .tanh, .exp, .exp2, .log, .log2, .sign, .round, .pow, .atan2 => return eachLane(b, ty, args),
        else => {},
    }
    const x = fs(args[0]);
    const zero: LF = @splat(0);
    const one: LF = @splat(1);
    var r: [4]LF = undefined;
    switch (b) {
        .length, .dot, .distance => {
            const s = switch (b) {
                .length => @sqrt(sum(mulAll(x, x), c)),
                .dot => sum(mulAll(x, fs(args[1])), c),
                .distance => blk: {
                    const y = fs(args[1]);
                    var d: [4]LF = undefined;
                    inline for (0..4) |k| d[k] = x[k] - y[k];
                    break :blk @sqrt(sum(mulAll(d, d), c));
                },
                else => unreachable,
            };
            return scalar(s);
        },
        .normalize => {
            const s = @sqrt(sum(mulAll(x, x), c));
            inline for (0..4) |k| r[k] = x[k] / s;
        },
        .cross => {
            const y = fs(args[1]);
            r = .{ x[1] * y[2] - x[2] * y[1], x[2] * y[0] - x[0] * y[2], x[0] * y[1] - x[1] * y[0], zero };
        },
        .reflect => {
            const nn = fs(args[1]);
            const s = @as(LF, @splat(2)) * sum(mulAll(nn, x), c);
            inline for (0..4) |k| r[k] = x[k] - s * nn[k];
        },
        else => inline for (0..4) |k| {
            const y = if (args.len > 1) f(args[1][k]) else undefined;
            const z = if (args.len > 2) f(args[2][k]) else undefined;
            const v = x[k];
            r[k] = switch (b) {
                .sqrt => @sqrt(v),
                .inversesqrt => one / @sqrt(v),
                .abs => @abs(v),
                .floor => @floor(v),
                .ceil => @ceil(v),
                .fract => v - @floor(v),
                .trunc => @trunc(v),
                .mod => v - y * @floor(v / y),
                .min => @min(v, y),
                .max => @max(v, y),
                .step => @select(f32, y < v, zero, one),
                .clamp => @min(@max(v, y), z),
                .mix => v + (y - v) * z,
                .smoothstep => blk: {
                    const t = @min(@max((z - v) / (y - v), zero), one);
                    break :blk t * t * (@as(LF, @splat(3)) - @as(LF, @splat(2)) * t);
                },
                else => unreachable,
            };
        },
    }
    return us(r);
}
