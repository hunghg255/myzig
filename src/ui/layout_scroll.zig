//! A retained island whose scrolling boxes scrolled, or whose boxes
//! `Island.offsetTo` moved, since it was arranged, in the same place
//! (`retained.keptPlaces`): its boxes move without being arranged again,
//! as `layout_shift.zig` moves an island whose box moved.
//!
//! One walk moves each box once, by the sum of what moves it: what the
//! boxes it is in scrolled and their offsets. (A table's frozen cell
//! scrolls with its row and is offset back: it stays.) Only the boxes
//! holding one that moved are walked. A box that moves with all it holds
//! keeps its ink (`paint_ink.Held`), moved as far.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const none = @import("node.zig").none;
const cull = @import("layout_cull.zig");
const grid = @import("grid.zig");
const layout = @import("layout.zig");
const shift = @import("layout_shift.zig");
const Island = @import("retained.zig").Island;

/// What moves the island's boxes, by their index from its first: by
/// their own offset (`own`), what they hold by their scrolling (`kids`),
/// and whether one inside them moves (`path`).
const Walk = struct {
    base: u32,
    own: [][2]f32,
    kids: [][2]f32,
    path: []bool,
    held: *@import("paint_ink.zig").Held,
    /// A grid was arranged: the island's places are put anew next frame too.
    grid: bool = false,
    /// `Context.rects` holds the island's places, moved with them; how far
    /// they reach (`layout_shift.place`).
    keep: bool,
    reach: ?f32,
    /// A box may be a grid (`grid.any`).
    grids: bool,

    fn rel(w: *const Walk, i: u32) ?u32 {
        const r = i -% w.base;
        return if (r < w.path.len) r else null;
    }

    /// Box `i` and those it is in hold one that moves.
    fn up(w: *Walk, c: *Context, i: u32) void {
        var a = i;
        while (w.rel(a)) |r| : (a = c.nodes.items[a].parent) {
            if (w.path[r]) return;
            w.path[r] = true;
        }
    }
};

/// The island in box `index`, where the last frame arranged it, with
/// only its scrolling boxes' offsets changed and boxes `Island.offsetTo`
/// moved. False, having moved nothing, when a move is off the grid or a
/// box is not where it was: it is arranged again.
pub fn scrolled(c: *Context, index: u32) bool {
    const isl = c.island.island.?;
    defer isl.offsets.clearRetainingCapacity();
    const nodes = c.nodes.items;
    var reach = isl.reach orelse return false;
    for (isl.marks.items) |m| {
        const i = isl.base + m.rel;
        if (i >= nodes.len or nodes[i].id != m.id) return false;
        const limit = m.limit orelse return false;
        const d: f32 = @floatCast(m.offset - @min(c.scroll.get(m.id) orelse 0, limit));
        if (!shift.can(reach, d, 0)) return false;
        reach += @abs(d);
    }
    for (isl.offsets.items) |o| {
        if (isl.base + o.rel >= nodes.len or nodes[isl.base + o.rel].culled or !shift.can(reach, o.dx, o.dy)) return false;
        reach += @max(@abs(o.dx), @abs(o.dy));
    }
    const a = c.alloc();
    var w: Walk = .{
        .base = isl.base,
        .own = a.alloc([2]f32, isl.len) catch return false,
        .kids = a.alloc([2]f32, isl.len) catch return false,
        .path = a.alloc(bool, isl.len) catch return false,
        .held = &isl.paint.inks,
        .keep = c.rects.island_kept,
        .reach = reach,
        .grids = grid.any(c),
    };
    @memset(w.own, .{ 0, 0 });
    @memset(w.kids, .{ 0, 0 });
    @memset(w.path, false);
    for (isl.marks.items) |*m| {
        const i = isl.base + m.rel;
        const limit = m.limit.?;
        c.scroll_limit.put(c.gpa, m.id, limit) catch {};
        // As arranging keeps an offset within its content.
        const now = @min(c.scroll.get(m.id) orelse 0, limit);
        if (c.scroll.getPtr(m.id)) |at| at.* = now;
        const d: f32 = @floatCast(m.offset - now);
        m.offset = now;
        if (d == 0 or nodes[i].culled) continue;
        w.kids[m.rel] = if (nodes[i].style.direction == .row) .{ d, 0 } else .{ 0, d };
        w.up(c, i);
        // What it holds moved, not it.
        w.held.forgetUp(nodes, i);
    }
    for (isl.offsets.items) |o| {
        w.own[o.rel][0] += o.dx;
        w.own[o.rel][1] += o.dy;
        w.up(c, isl.base + o.rel);
        // It moved otherwise than the box it is in.
        if (nodes[isl.base + o.rel].parent != none) w.held.forgetUp(nodes, nodes[isl.base + o.rel].parent);
    }
    const view = c.layout_view;
    defer c.layout_view = view;
    walk(c, &w, index, if (w.rel(index)) |r| w.kids[r] else .{ 0, 0 });
    isl.reach = if (w.grid) null else w.reach;
    // Their places moved with them, or are put again (`retained.rects`).
    if (w.grid or w.reach == null) c.rects.island_kept = false;
    c.island.shifted = true;
    return true;
}

/// Moves the boxes inside box `index` (in place) by `d` and what moves
/// each.
fn walk(c: *Context, w: *Walk, index: u32, d: [2]f32) void {
    const n = c.node(index);
    if (n.style.clip or n.style.scroll) c.layout_view = c.layout_view.intersect(n.rect);
    const view = c.layout_view;
    var ch = n.first_child;
    while (ch != none) : (ch = c.node(ch).next) {
        const cn = c.node(ch);
        const r = w.rel(ch);
        const own = if (r) |k| w.own[k] else [2]f32{ 0, 0 };
        const dx = d[0] + own[0];
        const dy = d[1] + own[1];
        if (dx == 0 and dy == 0 and !(if (r) |k| w.path[k] else false)) continue;
        // Where its parent puts it now. (A box with an offset is laid out
        // wherever it is, `layout_cull.pinNew`: one left out has none.)
        var to = cn.rect;
        to.x += dx;
        to.y += dy;
        if (!cn.style.absolute and !cn.pinned and cull.on(c) and cull.outside(to, view)) {
            if (!cn.culled) w.held.forget(c.nodes.items, ch);
            if (!cn.culled and w.keep) shift.unplace(c, c.nodes.items, ch);
            if (w.keep) c.rects.moveIslandBox(ch -% w.base, to);
            cn.rect = to;
            cn.culled = true;
        } else if (cn.culled or (w.grids and cn.content == .none and grid.lookup(c, ch) != null)) {
            // Come into view, or a grid, which places its cells itself:
            // arranged (a grid's next frame too).
            if (!cn.culled) w.grid = true;
            layout.arrangeBox(c, ch, to);
            w.held.forget(c.nodes.items, ch);
            if (w.keep) shift.place(c, c.nodes.items, ch, &w.reach);
        } else {
            cn.rect = to;
            w.held.move(ch, dx, dy);
            if (w.keep) c.rects.moveIslandBox(ch -% w.base, to);
            if (cn.first_child != none) {
                const kids = if (r) |k| w.kids[k] else [2]f32{ 0, 0 };
                walk(c, w, ch, .{ dx + kids[0], dy + kids[1] });
                c.layout_view = view;
            }
        }
    }
}
