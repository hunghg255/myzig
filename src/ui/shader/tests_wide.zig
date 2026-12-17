//! Wide shaders (`effect.Shader.wide`): uniforms past fifteen floats, up
//! to thirty-one, which the effect carries in four rows more. The compiler
//! marks them and stops past thirty-one; the CPU twin and the CPU renderer
//! draw them as a computation in Zig does; the GPUs as the CPU does
//! (`tests_gpu.zig`, `tests_spirv.zig`, where they draw the same shader).
const std = @import("std");
const testing = std.testing;
const ui = @import("../ui.zig");
const ir = @import("ir.zig");
const shader = @import("shader.zig");
const box = @import("box.zig");
const effect = @import("../effect.zig");
const text = @import("../text.zig");
const Backdrop = @import("../backdrop.zig").Backdrop;
const shaders = @import("tests_shaders.zig");

const wide = &shaders.wide;
const values = shaders.wide_values;

fn errorOf(src: []const u8) !?[]const u8 {
    const p = try testing.allocator.create(ir.Program);
    defer testing.allocator.destroy(p);
    const S = struct {
        var msg: [256]u8 = undefined;
    };
    return shader.checkSource(p, src, &S.msg);
}

const frag = "pub fn fragment(pos: vec2) vec4 { return vec4(0); }\n";

test "uniforms take up to thirty-one floats: past fifteen the shader is wide, past thirty-one an error" {
    const seven_vec4 = "uniform a: vec4;\nuniform b: vec4;\nuniform c: vec4;\nuniform d: vec4;\nuniform e: vec4;\nuniform f: vec4;\nuniform g: vec4;\n";
    // 28 + 3 = 31 floats: wide, and no error.
    try testing.expect(try errorOf(seven_vec4 ++ "uniform h: vec3;\n" ++ frag) == null);
    // 32 floats: one too many, where the last is declared.
    const msg = (try errorOf(seven_vec4 ++ "uniform h: vec4;\n" ++ frag)).?;
    try testing.expect(std.mem.indexOf(u8, msg, "8:9: the uniforms take more than 31 floats") != null);
    // Sixteen floats make a shader wide, fifteen do not.
    const p = try testing.allocator.create(ir.Program);
    defer testing.allocator.destroy(p);
    var buf: [256]u8 = undefined;
    try testing.expect(shader.checkSource(p, "uniform a: vec4;\nuniform b: vec4;\nuniform c: vec4;\nuniform d: vec3;\n" ++ frag, &buf) == null);
    try testing.expect(!p.wide);
    try testing.expect(shader.checkSource(p, "uniform a: vec4;\nuniform b: vec4;\nuniform c: vec4;\nuniform d: vec4;\n" ++ frag, &buf) == null);
    try testing.expect(p.wide);
}

test "a wide shader's params are eight float4s, the pixels a point their last float" {
    try testing.expect(wide.effect.wide);
    try testing.expect(!shaders.rings.effect.wide);
    try testing.expectEqual(@as(u8, 15), wide.uniform("e").?.offset);
    try testing.expectEqual(@as(u8, 23), wide.uniform("on").?.offset);
    const k = shader.params(wide, values, 2);
    try testing.expectEqual(@as(usize, 8), k.len);
    try testing.expectEqual(@as(f32, 2), k[7][3]);
    // e across the sixteenth float: its x the last of `params`, its y the
    // first of `more`.
    try testing.expectEqual(@as(f32, 0.5), k[3][3]);
    try testing.expectEqual(@as(f32, 0.25), k[4][0]);
    try testing.expectEqual(@as(i32, 7), @as(i32, @bitCast(k[5][2])));
    // A narrow shader's are as they were: four, the scale at the 16th.
    const n = shader.params(&shaders.rings, .{ .time = 1 }, 3);
    try testing.expectEqual(@as(usize, 4), n.len);
    try testing.expectEqual(@as(f32, 3), n[3][3]);
    // Every backend reads the last float for the pixels a point.
    for ([_][]const u8{ wide.effect.hlsl, wide.effect.glsl, wide.effect.msl }) |src| {
        try testing.expect(std.mem.indexOf(u8, src, "_i.params[7].w") != null);
    }
}

