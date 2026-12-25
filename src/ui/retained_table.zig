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
const scroll_base = @import("scroll_base.zig");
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
const choice = @import("retained_table_choice.zig");
const cells_mod = @import("retained_table_cells.zig");
const widths_mod = @import("retained_table_widths.zig");
const popover = @import("popover.zig");
const side_mod = @import("retained_table_side.zig");
const menu = @import("retained_table_menu.zig");
const menu_mod = @import("menu.zig");

pub const Column = column_mod.Column;
pub const Sort = @import("table.zig").Sort;
pub const KeySet = choice.KeySet;
pub const CellMenu = menu.CellMenu;

/// The cell a context menu is for: its item's key and its column.
pub const MenuCell = struct { key: u64 = 0, col: usize = 0 };

/// What a retained table and its app share: signals the app reads (in its
/// items, to sort them) and sets.
pub const TableState = struct {
    /// The chosen row's key: with `multiple`, the cursor's row, which
    /// the keys move and Enter submits.
    selected: Signal(?u64) = .init(null),
    /// With `multiple` (or `drag_select`): the rows chosen, by their keys.
    rows: KeySet = .{},
    /// The row Shift extends from.
    anchor: ?u64 = null,
    /// With `cells`: the run of columns chosen, from the first chosen to
    /// the last (either way), in the rows chosen.
    cols: Signal(?[2]usize) = .init(null),
    /// The column the rows are sorted by: a sortable column's header sets
    /// it; the app's items read it and sort themselves.
    sort: Signal(?Sort) = .init(null),
    /// Counts the rows submitted (Enter on the chosen row, a double
    /// click): `selected` is the row.
    submitted: Signal(u32) = .init(0),
    /// Counts the widths a grip changed (`TableOptions.column_widths`).
    resized: Signal(u32) = .init(0),
    /// The cells' context menu (`TableOptions.cell_menu`), and its cell.
    cell_menu: menu_mod.Menu = .{},
    menu_cell: MenuCell = .{},
    /// A right-click outside the rows chosen chooses its row before the
    /// menu opens; true keeps the choice as it is.
    menu_keeps_selection: bool = false,
    chosen: signals.Selector(?u64) = undefined,
    ready: bool = false,

    /// Frees the selector's keys; the island must have let go first.
    pub fn deinit(s: *TableState) void {
        if (s.ready) s.chosen.deinit();
        s.ready = false;
        s.rows.deinit();
    }
};

/// Rows made beyond each edge of the view, as `ui.list`'s.
const overscan = 4;

