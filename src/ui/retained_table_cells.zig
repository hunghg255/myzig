//! Blocks of cells chosen in an island table (`retained_table.zig`), as
//! `ui.table` chooses them with `cells`: the rows chosen (`KeySet`) times
//! a run of columns (`TableState.cols`), by clicks, Shift, drags, Left and
//! Right; a row header's column chooses whole rows. The cells chosen show
//! in the accent's place, each row painting its own as the choice changes.
const std = @import("std");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const cells_mod = @import("table_cells.zig");
const structure = @import("structure.zig");
const retained = @import("retained.zig");
const table_mod = @import("retained_table.zig");
const choice = @import("retained_table_choice.zig");
const Interaction = retained.Interaction;
const Table = table_mod.Table;

/// The column under the pointer, choosing cells.
pub fn colAt(tb: *Table, c: *Context) ?usize {
    if (!tb.opts.cells) return null;
    const id = c.nodes.items[tb.isl.base + tb.list].id;
    return cells_mod.colAt(c, id, tb.columns, tb.side.at.frozen, tb.side.at.x);
}

/// Every column.
fn every(tb: *const Table) [2]usize {
    return .{ 0, tb.columns.len - 1 };
}

/// Row `i` alone, and column `col` (a row header's, every column).
pub fn choose(tb: *Table, i: usize, col: ?usize) void {
    choice.only(tb, i);
    const k = col orelse return;
    tb.state.cols.set(if (tb.columns[k].row_header) every(tb) else .{ k, k });
}

/// The rows from the anchor to row `i`, and the columns from the first
/// chosen to `col` (from a row header, whole rows).
pub fn extend(tb: *Table, i: usize, col: ?usize, adding: bool) void {
    choice.extend(tb, i, adding);
    const k = col orelse return;
    const s = tb.state;
    const whole = tb.columns[k].row_header;
    const from = if (whole) 0 else if (s.cols.peek()) |cs| cs[0] else k;
    s.cols.set(.{ from, if (whole) tb.columns.len - 1 else k });
}

/// Whether the cell of the item of key `key` and column `col` is chosen.
pub fn chosen(tb: *const Table, key: u64, col: usize) bool {
    const s = tb.state;
    const cs = s.cols.peek() orelse return false;
    const r = cells_mod.span(cs[0], cs[1]);
    return s.rows.has(key) and col >= r[0] and col <= r[1];
}

/// Cmd+A: every column too.
pub fn all(tb: *Table) void {
    if (tb.opts.cells and tb.columns.len > 0) tb.state.cols.set(every(tb));
}

/// Left and Right move the column chosen (skipping hidden ones), Shift
/// extends the run, and a column under the frozen ones comes out.
pub fn step(tb: *Table, c: *Context, k: @import("context.zig").Key) bool {
    if (!tb.opts.cells or tb.columns.len == 0 or (k != .left and k != .right)) return false;
    _ = structure.takeKey(c);
    c.changed = true;
    const s = tb.state;
    const columns = tb.columns;
    const cs = s.cols.peek() orelse [2]usize{ 0, 0 };
    var to = @min(cs[1], columns.len - 1);
    var remaining = columns.len;
    while (remaining > 0) : (remaining -= 1) {
        const next = if (k == .left) to -| 1 else @min(columns.len - 1, to + 1);
        if (next == to) break;
        to = next;
        if (!columns[to].hidden) break;
    }
    if (columns[to].hidden) to = cs[1];
    s.cols.set(if (c.input.shift) .{ cs[0], to } else .{ to, to });
    tb.side.at.reveal(c, columns, to);
    const e = tb.each;
    if (s.selected.peek() == null and e.count > 0) {
        s.selected.set(e.key_at(e, 0));
        s.anchor = e.key_at(e, 0);
    }
    return true;
}

/// A drag choosing cells: the column it is over, scrolling sideways near
/// the edges as it goes (not from a row header, whose rows are whole).
pub fn dragCol(tb: *Table, c: *Context, d: *choice.Drag) ?usize {
    if (!tb.opts.cells) return null;
    if (d.col) |k| if (!tb.columns[k].row_header) cells_mod.autoScrollSideways(c, tb.side.at, k < tb.side.at.frozen);
    return colAt(tb, c);
}

/// The columns a drag from `d` to column `col` chooses.
pub fn dragCols(tb: *const Table, d: choice.Drag, col: ?usize) ?[2]usize {
    const whole = if (d.col) |k| tb.columns[k].row_header else false;
    return if (whole) every(tb) else if (col) |k| .{ d.col orelse k, k } else tb.state.cols.peek();
}

/// A row header's header: a click chooses every row and column.
pub const Corner = struct {
    tb: *Table,
    col: usize,

    pub fn answer(p: *anyopaque, c: *Context, _: u32, it: Interaction) bool {
        const h: *Corner = @ptrCast(@alignCast(p));
        const tb = h.tb;
        const e = tb.each;
        c.describe(it.id, .{ .role = .column_header, .label = tb.columns[h.col].title });
        if (it.clicked and e.count > 0) {
            choice.all(tb);
            tb.state.cols.set(every(tb));
            c.changed = true;
        }
        return it.hovered or it.pressed;
    }
};

/// The cells of row `r` show the choice; its own background shows the
/// hover alone.
pub fn paint(r: *table_mod.Row) void {
    const tb = r.tb;
    const isl = tb.isl;
    const c = isl.c.?;
    // The row's own signal: it changes before the set's keys do.
    const row = tb.state.rows.of(r.key).peek();
    const span = if (tb.state.cols.peek()) |cs| cells_mod.span(cs[0], cs[1]) else null;
    for (r.cells, 0..) |cell, k| {
        if (cell == @import("retained_table_widths.zig").none) continue;
        const in = if (span) |sp| k >= sp[0] and k <= sp[1] else false;
        const bg = if (row and in) c.theme.surface_hover else null;
        const n: *Node = &c.nodes.items[isl.base + cell];
        if (std.meta.eql(n.style.background, bg)) continue;
        isl.node(cell).style.background = bg;
    }
}
