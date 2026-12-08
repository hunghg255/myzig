//! `ui.memo` (`memo.zig`): parts of an immediate view kept while their
//! deps are the same show what they would built every frame; only the
//! parts whose deps changed, or whose widgets answer, run again.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;

const count = 200;

const Rows = struct {
    memo: bool,
    hovered: usize = 4,
    label: usize = 0,
    clicks: [count]u32 = @splat(0),
    runs: usize = 0,
    /// Every row grows from 18 points to 24 when true.
    tall: bool = false,
    /// Odd rows are not shown when true.
    hide_odd: bool = false,

    const Row = struct {
        s: *Rows,
        i: usize,

        fn view(r: Row, c: *Context) void {
            const s = r.s;
            s.runs += 1;
            ui.row(c, .{ .width = .fill, .height = .{ .px = if (s.tall) 24 else 18 }, .gap = 6, .align_items = .center, .background = if (r.i == s.hovered) ui.Color.hex(0xe8f0fe) else null });
            defer ui.end(c);
            ui.textf(c, .{ .size = 11 }, "Row {d}", .{r.i});
            if (r.i % 50 == 3) {
                if (ui.button(c, "Add", .{ .size = 10 }).clicked) s.clicks[r.i] += 1;
                ui.textf(c, .{ .size = 11 }, "{d}", .{s.clicks[r.i]});
            }
        }
    };

    fn view(s: *Rows, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        ui.textf(c, .{ .size = 13 }, "Label {d}", .{s.label});
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true, .direction = .column }, null);
        defer c.end();
        for (0..count) |i| {
            if (s.hide_odd and i % 2 == 1) continue;
            const r: Row = .{ .s = s, .i = i };
            c.keyed(@as(u64, i));
            if (s.memo) {
                ui.memo(c, .{ .width = .fill, .direction = .column }, .{ i == s.hovered, s.clicks[i], s.tall }, r, Row.view);
            } else {
                _ = c.open(.{ .width = .fill, .direction = .column }, null);
                defer c.end();
                r.view(c);
            }
        }
    }
};

const Pair = struct {
    kept: Rows = .{ .memo = true },
    built: Rows = .{ .memo = false },
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        p.* = .{};
        try p.a.init(std.testing.allocator, .init(&p.kept, Rows.view), .{ .width = 300, .height = 400 });
        try p.b.init(std.testing.allocator, .init(&p.built, Rows.view), .{ .width = 300, .height = 400 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try p.same();
    }
};

test "kept rows show what rows built every frame show, and only changed rows run" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    for (0..3) |_| try p.frame();
    p.kept.runs = 0;
    try p.frame();
    try std.testing.expectEqual(0, p.kept.runs);
    // The hover moves: the row left and the row entered run.
    for ([_]usize{ 5, 6, 40, 4 }) |h| {
        p.kept.hovered = h;
        p.built.hovered = h;
        p.kept.runs = 0;
        try p.frame();
        try std.testing.expectEqual(2, p.kept.runs);
        // They show the same again: they are built to keep, then kept.
        p.kept.runs = 0;
        try p.frame();
        try std.testing.expectEqual(2, p.kept.runs);
        p.kept.runs = 0;
        try p.frame();
        try std.testing.expectEqual(0, p.kept.runs);
    }
    // What is outside the parts changes: they are kept.
    p.kept.label = 7;
    p.built.label = 7;
    p.kept.runs = 0;
    try p.frame();
    try std.testing.expectEqual(0, p.kept.runs);
    // Every row's deps change: every row runs, and is laid out anew.
    p.kept.tall = true;
    p.built.tall = true;
    p.kept.runs = 0;
    try p.frame();
    try std.testing.expectEqual(count, p.kept.runs);
    try p.frame();
}

test "kept rows hidden a few frames come back kept; hidden longer, they run again" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    for (0..3) |_| try p.frame();
    for (0..2) |_| {
        p.kept.hide_odd = !p.kept.hide_odd;
        p.built.hide_odd = p.kept.hide_odd;
        p.kept.runs = 0;
        try p.frame();
        try std.testing.expectEqual(0, p.kept.runs);
    }
    p.kept.hide_odd = true;
    p.built.hide_odd = true;
    for (0..10) |_| try p.frame();
    p.kept.hide_odd = false;
    p.built.hide_odd = false;
    p.kept.runs = 0;
    try p.frame();
    try std.testing.expectEqual(count / 2, p.kept.runs);
}

test "a kept part's button answers the pointer and clicks" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    for (0..2) |_| try p.frame();
    const r = p.a.findText("Add").?;
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| t.moveTo(r.x + r.w / 2, r.y + r.h / 2);
    try p.same();
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| t.click(r.x + r.w / 2, r.y + r.h / 2);
    try p.same();
    try std.testing.expectEqual(1, p.kept.clicks[3]);
    try std.testing.expectEqual(1, p.built.clicks[3]);
    // The pointer leaves: the button is drawn at rest again.
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| t.moveTo(290, 390);
    try p.same();
    try p.frame();
    try p.frame();
}

test "kept parts with Tab: the focus reaches their buttons in order" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    for (0..2) |_| try p.frame();
    for (0..3) |_| {
        p.a.key(.tab);
        p.b.key(.tab);
        try p.same();
        try std.testing.expectEqual(p.b.ctx.focus, p.a.ctx.focus);
        try std.testing.expect(p.a.ctx.focus != 0);
    }
}

test "deps hash by value: floats, optionals, slices by address" {
    const S = struct { a: f32, b: ?u8, c: []const u8 };
    const x: S = .{ .a = 1.5, .b = null, .c = "abc" };
    var y = x;
    const h = @import("memo.zig").hashOf;
    try std.testing.expectEqual(h(x), h(y));
    y.a = 2;
    try std.testing.expect(h(x) != h(y));
    y = x;
    y.b = 0;
    try std.testing.expect(h(x) != h(y));
}
