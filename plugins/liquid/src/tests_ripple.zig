//! The page leaning in and rippling (`gather.zig`) as the toast and the
//! action button use it, the select's close (its opening played back)
//! and its disabled options, and a popup that opens over its trigger
//! (`morph.zig`), through `ui.Tester`.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

const Demo = struct {
    toast: liquid.ToastState = .{},
    gather: bool = true,
    action: liquid.ActionState = .{},
    sweep: liquid.Sweep(bool) = .{ .look = false },
    turned: u32 = 0,
    select: liquid.SelectState = .{},
    speed: ?usize = null,
    menu: liquid.PopupState = .{},
    picked: ?usize = null,

    fn view(s: *Demo, c: *ui.Context) void {
        s.sweep.draw(c, s, page);
        if (s.action.turn) {
            s.action.turn = false;
            s.turned += 1;
            const r = s.action.rect orelse return;
            s.sweep.turn(c, !s.sweep.look, liquid.sweepFrom(c, r, .top), .{ .old_bg = .hex(0xececee), .new_bg = .hex(0xececee), .tune = liquid.action_sweep });
        }
    }

    fn page(s: *Demo, c: *ui.Context, _: bool) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0xececee), .padding = .all(20), .gap = 24 }, "page");
        defer c.end();
        _ = c.open(.{ .direction = .row, .gap = 16 }, "row");
        if (liquid.button(c, "Notify", .{}).clicked) s.toast.since = c.time;
        _ = liquid.actionButton(c, &s.action, "Deploy", .{ .sweep = true, .takes = 0.5 });
        c.end();
        s.speed = liquid.select(c, &s.select, &.{ "Standard", "Express", "Closed" }, s.speed, "Choose a speed", .{ .key = "speed", .disabled = &.{2} });
        if (liquid.menu(c, &s.menu, .{ .label = "Options", .height = 48 }, &.{ .{ .label = "Edit" }, .{ .label = "Share" } }, .{ .key = "options", .over = true, .width = 200 })) |k| s.picked = k.item;
        _ = liquid.toast(c, &s.toast, .{ .title = "Message sent", .description = "To the team", .action = "Undo" }, .{ .gather = s.gather });
    }
};

fn tester(t: *ui.Tester, s: *Demo) !void {
    try t.init(testing.allocator, .init(s, Demo.view), .{ .width = 900, .height = 700, .scale = 1 });
    t.settle(2);
}

fn at(t: *ui.Tester, label: []const u8) ![2]f32 {
    const r = t.findText(label) orelse return error.TextNotFound;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

fn leans(t: *ui.Tester) bool {
    for (t.ctx.nodes.items) |nd| if (nd.style.effect) |e| if (e.shader) |sh| {
        if (std.mem.eql(u8, sh.name, liquid.sweep_lean.effect.name)) return true;
    };
    return false;
}

test "a toast waits for the page to lean in, comes up out of it, and the ripple runs out" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const n = try at(&t, "Notify");
    t.click(n[0], n[1]);
    // LEAD (48 ms) after it is shown the page begins to lean in.
    t.advance(0.032);
    try testing.expect(!s.toast.gather.running());
    t.advance(0.064);
    try testing.expect(s.toast.gather.running());
    try testing.expect(s.toast.gather.frame(&t.ctx).?.gather > 0);
    t.advance(0.096);
    try testing.expect(leans(&t));
    // Half the lean in, the toast comes up.
    t.advance(0.3);
    try testing.expect(t.hasText("Message sent"));
    // Let go, the crest runs out over 1.1 s and the page is still again.
    t.advance(0.6);
    try testing.expect(s.toast.gather.frame(&t.ctx).?.ring > 0);
    t.advance(1.4);
    try testing.expect(!s.toast.gather.running() and !leans(&t));
    try testing.expect(t.hasText("Message sent"));
}

test "a toast without the gather, or under reduced motion, leaves the page still" {
    for ([_]bool{ false, true }) |calm| {
        var s: Demo = .{ .gather = calm };
        var t: ui.Tester = undefined;
        try tester(&t, &s);
        defer t.deinit();
        if (calm) ui.motion.setReducedMotion(&t.ctx, true);
        const n = try at(&t, "Notify");
        t.click(n[0], n[1]);
        var k: usize = 0;
        while (k < 20) : (k += 1) {
            t.advance(0.032);
            try testing.expect(!s.toast.gather.running() and !leans(&t));
        }
        try testing.expect(t.hasText("Message sent"));
    }
}

test "an action button that sweeps turns the page on success, the button over the band" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const d = try at(&t, "Deploy");
    t.click(d[0], d[1]);
    t.advance(0.3);
    try testing.expectEqual(@as(u32, 0), s.turned);
    t.advance(0.6);
    try testing.expectEqual(@as(u32, 1), s.turned);
    try testing.expect(s.sweep.turning());
    // The page leans in toward the top, then the band runs; the button
    // stays in front of both.
    try testing.expect(t.hasText("Deployed"));
    t.advance(0.6);
    try testing.expectEqual(.run, s.sweep.frame(&t.ctx).?.phase);
    try testing.expect(t.hasText("Deployed"));
    t.advance(4);
    t.frame();
    try testing.expect(!s.sweep.turning());
    try testing.expectEqual(@as(u32, 1), s.turned);
}

test "a select highlights its first option, skips a disabled one, and closes as it opened, backwards" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = try at(&t, "Choose a speed");
    t.click(b[0], b[1]);
    try testing.expectEqual(@as(?usize, 0), s.select.highlight);
    t.settle(2);
    const x = try at(&t, "Closed");
    t.click(x[0], x[1]);
    try testing.expectEqual(@as(?usize, null), s.speed);
    try testing.expect(s.select.open);
    // Shut, it rewinds what it recorded of the opening.
    try testing.expect(s.select.rec_len > 4);
    t.click(b[0], b[1]);
    t.advance(0.05);
    try testing.expect(s.select.rewind != null);
    try testing.expect(t.hasText("Express"));
    t.advance(1);
    try testing.expect(s.select.rewind == null and !t.hasText("Express"));
}

test "a popup over its trigger is thrown first, then grows out of it, centred, and goes back in" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const o = try at(&t, "Options");
    t.click(o[0], o[1]);
    t.advance(0.064);
    try testing.expectEqual(@as(f32, 0), s.menu.morph.open.x);
    try testing.expect(s.menu.morph.thrown() > 1);
    t.advance(0.6);
    const e = try at(&t, "Edit");
    const sh = try at(&t, "Share");
    // Centred on the trigger: the trigger's middle is between the items.
    try testing.expect(e[1] < o[1] and sh[1] > o[1] - 30);
    t.click(e[0], e[1]);
    try testing.expectEqual(@as(?usize, 0), s.picked);
    t.advance(0.13);
    try testing.expectEqual(@as(f32, 0), s.menu.morph.content());
    t.settle(2);
    try testing.expect(!t.hasText("Edit") and t.hasText("Options"));
}
