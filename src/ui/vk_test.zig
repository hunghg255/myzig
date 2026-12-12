//! The Vulkan renderer against the CPU renderer, offscreen (targets read
//! back), as `gl_test.zig` tests OpenGL's: frames of widgets and of quads,
//! borders, rounded clips, glyphs, pictures and shadows must come out the
//! same, to rounding. On Mesa's lavapipe in the container; skipped where
//! there is no Vulkan loader, driver or device (macOS, the web).
const std = @import("std");
const testing = std.testing;
const ui = @import("ui.zig");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const types = @import("types.zig");
const vk = @import("vk.zig");

/// A renderer on the first device, or the test skipped.
fn renderer() !vk.Renderer {
    // Elsewhere than Linux and Windows, `error.Unsupported` is the only error.
    return vk.Renderer.init(testing.allocator) catch |e| if (e == error.Unsupported) error.SkipZigTest else e;
}

/// Within `worst` levels everywhere and `mean` on average (the OpenGL
/// tests' bounds).
fn expectClose(a: []const u8, b: []const u8, mean: f64, worst: u8) !void {
    var total: u64 = 0;
    var most: u8 = 0;
    for (a, b) |x, y| {
        const d = if (x > y) x - y else y - x;
        total += d;
        most = @max(most, d);
    }
    const m = @as(f64, @floatFromInt(total)) / @as(f64, @floatFromInt(a.len));
    if (m >= mean or most > worst) {
        std.debug.print("vulkan vs cpu: mean {d:.4}, worst {d}\n", .{ m, most });
        return error.TestExpectedClose;
    }
}

const Scene = struct {
    on: bool = true,
    value: f32 = 0.4,
    picture: []const u8 = "",
    fn view(s: *Scene, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(20), .gap = 14, .width = .fill, .height = .fill });
        defer ui.end(c);
        ui.text(c, "Settings", .{ .size = 22, .weight = .bold });
        ui.card(c, .{ .gap = 10, .shadow = .{ .blur = 18, .y = 6 } });
        {
            defer ui.end(c);
            ui.text(c, "Wrapped text in a card with a shadow, long enough to break onto a second line.", .{ .size = 13, .wrap = true });
            _ = ui.toggle(c, "Notifications", &s.on);
            _ = ui.slider(c, &s.value, .{});
        }
        {
            const box = ui.div(c).row().w(150).h(36).rounded(12).clip();
            defer box.end();
            const left = ui.div(c).w(90).hFull().bg(.hex(0xd04a2f));
            left.end();
            const right = ui.div(c).grow().hFull().clip().bg(.hex(0x2f6fd0));
            defer right.end();
            ui.text(c, "clipped", .{ .size = 12, .color = .{ .r = 1, .g = 1, .b = 1 } });
        }
        ui.row(c, .{ .gap = 8 });
        defer ui.end(c);
        _ = ui.button(c, "Save", .{ .variant = .primary, .icon = "checkmark" });
        _ = ui.button(c, "Cancel", .{});
        ui.icon(c, "star.fill", .{ .size = 18, .color = c.theme.accent });
        ui.badge(c, "new", c.theme.accent);
        _ = ui.image(c, .{ .key = "gradient", .bytes = s.picture, .max_width = 60, .radius = 8 });
        // A part of it, pixelated: nearest texels, as the CPU picks them.
        _ = ui.image(c, .{ .key = "gradient", .bytes = s.picture, .source = .{ .x = 5, .y = 3, .w = 7, .h = 5 }, .pixelated = true, .size = .{ .w = 31, .h = 23 }, .radius = 0 });
    }
};

test "Vulkan draws the widgets the CPU renderer draws: text, icons, shadows, clips, a picture" {
    // Known at compile time: off Linux and Windows (on macOS the atlas is
    // the system's, without `mask`) this is not compiled.
    if (!@import("vk_api.zig").supported) return error.SkipZigTest;
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    var px: [48 * 32 * 4]u8 = undefined;
    for (0..32) |y| for (0..48) |x| {
        const a: u8 = @intCast(255 - x * 2);
        px[(y * 48 + x) * 4 ..][0..4].* = .{ @intCast(y * 8 * a / 255), @intCast(x * 5 * a / 255), @intCast(200 * @as(u32, a) / 255), a };
    };
    const picture = try @import("png.zig").encode(gpa, .{ .bytes = &px, .width = 48, .height = 32 });
    defer gpa.free(picture);
    var scene: Scene = .{ .picture = picture };
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&scene, Scene.view), .{ .width = 360, .height = 300 });
    defer t.deinit();
    t.settle(1);
    r.syncAtlas(t.text.atlas.mask(), t.text.atlas.generation, null);
    r.syncImages(&t.text.images);
    const frame = try r.drawOffscreen(gpa, t.instances.items, t.size, t.scale, t.theme.background);
    defer frame.deinit(gpa);
    const cpu = try gpa.alloc(u8, frame.bytes.len);
    defer gpa.free(cpu);
    raster.draw(.{ .bytes = cpu, .width = frame.width, .height = frame.height }, t.instances.items, t.text.atlas.mask(), t.text.images.pictures(), t.scale, t.theme.background);
    try expectClose(frame.bytes, cpu, 0.05, 4);
}

