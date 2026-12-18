//! The kit's smaller motions through `ui.Tester`: the badge's running
//! word, the slide's shimmer, the slider's squash and stretch, the soft
//! light of an accordion pill that opens.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

const Page = struct {
    value: f32 = 0.2,
    slide: liquid.SlideState = .{},
    open: ?usize = null,

    fn view(s: *Page, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x18181b), .padding = .all(30), .gap = 30 }, "page");
        defer c.end();
        liquid.badge(c, "New", .{ .paint = .hex(0xf54900) });
        _ = liquid.slider(c, &s.value, .{ .width = 300 });
        _ = liquid.slideToConfirm(c, &s.slide, "Slide to stop", .{ .dark = true });
        s.open = liquid.accordion(c, &.{ .{ .title = "Salah", .text = "Five prayers a day." }, .{ .title = "Hajj", .text = "The pilgrimage." } }, s.open, .{ .look = .{ .tokens = .dark, .dark = true }, .width = 420, .height = 300 });
    }
};

fn tester(t: *ui.Tester, s: *Page) !void {
    try t.init(testing.allocator, .init(s, Page.view), .{ .width = 520, .height = 760, .scale = 1 });
    t.advance(0.2);
}

/// The boxes holding text `s`, left to right.
fn texts(t: *ui.Tester, s: []const u8, out: []f32) usize {
    var n: usize = 0;
    for (t.ctx.nodes.items) |nd| switch (nd.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, s) and n < out.len) {
            out[n] = nd.rect.x;
            n += 1;
        },
        else => {},
    };
    return n;
}

test "the badge's word runs through it, a loop in 2.5 s, and stands still under reduced motion" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    var a: [16]f32 = undefined;
    var b: [16]f32 = undefined;
    const na = texts(&t, "New", &a);
    try testing.expect(na >= 2);
    t.advance(0.5);
    const nb = texts(&t, "New", &b);
    try testing.expect(nb >= 2);
    // A fifth of a loop on: each copy a fifth of a word's room to the left.
    const room = a[1] - a[0];
    const moved = @mod(a[0] - b[0], room);
    try testing.expectApproxEqAbs(room * 0.2, moved, 2);
    ui.motion.setReducedMotion(&t.ctx, true);
    t.frame();
    try testing.expectEqual(@as(usize, 1), texts(&t, "New", &a));
}

test "the slide's words shimmer: a band of the lit words crosses them" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    var x: [32]f32 = undefined;
    // The dim words, and the band's slices over them while it crosses.
    t.advance(0.8);
    const lit = texts(&t, "Slide to stop", &x);
    try testing.expect(lit > 4);
    ui.motion.setReducedMotion(&t.ctx, true);
    t.frame();
    try testing.expectEqual(@as(usize, 1), texts(&t, "Slide to stop", &x));
}

/// The slider's thumb: the one pane of studio glass wider than tall.
fn thumbOf(t: *ui.Tester) ?ui.Rect {
    for (t.ctx.nodes.items) |nd| if (nd.style.effect) |e| {
        const sh = e.shader orelse continue;
        if (std.mem.eql(u8, sh.name, liquid.shader.effect.name) and uniform(e, "studio") > 0 and nd.rect.w > nd.rect.h) return nd.rect;
    };
    return null;
}

/// A liquid glass effect's uniform `name` (its first float).
fn uniform(e: *const ui.Effect, comptime name: []const u8) f32 {
    const u = comptime for (liquid.shader.uniforms) |u| {
        if (std.mem.eql(u8, u.name, name)) break u;
    } else unreachable;
    const o: usize = u.offset;
    return if (o < 16) e.params[o / 4][o % 4] else e.more[(o - 16) / 4][(o - 16) % 4];
}

test "the slider's lens stretches as it runs, and comes back round" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.settle(2);
    const rest = thumbOf(&t).?;
    t.moveTo(rest.x + rest.w / 2, rest.y + rest.h / 2);
    t.ctx.pointerDown();
    t.frame();
    t.advance(0.5);
    const held = thumbOf(&t).?;
    // A throw to the far end: the lens is wider, and less tall, on its way.
    t.ctx.input.mouse.x += 200;
    t.frame();
    t.advance(0.05);
    const running = thumbOf(&t).?;
    try testing.expect(running.w > held.w * 1.02);
    try testing.expect(running.h < held.h);
    t.advance(1);
    const still = thumbOf(&t).?;
    try testing.expectApproxEqAbs(held.w, still.w, 0.5);
    t.ctx.pointerUp();
    t.settle(3);
}

/// The open accordion card's light: its pane's `press`.
fn cardLight(t: *ui.Tester) f32 {
    var best: f32 = 0;
    for (t.ctx.nodes.items) |nd| if (nd.style.effect) |e| {
        const sh = e.shader orelse continue;
        if (std.mem.eql(u8, sh.name, liquid.shader.effect.name) and nd.rect.w > 200) best = @max(best, uniform(e, "press"));
    };
    return best;
}

test "an accordion pill that opens is lit softly at its middle, and the light fades" {
    var s: Page = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.settle(2);
    try testing.expectEqual(@as(f32, 0), cardLight(&t));
    try t.clickText("Salah");
    t.advance(0.3);
    const lit = cardLight(&t);
    try testing.expect(lit > 2);
    t.settle(3);
    try testing.expectEqual(@as(f32, 0), cardLight(&t));
    try testing.expect(s.open != null);
}
