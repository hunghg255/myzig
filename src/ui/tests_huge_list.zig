//! Lists and tables of millions of rows scroll by the point to their very
//! end (`scroll_base.zig`), and a table of many columns builds those in
//! view (`table_columns.Sideways`).
const std = @import("std");
const testing = std.testing;
const ui = @import("ui.zig");

const two: [2]ui.TableColumn = @splat(.{ .title = "Column", .width = 120 });

const Built = struct {
    st: ui.TableState = .{},
    rows: usize,
    fn view(s: *Built, c: *ui.Context) void {
        var tb = ui.table(c, &s.st, &two, s.rows, .{});
        while (tb.next()) |r| while (tb.cell()) |k| ui.text(c, c.print("r{d}c{d}", .{ r, k }), .{});
        _ = tb.end();
    }
};

const Listed = struct {
    rows: usize,
    to: ?f64 = null,
    follow: bool = false,
    measured: ?*ui.MeasuredListState = null,
    fn view(s: *Listed, c: *ui.Context) void {
        if (s.measured) |m| {
            var l = ui.measuredList(c, m, .{ .count = s.rows, .estimate = 28, .height = .fill, .follow_end = s.follow });
            while (l.next()) |i| {
                _ = c.open(.{ .height = .{ .px = 28 } }, null);
                defer c.end();
                ui.text(c, c.print("r{d}c0", .{i}), .{});
            }
            return l.end();
        }
        var l = ui.list(c, .{ .count = s.rows, .row_height = 28, .scroll_to = s.to, .follow_end = s.follow });
        s.to = null;
        while (l.next()) |i| {
            _ = c.open(.{ .height = .{ .px = 28 } }, null);
            defer c.end();
            ui.text(c, c.print("r{d}c0", .{i}), .{});
        }
        l.end();
    }
};

fn rowY(t: *ui.Tester, row: usize) !f32 {
    var b: [40]u8 = undefined;
    const r = t.findText(try std.fmt.bufPrint(&b, "r{d}c0", .{row})) orelse return error.RowNotShown;
    return r.y;
}

/// At the end of `rows` rows: they are a row apart, and move by a point as
/// the wheel does, across the steps the room is counted in.
fn endMoves(t: *ui.Tester, rows: usize) !void {
    const last = try rowY(t, rows - 1);
    try testing.expectApproxEqAbs(@as(f32, 28), last - try rowY(t, rows - 2), 0.01);
    t.scroll(200, 200, 100);
    t.settle(30);
    var y = try rowY(t, rows - 10);
    for (0..5) |_| {
        t.scroll(200, 200, 1);
        t.settle(30);
        const to = try rowY(t, rows - 10);
        try testing.expectApproxEqAbs(@as(f32, 1), to - y, 0.01);
        y = to;
    }
    // Far up, through many rows' windows, each as far as the wheel went.
    for (0..40) |_| {
        const mid = rowInView(t, rows);
        const at = try rowY(t, mid);
        t.scroll(200, 200, 51);
        t.settle(30);
        try testing.expectApproxEqAbs(@as(f32, 51), try rowY(t, mid) - at, 0.01);
    }
}

fn rowInView(t: *ui.Tester, rows: usize) usize {
    var i = rows - 1;
    while (true) : (i -= 1) if (rowY(t, i)) |y| {
        if (y > 0 and y < 150) return i;
    } else |_| {};
}

test "a table's last of millions of rows scrolls by the point" {
    for ([_]usize{ 1_000_000, 100_000_000 }) |rows| {
        var s: Built = .{ .rows = rows };
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Built.view), .{ .width = 400, .height = 400 });
        defer t.deinit();
        s.st.reveal = rows - 1;
        t.frame();
        t.settle(30);
        try endMoves(&t, rows);
        // And the first is as it was.
        s.st.reveal = 0;
        t.frame();
        t.settle(30);
        try testing.expect(t.hasText("r0c0"));
        try testing.expectApproxEqAbs(@as(f32, 28), try rowY(&t, 1) - try rowY(&t, 0), 0.01);
    }
}

test "a list and a measured list of millions of rows follow their end by the point" {
    var m: ui.MeasuredListState = .{};
    defer m.deinit(testing.allocator);
    for ([_]?*ui.MeasuredListState{ null, &m }) |measured| {
        var s: Listed = .{ .rows = 1_000_000, .follow = true, .measured = measured };
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Listed.view), .{ .width = 400, .height = 400 });
        defer t.deinit();
        t.settle(30);
        const y = try rowY(&t, s.rows - 1);
        // Rows come: the last takes the place of the one before.
        for (0..5) |_| {
            s.rows += 1;
            t.frame();
            t.settle(30);
            try testing.expectApproxEqAbs(y, try rowY(&t, s.rows - 1), 0.01);
        }
        try endMoves(&t, s.rows);
    }
}

