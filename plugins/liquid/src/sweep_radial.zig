//! The lean's field (`sweep_lean.zsl`) by distance from its point: how
//! far the page moves out along the line from the point, how much it
//! blurs and splits, and how much of it shows, at every half point
//! (further apart past 1023 points) out to where it ends. The field is the
//! same all around the point, so the CPU twin (`sweep_cpu.zig`) reads it
//! here, eight distances at once, where it would work out five
//! exponentials a pixel. Each thread keeps its own table and fills it
//! again when the field changes, once a frame.
const std = @import("std");
const m = @import("sweep_math.zig");

const V = m.V;
const s = m.s;

/// The lean's numbers (its uniforms, in points).
pub const Field = struct {
    span: f32,
    reach: f32,
    scale: f32,
    gather: f32,
    haze: f32,
    front: f32,
    width: f32,
    ring: f32,
    /// The ring of blur around the point, in points (GATHER.haze).
    haze_px: f32 = 16,

    /// The lean's field for a span (`sweep_lean.zsl` works out its reach,
    /// scale and crest width from it alike).
    pub fn of(span: f32, gather: f32, haze: f32, front: f32, ring: f32, haze_px: f32) Field {
        const reach = span * 1.15;
        return .{
            .span = span,
            .reach = reach,
            .scale = std.math.clamp(span / 600, 0.25, 1),
            .gather = gather,
            .haze = haze,
            .front = front,
            .width = 0.5 * reach / @sqrt(@as(f32, 28)),
            .ring = ring,
            .haze_px = haze_px,
        };
    }

    /// The field at `d` points from the point: the move outwards, the
    /// blur, the split, and the share of the lean that shows.
    pub fn at(f: Field, d: f32) [4]f32 {
        const within = 1 - smooth(0.6 * f.reach, f.reach, d);
        if (within <= 0) return .{ 0, 0, 0, 0 };
        const near = @exp(-d / (0.45 * f.span));
        var move = d * f.gather * 0.16 * near;
        var blur = f.haze * f.haze_px * f.scale * near * near * smooth(48, 48 + 0.22 * f.span, d);
        const u = (d - f.front) / f.width;
        const crest = @exp(-u * u);
        const tu = (u + 2.6) / 1.4;
        const trough = @exp(-tu * tu);
        move -= (crest * 22 - trough * 8) * f.ring * f.scale;
        const wu = (u * 0.5 + 0.2) / 0.9;
        blur += 14 * f.scale * f.ring * @exp(-wu * wu);
        move *= within;
        blur *= within;
        const split = crest * f.ring * 2 * f.scale * within;
        return .{ move, blur, split, smooth(0.2, 1.2, @abs(move) + blur) };
    }
};

fn smooth(e0: f32, e1: f32, x: f32) f32 {
    const t = std.math.clamp((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
}

/// Steps at most: a field of 1024 points, half a point apart.
const cap = 2048;

/// A field's table: per step, the four values, then what each adds by
/// the next step.
pub const Table = struct {
    key: ?Field = null,
    inv: f32 = 0,
    last: f32 = 0,
    rows: [cap][8]f32 = undefined,

    fn fill(t: *Table, f: Field) void {
        const step = @max(0.5, f.reach / (cap - 2));
        const n: usize = @min(cap, @as(usize, @intFromFloat(@ceil(f.reach / step))) + 2);
        var next = f.at(0);
        for (0..n) |i| {
            const here = next;
            next = f.at(@as(f32, @floatFromInt(i + 1)) * step);
            for (0..4) |c| {
                t.rows[i][c] = here[c];
                t.rows[i][4 + c] = next[c] - here[c];
            }
        }
        t.inv = 1 / step;
        t.last = @floatFromInt(n - 1);
    }

    /// The field at distances `d` (points): move, blur, split, shown.
    pub fn read(t: *const Table, d: V) [4]V {
        const fi = @min(d * s(t.inv), s(t.last));
        const fl = @floor(fi);
        const fr = fi - fl;
        const idx: [m.n]u32 = @as(@Vector(m.n, u32), @intFromFloat(fl));
        var r: [8]V = undefined;
        inline for (0..8) |l| r[l] = t.rows[idx[l]];
        const c = transpose(r);
        var out: [4]V = undefined;
        inline for (0..4) |k| out[k] = c[k] + fr * c[4 + k];
        return out;
    }
};

threadlocal var mine: ?*Table = null;

/// This thread's table of field `f`; null when there is no memory for it.
pub fn of(f: Field) ?*const Table {
    const t = mine orelse blk: {
        const t = std.heap.page_allocator.create(Table) catch return null;
        t.* = .{};
        mine = t;
        break :blk t;
    };
    const same = if (t.key) |k| std.mem.eql(u8, std.mem.asBytes(&k), std.mem.asBytes(&f)) else false;
    if (!same) {
        t.fill(f);
        t.key = f;
    }
    return t;
}

/// Eight rows of eight as eight columns.
fn transpose(r: [8]V) [8]V {
    const lo = [8]i32{ 0, -1, 1, -2, 4, -5, 5, -6 };
    const hi = [8]i32{ 2, -3, 3, -4, 6, -7, 7, -8 };
    var t: [8]V = undefined;
    inline for (0..4) |p| {
        t[2 * p] = @shuffle(f32, r[2 * p], r[2 * p + 1], lo);
        t[2 * p + 1] = @shuffle(f32, r[2 * p], r[2 * p + 1], hi);
    }
    const a = [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 };
    const b = [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 };
    var u: [8]V = undefined;
    inline for (0..2) |h| {
        u[4 * h + 0] = @shuffle(f32, t[4 * h], t[4 * h + 2], a);
        u[4 * h + 1] = @shuffle(f32, t[4 * h], t[4 * h + 2], b);
        u[4 * h + 2] = @shuffle(f32, t[4 * h + 1], t[4 * h + 3], a);
        u[4 * h + 3] = @shuffle(f32, t[4 * h + 1], t[4 * h + 3], b);
    }
    const first = [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 };
    const second = [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 };
    var out: [8]V = undefined;
    inline for (0..4) |q| {
        out[q] = @shuffle(f32, u[q], u[4 + q], first);
        out[4 + q] = @shuffle(f32, u[q], u[4 + q], second);
    }
    return out;
}

test "the table reads the field between its steps" {
    const f: Field = .{ .span = 800, .reach = 920, .scale = 1, .gather = 0.6, .haze = 0.6, .front = 400, .width = 87, .ring = 0.5 };
    const t = of(f).?;
    const ds = [m.n]f32{ 0, 10.1, 47.3, 200, 401.7, 650, 919, 2000 };
    const got = t.read(ds);
    for (ds, 0..) |d, l| {
        const want = f.at(d);
        inline for (0..4) |c| {
            const lanes: [m.n]f32 = got[c];
            try std.testing.expectApproxEqAbs(want[c], lanes[l], 2e-3);
        }
    }
    // Eight rows turned into eight columns.
    var rows: [8][8]f32 = undefined;
    for (0..8) |i| for (0..8) |j| {
        rows[i][j] = @floatFromInt(10 * i + j);
    };
    var r: [8]V = undefined;
    for (&r, rows) |*v, row| v.* = row;
    const c = transpose(r);
    for (0..8) |i| {
        const col: [8]f32 = c[i];
        for (0..8) |j| try std.testing.expectEqual(@as(f32, @floatFromInt(10 * j + i)), col[j]);
    }
}
