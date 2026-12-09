//! Keyed lists in a retained island (`retained_each.zig`) against the
//! same rows built every frame with `keyed`: the same instances, frame
//! for frame, as items are filtered, sorted and searched; rows kept by
//! their keys; dead boxes taken out; buttons in rows answering.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;

const count = 300;

const Table = struct {
    isl: ui.Island,
    retain: bool,
    only_active: signals.Signal(bool) = .init(false),
    sorted: signals.Signal(bool) = .init(false),
    /// A letter names must hold, 0 for any.
    query: signals.Signal(u8) = .init(0),
    opened: [count]signals.Signal(u32) = @splat(.init(0)),
    buf: [count]u32 = undefined,
    mounts: usize = 0,
    /// The filter as the view sets it, while it builds.
    wanted: ?bool = null,

    fn name(i: u32) u8 {
        return "abcde"[i % 5];
    }

    fn amount(i: u32) u32 {
        return (i * 7919) % 1000;
    }

    fn items(s: *Table) []const u32 {
        const only = s.only_active.get();
        const by = s.sorted.get();
        const q = s.query.get();
        var n: usize = 0;
        for (0..count) |k| {
            const i: u32 = @intCast(k);
            if (only and i % 3 != 0) continue;
            if (q != 0 and name(i) != q) continue;
            s.buf[n] = i;
            n += 1;
        }
        const list = s.buf[0..n];
        if (by) std.mem.sort(u32, list, {}, struct {
            fn lt(_: void, a: u32, b: u32) bool {
                return amount(a) > amount(b) or (amount(a) == amount(b) and a < b);
            }
        }.lt);
        return list;
    }

    fn shade(opened: u32) ?ui.Color {
        return if (opened > 0) ui.Color.hex(0xe8f0fe) else null;
    }

    fn key(_: *Table, i: u32) u64 {
        return i;
    }

    fn view(s: *Table, c: *Context) void {
        if (s.wanted) |w| s.only_active.set(w);
        ui.column(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
        defer c.end();
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .width = .fill }, s, island);
        } else {
            _ = c.open(.{ .width = .fill }, null);
            defer c.end();
            _ = c.open(.{ .width = .fill }, null);
            defer c.end();
            for (s.items()) |i| {
                c.keyed(@as(u64, i));
                ui.row(c, .{ .width = .fill, .height = .{ .px = 20 }, .gap = 6, .align_items = .center, .background = shade(s.opened[i].peek()) });
                ui.textf(c, .{ .size = 12 }, "Row {d}", .{i});
                if (ui.button(c, "Open", .{ .size = 10 }).clicked) s.opened[i].set(s.opened[i].peek() + 1);
                ui.end(c);
            }
        }
    }

    fn island(s: *Table, c: *Context, isl: *ui.Island) void {
        _ = isl.each(c, u32, .{ .width = .fill }, s, items, key, row);
    }

    fn row(s: *Table, c: *Context, isl: *ui.Island, i: u32) void {
        s.mounts += 1;
        ui.row(c, .{ .width = .fill, .height = .{ .px = 20 }, .gap = 6, .align_items = .center });
        // Opened, the row is shaded: a binding in a row.
        isl.bind(c.stack.items[c.stack.items.len - 1], .paint, &s.opened[i], struct {
            fn f(o: *signals.Signal(u32), n: *ui.Node) void {
                n.style.background = shade(o.get());
            }
        }.f);
        ui.textf(c, .{ .size = 12 }, "Row {d}", .{i});
        _ = ui.island.button(c, isl, "Open", .{ .size = 10 }, &s.opened[i], struct {
            fn f(o: *signals.Signal(u32)) void {
                o.set(o.peek() + 1);
            }
        }.f);
        ui.end(c);
    }
};

const Pair = struct {
    kept: Table,
    built: Table,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Table.view), .{ .width = 300, .height = 200 });
        try p.b.init(gpa, .init(&p.built, Table.view), .{ .width = 300, .height = 200 });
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
        for (&p.kept.opened, &p.built.opened) |*x, *y| try std.testing.expectEqual(y.peek(), x.peek());
        try std.testing.expectEqual(p.b.ctx.focus, p.a.ctx.focus);
        // Every place the island's tree has, kept or not, is the built
        // tree's (`Context.rects`). (The built tree lays out a focused
        // row out of view; the island does not pin it.)
        var it = p.a.ctx.rects.frame.keyIterator();
        while (it.next()) |id| try std.testing.expectEqual(p.a.ctx.rects.get(id.*).?, p.b.ctx.rects.get(id.*).?);
        var kept = p.a.ctx.rects.island.keyIterator();
        while (kept.next()) |id| try std.testing.expectEqual(p.a.ctx.rects.get(id.*).?, p.b.ctx.rects.get(id.*).?);
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try p.same();
    }

    fn set(p: *Pair, comptime field: []const u8, v: anytype) !void {
        @field(p.kept, field).set(v);
        @field(p.built, field).set(v);
        try p.frame();
    }
};

