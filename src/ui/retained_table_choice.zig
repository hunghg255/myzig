//! The rows an island table chooses (`retained_table.zig`), as
//! `ui.table` chooses them with a selection (`selection_set.Choice`): with
//! `multiple`, a set of keys, Cmd-clicks adding rows and taking them out,
//! Shift extending from the anchor, Cmd+A choosing all, and with
//! `drag_select` a drag over the rows. Each row asks the set about its own
//! key only (`KeySet.of`), so a choice that changes paints the rows it
//! changed.
const std = @import("std");
const signals = @import("signals");
const Signal = signals.Signal;
const Context = @import("context.zig").Context;
const cells_mod = @import("table_cells.zig");
const cells = @import("retained_table_cells.zig");

/// Keys chosen, and a signal per key a row asks about.
pub const KeySet = struct {
    keys: std.AutoHashMapUnmanaged(u64, void) = .empty,
    sigs: std.AutoHashMapUnmanaged(u64, *Signal(bool)) = .empty,
    /// Counts the changes: what reads it follows the set.
    changes: Signal(u32) = .init(0),

    pub fn has(s: *const KeySet, k: u64) bool {
        return s.keys.contains(k);
    }

    pub fn count(s: *const KeySet) usize {
        return s.keys.count();
    }

    pub fn iterator(s: *const KeySet) std.AutoHashMapUnmanaged(u64, void).KeyIterator {
        return s.keys.keyIterator();
    }

    /// The signal telling whether `k` is chosen, for a row's binding. It
    /// lives as long as the set.
    pub fn of(s: *KeySet, k: u64) *Signal(bool) {
        const g = s.sigs.getOrPut(signals.allocator, k) catch @panic("OOM");
        if (!g.found_existing) {
            const sig = signals.allocator.create(Signal(bool)) catch @panic("OOM");
            sig.* = .init(s.has(k));
            g.value_ptr.* = sig;
        }
        return g.value_ptr.*;
    }

    pub fn add(s: *KeySet, k: u64) void {
        s.put(k, true);
        s.bump();
    }

    pub fn remove(s: *KeySet, k: u64) void {
        s.put(k, false);
        s.bump();
    }

    pub fn clear(s: *KeySet) void {
        s.empty();
        s.bump();
    }

    pub fn deinit(s: *KeySet) void {
        var it = s.sigs.valueIterator();
        while (it.next()) |sig| signals.allocator.destroy(sig.*);
        s.sigs.deinit(signals.allocator);
        s.keys.deinit(signals.allocator);
        s.* = .{};
    }

    fn put(s: *KeySet, k: u64, on: bool) void {
        if (on) {
            const g = s.keys.getOrPut(signals.allocator, k) catch @panic("OOM");
            if (g.found_existing) return;
        } else if (!s.keys.remove(k)) return;
        if (s.sigs.get(k)) |sig| sig.set(on);
    }

    fn empty(s: *KeySet) void {
        var it = s.keys.keyIterator();
        while (it.next()) |k| if (s.sigs.get(k.*)) |sig| sig.set(false);
        s.keys.clearRetainingCapacity();
    }

    fn bump(s: *KeySet) void {
        s.changes.set(s.changes.peek() +% 1);
    }
};

/// A drag over the rows: the row (and column, choosing cells) it began
/// on, and whether it moved.
pub const Drag = struct { row: usize, col: ?usize = null, moved: bool = false };

/// Row `i` alone, the cursor and the anchor on it.
pub fn only(tb: anytype, i: usize) void {
    const s = tb.state;
    const k = tb.each.key_at(tb.each, i);
    s.selected.set(k);
    s.anchor = k;
    s.rows.empty();
    s.rows.put(k, true);
    s.rows.bump();
}

