//! A table in a retained island (`retained.zig`): `ui.table`'s boxes and
//! look, made once. Its rows are a keyed list (`Island.each`) over the
//! app's items, which read the sort; the chosen row is a key in a signal,
//! and a selector tells each row whether it is the one. Hover, clicks,
//! the keys and the sort are answered by handlers, as the island's other
//! widgets are; nothing is built again but the rows that come.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const widgets = @import("widgets.zig");
const structure = @import("structure.zig");
const column_mod = @import("table_columns.zig");
const retained = @import("retained.zig");
const controls = @import("retained_controls.zig");
const ev = @import("retained_events.zig");
const each_mod = @import("retained_each.zig");
const signals = @import("signals");
const Signal = signals.Signal;
const Island = retained.Island;
const Interaction = retained.Interaction;
const Node = @import("node.zig").Node;

pub const Column = column_mod.Column;
pub const Sort = @import("table.zig").Sort;

/// What a retained table and its app share: signals the app reads (in its
/// items, to sort them) and sets.
pub const TableState = struct {
    /// The chosen row's key.
    selected: Signal(?u64) = .init(null),
    /// The column the rows are sorted by: a sortable column's header sets
    /// it; the app's items read it and sort themselves.
    sort: Signal(?Sort) = .init(null),
    /// Counts the rows submitted (Enter on the chosen row, a double
    /// click): `selected` is the row.
    submitted: Signal(u32) = .init(0),
    chosen: signals.Selector(?u64) = undefined,
    ready: bool = false,

    /// Frees the selector's keys; the island must have let go first.
    pub fn deinit(s: *TableState) void {
        if (s.ready) s.chosen.deinit();
        s.ready = false;
    }
};

pub const TableOptions = struct {
    row_height: f32 = 28,
    header_height: f32 = 28,
    width: types.Length = .fill,
    height: types.Length = .fill,
    striped: bool = true,
};

/// `ui.table` in an island: a header for `columns` (which live as long as
/// the island) and a row per item of `items(ctx)`, kept by `key(ctx,
/// item)`, its cells made by `cell(ctx, c, isl, item, column)`. Clicks
/// and the arrow keys choose rows into `state.selected`; a sortable
/// column's header sets `state.sort`. Returns the table's box.
pub fn table(
    c: *Context,
    isl: *Island,
    comptime T: type,
    state: *TableState,
    columns: []const Column,
    opts: TableOptions,
    ctx: anytype,
    comptime items: fn (@TypeOf(ctx)) []const T,
    comptime key: fn (@TypeOf(ctx), T) u64,
    comptime cell: fn (@TypeOf(ctx), *Context, *Island, T, usize) void,
) u32 {
    if (!state.ready) {
        state.chosen = .init(&state.selected);
        state.ready = true;
    }
    const outer = c.open(.{ .direction = .column, .width = opts.width, .height = opts.height }, null);
    defer c.end();
    const tb = c.alloc().create(Table) catch @panic("OOM");
    tb.* = .{ .isl = isl, .state = state, .opts = opts, .columns = c.alloc().dupe(Column, columns) catch @panic("OOM") };
    header(c, isl, tb);
    const L = struct {
        const X = struct { ctx: @TypeOf(ctx), tb: *Table };
        fn row(x: X, cx: *Context, il: *Island, item: T) void {
            x.tb.row(cx, il, key(x.ctx, item));
            defer cx.end();
            for (x.tb.columns, 0..) |col, k| {
                if (col.hidden) continue;
                cx.next_key_int = k;
                _ = cx.open(column_mod.cellStyle(col), null);
                defer cx.end();
                cell(x.ctx, cx, il, item, k);
            }
        }
        fn list(x: X) []const T {
            return items(x.ctx);
        }
        fn keyOf(x: X, item: T) u64 {
            return key(x.ctx, item);
        }
    };
    const scroll = c.open(.{ .direction = .column, .width = .fill, .height = .fill, .scroll = true }, null);
    tb.list = scroll - isl.base;
    isl.track(&tb.list);
    _ = isl.each(c, T, .{ .width = .fill }, L.X{ .ctx = ctx, .tb = tb }, L.list, L.keyOf, L.row);
    c.end();
    tb.each = isl.eaches.items[isl.eaches.items.len - 1];
    tb.each.after = .{ .ctx = tb, .f = Table.placed };
    Table.placed(tb, tb.each);
    isl.handle(scroll, .{ .focusable = true, .paints = false }, tb, Table.answer);
    return outer;
}

