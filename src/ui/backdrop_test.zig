//! The CPU renderer's backdrop effects, drawn as they first were, one
//! channel of one texel or pixel at a time, against the steps that draw
//! them several at a time (`backdrop_blur.zig`, `raster_effect.zig`): the
//! same pixels, to the bit, over random frames, shapes, blurs, scales and
//! clips.
const std = @import("std");
const testing = std.testing;
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const effect = @import("effect.zig");
const backdrop = @import("backdrop.zig");
const raster_effects = @import("raster_effects.zig");
const damage = @import("damage.zig");
const raster_fx = @import("raster_fx.zig");
const Backdrop = backdrop.Backdrop;

/// `Backdrop.read` a texel at a time.
fn readOne(b: *Backdrop, gpa: std.mem.Allocator, img: backdrop.Image) !void {
    const size = b.texels();
    if (size[0] == 0) return;
    const k = b.down;
    b.w = size[0];
    b.h = size[1];
    b.pix = try gpa.alloc(f32, 4 * b.w * b.h);
    const inv = 1 / @as(f32, @floatFromInt(k * k));
    for (0..b.h) |j| for (0..b.w) |i| {
        var c: [4]f32 = @splat(0);
        for (0..k) |dy| {
            const y = @min(b.y0 + j * k + dy, b.y1 - 1);
            for (0..k) |dx| {
                const x = @min(b.x0 + i * k + dx, b.x1 - 1);
                const p = img.bytes[4 * (y * img.width + x) ..][0..4];
                c[0] += @as(f32, @floatFromInt(p[2])) / 255;
                c[1] += @as(f32, @floatFromInt(p[1])) / 255;
                c[2] += @as(f32, @floatFromInt(p[0])) / 255;
                c[3] += @as(f32, @floatFromInt(p[3])) / 255;
            }
        }
        for (0..4) |ch| b.pix[4 * (j * b.w + i) + ch] = backdrop.texel(c[ch] * inv);
    };
    if (b.radius == 0) return;
    var wbuf: [backdrop.max_radius + 1]f32 = undefined;
    const w = b.weights(&wbuf);
    const tmp = try gpa.alloc(f32, b.pix.len);
    defer gpa.free(tmp);
    for (0..b.h) |j| blurLine(tmp, b.pix, 4, 4 * b.w * j, b.w, w);
    for (0..b.w) |i| blurLine(b.pix, tmp, 4 * b.w, 4 * i, b.h, w);
}

fn blurLine(dst: []f32, src: []const f32, step: usize, base: usize, n: usize, w: []const f32) void {
    const rad = w.len - 1;
    var sum = w[0];
    for (1..rad + 1) |o| sum += 2 * w[o];
    for (0..n) |i| {
        var c: [4]f32 = undefined;
        for (0..4) |ch| c[ch] = src[base + i * step + ch] * w[0];
        for (1..rad + 1) |o| {
            const a = base + (if (i >= o) i - o else 0) * step;
            const b = base + @min(i + o, n - 1) * step;
            for (0..4) |ch| c[ch] += (src[a + ch] + src[b + ch]) * w[o];
        }
        for (0..4) |ch| dst[base + i * step + ch] = backdrop.texel(c[ch] / sum);
    }
}

fn sdRound(r: [4]f32, radius: f32, px: f32, py: f32) f32 {
    const hx = r[2] / 2;
    const hy = r[3] / 2;
    const rad = @min(radius, hx, hy);
    const ax = @abs(px - r[0] - hx) - hx + rad;
    const ay = @abs(py - r[1] - hy) - hy + rad;
    const mx = @max(ax, 0);
    const my = @max(ay, 0);
    return @sqrt(mx * mx + my * my) + @min(@max(ax, ay), 0) - rad;
}

/// An effect drawn a pixel at a time, as `Backdrop.sample` samples.
fn drawOne(gpa: std.mem.Allocator, out: gpu.Pixels, i: *const gpu.Instance, rows: []const [4]f32, scale: f32) !void {
    const row: usize = @intFromFloat(i.uv[0]);
    const a = raster_fx.area(out.width, out.height, i.rect, i.clip, scale) orelse return;
    const r: [4]f32 = .{ i.rect[0] * scale, i.rect[1] * scale, i.rect[2] * scale, i.rect[3] * scale };
    const radius = i.radius * scale;
    const img: backdrop.Image = .{ .bytes = out.bytes, .width = out.width, .height = out.height };
    var b = Backdrop.of(r, rows[row][0] * scale, out.width, out.height);
    try readOne(&b, gpa, img);
    defer b.deinit(gpa);
    if (b.pix.len == 0) return;
    const shader = effect.shaderOf(rows, row);
    const params = effect.paramsOf(rows, row);
    const more = effect.moreOf(rows, row);
    const inv = 1 / scale;
    for (a[1]..a[3]) |y| for (a[0]..a[2]) |x| {
        const px = @as(f32, @floatFromInt(x)) + 0.5;
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const cov = std.math.clamp(0.5 - sdRound(r, radius, px, py), 0, 1) * raster.clipCover(i, px * inv, py * inv, inv);
        if (cov <= 0) continue;
        const in: effect.Input = .{ .p = .{ px, py }, .rect = r, .radius = radius, .params = params, .more = more, .backdrop = &b };
        const c = if (shader) |s| s.cpu(&in) else b.sample(px, py);
        raster.blend(out.bytes, (y * out.width + x) * 4, c[0] * cov, c[1] * cov, c[2] * cov, cov);
    };
}

