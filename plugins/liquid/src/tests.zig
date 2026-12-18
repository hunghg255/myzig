//! The plugin's tests: its widgets through `ui.Tester` (clicks, the swell's
//! targets, the group's choice), the frames it asks for and the damage it
//! makes (`ui.damage`), and its shader: compiled for every GPU, drawn by
//! the CPU renderer as a lens and a light, and by Vulkan and OpenGL as the
//! CPU renderer draws it, where they are.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;
const damage = ui.damage;

const colors = [_]u24{ 0xf43f5e, 0xf59e0b, 0x10b981, 0x3b82f6, 0x8b5cf6 };

/// Stripes under a card, two buttons, a badge and a group.
const Demo = struct {
    clicks: u32 = 0,
    choice: usize = 0,
    last: liquid.Button = .{ .clicked = false, .hovered = false, .pressed = false, .scale = 1 },

    fn view(s: *Demo, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .padding = .all(10), .gap = 8 }, "page");
        defer c.end();
        for (0..12) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 16 }, .radius = 8, .background = .hex(colors[i % colors.len]) }, .none, null);
        }
        _ = liquid.card(c, .{ .absolute = true, .offset = .{ .x = 20, .y = 20 }, .width = .{ .px = 220 }, .height = .{ .px = 120 } }, .{ .key = "card" });
        ui.text(c, "Card", .{ .size = 20, .weight = .bold, .color = .white });
        c.end();
        _ = c.open(.{ .absolute = true, .offset = .{ .x = 300, .y = 40 }, .direction = .row, .gap = 16 }, "buttons");
        const b = liquid.button(c, "Play", .{});
        if (b.clicked) s.clicks += 1;
        s.last = b;
        _ = liquid.button(c, "Stop", .{ .material = .tinted(.hex(0x3b82f6)) });
        liquid.badge(c, "New", .{});
        c.end();
        _ = c.open(.{ .absolute = true, .offset = .{ .x = 20, .y = 170 } }, "range");
        s.choice = liquid.group(c, &.{ "Day", "Week", "Month" }, s.choice, .{});
        c.end();
    }
};

fn tester(t: *ui.Tester, s: *Demo) !void {
    try t.init(testing.allocator, .init(s, Demo.view), .{ .width = 560, .height = 260, .scale = 1 });
    t.settle(1);
}

fn middle(r: ui.Rect) [2]f32 {
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

test "the shader compiles for every renderer, wide, with SPIR-V in tests" {
    const e = liquid.shader.effect;
    try testing.expect(e.wide);
    try testing.expect(e.glsl.len > 0 and e.hlsl.len > 0 and e.msl.len > 0);
    try testing.expect(e.spirv.len > 1000);
    try testing.expect(liquid.shader.uniform("press_at") != null);
}

test "a button counts its clicks; hovered it swells to 1.04, held to 1.08, and back" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try testing.expectEqual(@as(f32, 1), s.last.scale);
    const at = middle(t.findText("Play").?);
    t.moveTo(at[0], at[1]);
    t.settle(2);
    try testing.expect(s.last.hovered);
    try testing.expectApproxEqAbs(liquid.hover_scale, s.last.scale, 0.002);
    t.ctx.pointerDown();
    t.settle(2);
    try testing.expect(s.last.pressed);
    try testing.expectApproxEqAbs(liquid.press_scale, s.last.scale, 0.002);
    // Released, it wobbles back to the hover's swell: the softer springs
    // overshoot, so it asks for frames a while.
    t.ctx.pointerUp();
    t.frame();
    try testing.expectEqual(@as(u32, 1), s.clicks);
    t.advance(0.05);
    try testing.expect(t.ctx.animating);
    t.settle(3);
    try testing.expectApproxEqAbs(liquid.hover_scale, s.last.scale, 0.002);
    t.moveTo(550, 250);
    t.settle(2);
    try testing.expectApproxEqAbs(@as(f32, 1), s.last.scale, 0.002);
    try t.clickText("Play");
    try testing.expectEqual(@as(u32, 2), s.clicks);
}

test "the group's lens slides to the choice clicked, on a spring" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try t.clickText("Month");
    try testing.expectEqual(@as(usize, 2), s.choice);
    // On its way the lens swells; it arrives and rests.
    t.advance(0.1);
    try testing.expect(t.ctx.animating);
    t.settle(3);
    try testing.expect(!t.ctx.animating);
    try t.clickText("Day");
    try testing.expectEqual(@as(usize, 0), s.choice);
    t.settle(3);
}

fn frameOf(t: *ui.Tester) damage.Frame {
    const px = t.pixelSize();
    return .{ .instances = t.instances.items, .width = @intCast(px[0]), .height = @intCast(px[1]), .scale = t.scale, .clear = t.theme.background, .atlas = damage.atlasKey(&t.text.atlas), .images = t.text.images.generation };
}