/// The rows from the anchor to row `i` (besides those chosen, when
/// `adding`), the cursor on `i`.
pub fn extend(tb: anytype, i: usize, adding: bool) void {
    const s = tb.state;
    const e = tb.each;
    const from = tb.indexOf(s.anchor) orelse tb.indexOf(s.selected.peek()) orelse i;
    s.anchor = e.key_at(e, from);
    s.selected.set(e.key_at(e, i));
    if (!adding) s.rows.empty();
    for (@min(from, i)..@max(from, i) + 1) |j| s.rows.put(e.key_at(e, j), true);
    s.rows.bump();
}

/// Row `i` added, or taken out; the cursor and the anchor on it.
pub fn toggle(tb: anytype, i: usize) void {
    const s = tb.state;
    const k = tb.each.key_at(tb.each, i);
    s.selected.set(k);
    s.anchor = k;
    s.rows.put(k, !s.rows.has(k));
    s.rows.bump();
}

/// Every row; the cursor on the last.
pub fn all(tb: anytype) void {
    const s = tb.state;
    const e = tb.each;
    if (e.count == 0) return;
    for (0..e.count) |j| s.rows.put(e.key_at(e, j), true);
    s.anchor = e.key_at(e, 0);
    s.selected.set(e.key_at(e, e.count - 1));
    s.rows.bump();
}

/// Row `i` pressed: outside the choice it chooses as the pointer goes
/// down; inside, at the release, so a drag of the choice keeps it.
pub fn press(tb: anytype, c: *Context, i: usize) void {
    const s = tb.state;
    const adding = c.input.adding();
    const col = cells.colAt(tb, c);
    const key = tb.each.key_at(tb.each, i);
    const inside = if (col) |k| cells.chosen(tb, key, k) else s.rows.has(key);
    if (c.input.shift) cells.extend(tb, i, col, adding) else if (adding) toggle(tb, i) else if (!inside) cells.choose(tb, i, col);
    tb.drag = if (c.input.shift)
        .{ .row = tb.indexOf(s.anchor) orelse i, .col = if (s.cols.peek()) |cs| cs[0] else col }
    else
        .{ .row = i, .col = col };
}

/// Row `i` clicked: a plain click that did not drag chooses it alone.
pub fn click(tb: anytype, c: *Context, i: usize) void {
    const moved = if (tb.drag) |d| d.moved else false;
    if (!c.input.shift and !c.input.adding() and !moved) cells.choose(tb, i, cells.colAt(tb, c));
}

/// The keys moved the cursor to row `to`: Shift extends from the anchor.
pub fn step(tb: anytype, c: *Context, to: usize) void {
    const s = tb.state;
    if (c.input.shift) {
        if (s.anchor == null) s.anchor = tb.each.key_at(tb.each, to);
        extend(tb, to, false);
    } else {
        only(tb, to);
        // One row, and one column.
        if (s.cols.peek()) |cs| s.cols.set(.{ cs[1], cs[1] });
    }
}

/// While a press drags over the rows of list `id`: the rows from where
/// it began to the one under the pointer, the list scrolled at its edges.
pub fn dragging(tb: anytype, c: *Context, id: u64) void {
    const d = if (tb.drag) |*x| x else return;
    if (!c.input.down or c.input.pressed) return;
    _ = cells_mod.autoScroll(c, id);
    const col_now = cells.dragCol(tb, c, d);
    const row = cells_mod.rowAt(c, id, tb.opts.row_height, tb.each.count) orelse return;
    if (row != d.row or !std.meta.eql(col_now, d.col)) d.moved = true;
    if (!d.moved) return;
    const s = tb.state;
    const e = tb.each;
    const cols = cells.dragCols(tb, d.*, col_now);
    if (s.selected.peek() == e.key_at(e, row) and s.anchor == e.key_at(e, d.row) and std.meta.eql(s.cols.peek(), cols)) return;
    s.anchor = e.key_at(e, d.row);
    extend(tb, row, false);
    if (tb.opts.cells) s.cols.set(cols);
    c.changed = true;
}
