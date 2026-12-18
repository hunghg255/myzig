//! Eight pixels at a time, the arithmetic the wave's CPU twins
//! (`wave_cpu.zig`) need besides `sweep_math.zig`'s: atan2, log2, exp2 and
//! pow as polynomials over whole vectors, within a few millionths.
const std = @import("std");
const m = @import("sweep_math.zig");

const V = m.V;
const s = m.s;

/// atan(y, x), within 2e-6.
pub fn atan2(y: V, x: V) V {
    const ax = @abs(x);
    const ay = @abs(y);
    const hi = @max(ax, ay);
    const lo = @min(ax, ay);
    const t = lo / @max(hi, s(1e-30));
    // atan on [0, 1]: t (1 + t² (...)), a minimax fit.
    const t2 = t * t;
    var p = s(-0.0040540580);
    p = p * t2 + s(0.0218612288);
    p = p * t2 + s(-0.0559098861);
    p = p * t2 + s(0.0964200441);
    p = p * t2 + s(-0.1390853351);
    p = p * t2 + s(0.1994653599);
    p = p * t2 + s(-0.3332985605);
    p = p * t2 + s(0.9999993329);
    var a = p * t;
    a = @select(f32, ay > ax, s(std.math.pi / 2.0) - a, a);
    a = @select(f32, x < s(0), s(std.math.pi) - a, a);
    return @select(f32, y < s(0), -a, a);
}

/// log2(x) for x > 0, within 3e-7 relative to the exponent.
pub fn log2(x: V) V {
    const bits: @Vector(m.n, i32) = @bitCast(x);
    const e = ((bits >> @splat(23)) & @as(@Vector(m.n, i32), @splat(255))) - @as(@Vector(m.n, i32), @splat(127));
    const mant: V = @bitCast((bits & @as(@Vector(m.n, i32), @splat(0x7fffff))) | @as(@Vector(m.n, i32), @splat(0x3f800000)));
    // log2 on [1, 2) through ln((1 + f) / (1 - f)) = 2 atanh f.
    const f = (mant - s(1)) / (mant + s(1));
    const f2 = f * f;
    var p = s(2.0 / 11.0);
    p = p * f2 + s(2.0 / 9.0);
    p = p * f2 + s(2.0 / 7.0);
    p = p * f2 + s(2.0 / 5.0);
    p = p * f2 + s(2.0 / 3.0);
    p = p * f2 + s(2);
    const ef: V = @floatFromInt(e);
    return ef + p * f * s(std.math.log2e);
}

/// 2^x.
pub fn exp2(x: V) V {
    return m.exp(x * s(std.math.ln2));
}

/// x^y for x ≥ 0 (0 at 0).
pub fn pow(x: V, y: f32) V {
    const r = exp2(log2(@max(x, s(1e-30))) * s(y));
    return @select(f32, x > s(0), r, s(0));
}

test "atan2, log2 and pow as the library's, within a few millionths" {
    var a: f32 = -3.1;
    while (a < 3.1) : (a += 0.0731) {
        for ([_]f32{ 0.3, 1, 7 }) |r| {
            const y = r * @sin(a);
            const x = r * @cos(a);
            const v: [m.n]f32 = atan2(s(y), s(x));
            try std.testing.expectApproxEqAbs(std.math.atan2(y, x), v[0], 4e-6);
        }
    }
    var x: f32 = 0.001;
    while (x < 50) : (x *= 1.37) {
        const l: [m.n]f32 = log2(s(x));
        try std.testing.expectApproxEqAbs(std.math.log2(x), l[0], 2e-6);
        const p: [m.n]f32 = pow(s(x), 1.0 / 2.4);
        try std.testing.expectApproxEqRel(std.math.pow(f32, x, 1.0 / 2.4), p[0], 3e-6);
    }
}
