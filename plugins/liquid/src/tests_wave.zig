//! The page turned behind the wave (`sweep_wave.zig`): its timeline
//! through `ui.Tester` (the wave gathers over the old page, leaves with
//! the new page behind it, and ends by itself), what it draws (the new
//! page behind the front, the old one ahead, colour on the front, a ring
//! that bends the page it leaves), the strips the new page is drawn in,
//! and its two shaders drawn by Vulkan as the CPU renderer draws them.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;
const sweep_wave = liquid.sweep_wave;

const Look = enum { light, dark };

/// A page with a title, rows of text and a button, in either look.
const Page = struct {
    sweep: liquid.Sweep(Look) = .{ .look = .light },
    presses: u32 = 0,

    fn view(s: *Page, c: *ui.Context) void {
        s.sweep.draw(c, s, draw);
    }

    fn draw(s: *Page, c: *ui.Context, look: Look) void {
        const bg: ui.Color = if (look == .dark) .hex(0x08090a) else .hex(0xfbfbfc);
        const fg: ui.Color = if (look == .dark) .hex(0xf4f4f5) else .hex(0x0b0b0c);
        _ = c.open(.{ .width = .fill, .height = .fill, .background = bg, .padding = .all(16), .gap = 10 }, null);
        defer c.end();
        ui.text(c, if (look == .dark) "Dark" else "Light", .{ .size = 24, .weight = .bold, .color = fg });
        for (0..6) |i| {
            c.keyed(i);
            _ = c.leaf(.{ .width = .{ .px = 160 + 20 * @as(f32, @floatFromInt(i)) }, .height = .{ .px = 8 }, .radius = 4, .background = fg.alpha(0.5) }, .none, null);
        }
        const b = c.open(.{ .padding = .xy(14, 6), .radius = 8, .background = .hex(0x3291ff) }, "press");
        if (c.interact(b, .{}).clicked) s.presses += 1;
        ui.text(c, "Press", .{ .size = 14, .color = .white });
        c.end();
    }
};

const blue = liquid.wave.paint(liquid.wave.blue);

fn toDark() liquid.SweepOptions {
    return .{ .old_bg = .hex(0xfbfbfc), .new_bg = .hex(0x08090a) };
}

fn luma(p: [3]u8) u32 {
    return @as(u32, p[0]) + p[1] + p[2];
}

const Image = struct {
    bytes: []u8,
    width: usize,
    fn deinit(i: Image) void {
        testing.allocator.free(i.bytes);
    }
    fn at(i: Image, x: usize, y: usize) [3]u8 {
        const p = i.bytes[4 * (y * i.width + x) ..][0..4];
        return .{ p[2], p[1], p[0] };
    }
};

fn shot(t: *ui.Tester) !Image {
    const px = try t.render(testing.allocator);
    return .{ .bytes = px.bytes, .width = px.width };
}

test "the wave gathers over the old page, leaves with the new page behind it, and ends" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    s.sweep.turn(&t.ctx, .dark, .{ .x = 380, .y = 20 }, toDark());
    t.frame();
    try testing.expect(s.sweep.turning());
    // Gathering (its first half second): the old page alone.
    t.advance(0.3);
    try testing.expect(t.hasText("Light") and !t.hasText("Dark"));
    // On its way: both pages, the new one behind the front.
    t.advance(0.6);
    try testing.expect(t.hasText("Dark") and t.hasText("Light"));
    try testing.expect(t.ctx.animating);
    // Neither page takes a press while both are there.
    const b = t.findText("Press").?;
    t.click(b.x + 4, b.y + 4);
    try testing.expectEqual(@as(u32, 0), s.presses);
    // Its duration is the kit's: 3.62 s for a wave from an edge.
    t.advance(2.8);
    t.frame();
    try testing.expect(!s.sweep.turning());
    try testing.expect(t.hasText("Dark") and !t.hasText("Light"));
    t.click(b.x + 4, b.y + 4);
    try testing.expectEqual(@as(u32, 1), s.presses);
}

