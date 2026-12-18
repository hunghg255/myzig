//! The page turn's tests: its timeline through `ui.Tester` (the old page
//! leans, the new one shows behind the band, the turn ends by itself), what
//! it draws (the band's colour, the old page ahead, the new one behind), and
//! its two shaders: drawn eight pixels at a time as a pixel at a time, and
//! by Vulkan and OpenGL as the CPU renderer draws them, where they are.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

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

fn opts() liquid.SweepOptions {
    return .{ .old_bg = .hex(0xfbfbfc), .new_bg = .hex(0x08090a), .wave = null };
}

const Image = struct {
    bytes: []u8,
    width: usize,
    fn deinit(i: Image, gpa: std.mem.Allocator) void {
        gpa.free(i.bytes);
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

fn luma(p: [3]u8) u32 {
    return @as(u32, p[0]) + p[1] + p[2];
}

test "a turn leans the old page in, runs the band with the new page behind it, and ends" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(t.hasText("Light"));
    s.sweep.turn(&t.ctx, .dark, .{ .x = 380, .y = 20 }, opts());
    t.frame();
    try testing.expect(s.sweep.turning());
    // Leaning in: only the old page is there.
    t.advance(0.3);
    try testing.expect(t.hasText("Light") and !t.hasText("Dark"));
    try testing.expectEqual(.lean, s.sweep.frame(&t.ctx).?.phase);
    // The band runs: both pages are there, the new one at the top.
    t.advance(0.6);
    try testing.expectEqual(.run, s.sweep.frame(&t.ctx).?.phase);
    try testing.expect(t.hasText("Dark"));
    try testing.expect(t.ctx.animating);
    t.advance(2.6);
    t.frame();
    try testing.expect(!s.sweep.turning());
    try testing.expect(t.hasText("Dark") and !t.hasText("Light"));
    // A turn while one runs, or under reduced motion, changes at once.
    ui.motion.setReducedMotion(&t.ctx, true);
    s.sweep.turn(&t.ctx, .light, .{ .x = 380, .y = 20 }, opts());
    try testing.expect(!s.sweep.turning());
    try testing.expectEqual(Look.light, s.sweep.look);
}

test "the band shows its colours over the page, the new page behind it and the old one ahead" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    s.sweep.turn(&t.ctx, .dark, .{ .x = 380, .y = 20 }, opts());
    t.advance(0.62 + 0.5);
    const img = try shot(&t);
    defer img.deinit(testing.allocator);
    // Near the bottom the old page, light and untouched by colour.
    const old = img.at(10, 296);
    try testing.expect(luma(old) > 600);
    // At the top the new page, dark.
    try testing.expect(luma(img.at(200, 4)) < 200);
    // Between them the band: a colour, not a grey.
    var most: u32 = 0;
    for (0..300) |y| {
        const p = img.at(200, y);
        const hi = @max(p[0], @max(p[1], p[2]));
        const lo = @min(p[0], @min(p[1], p[2]));
        most = @max(most, hi - lo);
    }
    try testing.expect(most > 80);
}

test "the old page takes no press while the band runs; the new one does" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Page.view), .{ .width = 400, .height = 300, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    s.sweep.turn(&t.ctx, .light, .{ .x = 380, .y = 20 }, opts());
    s.sweep.look = .dark;
    s.sweep.was = .light;
    // Early in the run the button (y about 130) is still the old page's.
    t.advance(0.62 + 0.05);
    const b = t.findText("Press").?;
    t.click(b.x + 4, b.y + 4);
    try testing.expectEqual(@as(u32, 0), s.presses);
    t.advance(3);
    t.frame();
    t.click(b.x + 4, b.y + 4);
    try testing.expectEqual(@as(u32, 1), s.presses);
}

/// A turn caught mid-run (when `t` is `at` seconds in), for the GPUs.
const Caught = struct {
    page: Page = .{},
    at: f64,
    /// The lean's shader drawn in place of the turn's own, when given.
    lean: ?*const ui.effect.Shader = null,
    fn view(s: *Caught, c: *ui.Context) void {
        if (!s.page.sweep.turning()) {
            s.page.sweep.turn(c, .dark, .{ .x = 300, .y = 16 }, opts());
        }
        s.page.sweep.began = c.time - s.at;
        s.page.view(c);
        for (c.nodes.items) |*n| if (n.style.effect) |e| {
            const swap = if (e.shader == &liquid.sweep_lean.effect) s.lean else null;
            if (swap) |sh| {
                const copy = c.alloc().create(ui.Effect) catch unreachable;
                copy.* = e.*;
                copy.shader = sh;
                n.style.effect = copy;
            }
        };
    }
};

fn caughtOn(d: ui.gpu_testing.Draw) !void {
    // Leaning in (the ripple's field and haze), and running (band, veil).
    for ([_]f64{ 0.3, 0.9 }) |at| {
        var s: Caught = .{ .at = at };
        // The band is pictures, which GPUs sample with weights of fewer
        // bits: a level apart here and there. Where the lean blurs by two
        // and a half points or more, the CPU reads the backdrop's coarser
        // copies: a smooth blur where the GPUs' sixteen readings leave
        // faint copies of what they read.
        try ui.gpu_testing.compareViewWithin(d, .init(&s, Caught.view), 320, 220, 0.35, 48);
    }
}

test "Vulkan draws the turn from its shaders' SPIR-V as the CPU renderer does" {
    try ui.gpu_testing.withVk(caughtOn);
}

test "OpenGL draws the turn from its shaders' GLSL as the CPU renderer does" {
    try ui.gpu_testing.withGl(false, caughtOn);
}

fn renderCaught(lean: *const ui.effect.Shader, at: f64) !Image {
    var s: Caught = .{ .at = at, .lean = lean };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Caught.view), .{ .width = 320, .height = 220, .scale = 1.5 });
    defer t.deinit();
    t.frame();
    return shot(&t);
}

/// The lean's shader with the twin compiled from it, a pixel at a time.
const lean_compiled = blk: {
    var x = liquid.sweep_lean.effect;
    x.cpu_lanes = null;
    break :blk x;
};

test "the lean's written-out twin draws what its compiled one does, within a level or two" {
    // Leaning in (the haze), and running (the ripple and its wake).
    for ([_]f64{ 0.3, 0.7, 0.9 }) |at| {
        const lanes = try renderCaught(&liquid.sweep_lean.effect, at);
        defer lanes.deinit(testing.allocator);
        const one = try renderCaught(&lean_compiled, at);
        defer one.deinit(testing.allocator);
        var most: u8 = 0;
        var off: usize = 0;
        for (lanes.bytes, one.bytes) |a, b| {
            const d = @max(a, b) - @min(a, b);
            most = @max(most, d);
            if (d > 2) off += 1;
        }
        // Where the blur is two and a half points or more, readings of
        // the backdrop's coarser copies: a few channels off by more.
        try testing.expect(most <= 32);
        try testing.expect(off * 1000 < lanes.bytes.len);
    }
}
