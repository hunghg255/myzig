//! The kit's Menu, Dropdown Menu and Popover through `ui.Tester`: the
//! menu's glass growing out of its button, a submenu and separators, a
//! dropdown unfolding over its button with the light of the press, the
//! label spelled back in, and a key that opens or shuts one at once.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

const Demo = struct {
    more: liquid.PopupState = .{},
    options: liquid.PopupState = .{},
    picked: ?liquid.MenuPick = null,
    chose: ?usize = null,
    select: liquid.SelectState = .{},
    speed: ?usize = null,

    fn view(s: *Demo, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0xececee), .padding = .all(20), .gap = 24, .direction = .row }, "page");
        defer c.end();
        if (liquid.menu(c, &s.more, .{ .icon = ui.lucide.svg("ellipsis"), .round = true, .height = 48 }, &.{
            .{ .label = "Save", .icon = ui.lucide.svg("heart") },
            .{ .label = "Move to", .items = &.{ .{ .label = "Favourites" }, .{ .label = "Archive" } } },
            .{ .separator = true },
            .{ .label = "Delete", .destructive = true },
        }, .{ .key = "more" })) |p| s.picked = p;
        if (liquid.menu(c, &s.options, .{ .label = "Options", .chevron = true, .height = 48 }, &.{
            .{ .label = "Rename" },
            .{ .label = "Duplicate" },
        }, .{ .over = true, .key = "options" })) |p| s.chose = p.item;
        s.speed = liquid.select(c, &s.select, &.{ "Standard", "Express" }, s.speed, "Choose a speed", .{ .key = "speed" });
    }
};

fn tester(t: *ui.Tester, s: *Demo) !void {
    try t.init(testing.allocator, .init(s, Demo.view), .{ .width = 900, .height = 600, .scale = 1 });
}

fn at(t: *ui.Tester, label: []const u8) ![2]f32 {
    const r = t.findText(label) orelse return error.TextNotFound;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

fn more(t: *ui.Tester, s: *Demo) [2]f32 {
    const r = t.ctx.rects.get(s.more.trigger).?;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

test "a menu's glass grows out of its button, lands past the menu, and shrinks back in" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = more(&t, &s);
    t.click(b[0], b[1]);
    try testing.expect(s.more.open);
    t.advance(0.1);
    // On its way: the content is there, still coming into focus.
    try testing.expect(s.more.grow.open.x > 0 and s.more.grow.open.x < 1.2);
    try testing.expect(t.hasText("Save"));
    t.settle(2);
    try testing.expectApproxEqAbs(@as(f32, 1), s.more.grow.open.x, 0.01);
    t.click(880, 580);
    try testing.expect(!s.more.open);
    t.settle(2);
    try testing.expect(!t.hasText("Save"));
    try testing.expectEqual(@as(f32, 0), s.more.grow.open.x);
}

test "a menu's submenu opens beside its row, and a pick in it names both" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = more(&t, &s);
    t.click(b[0], b[1]);
    t.settle(2);
    try testing.expect(!t.hasText("Archive"));
    const m = try at(&t, "Move to");
    t.moveTo(m[0], m[1]);
    t.settle(1);
    try testing.expectEqual(@as(?usize, 1), s.more.sub);
    const a = try at(&t, "Archive");
    // Beside its row, not under it.
    try testing.expect(a[0] > m[0] + 40);
    t.click(a[0], a[1]);
    try testing.expectEqual(@as(usize, 1), s.picked.?.item);
    try testing.expectEqual(@as(?usize, 1), s.picked.?.sub);
    t.settle(2);
    try testing.expect(!t.hasText("Archive") and !t.hasText("Save"));
}

test "a separator is no item: the item after it keeps its index" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = more(&t, &s);
    t.click(b[0], b[1]);
    t.settle(2);
    const d = try at(&t, "Delete");
    const m = try at(&t, "Move to");
    // The separator's room between the two rows: 40 and 9.
    try testing.expectApproxEqAbs(@as(f32, 49), d[1] - m[1], 1);
    t.click(d[0], d[1]);
    try testing.expectEqual(@as(usize, 3), s.picked.?.item);
}

test "Escape shuts a menu at once" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = more(&t, &s);
    t.click(b[0], b[1]);
    t.settle(2);
    t.key(.escape);
    try testing.expect(!s.more.open);
    t.frame();
    try testing.expect(!t.hasText("Save"));
    try testing.expectEqual(@as(f32, 0), s.more.grow.open.x);
}

test "a press on a dropdown lights it, and the light lets go as the panel opens" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const o = try at(&t, "Options");
    t.click(o[0], o[1]);
    t.advance(0.032);
    try testing.expect(s.options.light.level.x > 0.5);
    try testing.expect(s.options.light.opens);
    t.settle(2);
    try testing.expect(s.options.light.level.x < 0.01);
}

test "a dropdown's label comes back letter by letter after a pick, but at once after Escape" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const o = try at(&t, "Options");
    t.click(o[0], o[1]);
    t.settle(2);
    const r = try at(&t, "Rename");
    t.click(r[0], r[1]);
    try testing.expectEqual(@as(?usize, 0), s.chose);
    // While it spells itself back, the label is drawn a letter at a time,
    // and letters blurred alike share a box: each blurred box is a layer
    // the CPU blurs on its own, so one per letter would cost a frame.
    var spelled = false;
    var most: usize = 0;
    var n: usize = 0;
    while (n < 60) : (n += 1) {
        t.advance(0.016);
        if (s.options.spelled != null and t.hasText("O")) spelled = true;
        var blurred: usize = 0;
        for (t.ctx.nodes.items) |node| {
            if (node.style.blur > 0) blurred += 1;
        }
        most = @max(most, blurred);
    }
    try testing.expect(spelled);
    try testing.expect(most <= 5);
    t.settle(2);
    try testing.expect(t.hasText("Options"));
    // Escape: the panel goes at once and the label is there whole.
    t.click(o[0], o[1]);
    t.settle(2);
    t.key(.escape);
    t.frame();
    try testing.expect(s.options.spelled == null and t.hasText("Options"));
    try testing.expect(!t.hasText("Rename"));
}

test "a select shut by Escape is gone at once, and a frame built twice steps it once" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const b = try at(&t, "Choose a speed");
    t.click(b[0], b[1]);
    t.settle(2);
    try testing.expect(t.hasText("Express"));
    t.key(.escape);
    t.frame();
    try testing.expect(!s.select.open and !t.hasText("Express"));
    // The popup's own guard: a second pass of the same frame steps nothing.
    var p: liquid.PopupState = .{};
    try testing.expect(p.dt(&t.ctx) > 0 or t.ctx.dt == 0);
    try testing.expectEqual(@as(f32, 0), p.dt(&t.ctx));
}