pub const TableOptions = struct {
    row_height: f32 = 28,
    header_height: f32 = 28,
    width: types.Length = .fill,
    height: types.Length = .fill,
    striped: bool = true,
    /// Rows chosen as a set (`TableState.rows`), as `ui.table`'s with a
    /// selection: Cmd-clicks add and take out, Shift extends, Cmd+A
    /// chooses all.
    multiple: bool = false,
    /// A drag over the rows chooses them (and makes the table `multiple`).
    drag_select: bool = false,
    /// Widths parallel to the columns, the app's, as `ui.table`'s: 0
    /// shares the room. Given, each header has a grip that changes them
    /// (the pointer, Left and Right, Home and End).
    column_widths: ?[]f32 = null,
    /// Columns wider than the table scroll sideways inside it, as
    /// `ui.table`'s; those that share the room get at least `min_width`.
    sideways: bool = false,
    /// The first `frozen` columns (hidden ones count) stay in view as the
    /// others scroll; it makes the table `sideways`.
    frozen: usize = 0,
    /// A context menu over each cell, padding included (a menu built
    /// without items does not open; one of what a cell holds takes the
    /// right-click over it instead).
    cell_menu: ?CellMenu = null,
    /// Chooses blocks of cells as a spreadsheet does: the rows chosen
    /// times a run of columns (`TableState.cols`), by clicks, Shift, drags
    /// and Left and Right; it makes the table `multiple` and `drag_select`.
    cells: bool = false,

    fn picks(o: TableOptions) bool {
        return o.multiple or o.drag_select or o.cells;
    }

    fn drags(o: TableOptions) bool {
        return o.drag_select or o.cells;
    }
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
    const tb = c.alloc().create(Table) catch @panic("OOM");
    tb.* = .{ .isl = isl, .state = state, .opts = opts, .columns = widths_mod.given(c, columns, opts.column_widths) };
    const sideways = opts.sideways or opts.frozen > 0;
    const outer = if (sideways) side_mod.open(c, isl, tb) else c.open(.{ .direction = .column, .width = opts.width, .height = opts.height }, null);
    defer c.end();
    defer if (sideways) side_mod.end(c);
    tb.heads = c.alloc().alloc(?*Head, columns.len) catch @panic("OOM");
    @memset(tb.heads, null);
    header(c, isl, tb);
    const L = struct {
        const X = struct { ctx: @TypeOf(ctx), tb: *Table };
        fn row(x: X, cx: *Context, il: *Island, item: T) void {
            const r = x.tb.row(cx, il, key(x.ctx, item));
            defer cx.end();
            for (x.tb.columns, 0..) |col, k| {
                if (col.hidden) continue;
                side_mod.openRest(cx, il, x.tb, k, &r.rest);
                cx.next_key_int = k;
                const box = cx.open(side_mod.cellStyle(x.tb, k), null);
                r.cells[k] = box - il.base;
                il.track(&r.cells[k]);
                defer cx.end();
                cell(x.ctx, cx, il, item, k);
            }
            side_mod.endRest(cx, il, x.tb, &r.rest);
            if (x.tb.opts.cells) cells_mod.paint(r);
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
    _ = each_mod.eachWith(c, isl, T, .{ .width = .fill }, L.X{ .ctx = ctx, .tb = tb }, L.list, L.keyOf, L.row, .{
        .after = .{ .ctx = tb, .f = Table.placed },
        .window = .{ .ctx = tb, .f = Table.window },
    });
    c.end();
    tb.each = isl.eaches.items[isl.eaches.items.len - 1];
    menu.make(c, isl, tb);
    isl.handle(scroll, .{ .focusable = true, .paints = false }, tb, Table.answer);
    return outer;
}

pub const Table = struct {
    isl: *Island,
    state: *TableState,
    opts: TableOptions,
    columns: []Column = &.{},
    /// Each column's header; none for one hidden.
    heads: []?*Head = &.{},
    /// Scrolling sideways: where the columns go.
    side: side_mod.Side = .{},
    /// The scrolling box of rows, and the list in it.
    list: u32 = 0,
    each: *each_mod.Each = undefined,
    /// A press dragging over the rows (`drag_select`).
    drag: ?choice.Drag = null,

    /// A row's box, made with the hover and the choice it shows.
    fn row(tb: *Table, c: *Context, isl: *Island, k: u64) *Row {
        const box = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = tb.opts.row_height }, .align_items = .stretch, .control = true }, null);
        const r = c.alloc().create(Row) catch @panic("OOM");
        const cells = c.alloc().alloc(u32, tb.columns.len) catch @panic("OOM");
        @memset(cells, widths_mod.none);
        r.* = .{ .tb = tb, .key = k, .box = box - isl.base, .cells = cells };
        isl.cur_row.?.data = r;
        isl.track(&r.box);
        isl.bind(box, .paint, r, Row.bound);
        isl.handle(box, .{}, r, Row.answer);
        return r;
    }

    /// The rows were placed in the items' order: those whose stripe
    /// changed are painted again, and the room of the rows not made,
    /// before and after them, is the list's padding.
    fn placed(p: *anyopaque, e: *each_mod.Each) void {
        const tb: *Table = @ptrCast(@alignCast(p));
        for (e.order.items, e.lo..) |er, j| {
            const r: *Row = @ptrCast(@alignCast(er.data.?));
            if (r.index == j) continue;
            const odd = r.index % 2 != j % 2 or r.index == std.math.maxInt(u32);
            r.index = @intCast(j);
            if (odd) r.paint(tb.isl.node(r.box));
        }
        const h: f64 = tb.opts.row_height;
        const after = e.count - e.lo - e.order.items.len;
        const scroller = tb.isl.base + tb.list;
        const was = scroll_base.of(tb.isl.c.?, scroller);
        const pad: types.Edges = .{
            .top = scroll_base.before(tb.isl.c.?, scroller, h * @as(f64, @floatFromInt(e.lo))),
            .bottom = scroll_base.after(tb.isl.c.?, scroller, h * @as(f64, @floatFromInt(after))),
        };
        const box = tb.isl.node(e.rel);
        if (!std.meta.eql(box.style.padding, pad) or !std.meta.eql(was, scroll_base.of(tb.isl.c.?, scroller))) {
            box.style.padding = pad;
            tb.isl.resized(e.rel);
        }
    }

    /// The items that have rows: those in view and `overscan` beyond each
    /// edge, as `ui.list` builds them.
    fn window(p: *anyopaque, count: usize) [2]usize {
        const tb: *Table = @ptrCast(@alignCast(p));
        const c = tb.isl.c.?;
        // Read, not written: `isl.node` would paint it again.
        const id = c.nodes.items[tb.isl.base + tb.list].id;
        // A drag past an edge scrolls before the rows are made, as
        // `ui.table` scrolls before it builds them (once a frame).
        if (tb.drag != null and c.input.down and !c.input.pressed) _ = @import("table_cells.zig").autoScroll(c, id);
        const h = tb.opts.row_height;
        const view_h = if (c.rects.get(id)) |r| r.h else c.size.h;
        const max = @max(0, @as(f64, h) * @as(f64, @floatFromInt(count)) - view_h);
        const at = std.math.clamp(c.scroll.get(id) orelse 0, 0, max);
        const first_visible: usize = @intFromFloat(@floor(at / h));
        const visible: usize = @intFromFloat(@ceil(view_h / h) + 1);
        const hi = @min(count, first_visible + visible + overscan);
        return .{ @min(first_visible -| overscan, hi), hi };
    }

    /// Whether the rows in view are other than those made.
    fn moved(tb: *Table) bool {
        const e = tb.each;
        const w = window(tb, e.count);
        return w[0] != e.lo or w[1] != e.lo + e.order.items.len;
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
        // Its keys scrolled: the rows now in view are made in a build of
        // this frame (one scrolled otherwise makes them as a build starts).
        defer if (tb.moved()) each_mod.again(tb.each);
        const s = tb.state;
        const e = tb.each;
        const count = e.count;
        c.describe(it.id, .{ .role = .table, .set_size = @intCast(count) });
        const chosen = tb.rowOf(s.selected.peek());
        if (chosen) |r| c.describe(it.id, .{ .active_descendant = tb.isl.node(r.box).id });
        const picks = tb.opts.picks();
        if (tb.opts.drags()) choice.dragging(tb, c, it.id);
        if (!it.focused) return false;
        if (picks and count > 0 and c.shortcut(.{ .key = 'a', .cmd = true })) {
            choice.all(tb);
            cells_mod.all(tb);
            c.changed = true;
        }
        const k = c.input.key orelse return true;
        const view_h = if (c.rects.get(it.id)) |rect| rect.h else c.size.h;
        const page: usize = @intFromFloat(@max(1, @floor(view_h / tb.opts.row_height) - 1));
        if (k == .enter and s.selected.peek() != null) {
            _ = structure.takeKey(c);
            s.submitted.set(s.submitted.peek() +% 1);
            c.changed = true;
        } else if (structure.step(k, tb.indexOf(s.selected.peek()), count, .up, .down, page)) |to| {
            _ = structure.takeKey(c);
            c.changed = true;
            if (picks) choice.step(tb, c, to) else s.selected.set(e.key_at(e, to));
            const top = tb.opts.row_height * @as(f64, @floatFromInt(to));
            const id = c.node(index).id;
            if (structure.reveal(top, tb.opts.row_height, c.scroll.get(id) orelse 0, view_h)) |y| {
                const max = @max(0, @as(f64, tb.opts.row_height) * @as(f64, @floatFromInt(count)) - view_h);
                c.scroll.put(c.gpa, id, std.math.clamp(y, 0, max)) catch {};
            }
        } else _ = cells_mod.step(tb, c, k);
        return true;
    }

    /// The place of the item of key `k` among all the items: its row's,
    /// else found among those without rows.
    pub fn indexOf(tb: *Table, k: ?u64) ?usize {
        const want = k orelse return null;
        if (tb.rowOf(want)) |r| return r.index;
        const e = tb.each;
        for (0..e.count) |i| if (e.key_at(e, i) == want) return i;
        return null;
    }
};