/// A lens: what is under it, read from farther out the nearer its edge.
const Lens = struct {
    fn color(in: *const effect.Input) [3]f32 {
        const cx = in.rect[0] + in.rect[2] / 2;
        const cy = in.rect[1] + in.rect[3] / 2;
        const k = in.params[0][0];
        const c = in.sample(cx + (in.p[0] - cx) * k, cy + (in.p[1] - cy) * k);
        return .{ c[2], c[0] * 0.5 + 0.2, c[1] };
    }
    const shader: effect.Shader = .{ .name = "lens", .cpu = color };
};

/// The lens, its strength among a wide shader's params (`Effect.more`).
const WideLens = struct {
    fn color(in: *const effect.Input) [3]f32 {
        const cx = in.rect[0] + in.rect[2] / 2;
        const cy = in.rect[1] + in.rect[3] / 2;
        const k = in.more[3][2];
        const c = in.sample(cx + (in.p[0] - cx) * k, cy + (in.p[1] - cy) * k);
        return .{ c[1], c[2] * in.more[0][0], c[0] };
    }
    const shader: effect.Shader = .{ .name = "wide-lens", .cpu = color, .wide = true };
};

fn randomFrame(rand: std.Random, bytes: []u8, w: usize, h: usize) void {
    // Stripes and blocks, with noise: what blurs to many levels.
    const a = rand.intRangeAtMost(usize, 2, 9);
    for (0..h) |y| for (0..w) |x| {
        const p = bytes[4 * (y * w + x) ..][0..4];
        const base: u8 = @intCast(((x / a) * 37 + (y / 3) * 11) % 256);
        const alpha: u8 = if ((x + y) % 7 == 0) rand.int(u8) else 255;
        p.* = .{ base, rand.int(u8), @intCast((x * 3) % 256), alpha };
        for (p[0..3]) |*ch| ch.* = @min(ch.*, alpha);
    };
}

test "backdrops read several texels at a time are those read one at a time" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(7);
    const rand = prng.random();
    const w = 197;
    const h = 131;
    const bytes = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(bytes);
    var s: backdrop.Scratch = .{};
    defer s.deinit(gpa);
    for (0..60) |n| {
        randomFrame(rand, bytes, w, h);
        const img: backdrop.Image = .{ .bytes = bytes, .width = w, .height = h };
        const blurs = [_]f32{ 0, 0.4, 1, 2.5, 3.9, 6, 9, 12, 17, 24, 40, 90 };
        const blur = blurs[n % blurs.len];
        const r: [4]f32 = .{ rand.float(f32) * 220 - 20, rand.float(f32) * 150 - 20, rand.float(f32) * 120 + 1, rand.float(f32) * 90 + 1 };
        var one = Backdrop.of(r, blur, w, h);
        try readOne(&one, gpa, img);
        defer one.deinit(gpa);
        var all = Backdrop.of(r, blur, w, h);
        try all.read(gpa, img);
        defer all.deinit(gpa);
        try testing.expectEqualSlices(u32, @ptrCast(one.pix), @ptrCast(all.pix));
        // Only what pixels in part of it sample.
        const a: [4]usize = .{ rand.intRangeLessThan(usize, 0, w), rand.intRangeLessThan(usize, 0, h), 0, 0 };
        const part: [4]usize = .{ a[0], a[1], rand.intRangeAtMost(usize, a[0] + 1, w), rand.intRangeAtMost(usize, a[1] + 1, h) };
        var some = Backdrop.of(r, blur, w, h);
        const need = some.texelsAt(part);
        try some.readInto(gpa, &s, img, need);
        if (one.pix.len == 0) continue;
        for (need.r0..need.r1) |j| {
            const at = 4 * (j * one.w + need.c0);
            const len = 4 * (need.c1 - need.c0);
            try testing.expectEqualSlices(u32, @ptrCast(one.pix[at..][0..len]), @ptrCast(some.pix[at..][0..len]));
        }
    }
}

