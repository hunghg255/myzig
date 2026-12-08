//! A table in a retained island (`retained_table.zig`) against
//! `ui.table`: the same instances, frame for frame, through hover,
//! clicks, the keys, the sort and items that come and go.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;

const File = struct { id: u32, name: []const u8, size: u32, kind: []const u8 };

const first = [_]File{
    .{ .id = 1, .name = "notes.txt", .size = 12, .kind = "Text" },
    .{ .id = 2, .name = "photo.png", .size = 840, .kind = "Image" },
    .{ .id = 3, .name = "build.zig", .size = 3, .kind = "Zig" },
    .{ .id = 4, .name = "album.zip", .size = 9200, .kind = "Archive" },
    .{ .id = 5, .name = "readme.md", .size = 5, .kind = "Text" },
    .{ .id = 6, .name = "cat.gif", .size = 310, .kind = "Image" },
};

/// More rows than the table shows: the immediate table builds those in
/// view, the island those in view too (`retained_table.zig`'s window).
var all: [1000]File = undefined;
var names: [all.len][12]u8 = undefined;

fn fill() void {
    all[0..first.len].* = first;
    for (all[first.len..], first.len..) |*f, i| {
        const name = std.fmt.bufPrint(&names[i], "file-{d:0>3}.dat", .{i - first.len}) catch unreachable;
        f.* = .{ .id = @intCast(i + 1), .name = name, .size = @intCast(1000 + 7 * i), .kind = "Data" };
    }
}

const columns = [_]ui.TableColumn{
    .{ .title = "Name", .sortable = true },
    .{ .title = "Size", .width = 90, .alignment = .end, .sortable = true },
    .{ .title = "Kind", .width = 100 },
};

const Files = struct {
    isl: ui.Island,
    retain: bool,
    /// The island's state, and the immediate table's.
    kept: ui.island.TableState = .{},
    built: ui.TableState = .{},
    /// How many of `all` are shown.
    shown: ui.reactive.Signal(usize) = .init(first.len),
    buf: [all.len]File = undefined,

    fn sort(s: *Files, by: ?ui.island.Sort) []const File {
        const n = if (s.retain) s.shown.get() else s.shown.peek();
        @memcpy(s.buf[0..n], all[0..n]);
        const b = by orelse return s.buf[0..n];
        std.mem.sort(File, s.buf[0..n], b, struct {
            fn lt(o: ui.island.Sort, x: File, y: File) bool {
                const less = if (o.column == 0) std.mem.lessThan(u8, x.name, y.name) else x.size < y.size;
                const more = if (o.column == 0) std.mem.lessThan(u8, y.name, x.name) else y.size < x.size;
                return if (o.descending) more else less;
            }
        }.lt);
        return s.buf[0..n];
    }

    fn view(s: *Files, c: *Context) void {
        if (s.retain) return ui.retained(c, &s.isl, .{ .width = .fill, .height = .fill }, s, island);
        ui.column(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        const list = s.sort(s.built.sort);
        var t = ui.table(c, &s.built, &columns, list.len, .{});
        while (t.next()) |i| while (t.cell()) |col| content(c, list[i], col);
        _ = t.end();
    }

    fn island(s: *Files, c: *Context, isl: *ui.Island) void {
        _ = ui.island.table(c, isl, File, &s.kept, &columns, .{}, s, items, key, cell);
    }

    fn items(s: *Files) []const File {
        return s.sort(s.kept.sort.get());
    }

    fn key(_: *Files, f: File) u64 {
        return f.id;
    }

    fn cell(_: *Files, c: *Context, _: *ui.Island, f: File, col: usize) void {
        content(c, f, col);
    }

    fn content(c: *Context, f: File, col: usize) void {
        switch (col) {
            0 => ui.text(c, f.name, .{}),
            1 => ui.textf(c, .{}, "{d} KB", .{f.size}),
            else => ui.text(c, f.kind, .{ .color = c.theme.muted }),
        }
    }
};

const Pair = struct {
    kept: Files,
    built: Files,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,
    /// The choice sorted since: the island's follows its key, the
    /// immediate table's stays at its place.
    sorted_since: bool = false,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        fill();
        p.sorted_since = false;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Files.view), .{ .width = 400, .height = 300 });
        try p.b.init(gpa, .init(&p.built, Files.view), .{ .width = 400, .height = 300 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
        p.kept.kept.deinit();
    }

    /// The same instances, and the same row chosen.
    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        if (p.sorted_since) return;
        const list = p.built.sort(p.built.built.sort);
        const want: ?u64 = if (p.built.built.selected) |i| list[i].id else null;
        try std.testing.expectEqual(want, p.kept.kept.selected.peek());
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try p.same();
    }

    fn moveTo(p: *Pair, to: [2]f32) !void {
        p.a.moveTo(to[0], to[1]);
        p.b.moveTo(to[0], to[1]);
        try p.same();
    }

    fn click(p: *Pair, to: [2]f32) !void {
        p.a.click(to[0], to[1]);
        p.b.click(to[0], to[1]);
        try p.same();
    }

    fn key(p: *Pair, k: @import("context.zig").Key) !void {
        p.a.key(k);
        p.b.key(k);
        try p.same();
    }

    fn at(p: *Pair, s: []const u8) [2]f32 {
        const r = p.b.findText(s).?;
        return .{ r.x + r.w / 2, r.y + r.h / 2 };
    }
};

