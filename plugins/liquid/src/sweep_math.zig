//! Eight pixels at a time, the arithmetic the turn's CPU twins
//! (`sweep_cpu.zig`) do: exp, cos and sin as polynomials over whole
//! vectors, within a few millionths, where a lane at a time would call
//! the library eight times.
const std = @import("std");
const ui = @import("myzig").ui;

pub const n = ui.effect.lanes;
pub const V = @Vector(n, f32);
pub const B = @Vector(n, bool);

pub inline fn s(v: f32) V {
    return @splat(v);
}

pub inline fn clamp(v: V, lo: f32, hi: f32) V {
    return @min(@max(v, s(lo)), s(hi));
}

pub inline fn smoothstep(e0: f32, e1: f32, x: V) V {
    const t = clamp((x - s(e0)) * s(1 / (e1 - e0)), 0, 1);
    return t * t * (s(3) - s(2) * t);
}

pub inline fn mix(a: V, b: V, t: V) V {
    return a + (b - a) * t;
}

/// e^x, relative error under 2e-7 (0 below e^-87).
pub fn exp(x_in: V) V {
    const x = clamp(x_in, -87, 88);
    const t = x * s(std.math.log2e);
    const k = @round(t);
    const f = (t - k) * s(std.math.ln2);
    // e^f on [-ln2/2, ln2/2].
    var p = s(1.0 / 5040.0);
    p = p * f + s(1.0 / 720.0);
    p = p * f + s(1.0 / 120.0);
    p = p * f + s(1.0 / 24.0);
    p = p * f + s(1.0 / 6.0);
    p = p * f + s(0.5);
    p = p * f + s(1);
    p = p * f + s(1);
    const ki: @Vector(n, i32) = @intFromFloat(k);
    const scale: V = @bitCast((ki + @as(@Vector(n, i32), @splat(127))) << @splat(23));
    return p * scale;
}

/// cos(2π r), within 3e-7.
pub fn cosTurns(r_in: V) V {
    const r = r_in - @round(r_in);
    const a = @abs(r);
    const far = a > s(0.25);
    const q = @select(f32, far, s(0.5) - a, a) * s(2 * std.math.pi);
    const q2 = q * q;
    var p = s(-1.0 / 3628800.0);
    p = p * q2 + s(1.0 / 40320.0);
    p = p * q2 + s(-1.0 / 720.0);
    p = p * q2 + s(1.0 / 24.0);
    p = p * q2 + s(-0.5);
    p = p * q2 + s(1);
    return @select(f32, far, -p, p);
}

pub fn cos(x: V) V {
    return cosTurns(x * s(1.0 / (2.0 * std.math.pi)));
}

pub fn sin(x: V) V {
    return cosTurns(x * s(1.0 / (2.0 * std.math.pi)) - s(0.25));
}

/// The lanes of mask `active` (bit l: lane l).
pub fn lanesOf(active: u8) B {
    const bits: @Vector(n, u8) = @splat(active);
    const one: @Vector(n, u8) = @splat(1);
    return (bits >> std.simd.iota(u3, n)) & one == one;
}

/// The generic twin's last step for an opaque color: clamped, rounded
/// to 8 bits, 0 in lanes not drawn.
pub fn finish(active: u8, c: [3]V) [3]V {
    const on = lanesOf(active);
    var out: [3]V = undefined;
    inline for (0..3) |i| {
        const q = @floor(clamp(c[i], 0, 1) * s(255) + s(0.5)) * s(1.0 / 255.0);
        out[i] = @select(f32, on, q, s(0));
    }
    return out;
}

test "exp, cos and sin as the library's, within a few millionths" {
    var x: f32 = -20;
    while (x < 20) : (x += 0.137) {
        const v: [n]f32 = exp(s(x));
        try std.testing.expectApproxEqRel(@exp(x), v[0], 1e-6);
        const c: [n]f32 = cos(s(x));
        try std.testing.expectApproxEqAbs(@cos(x), c[0], 2e-6);
        const sn: [n]f32 = sin(s(x));
        try std.testing.expectApproxEqAbs(@sin(x), sn[0], 2e-6);
    }
}