test "a retained list keeps, moves, makes and drops rows by their keys" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try std.testing.expectEqual(@as(usize, count), p.kept.mounts);
    // Sorted: every row moves, none is made again.
    try p.set("sorted", true);
    try std.testing.expectEqual(@as(usize, count), p.kept.mounts);
    // Filtered: two rows of three go; back, they are made again.
    try p.set("only_active", true);
    try std.testing.expectEqual(@as(usize, count), p.kept.mounts);
    try p.set("only_active", false);
    try std.testing.expectEqual(@as(usize, count + 200), p.kept.mounts);
    // Searched, letter by letter, then none.
    for ("abcde") |q| try p.set("query", q);
    try p.set("query", 0);
    try p.set("sorted", false);
    try p.frame();
}

test "a retained list's dead boxes are taken out, its rows still answering" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    const len = p.kept.isl.len;
    for (0..40) |k| try p.set("only_active", k % 2 == 0);
    // Rows made and dropped 20 times over: the island stays within twice
    // its size and what is left to take out.
    try std.testing.expect(p.kept.isl.len < 2 * len + 4096);
    // Row 3's button, clicked: a row kept through every taking out (it
    // is active), after rows that went, so its boxes moved, its binding
    // and handler with them.
    const open = p.b.findText("Open").?;
    const r3 = p.b.findText("Row 3").?;
    p.a.click(open.x + open.w / 2, r3.y + r3.h / 2);
    p.b.click(open.x + open.w / 2, r3.y + r3.h / 2);
    try p.same();
    var clicked: u32 = 0;
    for (&p.kept.opened) |*o| clicked += o.peek();
    try std.testing.expectEqual(@as(u32, 1), clicked);
    try std.testing.expectEqual(@as(u32, 1), p.kept.opened[3].peek());
    try p.set("sorted", true);
    // The rows' handlers are answered in the sorted order, the tree's.
    const ev = &p.kept.isl.events;
    for (ev.focusables.items[0 .. ev.focusables.items.len - 1], ev.focusables.items[1..]) |x, y| {
        try std.testing.expect(ev.handlers.items[ev.by_id.get(x).?].seq < ev.handlers.items[ev.by_id.get(y).?].seq);
    }
    // Tab goes through the rows' buttons in the sorted order.
    for (0..6) |_| {
        p.a.key(.tab);
        p.b.key(.tab);
        try p.same();
    }
    // The first row's button clicked, the focused one's ring fades in
    // the same build: answers come in the tree's order, the sorted one.
    const top = p.b.findText("Open").?;
    p.a.click(top.x + top.w / 2, top.y + top.h / 2);
    p.b.click(top.x + top.w / 2, top.y + top.h / 2);
    try p.same();
    for (0..20) |_| {
        p.a.advance(1.0 / 60.0);
        p.b.advance(1.0 / 60.0);
        try p.same();
    }
}

test "a retained list its view changes shows the change in that frame" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    for ([_]bool{ true, false, true }) |w| {
        p.kept.wanted = w;
        p.built.wanted = w;
        try p.frame();
    }
}

test "a retained list's rows let go of are made again from what they kept" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    const e = p.kept.isl.eaches.items[0];
    try std.testing.expectEqual(@as(usize, 0), e.spare.items.len);
    // Two rows of three go, kept for the rows to come.
    try p.set("only_active", true);
    try std.testing.expectEqual(@as(usize, 200), e.spare.items.len);
    // Searched: rows go and come from what went before.
    try p.set("query", 'b');
    try p.set("only_active", false);
    try std.testing.expectEqual(@as(usize, 240), e.spare.items.len);
    try p.set("query", 0);
    try std.testing.expectEqual(@as(usize, 0), e.spare.items.len);
    // A row made again binds its own item, not the one its memory last
    // held: opening rows 1 and 2 shades them alone, and clicks still go
    // to the right rows.
    try p.set("query", 'c');
    p.kept.opened[2].set(1);
    p.built.opened[2].set(1);
    try p.set("query", 0);
    p.kept.opened[1].set(1);
    p.built.opened[1].set(1);
    try p.frame();
    const open = p.b.findText("Open").?;
    const r4 = p.b.findText("Row 4").?;
    p.a.click(open.x + open.w / 2, r4.y + r4.h / 2);
    p.b.click(open.x + open.w / 2, r4.y + r4.h / 2);
    try p.same();
    try std.testing.expectEqual(@as(u32, 1), p.kept.opened[4].peek());
}
