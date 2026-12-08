//! Blocks of cells chosen in a retained island's table, against
//! `ui.table` with `cells` and a selection (`tests_table_cells.zig`): the
//! same instances, frame for frame, and the same cells chosen.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;
const Key = @import("context.zig").Key;

const count = 200;
const Item = struct { id: u32 };
var items_all: [count]Item = undefined;

const Sheet = struct {
    isl: ui.Island,
    retain: bool,
    frozen: usize = 0,
    kept: ui.island.TableState = .{},
    built: ui.TableState = .{},
    sel: *ui.Selection,
    scroller: u64 = 0,
    cols: [7]ui.TableColumn = undefined,

    fn columns(s: *Sheet) []const ui.TableColumn {
        const titles = [_][]const u8{ "#", "A", "B", "C", "D", "E", "F" };
        for (&s.cols, titles, 0..) |*col, title, i| col.* = .{ .title = title, .width = if (i == 0) 48 else 110, .row_header = i == 0 };
        return &s.cols;
    }

    fn view(s: *Sheet, c: *Context) void {
        if (s.retain) return ui.retained(c, &s.isl, .{ .width = .fill, .height = .fill }, s, island);
        s.built.selection = s.sel;
        s.built.key = ui.SelectionKey.of(@as(*const Sheet, s), struct {
            fn f(_: *const Sheet, row: usize) u64 {
                return items_all[row].id;
            }
        }.f);
        var t = ui.table(c, &s.built, s.columns(), count, .{ .cells = true, .frozen = s.frozen });
        s.scroller = t.side.id;
        while (t.next()) |row| while (t.cell()) |col| content(c, items_all[row], col);
        _ = t.end();
    }

    fn island(s: *Sheet, c: *Context, isl: *ui.Island) void {
        const box = ui.island.table(c, isl, Item, &s.kept, s.columns(), .{ .cells = true, .frozen = s.frozen }, s, items, key, cell);
        s.scroller = c.node(box).id;
    }

    fn items(_: *Sheet) []const Item {
        return &items_all;
    }

    fn key(_: *Sheet, it: Item) u64 {
        return it.id;
    }

    fn cell(_: *Sheet, c: *Context, _: *ui.Island, it: Item, col: usize) void {
        content(c, it, col);
    }

    fn content(c: *Context, it: Item, col: usize) void {
        ui.text(c, c.print("r{d}c{d}", .{ it.id, col }), .{});
    }
};

const Pair = struct {
    kept: Sheet,
    built: Sheet,
    sel: ui.Selection,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair, frozen: usize) !void {
        const gpa = std.testing.allocator;
        for (&items_all, 0..) |*it, i| it.* = .{ .id = @intCast(i) };
        p.sel = .init(gpa);
        p.kept = .{ .isl = .init(gpa), .retain = true, .frozen = frozen, .sel = &p.sel };
        p.built = .{ .isl = .init(gpa), .retain = false, .frozen = frozen, .sel = &p.sel };
        try p.a.init(gpa, .init(&p.kept, Sheet.view), .{ .width = 480, .height = 400 });
        try p.b.init(gpa, .init(&p.built, Sheet.view), .{ .width = 480, .height = 400 });
        try p.frame();
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
        p.kept.kept.deinit();
        p.sel.deinit();
    }

    /// The same instances, and the same cells chosen.
    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        const rows = &p.kept.kept.rows;
        try std.testing.expectEqual(p.sel.count(), rows.count());
        var it = p.sel.iterator();
        while (it.next()) |k| try std.testing.expect(rows.has(k.*));
        try std.testing.expectEqual(p.built.built.cols, p.kept.kept.cols.peek());
        const want: ?u64 = if (p.built.built.selected) |i| items_all[i].id else null;
        try std.testing.expectEqual(want, p.kept.kept.selected.peek());
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try p.same();
    }

    fn at(p: *Pair, row: usize, col: usize) [2]f32 {
        var buf: [16]u8 = undefined;
        const r = p.b.findText(std.fmt.bufPrint(&buf, "r{d}c{d}", .{ row, col }) catch unreachable).?;
        return .{ r.x + 2, r.y + r.h / 2 };
    }

    /// A click with Shift or Cmd (Ctrl off macOS) held.
    fn click(p: *Pair, to: [2]f32, shift: bool, adding: bool) !void {
        for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
            t.ctx.input.shift = shift;
            t.ctx.input.cmd = adding;
            t.ctx.input.ctrl = adding;
            t.click(to[0], to[1]);
            t.ctx.input.shift = false;
            t.ctx.input.cmd = false;
            t.ctx.input.ctrl = false;
        }
        try p.same();
    }

    fn key(p: *Pair, k: Key, shift: bool) !void {
        for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
            t.ctx.input.shift = shift;
            t.key(k);
            t.ctx.input.shift = false;
        }
        try p.same();
    }

    /// A press at `from`, moved to each of `path` a frame at a time, held
    /// there `hold` frames, and let go.
    fn drag(p: *Pair, from: [2]f32, path: []const [2]f32, hold: usize) !void {
        for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
            t.moveTo(from[0], from[1]);
            t.ctx.pointerDown();
            t.frame();
        }
        try p.same();
        for (path) |to| {
            p.a.ctx.input.mouse = .{ .x = to[0], .y = to[1] };
            p.b.ctx.input.mouse = .{ .x = to[0], .y = to[1] };
            try p.frame();
        }
        for (0..hold) |_| try p.frame();
        for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
            t.ctx.pointerUp();
            t.frame();
        }
        try p.same();
    }
};

