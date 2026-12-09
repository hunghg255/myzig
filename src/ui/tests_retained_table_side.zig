//! A table in a retained island scrolling sideways, its first columns
//! frozen, against `ui.table` (`tests_table_frozen.zig`): the same
//! instances, frame for frame.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;

const titles = [_][]const u8{ "#", "Name", "A", "B", "C", "D", "E", "F" };
const count = 60;
const Item = struct { id: u32 };

var items_all: [count]Item = undefined;

const App = struct {
    isl: ui.Island,
    retain: bool,
    frozen: usize = 2,
    sideways: bool = false,
    rtl: bool = false,
    /// Columns sharing the room (width 0) rather than 160 points.
    sharing: bool = false,
    widths: ?[]f32 = null,
    kept: ui.island.TableState = .{},
    built: ui.TableState = .{},
    /// The box scrolling sideways.
    scroller: u64 = 0,
    cols: [titles.len]ui.TableColumn = undefined,
    /// The cell whose menu was built last.
    menu_cell: ?[2]usize = null,
    /// Pixels a point.
    scale: f32 = 2,

    fn menu(ctx: *anyopaque, m: *ui.MenuPanel, row: usize, col: usize) void {
        const s: *App = @ptrCast(@alignCast(ctx));
        s.menu_cell = .{ row, col };
        _ = m.item(m.c.print("Copy r{d}c{d}", .{ row, col }), .{});
        _ = m.item("Delete row", .{});
    }

    /// The island's menu is for an item's key: here its place.
    fn keyMenu(ctx: *anyopaque, m: *ui.MenuPanel, k: u64, col: usize) void {
        menu(ctx, m, @intCast(k), col);
    }

    fn columns(s: *App) []const ui.TableColumn {
        for (&s.cols, titles, 0..) |*col, title, i| col.* = .{
            .title = title,
            .width = if (i == 0) 40 else if (s.sharing and i % 2 == 0) 0 else 160,
            .min_width = 60,
        };
        return &s.cols;
    }

    fn view(s: *App, c: *Context) void {
        ui.direction.set(c, if (s.rtl) .rtl else .ltr);
        if (s.retain) return ui.retained(c, &s.isl, .{ .width = .fill, .height = .fill }, s, island);
        var t = ui.table(c, &s.built, s.columns(), count, .{ .frozen = s.frozen, .sideways = s.sideways, .column_widths = s.widths, .cell_menu = .{ .ctx = s, .build = menu } });
        s.scroller = t.side.id;
        while (t.next()) |row| while (t.cell()) |col| content(c, items_all[row], col);
        _ = t.end();
    }

    fn island(s: *App, c: *Context, isl: *ui.Island) void {
        const box = ui.island.table(c, isl, Item, &s.kept, s.columns(), .{ .frozen = s.frozen, .sideways = s.sideways, .column_widths = s.widths, .cell_menu = .{ .ctx = s, .build = keyMenu } }, s, items, key, cell);
        s.scroller = c.node(box).id;
    }

    fn items(_: *App) []const Item {
        return &items_all;
    }

    fn key(_: *App, it: Item) u64 {
        return it.id;
    }

    fn cell(_: *App, c: *Context, _: *ui.Island, it: Item, col: usize) void {
        content(c, it, col);
    }

    fn content(c: *Context, it: Item, col: usize) void {
        ui.text(c, c.print("r{d}c{d}", .{ it.id, col }), .{});
    }
};