pub const Row = struct {
    tb: *Table,
    key: u64,
    box: u32,
    /// Each column's cell box; `widths_mod.none` for one hidden.
    cells: []u32,
    /// The boxes of its columns that scroll past frozen ones.
    rest: ?side_mod.Rest = null,
    /// Its place among the rows; none before they are placed.
    index: u32 = std.math.maxInt(u32),
    hover: f32 = 0,

    /// The signal of whether it is chosen: the cursor's, or in the set.
    fn chosenSignal(r: *Row) *Signal(bool) {
        const s = r.tb.state;
        return if (r.tb.opts.picks()) s.rows.of(r.key) else s.chosen.of(r.key);
    }

    fn bound(r: *Row, n: *Node) void {
        // What the binding reads: whether it is chosen, and the columns.
        _ = r.chosenSignal().get();
        if (r.tb.opts.cells) {
            _ = r.tb.state.cols.get();
            cells_mod.paint(r);
        }
        r.paint(n);
    }

    fn paint(r: *Row, n: *Node) void {
        const c = r.tb.isl.c.?;
        const chosen = r.chosenSignal().peek();
        // Choosing cells, the cells show the choice, not the rows.
        var bg = structure.rowBackground(c, chosen and !r.tb.opts.cells, r.hover);
        if (bg == null and r.tb.opts.striped and r.index != std.math.maxInt(u32) and r.index % 2 == 1) bg = c.theme.text.alpha(0.03);
        n.style.background = bg;
    }

    fn answer(p: *anyopaque, c: *Context, index: u32, it: Interaction) bool {
        const r: *Row = @ptrCast(@alignCast(p));
        const tb = r.tb;
        const s = tb.state;
        const list_id = tb.isl.node(tb.list).id;
        const picks = tb.opts.picks();
        if (it.pressed and c.input.pressed) {
            if (c.focus != list_id) {
                c.focus = list_id;
                c.changed = true;
            }
            if (picks) choice.press(tb, c, r.index);
        }
        // Right-clicked outside the choice, its row is chosen for the menu.
        if (it.hovered and picks and !s.menu_keeps_selection and @import("overlay_base.zig").rightPressed(c)) {
            const col = cells_mod.colAt(tb, c);
            const inside = if (col) |k| cells_mod.chosen(tb, r.key, k) else s.rows.has(r.key);
            if (!inside) {
                cells_mod.choose(tb, r.index, col);
                c.changed = true;
            }
        }
        if (it.clicked) {
            if (picks) choice.click(tb, c, r.index) else s.selected.set(r.key);
            if (it.double_clicked) s.submitted.set(s.submitted.peek() +% 1);
            c.changed = true;
        }
        // `ui.table`'s row hover track's way (`structure.RowHover`).
        r.hover = @import("motion.zig").fade(c, it.id, "hover", 0, if (it.hovered) 1 else 0, 20);
        const chosen = r.chosenSignal().peek();
        c.describe(it.id, .{ .role = .row, .selected = chosen, .pos_in_set = r.index +% 1, .set_size = @intCast(tb.each.count) });
        r.paint(c.node(index));
        return it.hovered or it.pressed or r.hover != 0;
    }
};

