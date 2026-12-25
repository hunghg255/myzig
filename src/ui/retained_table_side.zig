//! An island table scrolling sideways (`retained_table.zig`), its first
//! columns frozen, as `ui.table`'s `sideways` and `frozen`
//! (`table_columns.Sideways`). The boxes are made once: the columns that
//! scroll past the frozen ones are in a box of their own in each row,
//! made whenever columns are frozen, which stands aside (it neither moves
//! nor clips what it holds) while the table is too narrow to freeze them.
//! As the table's width or its sideways offset changes, the widths and
//! offsets are written to the header and the rows made; nothing is built
//! again.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const column_mod = @import("table_columns.zig");
const retained = @import("retained.zig");
const table_mod = @import("retained_table.zig");
const Island = retained.Island;
const Interaction = retained.Interaction;
const Column = table_mod.Column;
const Table = table_mod.Table;

/// The boxes of a row's (or the header's) columns that scroll: the box
/// clipped, the box in it that moves, and the line along the frozen ones.
pub const Rest = struct {
    outer: u32,
    inner: u32,
    edge: u32,
};

/// How the table scrolls sideways: what it was laid out for.
pub const Side = struct {
    /// The columns as given (a width of 0 shares the room).
    given: []Column = &.{},
    at: column_mod.Sideways = .{},
    /// The columns before the box of those that scroll: `frozen`, when
    /// any column comes after them.
    split: usize = 0,
    /// The box scrolling sideways, and the box of the columns in it.
    scroller: u32 = 0,
    body: u32 = 0,
    /// The sideways offset it was laid out for, as the app's scroll had it.
    raw_x: f32 = 0,
    header: ?Rest = null,
};

/// Opens the box scrolling sideways and the column of the header and rows
/// in it, for a table that scrolls sideways; `end` closes them.
pub fn open(c: *Context, isl: *Island, tb: *Table) u32 {
    const o = tb.opts;
    const view = if (c.rects.get(c.peekId(null))) |r| r.w else c.size.w;
    const outer = c.open(.{ .direction = .row, .width = o.width, .height = o.height, .scroll = true, .align_items = .stretch }, null);
    const sd = &tb.side;
    sd.given = tb.columns;
    tb.columns = c.alloc().dupe(Column, sd.given) catch @panic("OOM");
    sd.split = 0;
    if (o.frozen > 0) for (sd.given, 0..) |col, i| {
        if (i >= o.frozen and !col.hidden) sd.split = o.frozen;
    };
    sd.scroller = outer - isl.base;
    isl.track(&sd.scroller);
    fit(c, tb, view);
    const body = c.open(.{ .direction = .column, .width = .{ .px = sd.at.total() }, .height = .fill }, null);
    sd.body = body - isl.base;
    isl.track(&sd.body);
    isl.handle(outer, .{ .passive = true, .paints = false, .watch = watch }, tb, answer);
    return outer;
}

pub fn end(c: *Context) void {
    c.end();
}

/// The columns' widths and where they go in a box `view` wide, scrolled
/// as the app's scroll says.
fn fit(c: *Context, tb: *Table, view: f32) void {
    const sd = &tb.side;
    const id = c.nodes.items[tb.isl.base + sd.scroller].id;
    // As the table made it; its scroll is the box's, not the next one's.
    const fitted = column_mod.sideways(c, sd.given, tb.opts.frozen, view);
    var f = fitted.side;
    f.id = id;
    sd.raw_x = @floatCast(c.scroll.get(id) orelse 0);
    f.x = std.math.clamp(sd.raw_x, 0, f.total() - view);
    sd.at = f;
    for (tb.columns, fitted.columns) |*col, k| col.width = k.width;
}

/// The view's width and the app's scroll, as they are now.
fn now(tb: *Table) struct { view: f32, x: f32 } {
    const c = tb.isl.c.?;
    const id = c.nodes.items[tb.isl.base + tb.side.scroller].id;
    return .{ .view = if (c.rects.get(id)) |r| r.w else c.size.w, .x = @floatCast(c.scroll.get(id) orelse 0) };
}

fn watch(p: *anyopaque) bool {
    const tb: *Table = @ptrCast(@alignCast(p));
    const n = now(tb);
    return n.view != tb.side.at.view or n.x != tb.side.raw_x;
}

fn answer(p: *anyopaque, c: *Context, _: u32, _: Interaction) bool {
    const tb: *Table = @ptrCast(@alignCast(p));
    const n = now(tb);
    if (n.view == tb.side.at.view and n.x == tb.side.raw_x) return false;
    fit(c, tb, n.view);
    apply(tb);
    return false;
}

/// The widths, a column given width `w` (`retained_table_widths.zig`).
pub fn resize(tb: *Table, k: usize, w: f32) void {
    tb.side.given[k].width = w;
    fit(tb.isl.c.?, tb, tb.side.at.view);
    apply(tb);
}

/// Column `k`'s cell as `ui.table` makes it: frozen, it stays as the
/// others scroll.
pub fn cellStyle(tb: *const Table, k: usize) types.Style {
    var st = column_mod.cellStyle(tb.columns[k]);
    if (tb.opts.sideways or tb.opts.frozen > 0) if (k < tb.side.at.frozen) {
        st.offset.x = tb.side.at.x;
    };
    return st;
}