test "effects drawn eight pixels at a time are those drawn one at a time" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(11);
    const rand = prng.random();
    const w = 181;
    const h = 127;
    const one = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(one);
    const many = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(many);
    var s: raster_effects.Scratch = .{};
    defer s.deinit(gpa);
    for (0..80) |n| {
        randomFrame(rand, one, w, h);
        @memcpy(many, one);
        const scales = [_]f32{ 1, 2, 1.5, 1.25 };
        const scale = scales[n % scales.len];
        const e: effect.Effect = .{
            .blur = rand.float(f32) * 30,
            .shader = if (n % 3 == 2) &Lens.shader else null,
            .params = .{ .{ 0.6 + rand.float(f32) * 0.5, 0, 0, 0 }, @splat(0), @splat(0), @splat(0) },
        };
        const rows = effect.encode(&e);
        const pw = @as(f32, @floatFromInt(w)) / scale;
        const ph = @as(f32, @floatFromInt(h)) / scale;
        const rect: [4]f32 = .{ rand.float(f32) * pw - 10, rand.float(f32) * ph - 10, rand.float(f32) * 70 + 0.5, rand.float(f32) * 50 + 0.5 };
        var i: gpu.Instance = .{ .rect = rect, .color = @splat(0), .radius = rand.float(f32) * 30, .kind = gpu.Kind.effect };
        if (n % 2 == 1) {
            const cx = rect[0] + rand.float(f32) * 20 - 10;
            const cy = rect[1] + rand.float(f32) * 20 - 10;
            i.clip = .{ cx, cy, cx + rand.float(f32) * 80 + 5, cy + rand.float(f32) * 60 + 5 };
            if (n % 4 == 1) i.clip_round = gpu.clipRound(rand.float(f32) * 20 + 1, @intCast(n % 16));
            if (n % 8 == 3) i.clip_round = gpu.clipContinuous(rand.float(f32) * 20 + 1, 15);
        }
        if (n % 5 == 4) i.radius = -i.radius;
        const out1: gpu.Pixels = .{ .bytes = one, .width = w, .height = h };
        const out2: gpu.Pixels = .{ .bytes = many, .width = w, .height = h };
        try drawOne(gpa, out1, &i, &rows, scale);
        var markers: damage.Markers = .{ .part = null };
        raster_effects.draw(gpa, &s, out2, (&i)[0..1], &rows, scale, &markers);
        try testing.expectEqualSlices(u8, one, many);
    }
}

test "effects one after another, wide ones among them, on several cores, are those drawn one at a time" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(5);
    const rand = prng.random();
    const w = 640;
    const h = 400;
    const one = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(one);
    const many = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(many);
    var s: raster_effects.Scratch = .{};
    defer s.deinit(gpa);
    for (0..6) |n| {
        randomFrame(rand, one, w, h);
        @memcpy(many, one);
        // Effects of every kind, overlapping one another: each reads what
        // those before it drew.
        // Wide ones among them: their rows take four more.
        var rows_buf: [12 * (effect.rows_per_effect + effect.wide_rows)][4]f32 = undefined;
        var at: usize = 0;
        var list: [12]gpu.Instance = undefined;
        for (&list, 0..) |*i, k| {
            const e: effect.Effect = .{
                .blur = if (k % 4 == 3) 0 else rand.float(f32) * 24,
                .shader = if (k % 6 == 5) &WideLens.shader else if (k % 3 == 2) &Lens.shader else null,
                .params = .{ .{ 0.7, 0, 0, 0 }, @splat(0), @splat(0), @splat(0) },
                .more = .{ .{ 0.8, 0, 0, 0 }, @splat(0), @splat(0), .{ 0, 0, 0.6, 0 } },
            };
            const row = at;
            rows_buf[at..][0..effect.rows_per_effect].* = effect.encode(&e);
            at += effect.rows_per_effect;
            if (k % 6 == 5) {
                rows_buf[at..][0..effect.wide_rows].* = e.more;
                at += effect.wide_rows;
            }
            const x = @as(f32, @floatFromInt(k % 4)) * 150 + rand.float(f32) * 60 - 20;
            const y = @as(f32, @floatFromInt(k / 4)) * 120 + rand.float(f32) * 40 - 10;
            i.* = .{ .rect = .{ x, y, 120 + rand.float(f32) * 60, 90 + rand.float(f32) * 40 }, .color = @splat(0), .radius = rand.float(f32) * 24, .uv = .{ @floatFromInt(row), 0, 0, 0 }, .kind = gpu.Kind.effect };
            if (k % 5 == 1) i.clip = .{ x + 10, y + 5, x + 100, y + 70 };
        }
        const rows = rows_buf[0..at];
        const scale: f32 = if (n % 2 == 0) 1 else 1.5;
        for (&list) |*i| try drawOne(gpa, .{ .bytes = one, .width = w, .height = h }, i, rows, scale);
        var markers: damage.Markers = .{ .part = null };
        raster_effects.draw(gpa, &s, .{ .bytes = many, .width = w, .height = h }, &list, rows, scale, &markers);
        try testing.expectEqualSlices(u8, one, many);
    }
}