/// A column's header: its title, and the arrow of the sort.
pub const Head = struct {
    tb: *Table,
    col: usize,
    box: u32,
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
        if (col.tooltip.len > 0) popover.tooltip(c, it, col.tooltip);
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
        side_mod.openRest(c, isl, tb, i, &tb.side.header);
        c.next_key_int = i;
        var st = side_mod.cellStyle(tb, i);
        st.gap = 4;
        st.control = true;
        const box = c.open(st, null);
        widgets.text(c, col.title, .{ .size = 12, .weight = .semibold, .color = th.muted });
        const title = c.nodes.items.len - 1;
        const arrow = c.leaf(controls.hidden, .none, null);
        const h = c.alloc().create(Head) catch @panic("OOM");
        h.* = .{ .tb = tb, .col = i, .box = box - isl.base, .base = st, .title = @as(u32, @intCast(title)) - isl.base, .arrow = arrow - isl.base };
        tb.heads[i] = h;
        if (tb.opts.column_widths != null and !col.row_header) widths_mod.grip(c, isl, h);
        c.end();
        isl.track(&h.box);
        isl.track(&h.title);
        isl.track(&h.arrow);
        isl.bind(box, .paint, h, Head.bound);
        if (col.row_header and tb.opts.cells) {
            const corner = c.alloc().create(cells_mod.Corner) catch @panic("OOM");
            corner.* = .{ .tb = tb, .col = i };
            isl.handle(box, .{ .paints = false }, corner, cells_mod.Corner.answer);
        } else if (col.sortable) {
            c.node(box).style.background = th.text.alpha(0);
            isl.handle(box, .{ .focusable = true, .keys = true }, h, Head.answer);
        }
    }
    side_mod.endRest(c, isl, tb, &tb.side.header);
    c.end();
    widgets.divider(c);
}