/// Settled: nothing animates or asks for a frame, and a frame built again
/// draws nothing.
fn expectAsleep(t: *ui.Tester) !void {
    t.settle(4);
    var d: damage.Differ = .init(testing.allocator);
    defer d.deinit();
    _ = d.diff(frameOf(t));
    d.remember(frameOf(t));
    t.frame();
    const again = d.diff(frameOf(t));
    try testing.expect(!t.ctx.animating);
    try testing.expect(t.ctx.frame_in == null);
    try testing.expect(again != null and again.?.len == 0);
}

test "glass at rest asks for no frames, nor does a button hovered or clicked once settled" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try expectAsleep(&t);
    const at = middle(t.findText("Play").?);
    t.moveTo(at[0], at[1]);
    try expectAsleep(&t);
    try t.clickText("Play");
    try expectAsleep(&t);
    try t.clickText("Week");
    try expectAsleep(&t);
}

/// 20 panes of glass in a grid, and a button well apart from them.
const Field = struct {
    fn view(_: *Field, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .padding = .all(10), .gap = 8 }, "page");
        defer c.end();
        for (0..16) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 16 }, .radius = 8, .background = .hex(colors[i % colors.len]) }, .none, null);
        }
        for (0..20) |k| {
            c.keyed(k);
            const x: f32 = @floatFromInt(20 + (k % 5) * 80);
            const y: f32 = @floatFromInt(20 + (k / 5) * 80);
            _ = liquid.pane(c, .{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = 64 }, .height = .{ .px = 56 }, .radius = 18 }, .frost, null);
            c.end();
        }
        _ = c.open(.{ .absolute = true, .offset = .{ .x = 520, .y = 140 } }, "lone");
        _ = liquid.button(c, "Swell", .{});
        c.end();
    }
};

test "a swelling button damages its own rect, not the glass around it" {
    var f: Field = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&f, Field.view), .{ .width = 720, .height = 360, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    const b = t.findText("Swell").?;
    const m = middle(b);
    var d: damage.Differ = .init(testing.allocator);
    defer d.deinit();
    _ = d.diff(frameOf(&t));
    d.remember(frameOf(&t));
    // The pointer comes, then presses: each frame of the swell redraws
    // only around the button.
    t.moveTo(m[0], m[1]);
    var frames: usize = 0;
    var all: damage.Box = .{ 0, 0, 0, 0 };
    for (0..2) |step| {
        if (step == 1) {
            t.ctx.pointerDown();
            t.frame();
        }
        while (t.ctx.animating and frames < 400) : (frames += 1) {
            const r = d.diff(frameOf(&t)) orelse return error.TestUnexpectedResult;
            const planned = d.plan(frameOf(&t), r) orelse return error.TestUnexpectedResult;
            all = damage.unite(all, planned.total());
            d.remember(frameOf(&t));
            t.frame();
        }
    }
    t.ctx.pointerUp();
    t.settle(3);
    try testing.expect(frames > 10);
    // The label's box with its padding (26 by 13), swollen, its shadow
    // (22 blurred, 8 down) and the backdrop it reads: none of the panes.
    const near: damage.Box = .{ @intFromFloat(b.x - 80), @intFromFloat(b.y - 60), @intFromFloat(b.x + b.w + 80), @intFromFloat(b.y + b.h + 80) };
    try testing.expect(!damage.empty(all));
    try testing.expect(all[0] >= near[0] and all[1] >= near[1] and all[2] <= near[2] and all[3] <= near[3]);
    // The panes end at x = 420.
    try testing.expect(all[0] > 420);
}

/// A pane over black and white halves: the lens, the rim, the press.
const Halves = struct {
    m: liquid.Material = .clear,
    st: liquid.State = .{},
    fn view(s: *Halves, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .direction = .row }, null);
        defer c.end();
        _ = c.leaf(.{ .width = .{ .px = 70 }, .height = .fill, .background = .black }, .none, null);
        _ = c.leaf(.{ .width = .fill, .height = .fill, .background = .white }, .none, null);
        const p = c.open(.{ .absolute = true, .offset = .{ .x = 60, .y = 20 }, .width = .{ .px = 120 }, .height = .{ .px = 80 }, .radius = 24 }, null);
        liquid.apply(c, p, s.m, s.st);
        c.node(p).style.shadow = null;
        c.end();
    }
};

const Image = struct {
    bytes: []u8,
    width: usize,
    fn deinit(i: Image, gpa: std.mem.Allocator) void {
        gpa.free(i.bytes);
    }
};