const wide: [300]ui.TableColumn = @splat(.{ .title = "Column", .width = 100 });

const Wide = struct {
    st: ui.TableState = .{},
    built: usize = 0,
    frozen: usize = 0,
    fn view(s: *Wide, c: *ui.Context) void {
        s.built = 0;
        var tb = ui.table(c, &s.st, &wide, 1, .{ .cells = true, .sideways = true, .frozen = s.frozen });
        while (tb.next()) |r| while (tb.cell()) |k| {
            s.built += 1;
            ui.text(c, c.print("r{d}c{d}", .{ r, k }), .{});
        };
        _ = tb.end();
    }
};

test "a wide table builds the columns in view, at their places" {
    for ([_]usize{ 0, 2 }) |frozen| {
        var s: Wide = .{ .frozen = frozen };
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Wide.view), .{ .width = 600, .height = 200 });
        defer t.deinit();
        t.frame();
        try testing.expect(s.built <= 12);
        const x0 = t.findText("r0c0").?.x;
        t.click(x0 + 2, t.findText("r0c0").?.y + 4);
        // The cursor goes along every column, each shown where it lies.
        for (1..wide.len) |k| {
            t.key(.right);
            t.settle(10);
            var b: [16]u8 = undefined;
            const r = t.findText(try std.fmt.bufPrint(&b, "r0c{d}", .{k})) orelse return error.ColumnNotShown;
            try testing.expect(r.x >= 0 and r.x + r.w <= 600);
            const before = try std.fmt.bufPrint(&b, "r0c{d}", .{k - 1});
            if (k > frozen + 1) try testing.expectApproxEqAbs(@as(f32, 100), r.x - t.findText(before).?.x, 0.01);
            try testing.expect(s.built <= 13);
        }
        if (frozen > 0) try testing.expectApproxEqAbs(x0, t.findText("r0c0").?.x, 0.01) else try testing.expect(!t.hasText("r0c0"));
        // A window made wider shows the columns it has room for,
        // in the same frame.
        t.resize(1200, 200);
        try testing.expect(t.hasText("r0c289"));
    }
}

/// A million rows in an island, and the same table built each frame.
const Kept = struct {
    isl: ui.Island,
    st: ui.island.TableState = .{},
    rows: []const u32,

    fn view(s: *Kept, c: *ui.Context) void {
        ui.retained(c, &s.isl, .{ .width = .fill, .height = .fill }, s, island);
    }
    fn island(s: *Kept, c: *ui.Context, isl: *ui.Island) void {
        _ = ui.island.table(c, isl, u32, &s.st, &two, .{}, s, items, key, cell);
    }
    fn items(s: *Kept) []const u32 {
        return s.rows;
    }
    fn key(_: *Kept, r: u32) u64 {
        return r;
    }
    fn cell(_: *Kept, c: *ui.Context, _: *ui.Island, r: u32, k: usize) void {
        ui.text(c, c.print("r{d}c{d}", .{ r, k }), .{});
    }
};

test "an island's table of a million rows scrolls by the point" {
    const gpa = testing.allocator;
    const rows = try gpa.alloc(u32, 1_000_000);
    defer gpa.free(rows);
    for (rows, 0..) |*r, i| r.* = @intCast(i);
    var a: Kept = .{ .isl = .init(gpa), .rows = rows };
    defer a.isl.deinit();
    defer a.st.deinit();
    var b: Built = .{ .rows = rows.len };
    var ta: ui.Tester = undefined;
    try ta.init(gpa, .init(&a, Kept.view), .{ .width = 400, .height = 400 });
    defer ta.deinit();
    var tb: ui.Tester = undefined;
    try tb.init(gpa, .init(&b, Built.view), .{ .width = 400, .height = 400 });
    defer tb.deinit();
    for ([_]*ui.Tester{ &ta, &tb }) |t| {
        t.frame();
        t.click(20, 45);
        t.key(.end);
        t.settle(30);
        try endMoves(t, rows.len);
    }
    // At the same places as the table built each frame.
    var i = rows.len;
    while (i > rows.len - 200) {
        i -= 1;
        const y = rowY(&tb, i) catch continue;
        try testing.expectApproxEqAbs(y, try rowY(&ta, i), 0.01);
    }
}

test "an island frees what it holds with the allocator it was given" {
    // Its own, not the window's: what one took and the other was asked to
    // free would leak here, and unmapped a hole in the heap in apps.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var rows: [1000]u32 = undefined;
    for (&rows, 0..) |*r, i| r.* = @intCast(i);
    var s: Kept = .{ .isl = .init(arena.allocator()), .rows = &rows };
    defer s.isl.deinit();
    defer s.st.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Kept.view), .{ .width = 400, .height = 400 });
    defer t.deinit();
    t.frame();
    t.click(20, 45);
    for (0..5) |_| t.scroll(200, 200, -100);
    t.key(.end);
    t.settle(5);
}
