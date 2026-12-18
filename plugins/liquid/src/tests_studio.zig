//! The kit's controls' glass (`Material.studio`, `liquid.studio`): its
//! frost, the shadow it casts only while clear, the light of a press, and
//! its twin drawn eight pixels at a time.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

const Controls = struct {
    value: f32 = 0.5,

    fn view(s: *Controls, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0xececee), .padding = .all(40), .gap = 40 }, "page");
        defer c.end();
        _ = liquid.slider(c, &s.value, .{ .width = 300 });
    }
};

fn named(e: *const ui.Effect, name: []const u8) bool {
    const sh = e.shader orelse return false;
    return std.mem.eql(u8, sh.name, name);
}

/// The boxes drawn with the controls' shadow shader.
fn shadows(t: *ui.Tester) usize {
    var n: usize = 0;
    for (t.ctx.nodes.items) |nd| if (nd.style.effect) |e| {
        if (named(e, liquid.studio.shader.effect.name)) n += 1;
    };
    return n;
}

/// The slider's thumb: its one pane of liquid glass.
fn thumbOf(t: *ui.Tester) ?ui.Rect {
    for (t.ctx.nodes.items) |nd| if (nd.style.effect) |e| {
        if (named(e, liquid.shader.effect.name)) return nd.rect;
    };
    return null;
}

fn grey(px: anytype, x: f32, y: f32) u32 {
    const i = (@as(usize, @intFromFloat(y)) * px.width + @as(usize, @intFromFloat(x))) * 4;
    return @as(u32, px.bytes[i]) + px.bytes[i + 1] + px.bytes[i + 2];
}

test "the controls' glass casts the kit's shadow only while it is clear" {
    var s: Controls = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Controls.view), .{ .width = 480, .height = 240, .scale = 1 });
    defer t.deinit();
    t.settle(2);
    // At rest the pills are frosted white and sit flat.
    try testing.expectEqual(@as(usize, 0), shadows(&t));
    const thumb = thumbOf(&t).?;
    t.moveTo(thumb.x + thumb.w / 2, thumb.y + thumb.h / 2);
    t.ctx.pointerDown();
    t.frame();
    t.advance(0.4);
    try testing.expectEqual(@as(usize, 1), shadows(&t));
    // Held, the lens darkens the page under its bottom, not over its top.
    const lens = thumbOf(&t).?;
    const px = try t.render(testing.allocator);
    defer testing.allocator.free(px.bytes);
    const below = grey(px, lens.x + lens.w / 2, lens.y + lens.h + 6);
    const above = grey(px, lens.x + lens.w / 2, lens.y - 6);
    try testing.expect(below + 15 < above);
    t.ctx.pointerUp();
    t.frame();
    t.settle(3);
    try testing.expectEqual(@as(usize, 0), shadows(&t));
}

const Lit = struct {
    held: bool = false,
    got: liquid.State = .{},

    fn view(s: *Lit, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x202024) }, "page");
        defer c.end();
        const g = c.open(.{ .absolute = true, .offset = .{ .x = 100, .y = 50 }, .width = .{ .px = 120 }, .height = .{ .px = 60 }, .radius = 30 }, "glass");
        s.got = .{};
        liquid.studio.light(c, g, 120, 60, s.held, 0.3, &s.got);
        liquid.apply(c, g, liquid.lens(1, 60, 0.5, 0.088, 0.31, 1), s.got);
        c.end();
    }
};

test "a press lights the controls' glass where it landed, and the light fades once let go" {
    var s: Lit = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Lit.view), .{ .width = 320, .height = 160, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    try testing.expectEqual(@as(f32, 0), s.got.press);
    // Held off the glass, nothing lights; over it, the light comes up there.
    s.held = true;
    t.moveTo(20, 20);
    t.advance(0.3);
    try testing.expectEqual(@as(f32, 0), s.got.press);
    t.moveTo(130, 70);
    t.advance(0.3);
    try testing.expect(s.got.press > 0.25 and s.got.press <= 0.3 * 1.1);
    try testing.expectApproxEqAbs(@as(f32, 30), s.got.press_at[0], 0.01);
    try testing.expectApproxEqAbs(@as(f32, 20), s.got.press_at[1], 0.01);
    try testing.expectApproxEqAbs(@as(f32, 108), s.got.press_reach, 0.01);
    // It stays where it landed while the pointer moves on.
    t.moveTo(200, 90);
    t.advance(0.1);
    try testing.expectApproxEqAbs(@as(f32, 30), s.got.press_at[0], 0.01);
    s.held = false;
    t.advance(0.2);
    try testing.expect(s.got.press > 0 and s.got.press < 0.25);
    t.settle(2);
    try testing.expectEqual(@as(f32, 0), s.got.press);
}