/// What the test shader draws at point `pos` of a box `size` points large,
/// at `scale` pixels a point, over a backdrop of color `under`: the
/// shader's arithmetic in Zig, then rounded as the GPUs' targets hold it.
fn reference(pos: [2]f32, size: [2]f32, scale: f32, under: [3]f32) [3]f32 {
    const v = values;
    const t = [2]f32{ pos[0] / size[0], pos[1] / size[1] };
    var col: [3]f32 = undefined;
    for (0..3) |i| {
        const m = v.a[i] + (v.b[i] - v.a[i]) * t[0];
        col[i] = m * v.c[i] + v.d[i] * t[1];
        col[i] = col[i] * (0.5 + 0.5 * v.e[0]) + v.f[i] * v.e[1];
    }
    if (v.on) std.mem.swap(f32, &col[0], &col[2]);
    for (&col) |*x| x.* += @as(f32, @floatFromInt(v.n)) * 0.01 * scale;
    const alpha = std.math.clamp(v.a[3] * v.g + v.f[3] * t[1] + v.d[3] * under[1], 0, 1);
    var out: [3]f32 = undefined;
    for (0..3) |i| {
        const x = col[i] * alpha + under[i] * (1 - alpha);
        out[i] = @floor(std.math.clamp(x, 0, 1) * 255 + 0.5) / 255;
    }
    return out;
}

test "the CPU twin draws a wide shader as the reference computes" {
    const gpa = testing.allocator;
    const under = [3]f32{ 0.2, 0.4, 0.8 };
    var b: Backdrop = .{ .x0 = 0, .y0 = 0, .x1 = 240, .y1 = 120, .down = 1, .sigma = 0, .radius = 0, .w = 240, .h = 120 };
    b.pix = try gpa.alloc(f32, 4 * 240 * 120);
    defer b.deinit(gpa);
    for (0..240 * 120) |i| b.pix[4 * i ..][0..4].* = .{ under[0], under[1], under[2], 1 };
    const scale = 2;
    const k = shader.params(wide, values, scale);
    const rect = [4]f32{ 20, 10, 200, 100 };
    var in: effect.Input = .{ .p = .{ 0, 0 }, .rect = rect, .radius = 0, .params = k[0..4], .more = k[4..8], .backdrop = &b };
    for ([_][2]f32{ .{ 20.5, 10.5 }, .{ 120.5, 60.5 }, .{ 219.5, 109.5 }, .{ 77.5, 33.5 } }) |p| {
        in.p = p;
        const got = wide.effect.cpu(&in);
        const want = reference(.{ (p[0] - rect[0]) / scale, (p[1] - rect[1]) / scale }, .{ rect[2] / scale, rect[3] / scale }, scale, under);
        for (0..3) |ch| try testing.expectApproxEqAbs(want[ch], got[ch], 1.01 / 255.0);
    }
}

/// A wide shader box over a backdrop of one color.
const Scene = struct {
    fn view(_: *Scene, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x3366cc) }, null);
        defer c.end();
        _ = box.shaderBox(c, wide, values, .{ .absolute = true, .offset = .{ .x = 20, .y = 10 }, .width = .{ .px = 100 }, .height = .{ .px = 60 } });
        c.end();
    }
};

test "the CPU renderer draws a wide shader's effect, its four rows more, as the reference computes" {
    const gpa = testing.allocator;
    var s: Scene = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Scene.view), .{ .width = 140, .height = 80, .scale = 2 });
    defer t.deinit();
    t.frame();
    // The CPU renderer's pixels (Metal's where text is the system's).
    const frame = try t.render(gpa);
    defer frame.deinit(gpa);
    const px = [2]usize{ frame.width, frame.height };
    const bytes = frame.bytes;
    const levels: u32 = if (text.portable) 1 else 2;
    const under = [3]f32{ 0x33.0 / 255.0, 0x66.0 / 255.0, 0xcc.0 / 255.0 };
    var checked: usize = 0;
    var y: usize = 22;
    while (y < 138) : (y += 7) {
        var x: usize = 42;
        while (x < 238) : (x += 9) {
            const pos = [2]f32{ (@as(f32, @floatFromInt(x)) + 0.5) / 2 - 20, (@as(f32, @floatFromInt(y)) + 0.5) / 2 - 10 };
            const want = reference(pos, .{ 100, 60 }, 2, under);
            const at = (y * px[0] + x) * 4;
            // BGRA.
            const got = [3]u8{ bytes[at + 2], bytes[at + 1], bytes[at] };
            for (0..3) |ch| {
                const w: i32 = @intFromFloat(@round(want[ch] * 255));
                if (@abs(w - @as(i32, got[ch])) > levels) {
                    std.debug.print("at {d},{d}: {any}, not {any}\n", .{ x, y, got, want });
                    return error.TestUnexpectedResult;
                }
            }
            checked += 1;
        }
    }
    try testing.expect(checked > 100);
}