test "an island's table looks and answers as ui.table: hover, clicks, the keys" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    // Hover eases in and out, row by row.
    try p.moveTo(p.at("photo.png"));
    for (0..12) |_| try p.frame();
    try p.moveTo(p.at("build.zig"));
    for (0..12) |_| try p.frame();
    // A click chooses a row (and focuses the table).
    try p.click(p.at("album.zip"));
    for (0..12) |_| try p.frame();
    // The keys move the choice.
    for ([_]@import("context.zig").Key{ .down, .down, .up, .home, .end, .page_up }) |k| {
        try p.key(k);
        for (0..3) |_| try p.frame();
    }
    // Enter, and a double click, submit the row.
    try p.key(.enter);
    try std.testing.expectEqual(@as(u32, 1), p.kept.kept.submitted.peek());
    const cat = p.at("cat.gif");
    p.a.doubleClick(cat[0], cat[1]);
    p.b.doubleClick(cat[0], cat[1]);
    try p.same();
    try std.testing.expectEqual(@as(u32, 2), p.kept.kept.submitted.peek());
    // Away a while, then back: hover eases from rest.
    try p.moveTo(.{ 390, 290 });
    for (0..200) |_| try p.frame();
    try p.moveTo(p.at("notes.txt"));
    for (0..4) |_| try p.frame();
}

test "an island's table sorts by its headers, as ui.table, its rows moved by key" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    // Hovered, a sortable header eases in.
    const name = p.at("Name");
    try p.moveTo(name);
    for (0..12) |_| try p.frame();
    // Clicked: ascending, then descending; stripes follow the places.
    // The rows are moved, not made again.
    const e = p.kept.isl.eaches.items[0];
    var rows: [first.len]*anyopaque = undefined;
    for (&rows, 0..) |*r, i| r.* = e.rows.get(i + 1).?;
    try p.click(name);
    for (0..4) |_| try p.frame();
    try std.testing.expectEqual(@as(?ui.island.Sort, .{ .column = 0 }), p.kept.kept.sort.peek());
    try p.click(name);
    for (0..4) |_| try p.frame();
    try p.click(p.at("Size"));
    for (0..4) |_| try p.frame();
    for (rows, 0..) |r, i| try std.testing.expectEqual(r, @as(*anyopaque, e.rows.get(i + 1).?));
    // A row chosen stays chosen when the rows move (by its key).
    try p.click(p.at("cat.gif"));
    for (0..4) |_| try p.frame();
    try std.testing.expectEqual(@as(?u64, 6), p.kept.kept.selected.peek());
}

test "an island's table keeps its rows as items come and go" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    for ([_]usize{ 3, 5, 1, 0, 6, all.len, 4 }) |n| {
        p.kept.shown.set(n);
        p.built.shown.set(n);
        try p.frame();
        try p.frame();
    }
}