test "an island's table chooses cells as ui.table: clicks, Shift, Cmd, the keys" {
    var p: Pair = undefined;
    try p.init(0);
    defer p.deinit();
    try p.click(p.at(2, 1), false, false);
    try std.testing.expectEqual(@as(?[2]usize, .{ 1, 1 }), p.kept.kept.cols.peek());
    try p.click(p.at(4, 2), true, false);
    try std.testing.expectEqual(@as(?[2]usize, .{ 1, 2 }), p.kept.kept.cols.peek());
    try std.testing.expectEqual(@as(usize, 3), p.kept.kept.rows.count());
    try p.click(p.at(7, 3), false, true);
    try std.testing.expectEqual(@as(usize, 4), p.kept.kept.rows.count());
    for (0..4) |_| try p.frame();
    // Left and Right move the column, Shift extends; Up and Down one cell.
    try p.key(.right, false);
    try p.key(.right, true);
    try p.key(.right, true);
    try std.testing.expectEqual(@as(?[2]usize, .{ 3, 5 }), p.kept.kept.cols.peek());
    // A plain Down: one row, and one column, the last.
    try p.key(.down, false);
    try std.testing.expectEqual(@as(?[2]usize, .{ 5, 5 }), p.kept.kept.cols.peek());
    try p.key(.left, false);
    try p.key(.down, true);
    try p.key(.down, false);
    try std.testing.expectEqual(@as(usize, 1), p.kept.kept.rows.count());
    // Cmd+A: every row and column.
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| _ = t.shortcut(.{ .key = 'a', .cmd = true });
    try p.frame();
    try std.testing.expectEqual(@as(usize, count), p.kept.kept.rows.count());
    try std.testing.expectEqual(@as(?[2]usize, .{ 0, 6 }), p.kept.kept.cols.peek());
    // A row header's cell chooses its row, whole; its header, everything.
    try p.click(p.at(3, 0), false, false);
    try std.testing.expectEqual(@as(?[2]usize, .{ 0, 6 }), p.kept.kept.cols.peek());
    try std.testing.expectEqual(@as(usize, 1), p.kept.kept.rows.count());
    const corner = p.b.findText("#").?;
    try p.click(.{ corner.x + 2, corner.y + 2 }, false, false);
    try std.testing.expectEqual(@as(usize, count), p.kept.kept.rows.count());
    for (0..4) |_| try p.frame();
}

test "an island's table chooses cells by a drag, as ui.table, scrolling down" {
    var p: Pair = undefined;
    try p.init(0);
    defer p.deinit();
    const from = p.at(1, 1);
    const to = p.at(5, 3);
    try p.drag(from, &.{ .{ from[0] + 60, from[1] + 30 }, to }, 0);
    try std.testing.expectEqual(@as(?[2]usize, .{ 1, 3 }), p.kept.kept.cols.peek());
    try std.testing.expectEqual(@as(usize, 5), p.kept.kept.rows.count());
    // Past the bottom edge, the rows scroll by.
    try p.drag(p.at(2, 2), &.{ .{ to[0], 380 }, .{ to[0], 440 } }, 30);
    try std.testing.expect(p.kept.kept.rows.count() > 14);
    // From a row header, whole rows.
    try p.drag(p.at(20, 0), &.{p.at(23, 2)}, 0);
    try std.testing.expectEqual(@as(?[2]usize, .{ 0, 6 }), p.kept.kept.cols.peek());
    try std.testing.expectEqual(@as(usize, 4), p.kept.kept.rows.count());
}

test "an island's table chooses cells under frozen columns: Right reveals, a drag scrolls sideways" {
    var p: Pair = undefined;
    try p.init(2);
    defer p.deinit();
    try p.click(p.at(1, 2), false, false);
    // Right through the columns: each comes out from beyond the edge.
    for (0..4) |_| try p.key(.right, false);
    try p.frame();
    try std.testing.expectEqual(@as(?[2]usize, .{ 6, 6 }), p.kept.kept.cols.peek());
    try std.testing.expect((p.a.ctx.scroll.get(p.kept.scroller) orelse 0) > 0);
    for (0..4) |_| try p.key(.left, false);
    try p.frame();
    // A drag past the right edge scrolls toward the cells beyond.
    try p.a.ctx.scroll.put(p.a.ctx.gpa, p.kept.scroller, 0);
    try p.b.ctx.scroll.put(p.b.ctx.gpa, p.built.scroller, 0);
    try p.frame();
    const from = p.at(2, 2);
    try p.drag(from, &.{ .{ 300, from[1] }, .{ 478, from[1] } }, 20);
    try std.testing.expect((p.a.ctx.scroll.get(p.kept.scroller) orelse 0) > 0);
    try p.frame();
}