fn renderHalves(h: *Halves) !Image {
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(h, Halves.view), .{ .width = 240, .height = 120, .scale = 1 });
    defer t.deinit();
    t.frame();
    const px = try t.render(testing.allocator);
    return .{ .bytes = px.bytes, .width = px.width };
}

fn pix(px: Image, x: usize, y: usize) [3]u8 {
    const p = px.bytes[4 * (y * px.width + x) ..][0..4];
    return .{ p[2], p[1], p[0] };
}

test "the rim bends what is under it inward; the tint, the rim's light and a press show" {
    var h: Halves = .{};
    h.m.rim_light = 0;
    h.m.sheen = 0;
    h.m.shade = 0;
    h.m.dispersion = 0;
    const lens = try renderHalves(&h);
    defer lens.deinit(testing.allocator);
    // At x = 62, inside the rim, the black edge of the page shows white
    // from further in; well inside, as it is.
    try testing.expect(pix(lens, 62, 60)[0] > 200);
    try testing.expect(pix(lens, 65, 60)[0] > 200);
    try testing.expect(pix(lens, 120, 60)[0] > 240);
    // Unbent, the same pixel is black.
    h.m.bend = 0;
    const flat = try renderHalves(&h);
    defer flat.deinit(testing.allocator);
    try testing.expect(pix(flat, 62, 60)[0] < 20);
    // A dark tint darkens the white.
    h.m = .smoke;
    h.m.shadow = null;
    const smoke = try renderHalves(&h);
    defer smoke.deinit(testing.allocator);
    try testing.expect(pix(smoke, 150, 60)[0] < 200);
    // The rim's light: over black, the top rim is lighter than inside it.
    h.m = .clear;
    h.m.sheen = 0;
    h.m.bend = 0;
    h.m.tint = .{ .a = 0 };
    const rim = try renderHalves(&h);
    defer rim.deinit(testing.allocator);
    try testing.expect(pix(rim, 61, 50)[0] > pix(rim, 66, 50)[0] + 20);
    // A press lights the glass over black where it was pressed.
    h.st = .{ .press = 1, .press_at = .{ 6, 40 } };
    const pressed = try renderHalves(&h);
    defer pressed.deinit(testing.allocator);
    try testing.expect(pix(pressed, 68, 60)[0] > pix(rim, 68, 60)[0] + 20);
}

/// Panes of every preset, hovered, pressed and swollen ones, over
/// stripes, for the GPUs against the CPU. Without shadows: many large
/// soft shadows differ between Vulkan and the CPU by more than the
/// tolerance on their own, glass or not.
const Bare = struct {
    fn view(_: *Bare, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .padding = .all(10), .gap = 8 }, null);
        defer c.end();
        for (0..12) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 16 }, .radius = 8, .background = .hex(colors[i % colors.len]) }, .none, null);
        }
        const all = [_]liquid.Material{ .frost, .clear, .smoke, .tinted(.hex(0x3b82f6)) };
        const states = [_]liquid.State{ .{}, .{ .glow = 1 }, .{ .press = 1, .press_at = .{ 30, 20 } }, .{ .swell = 1.5, .light = .{ 1, 0.2 } } };
        for (all, 0..) |m0, k| {
            var m = m0;
            m.shadow = null;
            const x: f32 = @floatFromInt(20 + k * 130);
            const p = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = 30 + 20 * @as(f32, @floatFromInt(k % 2)) }, .width = .{ .px = 110 }, .height = .{ .px = 80 }, .radius = 26 }, null);
            liquid.apply(c, p, m, states[k]);
            c.end();
        }
        // The kit's controls' glass, lit where it was pressed, over its
        // own shadow; and a frosted pill at rest.
        liquid.studio.shadow(c, 300, 140, 92, 45, 22.5, .kit(1, 1, 1, 0.375), .{ 260, 110, 440, 220 });
        const lens = c.open(.{ .absolute = true, .offset = .{ .x = 300, .y = 140 }, .width = .{ .px = 92 }, .height = .{ .px = 45 }, .radius = 22.5 }, null);
        liquid.apply(c, lens, liquid.lens(1, 45, 0.375, 0.088, 0.31, 1), .{ .light = .{ 1, 0.2 }, .lean = 0.4, .press = 0.3, .press_at = .{ 30, 15 }, .press_reach = 83 });
        c.end();
        const rest = c.open(.{ .absolute = true, .offset = .{ .x = 430, .y = 150 }, .width = .{ .px = 50 }, .height = .{ .px = 26 }, .radius = 13 }, null);
        liquid.apply(c, rest, liquid.lens(0, 26, 0.375, 0.088, 0.31, 1), .{});
        c.end();
        var m: liquid.Material = .frost;
        m.shadow = null;
        _ = c.open(.{ .absolute = true, .offset = .{ .x = 40, .y = 150 } }, null);
        _ = liquid.button(c, "Glass", .{ .material = m });
        c.end();
    }
};