/// The styles of a row's boxes of the columns that scroll: as
/// `Sideways.openRest` makes them while columns are frozen, else boxes
/// that change nothing.
fn restStyles(tb: *const Table) [3]types.Style {
    const a = tb.side.at;
    const c = tb.isl.c.?;
    if (a.frozen > 0) return .{
        .{ .direction = .row, .width = .{ .px = a.rest_w }, .align_items = .stretch, .clip = true, .offset = .{ .x = a.x } },
        .{ .direction = .row, .width = .{ .px = a.rest_w }, .align_items = .stretch, .offset = .{ .x = -a.x } },
        // As large either way: shown or not, it paints, without arranging.
        .{ .absolute = true, .width = .{ .px = 1 }, .height = .fill, .background = if (a.x > 0) c.theme.border else null },
    };
    var before: f32 = 0;
    for (tb.columns[0..tb.side.split]) |col| {
        if (!col.hidden) before += col.width;
    }
    const w: types.Length = .{ .px = a.total() - before };
    return .{
        .{ .direction = .row, .width = w, .align_items = .stretch },
        .{ .direction = .row, .width = w, .align_items = .stretch },
        .{ .absolute = true },
    };
}

/// Opens the boxes of the columns that scroll, before column `k`, when
/// they start there.
pub fn openRest(c: *Context, isl: *Island, tb: *const Table, k: usize, rest: *?Rest) void {
    if (rest.* != null or tb.side.split == 0 or k < tb.side.split) return;
    const st = restStyles(tb);
    const outer = c.open(st[0], "rest");
    const inner = c.open(st[1], null);
    rest.* = .{ .outer = outer - isl.base, .inner = inner - isl.base, .edge = 0 };
}

/// Closes them, with the line along the frozen columns.
pub fn endRest(c: *Context, isl: *Island, tb: *const Table, rest: *?Rest) void {
    const r = if (rest.*) |*x| x else return;
    c.end();
    r.edge = c.leaf(restStyles(tb)[2], .none, "edge") - isl.base;
    c.end();
    isl.track(&r.outer);
    isl.track(&r.inner);
    isl.track(&r.edge);
}

/// Writes the widths and offsets to the header and the rows made: each
/// column's style made once, not once a row.
pub fn apply(tb: *Table) void {
    const isl = tb.isl;
    put(isl, tb.side.body, .{ .direction = .column, .width = .{ .px = tb.side.at.total() }, .height = .fill });
    const styles = isl.c.?.alloc().alloc(types.Style, tb.columns.len) catch @panic("OOM");
    for (styles, 0..) |*st, k| st.* = cellStyle(tb, k);
    const rest = restStyles(tb);
    for (tb.heads) |head| if (head) |h| {
        const st = &styles[h.col];
        h.base.width = st.width;
        h.base.offset = st.offset;
        place(isl, h.box, st);
    };
    putRest(tb, tb.side.header, &rest);
    for (tb.each.order.items) |er| {
        const r: *table_mod.Row = @ptrCast(@alignCast(er.data.?));
        for (r.cells, 0..) |cell, k| if (cell != @import("retained_table_widths.zig").none) place(isl, cell, &styles[k]);
        putRest(tb, r.rest, &rest);
    }
}

fn putRest(tb: *Table, rest: ?Rest, st: *const [3]types.Style) void {
    const r = rest orelse return;
    for ([_]u32{ r.outer, r.inner, r.edge }, st) |rel, *s| {
        // Made of `restStyles` (`openRest`): the fields it sets decide.
        const n = &tb.isl.c.?.nodes.items[tb.isl.base + rel];
        const same = std.meta.eql(n.style.width, s.width) and std.meta.eql(n.style.height, s.height) and n.style.clip == s.clip and
            n.style.absolute == s.absolute and n.style.direction == s.direction and n.style.align_items == s.align_items;
        if (!same) put(tb.isl, rel, s.*) else {
            if (!std.meta.eql(n.style.background, s.background)) tb.isl.node(rel).style.background = s.background;
            tb.isl.offsetTo(rel, s.offset);
        }
    }
}

/// Box `rel` given `st`'s width and offset: measured again when its
/// width changed, else moved (`Island.offsetTo`).
fn place(isl: *Island, rel: u32, st: *const types.Style) void {
    const n = &isl.c.?.nodes.items[isl.base + rel];
    if (!std.meta.eql(n.style.width, st.width)) {
        isl.node(rel).style.width = st.width;
        isl.resized(rel);
    }
    isl.offsetTo(rel, st.offset);
}

/// Box `rel` given style `st`: measured again when more than its offset
/// and background changed, painted again when its background did, and
/// moved.
fn put(isl: *Island, rel: u32, st: types.Style) void {
    const n = &isl.c.?.nodes.items[isl.base + rel];
    var same = n.style;
    same.offset = st.offset;
    same.background = st.background;
    if (!std.meta.eql(same, st)) {
        var to = st;
        to.offset = n.style.offset;
        isl.node(rel).style = to;
        isl.resized(rel);
    } else if (!std.meta.eql(n.style.background, st.background)) isl.node(rel).style.background = st.background;
    isl.offsetTo(rel, st.offset);
}
