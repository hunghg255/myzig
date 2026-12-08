//! Rows measured without their boxes until they are arranged: a long
//! list a view builds whole every frame shows a screenful, yet measuring
//! asked every text of every row for its width. A box of a fixed height
//! that fills its parent's width is as tall, and as wide, whatever its
//! boxes measure; only its width measured from its content changes, and
//! when nothing reads that (`free`), its boxes are measured once it is
//! arranged (`resolve`), out of view not at all (`layout_cull.zig`).
//!
//! What a box's measured width reaches: its parent's measured width, and
//! its own place where it is neither stretched nor filling (`crossSize`,
//! `hypOf`). The root's size is the window's. A box is `free` when its
//! parent is and it fills its parent's width; then its measured width,
//! and its width before its minimum and maximum, reach nothing. Its
//! children are free too, unless what it does with their sizes reads
//! them: scrolling (its ink), lining up baselines, a grid, a retained
//! island (kept sizes).
//!
//! Left out: a box with wrapping text inside it (its children's widths
//! decide whether it is measured again at its width, `Node.flexible`),
//! one laid out wherever it is (`Node.pinned`), one scrolling, a grid.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const none = @import("node.zig").none;
const layout = @import("layout.zig");
const baseline = @import("layout_baseline.zig");
const cull = @import("layout_cull.zig");
const grid = @import("grid.zig");

/// Whether the children of free box `index` may be free.
pub fn passes(c: *Context, index: u32) bool {
    const st = &c.node(index).style;
    return !st.scroll and !baseline.lines(st.*) and !inIsland(c, index);
}

fn inIsland(c: *const Context, index: u32) bool {
    return index == c.island.box or index -% 1 < c.island.kept;
}

/// Measures child `index` of a box whose children may be free.
pub fn child(c: *Context, index: u32, avail_w: f32) types.Size {
    const n = c.node(index);
    if (n.style.width != .fill or n.style.absolute) return layout.measure(c, index, avail_w);
    if (!leaves(c, index, n)) return layout.measureIn(c, index, avail_w, true);
    if (c.layout_pass != 0 and n.pass == c.layout_pass and n.measured_at == avail_w and !c.layout_cache.off) return n.measured;
    // Its height is its own; its width from its content, nothing reads.
    const size = layout.finish(c, index, .{}, false);
    const m = c.node(index);
    m.measured_at = avail_w;
    m.pass = c.layout_pass;
    m.stale = false;
    m.lazy = true;
    return size;
}

/// Whether free box `index` may leave its boxes out of its measure.
fn leaves(c: *Context, index: u32, n: *const Node) bool {
    return n.style.height == .px and n.content == .none and n.first_child != none and !n.wraps and
        !n.pinned and !n.style.scroll and cull.on(c) and !inIsland(c, index) and grid.lookup(c, index) == null;
}

/// Measures box `index`, about to be arranged, with its boxes, at the
/// width it was measured at.
pub fn resolve(c: *Context, index: u32) void {
    const n = c.node(index);
    n.lazy = false;
    // Its size, and the width and pass it was measured at, stay.
    _ = layout.computeFree(c, index, n.measured_at);
}