test "Vulkan draws quads, borders, rounded clips, glyphs and shadows as the CPU renderer does" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    // A glyph mask: a soft disc in a 64 × 64 atlas.
    var mask: [64 * 64]u8 = undefined;
    for (0..64) |y| for (0..64) |x| {
        const dx = @as(f32, @floatFromInt(x)) - 31.5;
        const dy = @as(f32, @floatFromInt(y)) - 31.5;
        mask[y * 64 + x] = @intFromFloat(std.math.clamp(28 - @sqrt(dx * dx + dy * dy), 0, 1) * 255);
    };
    const m: raster.Mask = .{ .pixels = &mask, .size = 64 };
    r.syncAtlas(m, 1, null);
    var prng: std.Random.DefaultPrng = .init(0x91);
    const rnd = prng.random();
    const f = struct {
        fn f(x: std.Random, lo: f32, hi: f32) f32 {
            return lo + x.float(f32) * (hi - lo);
        }
    }.f;
    const size: types.Size = .{ .w = 200, .h = 150 };
    for (0..12) |round| {
        var list: [40]gpu.Instance = undefined;
        for (&list) |*i| {
            const kind: f32 = switch (rnd.uintLessThan(u8, 4)) {
                0, 1 => gpu.Kind.quad,
                2 => gpu.Kind.shadow,
                else => gpu.Kind.text,
            };
            const x = f(rnd, -10, 180);
            const y = f(rnd, -10, 130);
            i.* = .{
                .rect = .{ x, y, f(rnd, 1, 80), f(rnd, 1, 60) },
                .color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), if (rnd.boolean()) 1 else rnd.float(f32) },
                .border_color = .{ rnd.float(f32), rnd.float(f32), rnd.float(f32), rnd.float(f32) },
                .radius = f(rnd, 0, 25),
                .border_width = if (kind == gpu.Kind.shadow) f(rnd, 1, 12) else if (rnd.boolean()) 0 else f(rnd, 0.5, 6),
                .kind = kind,
                .uv = .{ 0, 0, 1, 1 },
            };
            if (rnd.boolean()) {
                const cx = f(rnd, -10, 150);
                const cy = f(rnd, -10, 100);
                i.clip = .{ cx, cy, cx + f(rnd, 20, 120), cy + f(rnd, 20, 90) };
                if (rnd.boolean()) i.clip_round = gpu.clipRound(f(rnd, 2, 20), rnd.int(u4));
            }
        }
        const scale: f32 = if (round % 2 == 0) 2 else 1.5;
        const clear: types.Color = .{ .r = 0.95, .g = 0.93, .b = 0.9 };
        const frame = try r.drawOffscreen(gpa, &list, size, scale, clear);
        defer frame.deinit(gpa);
        const cpu = try gpa.alloc(u8, frame.bytes.len);
        defer gpa.free(cpu);
        raster.draw(.{ .bytes = cpu, .width = frame.width, .height = frame.height }, &list, m, .{}, scale, clear);
        try expectClose(frame.bytes, cpu, 0.5, 8);
    }
}