const Pair = struct {
    kept: App,
    built: App,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair, app: App) !void {
        const gpa = std.testing.allocator;
        for (&items_all, 0..) |*it, i| it.* = .{ .id = @intCast(i) };
        p.kept = app;
        p.kept.isl = .init(gpa);
        p.kept.retain = true;
        p.built = app;
        p.built.isl = .init(gpa);
        p.built.retain = false;
        try p.a.init(gpa, .init(&p.kept, App.view), .{ .width = 500, .height = 300, .scale = app.scale });
        try p.b.init(gpa, .init(&p.built, App.view), .{ .width = 500, .height = 300, .scale = app.scale });
        try p.frame();
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
        p.kept.kept.deinit();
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

    /// Scrolls both sideways to `x`.
    fn sideTo(p: *Pair, x: f32) !void {
        try p.a.ctx.scroll.put(p.a.ctx.gpa, p.kept.scroller, x);
        try p.b.ctx.scroll.put(p.b.ctx.gpa, p.built.scroller, x);
        try p.frame();
    }

    /// The same places and hits, both ways; whether the island's boxes
    /// moved rather than being arranged again (`layout_scroll.zig`).
    fn moved(p: *Pair) !bool {
        const x = p.a.ctx.hits.items;
        const y = p.b.ctx.hits.items;
        try std.testing.expectEqual(y.len, x.len);
        for (x, y) |h, k| try std.testing.expectEqual(k.rect, h.rect);
        // The island's places, where its boxes are.
        const c = &p.a.ctx;
        const isl = &p.kept.isl;
        const nodes = c.nodes.items;
        var n: usize = 0;
        for (isl.base..isl.base + isl.len) |i| {
            if (nodes[i].id == 0 or out(nodes, @intCast(i))) continue;
            try std.testing.expectEqual(nodes[i].rect, c.rects.get(nodes[i].id).?);
            n += 1;
        }
        try std.testing.expect(n > 100);
        return p.a.ctx.island.shifted and !p.a.ctx.island.placed;
    }

    /// Whether a box `i` is in is left out of view: `i` was not laid out.
    fn out(nodes: []const ui.Node, i: u32) bool {
        var a = nodes[i].parent;
        while (a != @import("node.zig").none) : (a = nodes[a].parent) if (nodes[a].culled) return true;
        return false;
    }

    fn resize(p: *Pair, w: f32, h: f32) !void {
        p.a.resize(w, h);
        p.b.resize(w, h);
        try p.same();
    }

    fn left(p: *Pair, text: []const u8) !f32 {
        const x = (p.b.findText(text) orelse return error.NotFound).x;
        try std.testing.expectEqual(x, (p.a.findText(text) orelse return error.NotFound).x);
        return x;
    }
};

test "an island's table keeps frozen columns as the others scroll, as ui.table" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true });
    defer p.deinit();
    try p.frame();
    const name = try p.left("r0c1");
    const other = try p.left("r0c2");
    try p.sideTo(120);
    try std.testing.expectEqual(name, try p.left("r0c1"));
    try std.testing.expectApproxEqAbs(other - 120, try p.left("r0c2"), 0.5);
    try p.sideTo(400);
    try p.sideTo(5000);
    try p.frame();
    // Rows that come in, scrolled down, are placed as those made.
    for (0..4) |_| {
        p.a.wheel(250, 150, -200);
        p.b.wheel(250, 150, -200);
        try p.frame();
    }
    try p.sideTo(0);
    try p.frame();
}

test "an island's table: frozen columns too wide for it scroll with the others" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true });
    defer p.deinit();
    try p.sideTo(100);
    try p.resize(230, 200);
    try p.frame();
    try p.sideTo(50);
    try p.resize(500, 300);
    try p.frame();
    try p.sideTo(300);
}

test "an island's table scrolling sideways without frozen columns, columns sharing the room" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true, .frozen = 0, .sideways = true, .sharing = true });
    defer p.deinit();
    try p.sideTo(200);
    try p.resize(900, 300);
    try p.frame();
    try p.resize(3000, 300);
    try p.frame();
}

test "an island's table: frozen columns right to left" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true, .rtl = true, .frozen = 3 });
    defer p.deinit();
    try p.sideTo(150);
    try p.frame();
}

test "an island's table: a grip resizes a frozen column, and what scrolls moves over" {
    var wa = [_]f32{ 40, 160, 160, 160, 160, 160, 160, 160 };
    var wb = wa;
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true });
    defer p.deinit();
    p.kept.widths = &wa;
    p.built.widths = &wb;
    p.kept.isl.drop();
    try p.frame();
    try p.frame();
    try p.sideTo(100);
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
        t.ctx.access.enabled = true;
        t.frame();
        var tree: @import("access_tree.zig").Tree = .init(std.testing.allocator);
        defer tree.deinit();
        tree.build(&t.ctx);
        t.ctx.focus = (tree.byName(.splitter, "Resize Name") orelse return error.NoGrip).id;
        t.ctx.access.enabled = false;
        t.frame();
    }
    try p.frame();
    for (0..3) |_| {
        p.a.key(.right);
        p.b.key(.right);
        try p.same();
    }
    try std.testing.expectEqual(@as(f32, 190), wa[1]);
    try std.testing.expectEqual(wb[1], wa[1]);
    try p.frame();
}