test "the wave from the top shows the new page behind its front, the old ahead, and colour on it" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    s.sweep.turn(&t.ctx, .dark, .{ .x = 380, .y = 20 }, toDark());
    t.advance(0.5 + 0.25);
    const img = try shot(&t);
    defer img.deinit();
    // At the top the new page, dark; at the bottom the old one, light.
    try testing.expect(luma(img.at(200, 3)) < 240);
    try testing.expect(luma(img.at(200, 296)) > 600);
    // Between them the front: colour, not a grey.
    var most: u32 = 0;
    for (0..300) |y| {
        const p = img.at(200, y);
        most = @max(most, @max(p[0], @max(p[1], p[2])) - @min(p[0], @min(p[1], p[2])));
    }
    try testing.expect(most > 60);
}

/// A ring of blue from the button over a page that stays in its look
/// (an action's sweep), caught `at` seconds in.
const Ring = struct {
    page: Page = .{},
    at: f64,
    /// A turn to the dark look from the top instead.
    two: bool = false,
    /// The shaders' twins as compiled, not as written out.
    compiled: bool = false,
    fn view(s: *Ring, c: *ui.Context) void {
        if (!s.page.sweep.turning() and s.two) {
            var o = toDark();
            if (s.compiled) o.wave = .{ .paint = &kit_compiled, .lens = &lens_compiled };
            s.page.sweep.turn(c, .dark, .{ .x = 200, .y = 0 }, o);
        } else if (!s.page.sweep.turning()) {
            s.page.sweep.turn(c, .light, .{ .x = 100, .y = 160 }, .{
                .old_bg = .hex(0xfbfbfc),
                .new_bg = .hex(0xfbfbfc),
                .wave = if (s.compiled) .{ .paint = &blue_compiled, .lens = &lens_compiled } else .{ .paint = blue },
                .ring = .{ .x = 60, .y = 145, .w = 80, .h = 30 },
            });
        }
        s.page.sweep.began = c.time - s.at;
        s.page.view(c);
    }
};

const lens_compiled = liquid.wave.compiled.of(&liquid.wave.lens);
const blue_compiled = liquid.wave.compiled.of(blue);
const kit_compiled = liquid.wave.compiled.of(liquid.wave.paint(liquid.wave.kit));

fn renderRing(r: *Ring) !Image {
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(r, Ring.view), .{ .width = 320, .height = 220, .scale = 1.5 });
    defer t.deinit();
    t.frame();
    return shot(&t);
}

test "the wave's written-out CPU twins draw what its compiled ones do, within a few levels" {
    for ([_]f64{ 0.15, 0.3, 0.6, 0.9, 1.6, 2.6 }) |at| for ([_]bool{ false, true }) |two| {
        var a: Ring = .{ .at = at, .two = two };
        const hand = try renderRing(&a);
        defer hand.deinit();
        var b: Ring = .{ .at = at, .two = two, .compiled = true };
        const one = try renderRing(&b);
        defer one.deinit();
        var most: u8 = 0;
        var off: usize = 0;
        for (hand.bytes, one.bytes) |x, y| {
            const d = @max(x, y) - @min(x, y);
            most = @max(most, d);
            if (d > 3) off += 1;
        }
        // Where the page is blurred, a smooth blur from coarser copies in
        // place of sixteen readings on a spiral: channels off by more there.
        try testing.expect(most <= 48);
        try testing.expect(off * 8 < hand.bytes.len);
    };
}

fn renderAt(r: *Ring, w: f32, h: f32) !Image {
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(r, Ring.view), .{ .width = w, .height = h, .scale = 1 });
    defer t.deinit();
    t.frame();
    return shot(&t);
}

test "the wave drawn only where it can show is the wave drawn over the whole window" {
    defer sweep_wave.whole = false;
    for ([_]f64{ 0.3, 0.6, 0.9, 1.6, 2.6, 3.4 }) |at| for ([_]bool{ false, true }) |two| {
        sweep_wave.whole = false;
        var a: Ring = .{ .at = at, .two = two };
        const boxed = try renderAt(&a, 900, 560);
        defer boxed.deinit();
        sweep_wave.whole = true;
        var b: Ring = .{ .at = at, .two = two };
        const all = try renderAt(&b, 900, 560);
        defer all.deinit();
        var off: usize = 0;
        for (boxed.bytes, all.bytes) |x, y| {
            const d = @max(x, y) - @min(x, y);
            if (d > 1) off += 1;
        }
        // Within a level, but on the corners' diagonals: there the rim's
        // place along the edge jumps from one side to the next, and a
        // point's rounding (the box's own points) picks the side.
        try testing.expect(off < 100);
    };
}