/// ZSL shaders drawn eight pixels at a time (`Shader.cpu_lanes`) against
/// their twins a pixel at a time (`drawOne`).
const shaders = @import("shader/tests_shaders.zig");

/// The lens test shader, its lane 2's green turned over where it is drawn.
const Broken = struct {
    fn lanes(in: *const effect.Lanes) [3]@Vector(effect.lanes, f32) {
        var c = shaders.lens.effect.cpu_lanes.?(in);
        if (in.active & (1 << 2) != 0) c[1][2] = 1 - c[1][2];
        return c;
    }
    const shader: effect.Shader = s: {
        var s = shaders.lens.effect;
        s.cpu_lanes = lanes;
        break :s s;
    };
};

/// Draws ZSL shader effects over random frames, shapes, blurs, scales and
/// clips, both ways: error.TestUnexpectedResult when a pixel differs.
fn compareShaders(list: []const *const effect.Shader, seed: u64, rounds: usize) !void {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const w = 173;
    const h = 119;
    const one = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(one);
    const many = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(many);
    var s: raster_effects.Scratch = .{};
    defer s.deinit(gpa);
    for (0..rounds) |n| {
        randomFrame(rand, one, w, h);
        @memcpy(many, one);
        const scales = [_]f32{ 1, 2, 1.5, 1.25 };
        const scale = scales[n % scales.len];
        const sh = list[n % list.len];
        var e: effect.Effect = .{ .blur = if (n % 3 == 0) 0 else rand.float(f32) * 20, .shader = sh };
        // Uniforms of every kind from small random bits: floats near 1,
        // small ints, then the pixels a point.
        const flat: *[32]f32 = @ptrCast(&e.params);
        for (flat[0..16]) |*f| f.* = rand.float(f32) * 2;
        for (&e.more) |*row| for (row) |*f| {
            f.* = rand.float(f32) * 2;
        };
        flat[15] = scale;
        e.more[3][3] = scale;
        var rows_buf: [effect.rows_per_effect + effect.wide_rows][4]f32 = undefined;
        rows_buf[0..effect.rows_per_effect].* = effect.encode(&e);
        rows_buf[effect.rows_per_effect..].* = e.more;
        const rows = rows_buf[0 .. effect.rows_per_effect + @as(usize, if (sh.wide) effect.wide_rows else 0)];
        const pw = @as(f32, @floatFromInt(w)) / scale;
        const ph = @as(f32, @floatFromInt(h)) / scale;
        const rect: [4]f32 = .{ rand.float(f32) * pw - 10, rand.float(f32) * ph - 10, rand.float(f32) * 70 + 0.5, rand.float(f32) * 50 + 0.5 };
        var i: gpu.Instance = .{ .rect = rect, .color = @splat(0), .radius = rand.float(f32) * 30, .kind = gpu.Kind.effect };
        if (n % 2 == 1) {
            const cx = rect[0] + rand.float(f32) * 20 - 10;
            const cy = rect[1] + rand.float(f32) * 20 - 10;
            i.clip = .{ cx, cy, cx + rand.float(f32) * 80 + 5, cy + rand.float(f32) * 60 + 5 };
            if (n % 4 == 1) i.clip_round = gpu.clipRound(rand.float(f32) * 20 + 1, @intCast(n % 16));
        }
        try drawOne(gpa, .{ .bytes = one, .width = w, .height = h }, &i, rows, scale);
        var markers: damage.Markers = .{ .part = null };
        raster_effects.draw(gpa, &s, .{ .bytes = many, .width = w, .height = h }, (&i)[0..1], rows, scale, &markers);
        if (!std.mem.eql(u8, one, many)) return error.TestUnexpectedResult;
    }
}

test "ZSL shader effects drawn eight pixels at a time are their twins drawn a pixel at a time" {
    // Their ints small enough for their loops: the noise's octaves and
    // the flow's counts take the bits of floats under 2, which are large.
    const list = [_]*const effect.Shader{ &shaders.rings.effect, &shaders.lens.effect, &shaders.ring.effect, &shaders.wide.effect };
    try compareShaders(&list, 13, 60);
    // A lane drawn wrong is found.
    try testing.expectError(error.TestUnexpectedResult, compareShaders(&.{&Broken.shader}, 13, 8));
}