test "an island's table scrolls as ui.table: the wheel, and the keys revealing the row" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.kept.shown.set(all.len);
    p.built.shown.set(all.len);
    try p.frame();
    try p.frame();
    try p.click(p.at("photo.png"));
    // Off the rows: `ui.table` names its rows by their place, so a row
    // scrolled under the pointer takes up the hover of the one before.
    try p.moveTo(.{ 350, 14 });
    for (0..30) |_| try p.frame();
    // End reveals the last row; Home the first.
    try p.key(.end);
    for (0..4) |_| try p.frame();
    try p.key(.page_up);
    for (0..4) |_| try p.frame();
    try p.key(.home);
    for (0..4) |_| try p.frame();
    // The wheel, then a row clicked down there.
    p.a.wheel(200, 200, -300);
    p.b.wheel(200, 200, -300);
    for (0..12) |_| try p.frame();
    try p.click(.{ 200, 200 });
    for (0..4) |_| try p.frame();
    try std.testing.expect(p.kept.kept.selected.peek().? > 12);
}

test "an island holding a scrolling box keeps its places while the offset stays" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.kept.shown.set(all.len);
    p.built.shown.set(all.len);
    for (0..3) |_| try p.frame();
    // Hovered rows paint again; their places are kept.
    try p.moveTo(p.at("photo.png"));
    try std.testing.expect(p.a.ctx.island.placed);
    for (0..12) |_| try p.frame();
    try std.testing.expect(p.a.ctx.island.placed);
    // Scrolled, it is arranged again; still, kept again.
    const before = p.a.findText("notes.txt").?.y;
    p.a.scroll(200, 200, -120);
    p.b.scroll(200, 200, -120);
    try p.same();
    try std.testing.expect(p.a.findText("notes.txt").?.y < before);
    var arranged = !p.a.ctx.island.placed;
    for (0..30) |_| {
        try p.frame();
        arranged = arranged or !p.a.ctx.island.placed;
    }
    try std.testing.expect(arranged);
    try p.frame();
    try std.testing.expect(p.a.ctx.island.placed);
    // The wheel reads the limit the kept frame put again.
    try std.testing.expect(p.a.ctx.scroll_limit.count() > 0);
}

test "an island's table makes rows only for those in view, as ui.table builds them" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.kept.shown.set(all.len);
    p.built.shown.set(all.len);
    try p.frame();
    try p.frame();
    const e = p.kept.isl.eaches.items[0];
    // A screenful and the overscan, of a thousand.
    try std.testing.expect(e.order.items.len < 20);
    try std.testing.expectEqual(@as(usize, all.len), e.count);
    // The keys reach every row: the last, and pages back.
    try p.click(p.at("photo.png"));
    try p.moveTo(.{ 350, 14 });
    for (0..30) |_| try p.frame();
    try p.key(.end);
    for (0..3) |_| try p.frame();
    try std.testing.expectEqual(@as(?u64, all[all.len - 1].id), p.kept.kept.selected.peek());
    try std.testing.expect(e.lo > 900 and e.order.items.len < 20);
    for (0..5) |_| {
        try p.key(.page_up);
        for (0..2) |_| try p.frame();
    }
    try p.key(.home);
    for (0..3) |_| try p.frame();
    try std.testing.expectEqual(@as(usize, 0), e.lo);
    // Scrolled at once, far: the rows there are made, the others let go.
    for (0..6) |_| {
        p.a.scroll(200, 200, -1500);
        p.b.scroll(200, 200, -1500);
        try p.same();
        try p.frame();
    }
    try std.testing.expect(e.lo > 200 and e.order.items.len < 20);
    // Sorted far down, the rows in view are those of the new order (the
    // pointer settled off the rows first: `ui.table`'s rows are named by
    // their place, so a sort would hand one row's hover to another item).
    try p.moveTo(.{ 350, 14 });
    for (0..30) |_| try p.frame();
    const chosen = p.kept.kept.selected.peek();
    p.sorted_since = true;
    try p.click(p.at("Size"));
    for (0..4) |_| try p.frame();
    try std.testing.expectEqual(chosen, p.kept.kept.selected.peek());
}