const Table = struct {
    isl: *Island,
    state: *TableState,
    opts: TableOptions,
    columns: []const Column = &.{},
    /// The scrolling box of rows, and the list in it.
    list: u32 = 0,
    each: *each_mod.Each = undefined,

    /// A row's box, made with the hover and the choice it shows.
    fn row(tb: *Table, c: *Context, isl: *Island, k: u64) void {
        const box = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = tb.opts.row_height }, .align_items = .stretch, .control = true }, null);
        const r = c.alloc().create(Row) catch @panic("OOM");
        r.* = .{ .tb = tb, .key = k, .box = box - isl.base };
        isl.cur_row.?.data = r;
        isl.track(&r.box);
        isl.bind(box, .paint, r, Row.bound);
        isl.handle(box, .{}, r, Row.answer);
    }

    /// The rows were placed in the items' order: those whose stripe
    /// changed are painted again.
    fn placed(p: *anyopaque, e: *each_mod.Each) void {
        _ = p;
        for (e.order.items, 0..) |er, j| {
            const r: *Row = @ptrCast(@alignCast(er.data.?));
            if (r.index == j) continue;
            const odd = r.index % 2 != j % 2 or r.index == std.math.maxInt(u32);
            r.index = @intCast(j);
            if (odd) r.paint(r.tb.isl.node(r.box));
        }
    }

    /// The row of key `k`, if it is shown.
    fn rowOf(tb: *Table, k: ?u64) ?*Row {
        const er = tb.each.rows.get(k orelse return null) orelse return null;
        return @ptrCast(@alignCast(er.data.?));
    }

    /// The table's keys, as `ui.table` answers them while it has the
    /// focus: the arrows, Page Up and Down, Home and End move the choice,
    /// Enter submits it.
    fn answer(p: *anyopaque, c: *Context, index: u32, it: Interaction) bool {
        const tb: *Table = @ptrCast(@alignCast(p));
        const s = tb.state;
        const order = tb.each.order.items;
        c.describe(it.id, .{ .role = .table, .set_size = @intCast(order.len) });
        const chosen = tb.rowOf(s.selected.peek());
        if (chosen) |r| c.describe(it.id, .{ .active_descendant = tb.isl.node(r.box).id });
        if (!it.focused) return false;
        const k = c.input.key orelse return true;
        const view_h = if (c.rects.get(it.id)) |rect| rect.h else c.size.h;
        const page: usize = @intFromFloat(@max(1, @floor(view_h / tb.opts.row_height) - 1));
        const at: ?usize = if (chosen) |r| r.index else null;
        if (k == .enter and s.selected.peek() != null) {
            _ = structure.takeKey(c);
            s.submitted.set(s.submitted.peek() +% 1);
            c.changed = true;
        } else if (structure.step(k, at, order.len, .up, .down, page)) |to| {
            _ = structure.takeKey(c);
            c.changed = true;
            s.selected.set(order[to].key);
            const top = tb.opts.row_height * @as(f32, @floatFromInt(to));
            const id = c.node(index).id;
            if (structure.reveal(top, tb.opts.row_height, c.scroll.get(id) orelse 0, view_h)) |y| {
                const max = @max(0, tb.opts.row_height * @as(f32, @floatFromInt(order.len)) - view_h);
                c.scroll.put(c.gpa, id, std.math.clamp(y, 0, max)) catch {};
            }
        }
        return true;
    }
};