fn bareOn(d: ui.gpu_testing.Draw) !void {
    var b: Bare = .{};
    try ui.gpu_testing.compareView(d, .init(&b, Bare.view), 560, 220);
}

test "Vulkan draws liquid glass from the shader's SPIR-V as the CPU renderer does" {
    try ui.gpu_testing.withVk(bareOn);
}

test "OpenGL draws liquid glass from the shader's GLSL as the CPU renderer does" {
    try ui.gpu_testing.withGl(false, bareOn);
}

/// Panes of every preset and state, with their shadows, at a scale, in a
/// box that clips them round: drawn by the CPU renderer with `shader`,
/// the liquid shader or a copy of it.
const Lanes = struct {
    shader: *const ui.effect.Shader,

    fn view(s: *Lanes, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .padding = .all(10), .gap = 8 }, null);
        defer c.end();
        for (0..12) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 16 }, .radius = 8, .background = .hex(colors[i % colors.len]) }, .none, null);
        }
        _ = c.open(.{ .absolute = true, .offset = .{ .x = 6, .y = 12 }, .width = .{ .px = 520 }, .height = .{ .px = 190 }, .radius = 30, .clip = true }, null);
        defer c.end();
        const all = [_]liquid.Material{ .frost, .clear, .smoke, .tinted(.hex(0x3b82f6)) };
        const states = [_]liquid.State{ .{}, .{ .glow = 0.6 }, .{ .press = 1, .press_at = .{ 30, 20 } }, .{ .swell = 1.5, .light = .{ 1, 0.2 } } };
        for (0..8) |k| {
            const m = all[k % all.len];
            const x: f32 = @floatFromInt(10 + (k % 4) * 128);
            const y: f32 = @floatFromInt(8 + (k / 4) * 96);
            const p = c.open(.{ .absolute = true, .offset = .{ .x = x + @as(f32, @floatFromInt(k)) * 0.37, .y = y }, .width = .{ .px = 113 }, .height = .{ .px = 77 }, .radius = 26 }, null);
            liquid.apply(c, p, m, states[(k + k / 4) % states.len]);
            const e = c.alloc().create(ui.Effect) catch unreachable;
            e.* = c.node(p).style.effect.?.*;
            e.shader = s.shader;
            c.node(p).style.effect = e;
            c.end();
        }
    }
};

fn renderLanes(sh: *const ui.effect.Shader, scale: f32) !Image {
    var l: Lanes = .{ .shader = sh };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&l, Lanes.view), .{ .width = 560, .height = 220, .scale = scale });
    defer t.deinit();
    t.frame();
    const px = try t.render(testing.allocator);
    return .{ .bytes = px.bytes, .width = px.width };
}

/// The liquid shader drawn a pixel at a time: without its lanes.
const one_at_a_time: ui.effect.Shader = s: {
    var s = liquid.shader.effect;
    s.cpu_lanes = null;
    break :s s;
};

/// Its lanes, lane 6's red turned over where it is drawn.
const broken: ui.effect.Shader = s: {
    var s = liquid.shader.effect;
    s.cpu_lanes = Broken.lanes;
    break :s s;
};

const Broken = struct {
    fn lanes(in: *const ui.effect.Lanes) [3]@Vector(ui.effect.lanes, f32) {
        var c = liquid.shader.effect.cpu_lanes.?(in);
        if (in.active & (1 << 6) != 0) c[0][6] = 1 - c[0][6];
        return c;
    }
};

test "liquid glass drawn eight pixels at a time is drawn a pixel at a time, to the bit" {
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        const lanes = try renderLanes(&liquid.shader.effect, scale);
        defer lanes.deinit(testing.allocator);
        const one = try renderLanes(&one_at_a_time, scale);
        defer one.deinit(testing.allocator);
        try testing.expectEqualSlices(u8, one.bytes, lanes.bytes);
        // A lane drawn wrong shows.
        const bad = try renderLanes(&broken, scale);
        defer bad.deinit(testing.allocator);
        try testing.expect(!std.mem.eql(u8, one.bytes, bad.bytes));
    }
}

test {
    _ = @import("tests_sweep.zig");
    _ = @import("tests_wave_model.zig");
    _ = @import("tests_wave.zig");
    _ = @import("tests_components.zig");
    _ = @import("tests_ripple.zig");
    _ = @import("tests_menus.zig");
    _ = @import("tests_studio.zig");
    _ = @import("tests_details.zig");
}