const Pill = struct {
    fn view(_: *Pill, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x202024) }, "page");
        defer c.end();
        const g = c.open(.{ .absolute = true, .offset = .{ .x = 20, .y = 20 }, .width = .{ .px = 120 }, .height = .{ .px = 60 }, .radius = 30 }, "pill");
        liquid.apply(c, g, liquid.lens(0, 60, 0.5, 0.088, 0.31, 1), .{});
        c.end();
    }
};

test "a frosted pill is white in the middle and the kit's #e9ebef toward its rim" {
    var p: Pill = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Pill.view), .{ .width = 160, .height = 100, .scale = 1 });
    defer t.deinit();
    t.frame();
    const px = try t.render(testing.allocator);
    defer testing.allocator.free(px.bytes);
    const mid = (50 * px.width + 80) * 4;
    try testing.expect(px.bytes[mid] >= 253 and px.bytes[mid + 1] >= 253 and px.bytes[mid + 2] >= 253);
    // Just inside the rim, at the top: greyer, a little bluer than red
    // (the bytes are blue, green, red).
    const rim = (21 * px.width + 80) * 4;
    try testing.expect(px.bytes[rim + 2] <= 250 and px.bytes[rim + 2] >= 240);
    try testing.expect(px.bytes[rim] > px.bytes[rim + 2]);
}

/// The controls' glass in its states, over stripes, drawn with `shader`.
const Lanes = struct {
    shader: *const ui.effect.Shader,

    fn view(s: *Lanes, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .padding = .all(10), .gap = 8 }, null);
        defer c.end();
        for (0..8) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 14 }, .radius = 7, .background = .hex(if (i % 2 == 0) 0x3291ff else 0xc6c5c9) }, .none, null);
        }
        const presses = [_]f32{ 0, 0.35, 1, 1.12 };
        for (presses, 0..) |pr, k| {
            const h: f32 = 30 + 12 * pr;
            const w = 2 * h;
            const x: f32 = @floatFromInt(12 + k * 110);
            const g = c.open(.{ .absolute = true, .offset = .{ .x = x + @as(f32, @floatFromInt(k)) * 0.37, .y = 30 }, .width = .{ .px = w }, .height = .{ .px = h }, .radius = h / 2 }, null);
            liquid.apply(c, g, liquid.lens(pr, h, 0.375, 0.088, 0.31, if (k == 3) 0 else 1), .{ .light = .{ 1, 0.3 }, .lean = 0.4 * @as(f32, @floatFromInt(k % 2)), .press = 0.3 * @min(pr, 1), .press_at = .{ w / 3, h / 3 }, .press_reach = 0.9 * w });
            const e = c.alloc().create(ui.Effect) catch unreachable;
            e.* = c.node(g).style.effect.?.*;
            e.shader = s.shader;
            c.node(g).style.effect = e;
            c.end();
        }
    }
};

fn renderLanes(sh: *const ui.effect.Shader, scale: f32) ![]u8 {
    var l: Lanes = .{ .shader = sh };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&l, Lanes.view), .{ .width = 480, .height = 120, .scale = scale });
    defer t.deinit();
    t.frame();
    return (try t.render(testing.allocator)).bytes;
}

const one_at_a_time: ui.effect.Shader = s: {
    var s = liquid.shader.effect;
    s.cpu_lanes = null;
    break :s s;
};

test "the controls' glass drawn eight pixels at a time is drawn a pixel at a time, to the bit" {
    for ([_]f32{ 1, 2 }) |scale| {
        const lanes = try renderLanes(&liquid.shader.effect, scale);
        defer testing.allocator.free(lanes);
        const one = try renderLanes(&one_at_a_time, scale);
        defer testing.allocator.free(one);
        try testing.expectEqualSlices(u8, one, lanes);
    }
}
