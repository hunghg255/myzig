//! The SPIR-V of ZSL shaders (`spirv.zig`): each module whole and valid
//! for Vulkan 1.0 (`spirv-val`, where it is installed: written into a
//! temporary directory), made at compile time for the GPU tests' shaders
//! and at run time for one that uses every part of the language.
const std = @import("std");
const testing = std.testing;
const ir = @import("ir.zig");
const shader = @import("shader.zig");
const spirv = @import("spirv.zig");
const shaders = @import("tests_shaders.zig");
const ui = @import("../ui.zig");
const box = @import("box.zig");
const fx = @import("../gpu_fx_test.zig");

/// Every part of the language: types, operators, builtins, branches,
/// loops that break and continue, components assigned, uniforms across
/// float4s, `&&` and `||` around calls.
const everything =
    \\uniform a: f32;
    \\uniform b: vec3;
    \\uniform c: vec4;
    \\uniform n: i32;
    \\uniform k: u32;
    \\uniform on: bool;
    \\const half = 0.5;
    \\fn odd(x: i32) bool {
    \\    return (x & 1) == 1;
    \\}
    \\fn nothing(x: f32) void {
    \\    if (x > 0) {
    \\        return;
    \\    }
    \\}
    \\fn ints(x: i32, y: u32) f32 {
    \\    var i = x * 3 + 7 - (x / 2) % 5;
    \\    i = (i << 2) >> 1;
    \\    i ^= ~x | 3;
    \\    var u = y * 2654435761 + 1;
    \\    u = (u >> 3) ^ (u << 5);
    \\    u %= 1000;
    \\    u /= 3;
    \\    const s = abs(i) + sign(i) + min(i, 4) + max(i, -4) + clamp(i, -2, 2);
    \\    const t = abs(u) + sign(u) + min(u, 4) + max(u, 9) + clamp(u, 1, 2);
    \\    if (i < 0 or i >= 100 and !(i == 5) or i != 6 and i <= 7 or i > 8) {
    \\        i = -i;
    \\    }
    \\    if (u < 3 or u > 9 or u <= 1 or u >= 2 or u == 0 or u != 1) {
    \\        u += 1;
    \\    }
    \\    return f32(s) + f32(t) + f32(u32(i)) + f32(i32(u)) + f32(on) + f32(i32(a)) + f32(u32(a));
    \\}
    \\fn floats(p: vec2) vec3 {
    \\    var v = vec3(p, 1);
    \\    v.xy *= 2;
    \\    v.z = v.x - v.y;
    \\    v.zx = vec2(sin(v.x), cos(v.y));
    \\    v += vec3(tan(p.x), asin(0.3), acos(0.2)) + atan(p.y) + sinh(0.1) + cosh(0.1) + tanh(0.2);
    \\    v = v * exp(0.1) + exp2(0.2) + log(2.0) + log2(3.0) + pow(2.0, 0.5) + sqrt(2.0) + inversesqrt(4.0);
    \\    v = abs(v) + sign(v) + floor(v) + ceil(v) + fract(v) + round(v) + trunc(v);
    \\    v = mod(v, 1.5) + mod(v, vec3(2)) + min(v, 1) + max(v, vec3(0)) + clamp(v, 0, 1) + mix(v, b, 0.25);
    \\    v += step(0.5, v) + smoothstep(0, 1, v) + normalize(v) + cross(v, b) + reflect(v, normalize(b));
    \\    const s = length(v) + distance(v, b) + dot(v, b) + atan2(p.y, p.x) + length(a) + dot(a, 2.0) + mod(a, 3.0);
    \\    return v / s - v.zyx * half;
    \\}
    \\pub fn fragment(pos: vec2) vec4 {
    \\    var acc = vec3(0);
    \\    var i: i32 = 0;
    \\    while (i < n) : (i += 1) {
    \\        if (odd(i)) {
    \\            continue;
    \\        }
    \\        if (i > 40) {
    \\            break;
    \\        }
    \\        acc += floats(pos + f32(i));
    \\    }
    \\    for (0..4) |j| {
    \\        if (j == 3) {
    \\            break;
    \\        } else if (j == 1) {
    \\            continue;
    \\        } else {
    \\            acc.y += f32(j);
    \\        }
    \\    }
    \\    nothing(a);
    \\    if (on and ints(n, k) > 1 or a < 0) {
    \\        return vec4(backdrop(pos * 0.5).rgb, 1);
    \\    }
    \\    const q = size() + pixel() + vec2(pixel_scale()) + c.zw;
    \\    acc += backdrop(q).xyz * c.rgb;
    \\    // Squashed smoothly: every value tells.
    \\    const g = 0.5 + 0.5 * acc / (1 + abs(acc));
    \\    if (pos.x > 30) {
    \\        return vec4(g, 1);
    \\    } else {
    \\        return vec4(g.bgr * 0.5, 0.5);
    \\    }
    \\}
