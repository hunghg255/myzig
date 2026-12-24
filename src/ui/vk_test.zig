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
        // Rows 4 to 8 change, and again in the second step.
        @memset(mask[4 * 16 .. 8 * 16], if (step == 0) 255 else 128);
        // Rows 12 to 14 too, in a sync of their own before the frame: both
        // reach it.
        @memset(mask[12 * 16 .. 14 * 16], if (step == 0) 90 else 200);
        r.syncAtlas(m, 2 + step * 2, .{ 4, 8 });
        r.syncAtlas(m, 3 + step * 2, .{ 12, 14 });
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
    r.syncAtlas(.{ .pixels = &big, .size = 32 }, 6, null);
    try testing.expectEqual(@as(u32, 32), r.atlas.w);
}

test "Vulkan's effects and layers keep their textures as their boxes move, and free them once frames stop drawing them" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    const effect = @import("effect.zig");
    var list: std.ArrayList(gpu.Instance) = .empty;
    defer list.deinit(gpa);
    const clear: types.Color = .{ .r = 1, .g = 1, .b = 1 };
    for (0..40) |n| {
        const x: f32 = 10 + @as(f32, @floatFromInt(n)) * 1.5;
        list.clearRetainingCapacity();
        try list.append(gpa, .{ .rect = .{ 0, 0, 200, 20 }, .color = .{ 1, 0, 0, 1 } });
        try list.append(gpa, .{ .rect = .{ x, 4, 40, 30 }, .color = .{ 0, 0, 0, 0 }, .radius = 6, .kind = gpu.Kind.effect });
        try list.append(gpa, .{ .rect = .{ x, 50, 40, 30 }, .color = .{ 0, 0, 0, 0 }, .border_width = 2, .kind = gpu.Kind.layer });
        try list.append(gpa, .{ .rect = .{ x + 6, 56, 20, 10 }, .color = .{ 0, 0, 1, 1 } });
        try list.append(gpa, .{ .rect = .{ x, 50, 40, 30 }, .color = .{ 0, 0, 0, 0 }, .border_width = 2, .kind = gpu.Kind.layer_end });
        try gpu.appendRows(gpa, &list, &effect.encode(&.{ .blur = 4 }));
        const p = try r.drawOffscreen(gpa, list.items, .{ .w = 200, .h = 100 }, 2, clear);
        p.deinit(gpa);
    }
    // Made once each size, then kept, rather than the 240 of forty frames.
    try testing.expect(r.fx.pool.made <= 16);
    try testing.expect(r.fx.pool.count() > 0);
    for (0..130) |_| {
        const p = try r.drawOffscreen(gpa, list.items[0..1], .{ .w = 200, .h = 100 }, 2, clear);
        p.deinit(gpa);
    }
    try testing.expectEqual(@as(usize, 0), r.fx.pool.count());
}

/// A frame of stripes under two backdrop effects and a blurred layer;
/// `shift` moves the stripes and changes the left effect's blur.
fn fxFrame(gpa: std.mem.Allocator, list: *std.ArrayList(gpu.Instance), shift: f32) !void {
    const effect = @import("effect.zig");
    // Whole levels (n / 255): no channel lands on a half level, which
    // the CPU and a GPU may round either way.
    list.clearRetainingCapacity();
    for (0..25) |k| {
        const x = @as(f32, @floatFromInt(k)) * 8 + shift;
        const c: [4]f32 = switch (k % 3) {
            0 => .{ 224.0 / 255.0, 64.0 / 255.0, 26.0 / 255.0, 1 },
            1 => .{ 1, 1, 1, 1 },
            else => .{ 26.0 / 255.0, 76.0 / 255.0, 224.0 / 255.0, 1 },
        };
        try list.append(gpa, .{ .rect = .{ x, 0, 4, 100 }, .color = c });
    }
    try list.append(gpa, .{ .rect = .{ 20, 20, 60, 30 }, .color = .{ 0, 0, 0, 0 }, .radius = 8, .kind = gpu.Kind.effect, .uv = .{ 0, 0, 0, 0 } });
    try list.append(gpa, .{ .rect = .{ 130, 20, 50, 40 }, .color = .{ 0, 0, 0, 0 }, .radius = 4, .kind = gpu.Kind.effect, .uv = .{ effect.rows_per_effect, 0, 0, 0 } });
    try list.append(gpa, .{ .rect = .{ 30, 60, 40, 24 }, .color = .{ 0, 0, 0, 0 }, .border_width = 2, .kind = gpu.Kind.layer });
    try list.append(gpa, .{ .rect = .{ 36, 66, 20, 10 }, .color = .{ 51.0 / 255.0, 178.0 / 255.0, 77.0 / 255.0, 1 } });
    try list.append(gpa, .{ .rect = .{ 30, 60, 40, 24 }, .color = .{ 0, 0, 0, 0 }, .border_width = 2, .kind = gpu.Kind.layer_end });
    var rows: [2 * effect.rows_per_effect][4]f32 = undefined;
    rows[0..effect.rows_per_effect].* = effect.encode(&.{ .blur = 3 + shift });
    rows[effect.rows_per_effect..].* = effect.encode(&.{ .blur = 5 });
    try gpu.appendRows(gpa, list, &rows);
}