test "a Vulkan frame is the clear color when empty; resized frames and the instance buffer grow" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    try testing.expect(r.name().len > 0);
    const empty = try r.drawOffscreen(gpa, &.{}, .{ .w = 8, .h = 4 }, 1, .{ .r = 1, .g = 0, .b = 0 });
    defer empty.deinit(gpa);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, empty.bytes[0..4]);
    // Top left blue, the rest white: rows come from the top.
    const box: [1]gpu.Instance = .{.{ .rect = .{ 0, 0, 4, 2 }, .color = .{ 0, 0, 1, 1 } }};
    for ([_][2]f32{ .{ 8, 4 }, .{ 30, 20 }, .{ 5, 3 } }) |wh| {
        const p = try r.drawOffscreen(gpa, &box, .{ .w = wh[0], .h = wh[1] }, 1, .{ .r = 1, .g = 1, .b = 1 });
        defer p.deinit(gpa);
        try testing.expectEqual(@as(usize, @intFromFloat(wh[0])), p.width);
        try testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, p.bytes[(1 * p.width + 3) * 4 ..][0..4]);
        try testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, p.bytes[(2 * p.width + 3) * 4 ..][0..4]);
    }
    // Thousands of instances: the buffer grows.
    const many = try gpa.alloc(gpu.Instance, 5000);
    defer gpa.free(many);
    for (many, 0..) |*i, k| i.* = .{ .rect = .{ @floatFromInt(k % 50), @floatFromInt(k / 50), 1, 1 }, .color = .{ 0, 1, 0, 1 } };
    const p = try r.drawOffscreen(gpa, many, .{ .w = 50, .h = 100 }, 1, .{ .r = 0, .g = 0, .b = 0 });
    defer p.deinit(gpa);
    try testing.expect(r.instances.size >= 5000 * @sizeOf(gpu.Instance));
    try testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255 }, p.bytes[(99 * 50 + 49) * 4 ..][0..4]);
}

test "a Vulkan target drawn in part keeps its pixels outside the part" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    var tg = try r.newTarget(40, 30);
    defer r.freeTarget(&tg);
    const red: [1]gpu.Instance = .{.{ .rect = .{ 0, 0, 40, 30 }, .color = .{ 1, 0, 0, 1 } }};
    try r.drawTarget(tg, &red, 1, .{ .r = 1, .g = 1, .b = 1 }, null);
    // Only (10, 5)..(20, 15) is drawn again, blue over the clear.
    const blue: [1]gpu.Instance = .{.{ .rect = .{ 0, 0, 40, 30 }, .color = .{ 0, 0, 1, 1 } }};
    try r.drawTarget(tg, &blue, 1, .{ .r = 0, .g = 1, .b = 0 }, .{ 10, 5, 20, 15 });
    const px = try r.readTarget(gpa, tg);
    defer px.deinit(gpa);
    for (0..30) |y| for (0..40) |x| {
        const inside = x >= 10 and x < 20 and y >= 5 and y < 15;
        const want: [4]u8 = if (inside) .{ 255, 0, 0, 255 } else .{ 0, 0, 255, 255 };
        try testing.expectEqualSlices(u8, &want, px.bytes[(y * 40 + x) * 4 ..][0..4]);
    };
    // An empty part draws nothing.
    try r.drawTarget(tg, &red, 1, .{ .r = 1, .g = 1, .b = 1 }, .{ 50, 50, 60, 60 });
    const again = try r.readTarget(gpa, tg);
    defer again.deinit(gpa);
    try testing.expectEqualSlices(u8, px.bytes, again.bytes);
}

test "Vulkan atlases take their dirty rows, and grow" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    // A glyph quad over a 16 × 16 atlas: white texels where the mask is.
    var mask: [16 * 16]u8 = @splat(0);
    const m: raster.Mask = .{ .pixels = &mask, .size = 16 };
    r.syncAtlas(m, 1, null);
    const glyph: [1]gpu.Instance = .{.{ .rect = .{ 0, 0, 16, 16 }, .color = .{ 1, 1, 1, 1 }, .kind = gpu.Kind.text, .uv = .{ 0, 0, 1, 1 } }};
    const black: types.Color = .{ .r = 0, .g = 0, .b = 0 };
    for (0..2) |step| {
        // Rows 4 to 8 change; generation 2 says so, generation 3 again
        // after a second change (the same rows).
        @memset(mask[4 * 16 .. 8 * 16], if (step == 0) 255 else 128);
        r.syncAtlas(m, 2 + step, .{ 4, 8 });
        const p = try r.drawOffscreen(gpa, &glyph, .{ .w = 16, .h = 16 }, 1, black);
        defer p.deinit(gpa);
        const cpu = try gpa.alloc(u8, p.bytes.len);
        defer gpa.free(cpu);
        raster.draw(.{ .bytes = cpu, .width = 16, .height = 16 }, &glyph, m, .{}, 1, black);
        try expectClose(p.bytes, cpu, 0.05, 2);
        try testing.expect(p.bytes[(6 * 16 + 8) * 4] > 100);
        try testing.expectEqual(@as(u8, 0), p.bytes[(1 * 16 + 8) * 4]);
    }
    // A larger atlas replaces the image.
    var big: [32 * 32]u8 = @splat(255);
    r.syncAtlas(.{ .pixels = &big, .size = 32 }, 4, null);
    try testing.expectEqual(@as(u32, 32), r.atlas.w);
}
