//! The cells' context menu of an island table (`retained_table.zig`), as
//! `ui.table`'s `cell_menu`: a right-click over a cell, which what the
//! cell holds did not take, opens it at the pointer; the menu, an overlay,
//! is built each frame it shows. A box after the rows answers it, after
//! the cells' own handlers, as `ui.table` asks once a cell is built.
const std = @import("std");
const Context = @import("context.zig").Context;
const menu_mod = @import("menu.zig");
const base = @import("overlay_base.zig");
const retained = @import("retained.zig");
const table_mod = @import("retained_table.zig");
const Island = retained.Island;
const Interaction = retained.Interaction;
const Table = table_mod.Table;

/// Builds the menu of the cell of the item of key `key` and column `col`
/// into `m`.
pub const CellMenu = struct {
    ctx: *anyopaque,
    build: *const fn (ctx: *anyopaque, m: *menu_mod.MenuPanel, key: u64, col: usize) void,
};

/// The box that answers the menu, made after the rows.
pub fn make(c: *Context, isl: *Island, tb: *Table) void {
    if (tb.opts.cell_menu == null) return;
    const leaf = c.leaf(.{ .absolute = true }, .none, null);
    isl.handle(leaf, .{ .passive = true, .paints = false, .watch = watch }, tb, answer);
}

fn watch(p: *anyopaque) bool {
    const tb: *Table = @ptrCast(@alignCast(p));
    return base.rightPressed(tb.isl.c.?) or tb.state.cell_menu.isOpen();
}

fn answer(p: *anyopaque, c: *Context, _: u32, _: Interaction) bool {
    const tb: *Table = @ptrCast(@alignCast(p));
    const s = tb.state;
    const cm = tb.opts.cell_menu.?;
    if (!s.cell_menu.isOpen() and base.rightPressed(c)) if (cellAt(tb, c)) |at| {
        c.input.right_pressed = false;
        s.cell_menu.openAt(c.input.mouse);
        s.menu_cell = at;
        c.changed = true;
    };
    if (menu_mod.menu(c, &s.cell_menu)) |panel| {
        cm.build(cm.ctx, panel, s.menu_cell.key, s.menu_cell.col);
        // A menu without items does not open.
        if (panel.count == 0) s.cell_menu.close();
        panel.end();
    }
    return false;
}

/// The cell under the pointer, among the rows made: a frozen one over one
/// scrolled under it. None out of the table's view.
fn cellAt(tb: *Table, c: *Context) ?table_mod.MenuCell {
    const mouse = c.input.mouse;
    const nodes = c.nodes.items;
    const list = c.rects.get(nodes[tb.isl.base + tb.list].id) orelse return null;
    if (!list.contains(mouse)) return null;
    if (tb.opts.sideways or tb.opts.frozen > 0) {
        const view = c.rects.get(nodes[tb.isl.base + tb.side.scroller].id) orelse return null;
        if (!view.contains(mouse)) return null;
    }
    for (tb.each.order.items) |er| {
        const r: *table_mod.Row = @ptrCast(@alignCast(er.data.?));
        const row = c.rects.get(nodes[tb.isl.base + r.box].id) orelse continue;
        if (mouse.y < row.y or mouse.y >= row.y + row.h) continue;
        for (r.cells, 0..) |cell, k| {
            if (cell == @import("retained_table_widths.zig").none) continue;
            const rect = c.rects.get(nodes[tb.isl.base + cell].id) orelse continue;
            if (rect.contains(mouse)) return .{ .key = r.key, .col = k };
        }
    }
    return null;
}
