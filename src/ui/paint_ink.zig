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

/// A retained island's inks, kept from frame to frame (`island_paint.zig`
/// holds it): while its boxes keep their places, or move with its box
/// (`layout_shift.zig`), a box's ink is the one found before, moved as
/// far as the island's box. Those of the rows a scrolled page leaves out
/// of view are then not found again each frame. Kept as found when the
/// island's box lay at `at`.
pub const Held = struct {
    ink: std.ArrayList(Ink) = .empty,
    done: std.ArrayList(bool) = .empty,
    at: [2]f32 = .{ 0, 0 },
    /// The layout (`Context.layout_seq`) they were last read in.
    seq: u32 = 0,
    /// A binding or handler wrote a box since (`island_paint.State.touch`).
    stale: bool = true,

    pub fn deinit(h: *Held, gpa: std.mem.Allocator) void {
        h.ink.deinit(gpa);
        h.done.deinit(gpa);
    }

    /// Forgets the ink of box `i`, those inside it and those it is in:
    /// laid out or left out anew (`layout_shift.zig`).
    pub fn forget(h: *Held, nodes: []const Node, i: u32) void {
        if (i >= h.done.items.len) return;
        down(h, nodes, i);
        var a = nodes[i].parent;
        while (a != none and a < h.done.items.len) : (a = nodes[a].parent) h.done.items[a] = false;
    }

    fn down(h: *Held, nodes: []const Node, i: u32) void {
        h.done.items[i] = false;
        var ch = nodes[i].first_child;
        while (ch != none and ch < h.done.items.len) : (ch = nodes[ch].next) down(h, nodes, ch);
    }
};

pub const Inks = struct {
    nodes: []const Node,
    ink: []Ink,
    done: []bool,
    /// The boxes a retained island keeps first (`retained.zig`).
    kept: usize,
    /// The island's inks (boxes 1 to `kept`), and how far its box moved
    /// since they were found.
    held: ?*Held = null,
    dx: f32 = 0,
    dy: f32 = 0,

    /// Box `i`'s ink kept from an earlier frame, moved with the island.
    fn heldOf(s: *const Inks, i: u32) ?Ink {
        const h = s.held orelse return null;
        if (i == 0 or i > s.kept or !h.done.items[i]) return null;
        const k = h.ink.items[i];
        return .{ .b = .{ k.b[0] + s.dx, k.b[1] + s.dy, k.b[2] + s.dx, k.b[3] + s.dy }, .keep = k.keep };
    }

    /// Box `i`'s ink: its own (its box, grown by its shadow, its blur,
    /// text and icons reaching out of it), and those inside it. `up`:
    /// whether the box it is in is selectable.
    pub fn of(s: *Inks, i: u32, up: bool) Ink {
        if (s.done[i]) return s.ink[i];
        if (s.heldOf(i)) |k| return k;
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
        if (s.held) |h| if (i > 0 and i <= s.kept) {
            h.ink.items[i] = .{ .b = .{ k.b[0] - s.dx, k.b[1] - s.dy, k.b[2] - s.dx, k.b[3] - s.dy }, .keep = k.keep };
            h.done.items[i] = true;
        };
        return k;
    }

    /// Whether box `i` may paint in `clip`: its own ink meeting it says
    /// so without asking the boxes inside it (a list's thousand rows).
    pub fn shows(s: *Inks, i: u32, up: bool, clip: types.Rect) bool {
        const k = if (s.done[i]) s.ink[i] else if (s.heldOf(i)) |h| h else full: {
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
    var inks: Inks = .{ .nodes = nodes, .ink = ink, .done = done, .kept = c.island.kept };
    hold(c, &inks);
    return inks;
}

/// Takes the island's inks kept from the last frame, while its boxes are
/// where it left them or moved with its box; else starts them anew.
fn hold(c: *Context, s: *Inks) void {
    const isl = c.island.island orelse return;
    const h = &isl.paint.inks;
    const box = c.island.box;
    const kept = c.island.kept;
    const ok = box != none and box < s.nodes.len and isl.base == 1 and kept > 0 and (c.island.placed or c.island.shifted);
    defer h.seq = c.layout_seq;
    if (!ok) {
        h.stale = true;
        return;
    }
    const r = s.nodes[box].rect;
    if (h.stale or h.seq +% 1 != c.layout_seq or h.done.items.len != kept + 1) {
        const gpa = c.gpa;
        h.ink.resize(gpa, kept + 1) catch return;
        h.done.resize(gpa, kept + 1) catch return;
        @memset(h.done.items, false);
        h.at = .{ r.x, r.y };
        h.stale = false;
    }
    s.held = h;
    s.dx = r.x - h.at[0];
    s.dy = r.y - h.at[1];
}