;

/// `everything`, compiled as apps compile shaders: its SPIR-V drawn on
/// Vulkan against its CPU twin.
pub const all_parts = shader.compile("test-everything", everything);

/// Control flow at its edges: branches that both return (in a loop too),
/// loops left only by `return`, a loop in a loop, statements after one
/// that leaves.
pub const flow = shader.compile("test-flow",
    \\uniform n: i32;
    \\fn pick(x: f32) f32 {
    \\    var i: i32 = 0;
    \\    while (true) : (i += 1) {
    \\        if (x < f32(i) * 10) {
    \\            return f32(i) * 0.1;
    \\        } else if (i > 8) {
    \\            return 0.95;
    \\        } else {
    \\            continue;
    \\        }
    \\    }
    \\    return 0;
    \\}
    \\fn grid(p: vec2) f32 {
    \\    var hits: i32 = 0;
    \\    for (0..n) |y| {
    \\        for (0..n) |x| {
    \\            if (x > y) {
    \\                break;
    \\            }
    \\            if (abs(p.x - f32(x) * 12) < 3 and abs(p.y - f32(y) * 8) < 3) {
    \\                hits += 1;
    \\            }
    \\        }
    \\        if (y > 6) {
    \\            return f32(hits) * 0.5;
    \\        }
    \\    }
    \\    if (hits > 0) {
    \\        return 1;
    \\    } else {
    \\        return 0;
    \\    }
    \\    return 0.25;
    \\}
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const g = grid(pos);
    \\    return vec4(pick(pos.x), g, pick(pos.y * 2), 1);
    \\}
);

/// One shader box over stripes, each test shader in turn.
const One = struct {
    which: usize,

    fn view(s: *One, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(8), .width = .fill, .height = .fill });
        defer ui.end(c);
        _ = c.open(.{ .direction = .row, .height = .fill, .width = .fill }, null);
        defer c.end();
        for (0..24) |k| {
            const col: ui.Color = if (k % 3 == 0) .hex(0xe0401a) else if (k % 3 == 1) .white else .hex(0x1a4ce0);
            _ = c.open(.{ .width = .{ .px = 8 }, .height = .fill, .background = col }, null);
            c.end();
        }
        const at: ui.Style = .{ .absolute = true, .offset = .{ .x = 12, .y = 10 }, .width = .{ .px = 150 }, .height = .{ .px = 80 }, .radius = 12 };
        switch (s.which) {
            0 => _ = box.shaderBox(c, &shaders.rings, .{ .time = 1.25, .tint = ui.Color{ .r = 0.1, .g = 0.3, .b = 0.9, .a = 0.8 }, .center = .{ 0.4, 0.5 } }, at),
            1 => _ = box.shaderBox(c, &shaders.noise, .{ .seed = 0x9e3779b9, .octaves = 4, .scale = 18 }, at),
            2 => _ = box.shaderBoxWith(c, &shaders.lens, .{ .strength = 0.35, .tint = ui.Color.white, .frosted = true }, at, .{ .blur = 1.5 }),
            3 => _ = box.shaderBox(c, &shaders.ring, .{ .time = 1.25, .strength = 0.8, .pad = 10, .radius = 14 }, at),
            // Its early return, then the rest.
            4 => _ = box.shaderBoxWith(c, &all_parts, .{ .a = 0.75, .b = .{ 0.2, 0.5, 0.9 }, .c = .{ 0.3, 0.6, 2, 3 }, .n = 9, .k = 12345, .on = true }, at, .{ .blur = 2 }),
            5 => _ = box.shaderBoxWith(c, &all_parts, .{ .a = 0.75, .b = .{ 0.2, 0.5, 0.9 }, .c = .{ 0.3, 0.6, 0.02, 0.03 }, .n = 9, .k = 12345, .on = false }, at, .{ .blur = 2 }),
            6 => _ = box.shaderBoxWith(c, &shaders.wide, shaders.wide_values, at, .{ .blur = 2 }),
            7 => _ = box.shaderBoxWith(c, &shaders.melt, .{ .k = 14, .gap = 30, .tint = ui.Color{ .r = 1, .g = 1, .b = 1, .a = 0.3 } }, .{ .absolute = true, .offset = .{ .x = 12, .y = 10 }, .width = .{ .px = 150 }, .height = .{ .px = 80 } }, .{ .blur = 3 }),
            else => _ = box.shaderBox(c, &flow, .{ .n = 9 }, at),
        }
        c.end();
    }
};