test "a Vulkan target drawn in part draws the effects and layers in the part as the CPU does, and no others" {
    var r = try renderer();
    defer r.deinit();
    const gpa = testing.allocator;
    const scale: f32 = 1.5;
    const w: u32 = 300;
    const h: u32 = 150;
    var tg = try r.newTarget(w, h);
    defer r.freeTarget(&tg);
    var list: std.ArrayList(gpu.Instance) = .empty;
    defer list.deinit(gpa);
    const clear: types.Color = .{ .r = 0.95, .g = 0.93, .b = 0.9 };
    const cpu = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(cpu);
    const out: gpu.Pixels = .{ .bytes = cpu, .width = w, .height = h };
    try fxFrame(gpa, &list, 0);
    try r.drawTarget(tg, list.items, scale, clear, null);
    raster.draw(out, list.items, .{ .pixels = &.{0}, .size = 1 }, .{}, scale, clear);
    const whole = try r.readTarget(gpa, tg);
    defer whole.deinit(gpa);
    try expectClose(whole.bytes, cpu, 0.05, 4);
    // The part holds the left effect, its backdrop's reach and the layer;
    // the right effect, outside it, is not drawn again (it would blur its
    // own blur).
    try fxFrame(gpa, &list, 3);
    const part: [4]i32 = .{ 10, 10, 135, 140 };
    try r.drawTarget(tg, list.items, scale, clear, part);
    raster.drawPart(out, list.items, .{ .pixels = &.{0}, .size = 1 }, .{}, scale, clear, .{ 10, 10, 135, 140 });
    const px = try r.readTarget(gpa, tg);
    defer px.deinit(gpa);
    try expectClose(px.bytes, cpu, 0.05, 4);
    // Outside the part, the pixels are the first frame's.
    for (0..h) |y| for (0..w) |x| {
        if (x >= 10 and x < 135 and y >= 10 and y < 140) continue;
        const at = (y * w + x) * 4;
        try testing.expectEqualSlices(u8, whole.bytes[at..][0..4], px.bytes[at..][0..4]);
    };
    // The part changed something: the effect and the stripes moved.
    try testing.expect(!std.mem.eql(u8, whole.bytes, px.bytes));
}

test "Vulkan buffers and images share blocks of memory, and a freed range is reused" {
    var r = try renderer();
    defer r.deinit();
    const mem = @import("vk_mem.zig");
    const c = &r.ctx;
    const before = c.heap.allocations;
    var bufs: [64]mem.Buffer = undefined;
    var made: usize = 0;
    defer for (bufs[0..made]) |*b| b.deinit(c);
    for (&bufs) |*b| {
        b.* = try mem.Buffer.init(c, 1000, @import("vk_api.zig").types.BufferUsageFlags.vertex_buffer, false);
        made += 1;
    }
    // Distinct, writable ranges of one block.
    for (bufs[0..made], 0..) |b, i| @memset(b.map[0..b.size], @intCast(i));
    for (bufs[0..made], 0..) |b, i| try testing.expectEqual(@as(u8, @intCast(i)), b.map[b.size - 1]);
    try testing.expect(c.heap.allocations - before <= 1);
    // Freed and made again: no new block.
    bufs[5].deinit(c);
    bufs[5] = try mem.Buffer.init(c, 1000, @import("vk_api.zig").types.BufferUsageFlags.vertex_buffer, false);
    try testing.expect(c.heap.allocations - before <= 1);
    // One over the limit has a block of its own.
    var big = try mem.Buffer.init(c, @intCast(@import("vk_alloc.zig").dedicated_above + 1), @import("vk_api.zig").types.BufferUsageFlags.transfer_dst, false);
    big.deinit(c);
}

test "Vulkan keeps its pipeline cache in a file, used again only by the same device" {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(dir);
    const path = try std.fs.path.join(gpa, &.{ dir, "cache", "vulkan-pipelines.bin" });
    defer gpa.free(path);
    // Another device's file, as after a new GPU or driver: not used.
    try tmp.dir.createDirPath(io, "cache");
    try tmp.dir.writeFile(io, .{ .sub_path = "cache/vulkan-pipelines.bin", .data = "\x20\x00\x00\x00\x01\x00\x00\x00not this device's cache!" });
    const cache = @import("vk_cache.zig");
    const kit = @import("vk_fx_setup.zig");
    var times: [2]u64 = undefined;
    for (&times) |*took| {
        const t0 = std.Io.Clock.awake.now(io).nanoseconds;
        var r = vk.Renderer.initWith(gpa, .{ .pipeline_cache = path }) catch |e| return if (e == error.Unsupported) error.SkipZigTest else e;
        defer r.deinit();
        // The effects' pipelines too, as the first frame with an effect makes them.
        var k = try kit.Kit.init(&r.ctx, r.sampler);
        k.deinit(&r.ctx);
        took.* = @intCast(std.Io.Clock.awake.now(io).nanoseconds - t0);
        try testing.expect(r.ctx.pipeline_cache != .null_handle);
    }
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20));
    defer gpa.free(data);
    var r = try vk.Renderer.init(gpa);
    defer r.deinit();
    // The driver's own, or the foreign file left as it was where the
    // driver keeps nothing in a cache (lavapipe).
    try testing.expect(cache.valid(data, &r.dev.props) or std.mem.endsWith(u8, data, "cache!"));
    if (std.c.getenv("MYZIG_VK_CACHE_TIMES") != null) std.debug.print("vulkan pipelines: cold {d:.1} ms, warm {d:.1} ms, cache {d} bytes\n", .{ @as(f64, @floatFromInt(times[0])) / 1e6, @as(f64, @floatFromInt(times[1])) / 1e6, data.len });
}