test "an island's table opens a cell's menu as ui.table, the frozen cell over a scrolled one" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true });
    defer p.deinit();
    try p.sideTo(400);
    const at = p.b.findText("r1c1").?;
    p.a.rightClick(at.x + 2, at.y + 2);
    p.b.rightClick(at.x + 2, at.y + 2);
    try p.same();
    try p.frame();
    try std.testing.expectEqual([2]usize{ 1, 1 }, p.kept.menu_cell.?);
    try std.testing.expectEqual(p.built.menu_cell.?, p.kept.menu_cell.?);
    try std.testing.expect(p.a.hasText("Copy r1c1"));
    p.a.key(.escape);
    p.b.key(.escape);
    try p.same();
    try p.frame();
    try std.testing.expect(!p.a.hasText("Copy r1c1"));
    // Past the frozen columns: the scrolled cell's.
    const other = p.b.findText("r3c5").?;
    p.a.rightClick(other.x + 2, other.y + 2);
    p.b.rightClick(other.x + 2, other.y + 2);
    try p.frame();
    try std.testing.expectEqual([2]usize{ 3, 5 }, p.kept.menu_cell.?);
    try std.testing.expectEqual(p.built.menu_cell.?, p.kept.menu_cell.?);
}

test "an island's table scrolled sideways moves its boxes without arranging them, as ui.table" {
    var p: Pair = undefined;
    try p.init(.{ .isl = undefined, .retain = true });
    defer p.deinit();
    try p.frame();
    // A trackpad's steps, then back past the frozen columns' edge.
    var x: f32 = 0;
    for (0..12) |_| {
        x += 37;
        try p.sideTo(x);
        try std.testing.expect(try p.moved());
    }
    // Their cells and lines painted from last frame's (`island_replay.zig`).
    try std.testing.expect(p.kept.isl.paint.again.replayed > 11 * 100);
    while (x > 0) {
        x = @max(0, x - 90);
        try p.sideTo(x);
        try std.testing.expect(try p.moved());
    }
    // Off the grid: arranged again, and moved again once on it.
    try p.sideTo(100.03);
    try std.testing.expect(!try p.moved());
    try p.sideTo(300);
    try p.sideTo(340);
    try std.testing.expect(try p.moved());
    // Its boxes' places moved: a click finds the cell under it.
    const other = p.b.findText("r2c5").?;
    p.a.rightClick(other.x + 2, other.y + 2);
    p.b.rightClick(other.x + 2, other.y + 2);
    try p.frame();
    try std.testing.expectEqual([2]usize{ 2, 5 }, p.built.menu_cell.?);
    try std.testing.expectEqual(p.built.menu_cell.?, p.kept.menu_cell.?);
    p.a.key(.escape);
    p.b.key(.escape);
    try p.frame();
    // Down, as a touchpad scrolls (at once), then sideways again.
    p.a.scroll(250, 150, -200);
    p.b.scroll(250, 150, -200);
    try p.frame();
    try p.sideTo(500);
    try std.testing.expect(try p.moved());
}

test "an island's table scrolled sideways places its lines as ui.table paints them, between pixels too" {
    for ([_]f32{ 2, 1 }) |scale| {
        var p: Pair = undefined;
        try p.init(.{ .isl = undefined, .retain = true, .scale = scale });
        defer p.deinit();
        try p.frame();
        // Steps that land a glyph between pixels otherwise (another
        // picture of it), and whole pixels; lines cut at the right.
        var x: f32 = 0;
        for ([_]f32{ 0.25, 0.25, 0.5, 0.0625, 1, 13.5, 0.75, 40, 0.125, 3 }) |d| {
            x += d;
            try p.sideTo(x);
            try std.testing.expect(try p.moved());
        }
        while (x > 0) {
            x = @max(0, x - 7.75);
            try p.sideTo(x);
        }
    }
}