/// The page at rest, for the ring to differ from.
const Rest = struct {
    page: Page = .{},
    fn view(s: *Rest, c: *ui.Context) void {
        s.page.view(c);
    }
};

test "a ring opens from what was pressed and bends the page it crosses, which stays in its look" {
    var r: Ring = .{ .at = 0.6 };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&r, Ring.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.frame();
    try testing.expect(t.hasText("Light") and !t.hasText("Dark"));
    const ring = try shot(&t);
    defer ring.deinit();
    var q: Rest = .{};
    var t2: ui.Tester = undefined;
    try t2.init(testing.allocator, .init(&q, Rest.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t2.deinit();
    t2.frame();
    const rest = try shot(&t2);
    defer rest.deinit();
    // The wave changes the page around the ring, in blue more than red.
    var off: usize = 0;
    var blueish: i64 = 0;
    for (0..300) |y| for (0..400) |x| {
        const a = ring.at(x, y);
        const b = rest.at(x, y);
        if (@abs(@as(i32, a[0]) - b[0]) + @abs(@as(i32, a[1]) - b[1]) + @abs(@as(i32, a[2]) - b[2]) > 24) off += 1;
        blueish += @as(i32, a[2]) - a[0];
    };
    try testing.expect(off > 400 * 300 / 20);
    try testing.expect(blueish > 0);
}

test "the new page's strips follow the front's own shape within a few points, and are few" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 1280, .height = 800, .scale = 1 });
    defer t.deinit();
    s.sweep.turn(&t.ctx, .dark, .{ .x = 640, .y = 0 }, toDark());
    const r = &s.sweep.run.?;
    for ([_]f32{ 0.6, 0.8, 1.0, 1.3 }) |at| {
        const f = r.front(at);
        var boxes: [sweep_wave.most_strips]sweep_wave.Box = undefined;
        const n = sweep_wave.strips(r, f, 1280, 800, &boxes);
        try testing.expect(n > 0 and n <= sweep_wave.most_strips);
        // A point well inside the shape is in a strip, one well outside is not.
        var y: f32 = 4;
        while (y < 800) : (y += 16) {
            var x: f32 = 4;
            while (x < 1280) : (x += 16) {
                const wx = x / r.k;
                const wy = (800 - y) / r.k;
                const qx = @max(@abs((wx - @as(f32, @floatCast(f.ox))) * @as(f32, @floatCast(f.squash))) - @as(f32, @floatCast(f.spine)), 0);
                const qy = wy - @as(f32, @floatCast(f.oy));
                const l = @sqrt(qx * qx + qy * qy) - @as(f32, @floatCast(f.radius));
                var in = false;
                for (boxes[0..n]) |b| in = in or (x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h);
                if (l < -30) try testing.expect(in);
                if (l > 30) try testing.expect(!in);
            }
        }
    }
}

/// The two shaders as compiled, for the GPUs: a turn of two pages and a
/// ring, caught on their way.
fn caughtOn(d: ui.gpu_testing.Draw) !void {
    for ([_]f64{ 0.3, 0.9, 1.6 }, 0..) |at, i| for ([_]bool{ false, true }) |two| {
        if (two and i == 0) continue;
        // The CPU draws the twins compiled from the shaders, as the GPUs
        // run them; the written-out ones are held to those above.
        var r: Ring = .{ .at = at, .two = two, .compiled = true };
        try ui.gpu_testing.compareViewWithin(d, .init(&r, Ring.view), 320, 220, 0.35, 48);
    };
}

test "Vulkan draws the wave from its shaders' SPIR-V as the CPU renderer does" {
    try ui.gpu_testing.withVk(caughtOn);
}

test "OpenGL draws the wave from its shaders' GLSL as the CPU renderer does" {
    try ui.gpu_testing.withGl(false, caughtOn);
}
