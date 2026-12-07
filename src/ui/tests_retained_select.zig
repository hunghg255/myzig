//! A select in a retained island (`ui.island.select`) against
//! `ui.select` built each frame: the same instances, frame for frame, as
//! it opens, its popup fades in, the keys and the pointer choose, it
//! closes with Escape or a press outside, and its app sets it.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Key = @import("context.zig").Key;

const plans = [_][]const u8{ "Free", "Pro", "Team" };

const Form = struct {
    isl: ui.Island,
    retain: bool,
    plan: signals.Signal(usize) = .init(0),
    size: signals.Signal(usize) = .init(9),
    plan_state: ui.SelectState = .{},
    size_state: ui.SelectState = .{},
    changes: u32 = 0,

    fn view(s: *Form, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .gap = 8, .direction = .column }, s, island);
        } else {
            ui.column(c, .{ .gap = 8 });
            defer ui.end(c);
            var plan = s.plan.peek();
            if (ui.select(c, &plan, &plans, &s.plan_state, .{ .label = "Plan" }).changed) s.plan.set(plan);
            var size = s.size.peek();
            if (ui.select(c, &size, &plans, &s.size_state, .{ .placeholder = "Size", .width = .{ .px = 140 } }).changed) s.size.set(size);
        }
        if (ui.button(c, "Upgrade", .{}).clicked) {
            s.plan.set(2);
            s.size.set(0);
        }
    }

    fn island(s: *Form, c: *Context, isl: *ui.Island) void {
        _ = ui.island.select(c, isl, &s.plan, &plans, &s.plan_state, .{ .label = "Plan" });
        _ = ui.island.select(c, isl, &s.size, &plans, &s.size_state, .{ .placeholder = "Size", .width = .{ .px = 140 } });
    }
};

const Pair = struct {
    kept: Form,
    built: Form,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Form.view), .{ .width = 400, .height = 360 });
        try p.b.init(gpa, .init(&p.built, Form.view), .{ .width = 400, .height = 360 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.built.plan.peek(), p.kept.plan.peek());
        try std.testing.expectEqual(p.built.size.peek(), p.kept.size.peek());
        try std.testing.expectEqual(p.built.plan_state.isOpen(), p.kept.plan_state.isOpen());
        try std.testing.expectEqual(p.built.size_state.isOpen(), p.kept.size_state.isOpen());
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
    }

    fn clickAt(p: *Pair, x: f32, y: f32) !void {
        p.a.click(x, y);
        p.b.click(x, y);
        try p.same();
    }

    fn click(p: *Pair, text: []const u8) !void {
        const r = p.b.findText(text).?;
        try p.clickAt(r.x + r.w / 2, r.y + r.h / 2);
    }

    fn key(p: *Pair, k: Key) !void {
        p.a.key(k);
        p.b.key(k);
        try p.same();
    }

    fn settle(p: *Pair) !void {
        for (0..40) |_| {
            p.a.advance(1.0 / 60.0);
            p.b.advance(1.0 / 60.0);
            try p.same();
        }
    }
};

test "a retained select opens, chooses and closes as an immediate one" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    try p.same();
    // Clicked, its popup fades in below it.
    try p.click("Free");
    try std.testing.expect(p.kept.plan_state.isOpen());
    try p.settle();
    // The arrows move among the options; Enter chooses.
    try p.key(.down);
    try p.key(.enter);
    try std.testing.expectEqual(@as(usize, 1), p.kept.plan.peek());
    try p.settle();
    // Opened by the keys, closed with Escape: nothing chosen.
    try p.key(.down);
    try p.settle();
    try p.key(.escape);
    try std.testing.expect(!p.kept.plan_state.isOpen());
    try p.settle();
    // The other one, its placeholder shown: an option clicked.
    try p.click("Size");
    try p.settle();
    try p.click("Team");
    try std.testing.expectEqual(@as(usize, 2), p.kept.size.peek());
    try p.settle();
    // Opened, then a press outside closes it.
    try p.click("Pro");
    try p.settle();
    try p.clickAt(380, 340);
    try std.testing.expect(!p.kept.plan_state.isOpen());
    try p.settle();
    // Its app sets it.
    try p.click("Upgrade");
    try std.testing.expectEqual(@as(usize, 2), p.kept.plan.peek());
    try std.testing.expectEqual(@as(usize, 0), p.kept.size.peek());
    try p.settle();
    // Open while Tab takes the focus away.
    try p.click("Team");
    try p.settle();
    try p.key(.tab);
    try p.settle();
}
