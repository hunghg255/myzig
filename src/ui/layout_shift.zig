//! A retained island moved, as a page scrolled by an offset: nothing in
//! it changed size or place within it (`retained.keptPlaces`), so its
//! boxes move by as much as its box did, without being arranged again.
//! What comes into view is arranged (its boxes were left out of view,
//! `layout_cull.zig`); what goes out of view is left out, as arranging
//! would. Their places in `Context.rects` move with them.
//!
//! Moved, a box lands where arranging would put it, to the bit: its
//! place and the step are on a grid of 1/16 point, near enough to the
//! origin (`reach`) that adding them rounds nothing. Off it, the island
//! is arranged again.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const none = @import("node.zig").none;
const cull = @import("layout_cull.zig");
const grid = @import("grid.zig");
const layout = @import("layout.zig");

/// How far from the origin places may be: 2^18 at 1/16 point is 22
/// bits, and a sum of two such is exact in an f32.
const far: f32 = 1 << 18;

fn fine(v: f32) bool {
    return @abs(v) < far and @round(v * 16) == v * 16;
}

/// Whether the island, its places reaching `reach` from the origin, can
/// move by (dx, dy): its places land on the grid, still in reach.
pub fn can(reach: ?f32, dx: f32, dy: f32) bool {
    const r = reach orelse return false;
    return fine(dx) and fine(dy) and r + @max(@abs(dx), @abs(dy)) < far;
}

/// Box `i`'s place, and those of the boxes inside it it laid out, put in
/// `Context.rects`; `reach` takes them in, or becomes null for one off
/// the grid.
pub fn place(c: *Context, nodes: []const Node, i: u32, reach: *?f32) void {
    const n = &nodes[i];
    const isl = c.island.island.?;
    if (i -% isl.base < isl.len) c.rects.putIsland(c.gpa, n.id, i - isl.base, n.rect) catch {};
    if (reach.*) |r| reach.* = if (fine(n.rect.x) and fine(n.rect.y)) @max(r, @abs(n.rect.x), @abs(n.rect.y)) else null;
    if (n.culled) return;
    var ch = n.first_child;
    while (ch != none) : (ch = nodes[ch].next) place(c, nodes, ch, reach);
}

/// Takes the places of the boxes inside box `i` out of `Context.rects`:
/// it went out of view.
pub fn unplace(c: *Context, nodes: []const Node, i: u32) void {
    var ch = nodes[i].first_child;
    while (ch != none) : (ch = nodes[ch].next) {
        c.rects.offIsland(nodes[ch].id, ch -% c.island.island.?.base);
        if (!nodes[ch].culled) unplace(c, nodes, ch);
    }
}

/// Reached through the island (`Island.shifter`): apps without one do not
/// carry it.
pub const Fns = struct { island: *const @TypeOf(island), places: *const @TypeOf(places), can: *const @TypeOf(can), scrolled: *const @TypeOf(scrolled) };
pub const fns: Fns = .{ .island = island, .places = places, .can = can, .scrolled = scrolled };
const scrolled = @import("layout_scroll.zig").scrolled;

/// Puts the island's places in `Context.rects` anew (`retained.rects`).
fn places(c: *Context) void {
    const nodes = c.nodes.items;
    c.rects.dropIsland();
    // By the tree: a list's rows lie where they were made, among dead boxes.
    var reach: ?f32 = 0;
    var ch = nodes[c.island.box].first_child;
    while (ch != none) : (ch = nodes[ch].next) place(c, nodes, ch, &reach);
    c.rects.island_kept = true;
    c.island.island.?.reach = reach;
}

/// Moves the island in box `index`, already in its new place, by (dx, dy).
fn island(c: *Context, index: u32, dx: f32, dy: f32) void {
    const isl = c.island.island.?;
    isl.reach.? += @max(@abs(dx), @abs(dy));
    if (c.rects.island_kept) c.rects.moveIsland(dx, dy);
    children(c, index, dx, dy);
}

fn children(c: *Context, index: u32, dx: f32, dy: f32) void {
    const n = c.node(index);
    const view = c.layout_view;
    defer c.layout_view = view;
    if (n.style.clip or n.style.scroll) c.layout_view = view.intersect(n.rect);
    const keep = c.rects.island_kept;
    var ch = n.first_child;
    while (ch != none) : (ch = c.node(ch).next) {
        const cn = c.node(ch);
        // Where its parent puts it now. (A box with an offset is laid out
        // wherever it is, `layout_cull.pinNew`: one left out has none.)
        var r = cn.rect;
        r.x += dx;
        r.y += dy;
        if (cn.style.absolute) {
            move(c, ch, r, dx, dy);
        } else if (!cn.pinned and cull.on(c) and cull.outside(r, c.layout_view)) {
            if (!cn.culled) c.island.island.?.paint.inks.forget(c.nodes.items, ch);
            if (!cn.culled and keep) unplace(c, c.nodes.items, ch);
            cn.rect = r;
            cn.culled = true;
        } else if (cn.culled) {
            layout.arrangeBox(c, ch, r);
            c.island.island.?.paint.inks.forget(c.nodes.items, ch);
            // Arranged anew: its places, if they are on the grid (else
            // all are put again, `retained.rects`).
            if (keep) {
                const isl = c.island.island.?;
                place(c, c.nodes.items, ch, &isl.reach);
                if (isl.reach == null) c.rects.island_kept = false;
            }
        } else move(c, ch, r, dx, dy);
    }
}

/// Moves box `index`, arranged last frame at `r` less (dx, dy).
fn move(c: *Context, index: u32, r: types.Rect, dx: f32, dy: f32) void {
    const n = c.node(index);
    // A grid places its cells itself: arranged again, and the island's
    // places with it, next frame too.
    if (n.content == .none and grid.lookup(c, index) != null) {
        c.island.island.?.reach = null;
        c.rects.island_kept = false;
        c.island.island.?.paint.inks.forget(c.nodes.items, index);
        return layout.arrangeBox(c, index, r);
    }
    n.rect.x += dx;
    n.rect.y += dy;
    if (n.first_child != none) children(c, index, dx, dy);
}