fn compareEach(d: fx.Draw) !void {
    const names = [_][]const u8{ "test-rings", "test-noise", "test-lens", "test-ring", "test-everything (early return)", "test-everything", "test-wide", "test-melt", "test-flow" };
    for (names, 0..) |name, k| {
        var s: One = .{ .which = k };
        fx.compareView(d, .init(&s, One.view), 220, 120) catch |e| {
            std.debug.print("shader {s}\n", .{name});
            return e;
        };
    }
}

test "Vulkan draws each test shader, and every part of the language, as their CPU twins do" {
    try fx.withVk(compareEach);
}

/// `src` compiled at run time, as `shader.compile` does at compile time.
fn build(gpa: std.mem.Allocator, src: []const u8) ![]u32 {
    const p = try gpa.create(ir.Program);
    defer gpa.destroy(p);
    var msg: [256]u8 = undefined;
    if (shader.checkSource(p, src, &msg)) |e| {
        std.debug.print("{s}\n", .{e});
        return error.Shader;
    }
    const m = try gpa.create(spirv.Module);
    defer gpa.destroy(m);
    const out = try gpa.create(spirv.Out);
    defer gpa.destroy(out);
    out.* = .{};
    if (spirv.build(p, &spirv.base, m, out)) |e| {
        std.debug.print("{s}\n", .{e});
        return error.Spirv;
    }
    return gpa.dupe(u32, out.slice());
}

/// Runs `spirv-val` on `words`, if it is installed: false if it is not.
fn validate(name: []const u8, words: []const u32) !bool {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "m.spv", .data = std.mem.sliceAsBytes(words) });
    const dir = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(dir);
    const path = try std.fs.path.join(gpa, &.{ dir, "m.spv" });
    defer gpa.free(path);
    const r = std.process.run(gpa, io, .{ .argv = &.{ "spirv-val", "--target-env", "vulkan1.0", path } }) catch |e| {
        if (e == error.FileNotFound) return false;
        return e;
    };
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    const ok = switch (r.term) {
        .exited => |code| code == 0,
        else => false,
    };
    if (!ok) {
        std.debug.print("spirv-val, {s}:\n{s}{s}\n", .{ name, r.stdout, r.stderr });
        return error.InvalidSpirv;
    }
    return true;
}

test "every test shader has SPIR-V, made at compile time, valid for Vulkan 1.0" {
    var checked = false;
    const own = [_]*const shader.Shader{ &all_parts, &flow };
    for (shaders.all ++ own) |s| {
        const w = s.effect.spirv;
        try testing.expect(w.len > spirv.base.len);
        try testing.expectEqual(@as(u32, 0x07230203), w[0]);
        checked = try validate(s.effect.name, w);
    }
    if (!checked) return error.SkipZigTest;
}

test "every part of the language makes valid SPIR-V at run time" {
    const gpa = testing.allocator;
    const w = try build(gpa, everything);
    defer gpa.free(w);
    if (!try validate("everything", w)) return error.SkipZigTest;
}

test "a shader's module is the plain effect's, its effect_color replaced" {
    const gpa = testing.allocator;
    const w = try build(gpa, "pub fn fragment() vec4 { return vec4(1, 0, 0, 1); }");
    defer gpa.free(w);
    var m: spirv.Module = undefined;
    try m.init(&spirv.base);
    // Every id the old effect_color made is gone, with its names.
    try testing.expect(m.n_dead > 0);
    try testing.expect(w[3] > m.next);
    const bytes = std.mem.sliceAsBytes(w);
    try testing.expect(std.mem.indexOf(u8, bytes, "effect_color(") != null);
    var i: usize = 5;
    while (i < w.len) {
        const len = w[i] >> 16;
        try testing.expect(len > 0);
        if (@as(u16, @truncate(w[i])) == spirv.op.name) {
            for (m.dead[0..m.n_dead]) |d| try testing.expect(w[i + 1] != d);
        }
        i += len;
    }
    try testing.expectEqual(w.len, i);
}

test "the plain module's parts are found" {
    var m: spirv.Module = undefined;
    try m.init(&spirv.base);
    try testing.expect(m.ext != 0 and m.color != 0 and m.backdrop != 0 and m.effect_ptr != 0);
    try testing.expect(m.fn_start < m.color_start and m.color_start < m.color_end);
    try testing.expectError(error.Spirv, m.init(&.{ 0x07230203, 1, 2 }));
}
