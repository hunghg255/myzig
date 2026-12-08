//! The widths of an island table's columns (`retained_table.zig`): a grip
//! at each header's trailing edge, as `ui.table`'s with `column_widths`,
//! dragged or moved by the keys. A new width is written to the header's
//! box and to that column's cell in each row made, which are measured
//! again; nothing is built again, and rows made later read it.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const widgets = @import("widgets.zig");
const direction = @import("direction.zig");
const base = @import("overlay_base.zig");
const retained = @import("retained.zig");
const table_mod = @import("retained_table.zig");
const side = @import("retained_table_side.zig");
const Island = retained.Island;
const Node = @import("node.zig").Node;
const Interaction = retained.Interaction;

/// `columns` with the app's `widths` (when given), clamped as `ui.table`
/// clamps them, in the island's memory.
pub fn given(c: *Context, columns: []const table_mod.Column, widths: ?[]f32) []table_mod.Column {
    const copy = c.alloc().dupe(table_mod.Column, columns) catch @panic("OOM");
    const ws = widths orelse return copy;
    std.debug.assert(ws.len == columns.len);
    for (copy, ws) |*col, w| col.width = if (w > 0) clamp(col.*, w) else 0;
    return copy;
}

fn clamp(col: table_mod.Column, w: f32) f32 {
    return std.math.clamp(w, @max(1, col.min_width), @max(col.min_width, col.max_width));
}

/// Gives column `k` width `w`: the app's slice, the header, and the cell
/// of each row made, which are measured again.
pub fn set(tb: *table_mod.Table, k: usize, w: f32) void {
    const isl = tb.isl;
    tb.opts.column_widths.?[k] = w;
    const s = tb.state;
    s.resized.set(s.resized.peek() +% 1);
    // Sideways, the room the others share changes too.
    if (tb.opts.sideways or tb.opts.frozen > 0) return side.resize(tb, k, w);
    tb.columns[k].width = w;
    if (tb.heads[k]) |h| {
        h.base.width = .{ .px = w };
        isl.node(h.box).style.width = .{ .px = w };
        isl.resized(h.box);
    }
    for (tb.each.order.items) |er| {
        const r: *table_mod.Row = @ptrCast(@alignCast(er.data.?));
        const cell = r.cells[k];
        if (cell == none) continue;
        isl.node(cell).style.width = .{ .px = w };
        isl.resized(cell);
    }
}

/// A column with no cell box (hidden).
pub const none = std.math.maxInt(u32);

/// The grip of header `head`, in it: at its trailing edge, as `ui.table`
/// places its grip from the last frame's layout, and hidden while the
/// header has none.
pub fn grip(c: *Context, isl: *Island, head: *table_mod.Head) void {
    const leaf = c.leaf(.{ .absolute = true }, .none, "resize");
    const g = c.alloc().create(Grip) catch @panic("OOM");
    g.* = .{ .head = head, .rel = leaf - isl.base };
    if (c.rects.get(c.node(isl.base + head.box).id)) |r| g.place(c, c.node(leaf), r);
    isl.track(&g.rel);
    isl.handle(leaf, .{ .focusable = true, .watch = Grip.watch }, g, Grip.answer);
}

const Grip = struct {
    head: *table_mod.Head,
    rel: u32,
    /// The header's width it was placed by; none yet.
    shown: f32 = -1,
    /// Where a drag began, and the width then.
    origin: f32 = 0,
    initial: f32 = 0,

    /// The header's box, as the last frame laid it out.
    fn rect(g: *Grip) ?types.Rect {
        const c = g.head.tb.isl.c.?;
        return c.rects.get(c.nodes.items[g.head.tb.isl.base + g.head.box].id);
    }

    /// At the trailing edge of a header `r` wide.
    fn place(g: *Grip, c: *Context, n: *Node, r: types.Rect) void {
        const head = c.node(g.head.tb.isl.base + g.head.box);
        n.style = .{ .absolute = true, .offset = .{ .x = @max(0, r.w - head.style.padding.left - 6) }, .width = .{ .px = 6 }, .height = .fill, .background = c.theme.border };
        g.shown = r.w;
    }

    /// Answered when the header's width moved since it was placed.
    fn watch(p: *anyopaque) bool {
        const g: *Grip = @ptrCast(@alignCast(p));
        const r = g.rect() orelse return false;
        return r.w != g.shown;
    }

    fn answer(p: *anyopaque, c: *Context, index: u32, it: Interaction) bool {
        const g: *Grip = @ptrCast(@alignCast(p));
        const tb = g.head.tb;
        const isl = tb.isl;
        const col = tb.columns[g.head.col];
        const r = g.rect() orelse return false;
        const head = isl.base + g.head.box;
        const moved = g.shown != r.w;
        g.place(c, c.node(index), r);
        if (moved) isl.resized(g.rel);
        c.describe(it.id, .{ .role = .splitter, .label = c.print("Resize {s}", .{col.title}), .vertical = true });
        widgets.focusRing(c, index, it);
        if (it.hovered or it.pressed) c.cursor = .resize_left_right;
        if (it.pressed and c.input.pressed) {
            g.origin = c.input.mouse.x;
            g.initial = r.w;
        }
        const rtl = direction.of(c, head) == .rtl;
        var wanted: ?f32 = null;
        if (it.pressed) wanted = g.initial + (c.input.mouse.x - g.origin) * @as(f32, if (rtl) -1 else 1);
        if (it.focused) {
            if (base.takeKey(c, .left)) wanted = r.w + @as(f32, if (rtl) 10 else -10);
            if (base.takeKey(c, .right)) wanted = r.w + @as(f32, if (rtl) -10 else 10);
            if (base.takeKey(c, .home)) wanted = col.min_width;
            if (base.takeKey(c, .end)) wanted = col.max_width;
        }
        if (wanted) |v| {
            const next = clamp(col, v);
            if (next != tb.opts.column_widths.?[g.head.col]) {
                set(tb, g.head.col, next);
                c.changed = true;
            }
        }
        return it.hovered or it.pressed or it.focused;
    }
};
