//! What a box and the boxes inside it may paint, in the window (x0, y0,
//! x1, y1), and whether they are painted wherever they are (`keep`):
//! painting skips a box whose ink its clip leaves out, after mygo's (as
//! Blink and Flutter skip what lies outside the cull rect by its visual
//! overflow). A scrolled page of a thousand rows then paints the rows in
//! view, not the others.
//!
//! A box's ink is found when painting first asks for it, from the boxes
//! as laid out, and kept for the frame: the boxes of a row out of view
//! (`layout_cull.zig`) are never asked about, so a frame costs the rows
//! it reaches, not every box of the tree.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;

pub const Ink = struct { b: [4]f32, keep: bool };

pub fn meets(b: [4]f32, clip: types.Rect) bool {
    return b[0] < clip.x + clip.w and b[1] < clip.y + clip.h and b[2] > clip.x and b[3] > clip.y;
}

pub const Inks = struct {
    nodes: []const Node,
    ink: []Ink,
    done: []bool,
    /// The boxes a retained island keeps first (`retained.zig`).
    kept: usize,

    /// Box `i`'s ink: its own (its box, grown by its shadow, its blur,
    /// text and icons reaching out of it), and those inside it. `up`:
    /// whether the box it is in is selectable.
    pub fn of(s: *Inks, i: u32, up: bool) Ink {
        if (s.done[i]) return s.ink[i];
        const n = &s.nodes[i];
        const st = &n.style;
        const sel = (up or st.selectable) and !st.control;
        return s.with(i, sel, own(n, i, sel, s.kept));
    }

    /// Box `i`'s ink from its own, `own_ink`, and those inside it.
    fn with(s: *Inks, i: u32, sel: bool, own_ink: Ink) Ink {
        const n = &s.nodes[i];
        var k = own_ink;
        // Out of view, what is inside it was not laid out.
        var ch = if (n.culled) none else n.first_child;
        while (ch != none) : (ch = s.nodes[ch].next) {
            const b = s.of(ch, sel);
            k.b = .{ @min(k.b[0], b.b[0]), @min(k.b[1], b.b[1]), @max(k.b[2], b.b[2]), @max(k.b[3], b.b[3]) };
            k.keep = k.keep or b.keep;
        }
        s.ink[i] = k;
        s.done[i] = true;
        return k;
    }

    /// Whether box `i` may paint in `clip`: its own ink meeting it says
    /// so without asking the boxes inside it (a list's thousand rows).
    pub fn shows(s: *Inks, i: u32, up: bool, clip: types.Rect) bool {
        const k = if (s.done[i]) s.ink[i] else full: {
            const n = &s.nodes[i];
            const sel = (up or n.style.selectable) and !n.style.control;
            const o = own(n, i, sel, s.kept);
            if (meets(o.b, clip)) return true;
            break :full s.with(i, sel, o);
        };
        return k.keep or meets(k.b, clip);
    }
};

/// Kept wherever they are: transformed boxes, which paint elsewhere, and
/// selectable text, whose place counts for selecting out of view.
fn own(n: *const Node, i: u32, sel: bool, kept: usize) Ink {
    const st = &n.style;
    const r = n.rect;
    var m: f32 = 4 + st.blur * 3;
    if (st.shadow) |sh| m = @max(m, 4 + @abs(sh.y) + sh.blur * 1.5);
    var ox: f32 = 0;
    var oy: f32 = 0;
    switch (n.content) {
        .text => {
            ox = @max(0, n.measured.w - r.w);
            oy = @max(0, n.measured.h - r.h);
        },
        .icon => |ic| m = @max(m, 4 + ic.size),
        else => {},
    }
    const turned = if (st.transform) |t| !t.isIdentity() else false;
    return .{
        .b = .{ r.x - m - ox, r.y - m, r.x + r.w + m + ox, r.y + r.h + m + oy },
        .keep = turned or (sel and n.content == .text) or n.parent >= i and n.parent != none and i > kept,
    };
}

/// The frame's inks, or none at all while boxes move or go (transitions
/// paint them elsewhere, and keep what they painted), or with web views
/// (which follow what paints over them).
pub fn begin(c: *Context) ?Inks {
    const nodes = c.nodes.items;
    if (nodes.len < 64 or c.web != null or c.motion.boxes.count() > 0 or c.motion.moving_boxes > 0) return null;
    const ink = c.alloc().alloc(Ink, nodes.len) catch return null;
    const done = c.alloc().alloc(bool, nodes.len) catch return null;
    @memset(done, false);
    return .{ .nodes = nodes, .ink = ink, .done = done, .kept = c.island.kept };
}
