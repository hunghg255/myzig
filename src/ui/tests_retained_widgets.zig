//! Widgets in a retained island (`retained_widgets.zig`) against their
//! immediate twins: the same instances, frame for frame, through hover,
//! presses, clicks, the focus and the keys.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;

const Buttons = struct {
    isl: ui.Island,
    retain: bool,
    clicks: [3]signals.Signal(u32) = @splat(.init(0)),

    const titles = [_][]const u8{ "Save", "Cancel", "Delete" };
    const variants = [_]@import("widgets.zig").ButtonVariant{ .primary, .secondary, .danger };

    fn view(s: *Buttons, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .gap = 8, .direction = .row }, s, island);
        } else {
            ui.row(c, .{ .gap = 8 });
            defer ui.end(c);
            for (titles, variants, 0..) |t, v, k| if (ui.button(c, t, .{ .variant = v }).clicked) {
                s.clicks[k].set(s.clicks[k].peek() + 1);
            };
            _ = ui.button(c, "Off", .{ .disabled = true });
        }
        // After the island: its buttons come before this one with Tab.
        _ = ui.button(c, "After", .{});
    }

    fn island(s: *Buttons, c: *Context, isl: *ui.Island) void {
        inline for (0..3) |k| _ = ui.island.button(c, isl, titles[k], .{ .variant = variants[k] }, s, struct {
            fn f(x: *Buttons) void {
                x.clicks[k].set(x.clicks[k].peek() + 1);
            }
        }.f);
        _ = ui.island.button(c, isl, "Off", .{ .disabled = true }, s, struct {
            fn f(_: *Buttons) void {}
        }.f);
    }
};

const Pair = struct {
    kept: Buttons,
    built: Buttons,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Buttons.view), .{ .width = 400, .height = 200 });
        try p.b.init(gpa, .init(&p.built, Buttons.view), .{ .width = 400, .height = 200 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.a.instances.items.len, p.b.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        for (0..3) |k| try std.testing.expectEqual(p.built.clicks[k].peek(), p.kept.clicks[k].peek());
        try std.testing.expectEqual(p.b.ctx.focus, p.a.ctx.focus);
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try p.same();
    }
};

fn middle(t: *ui.Tester, s: []const u8) [2]f32 {
    const r = t.findText(s).?;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

test "an island's buttons look and answer as immediate buttons, frame for frame" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    // Hover: the look eases in over frames.
    const save = middle(&p.b, "Save");
    p.a.moveTo(save[0], save[1]);
    p.b.moveTo(save[0], save[1]);
    try p.same();
    for (0..12) |_| try p.frame();
    // Over another: the first eases out as the second eases in.
    const cancel = middle(&p.b, "Cancel");
    p.a.moveTo(cancel[0], cancel[1]);
    p.b.moveTo(cancel[0], cancel[1]);
    try p.same();
    for (0..12) |_| try p.frame();
    // Clicks, pressed and released.
    p.a.click(save[0], save[1]);
    p.b.click(save[0], save[1]);
    try p.same();
    try std.testing.expectEqual(@as(u32, 1), p.kept.clicks[0].peek());
    for (0..12) |_| try p.frame();
    // A disabled button takes no click.
    const off = middle(&p.b, "Off");
    p.a.click(off[0], off[1]);
    p.b.click(off[0], off[1]);
    try p.same();
    // Away, a while: answered again later, a button eases from rest.
    p.a.moveTo(390, 190);
    p.b.moveTo(390, 190);
    for (0..200) |_| try p.frame();
    p.a.moveTo(cancel[0], cancel[1]);
    p.b.moveTo(cancel[0], cancel[1]);
    try p.same();
    try p.frame();
}

test "an island's buttons take the focus in the tree's order, and Enter clicks them" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    for (0..5) |_| {
        p.a.key(.tab);
        p.b.key(.tab);
        try p.same();
        try p.frame();
        p.a.key(.enter);
        p.b.key(.enter);
        try p.same();
        for (0..4) |_| try p.frame();
    }
    // Save, Cancel and Delete each clicked once; then "After"; then Save.
    try std.testing.expectEqual(@as(u32, 2), p.kept.clicks[0].peek());
    try std.testing.expectEqual(@as(u32, 1), p.kept.clicks[2].peek());
}

test "an island's buttons are described to assistive technology" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.ctx.access.enabled = true;
    p.b.ctx.access.enabled = true;
    try p.frame();
    try p.frame();
    const da = &p.a.ctx.access.described;
    const db = &p.b.ctx.access.described;
    try std.testing.expectEqual(db.count(), da.count());
    var it = db.iterator();
    while (it.next()) |e| try std.testing.expectEqual(e.value_ptr.role, da.get(e.key_ptr.*).?.role);
}