const Row = struct {
    tb: *Table,
    key: u64,
    box: u32,
    /// Its place among the rows; none before they are placed.
    index: u32 = std.math.maxInt(u32),
    hover: f32 = 0,

    fn bound(r: *Row, n: *Node) void {
        // What the binding reads: whether it is the chosen row.
        _ = r.tb.state.chosen.of(r.key).get();
        r.paint(n);
    }

    fn paint(r: *Row, n: *Node) void {
        const c = r.tb.isl.c.?;
        const chosen = r.tb.state.chosen.of(r.key).peek();
        var bg = structure.rowBackground(c, chosen, r.hover);
        if (bg == null and r.tb.opts.striped and r.index != std.math.maxInt(u32) and r.index % 2 == 1) bg = c.theme.text.alpha(0.03);
        n.style.background = bg;
    }

    fn answer(p: *anyopaque, c: *Context, index: u32, it: Interaction) bool {
        const r: *Row = @ptrCast(@alignCast(p));
        const tb = r.tb;
        const s = tb.state;
        const list_id = tb.isl.node(tb.list).id;
        if (it.pressed and c.input.pressed and c.focus != list_id) {
            c.focus = list_id;
            c.changed = true;
        }
        if (it.clicked) {
            s.selected.set(r.key);
            if (it.double_clicked) s.submitted.set(s.submitted.peek() +% 1);
            c.changed = true;
        }
        ev.rest(c, it.id, 0, 0);
        r.hover = c.animate(it.id, 0, if (it.hovered) 1 else 0, 20);
        const chosen = s.chosen.of(r.key).peek();
        c.describe(it.id, .{ .role = .row, .selected = chosen, .pos_in_set = r.index +% 1, .set_size = @intCast(tb.each.order.items.len) });
        r.paint(c.node(index));
        return it.hovered or it.pressed or r.hover != 0;
    }
};

/// A column's header: its title, and the arrow of the sort.
const Head = struct {
    tb: *Table,
    col: usize,
    base: types.Style,
    title: u32,
    arrow: u32,

    fn sorted(h: *const Head) ?bool {
        const s = h.tb.state.sort.peek() orelse return null;
        return if (s.column == h.col) s.descending else null;
    }

    /// Its title's color and its arrow, from the sort.
    fn bound(h: *Head, n: *Node) void {
        _ = h.tb.state.sort.get();
        const th = h.tb.isl.c.?.theme;
        const by = h.sorted();
        const isl = h.tb.isl;
        isl.node(h.title).content.text.color = if (by != null) th.text else th.muted;
        const sortable = h.tb.columns[h.col].sortable;
        const arrow: ?widgets.Leaf = if (sortable and by != null) .{ .style = .{}, .content = .{ .icon = .{
            .name = if (by.?) "chevron.down" else "chevron.up",
            .size = 10,
            .weight = .semibold,
            .color = th.muted,
        } } } else null;
        controls.put(isl, h.arrow, n.id, 1, arrow, .layout);
    }

    fn answer(p: *anyopaque, c: *Context, index: u32, it: Interaction) bool {
        const h: *Head = @ptrCast(@alignCast(p));
        const col = h.tb.columns[h.col];
        const by = h.sorted();
        c.describe(it.id, .{ .role = .column_header, .label = col.title, .description = if (by) |d| (if (d) "descending" else "ascending") else "" });
        const n = c.node(index);
        n.style = h.base;
        widgets.focusRing(c, index, it);
        if (it.clicked) {
            h.tb.state.sort.set(if (by) |d| .{ .column = h.col, .descending = !d } else .{ .column = h.col });
            c.changed = true;
        }
        ev.rest(c, it.id, 0, 0);
        const hover = c.animate(it.id, 0, if (it.hovered) 1 else 0, 20);
        n.style.background = c.theme.text.alpha(0.05 * hover);
        return it.hovered or it.pressed or it.focused or hover != 0;
    }
};

/// The header row, as `ui.table`'s, and the line under it.
fn header(c: *Context, isl: *Island, tb: *Table) void {
    const th = c.theme;
    _ = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = tb.opts.header_height }, .align_items = .stretch }, "header");
    for (tb.columns, 0..) |col, i| {
        if (col.hidden) continue;
        c.next_key_int = i;
        var st = column_mod.cellStyle(col);
        st.gap = 4;
        st.control = true;
        const box = c.open(st, null);
        widgets.text(c, col.title, .{ .size = 12, .weight = .semibold, .color = th.muted });
        const title = c.nodes.items.len - 1;
        const arrow = c.leaf(controls.hidden, .none, null);
        c.end();
        const h = c.alloc().create(Head) catch @panic("OOM");
        h.* = .{ .tb = tb, .col = i, .base = st, .title = @as(u32, @intCast(title)) - isl.base, .arrow = arrow - isl.base };
        isl.track(&h.title);
        isl.track(&h.arrow);
        isl.bind(box, .paint, h, Head.bound);
        if (col.sortable) {
            c.node(box).style.background = th.text.alpha(0);
            isl.handle(box, .{ .focusable = true, .keys = true }, h, Head.answer);
        }
    }
    c.end();
    widgets.divider(c);
}
