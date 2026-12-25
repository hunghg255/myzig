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
    /// Found anew next frame: the island's boxes moved or went.
    stale: bool = true,
    /// The boxes a binding or handler wrote since (`island_paint.State.touch`),
    /// from the island's first: their inks are found again.
    touched: std.ArrayList([2]u32) = .empty,
    /// The island's first box, whose ink is held first.
    lo: u32 = 1,

    pub fn deinit(h: *Held, gpa: std.mem.Allocator) void {
        h.ink.deinit(gpa);
        h.done.deinit(gpa);
        h.touched.deinit(gpa);
    }

    /// Boxes `first` to `last` (from the island's first) may ink otherwise.
    pub fn touch(h: *Held, gpa: std.mem.Allocator, first: u32, last: u32) void {
        if (h.stale) return;
        if (h.touched.items.len >= 256) {
            h.stale = true;
            return;
        }
        h.touched.append(gpa, .{ first, last }) catch {
            h.stale = true;
        };
    }

    /// Forgets the inks of the boxes touched, and of those they are in.
    fn forgetTouched(h: *Held, nodes: []const Node, base: u32) void {
        for (h.touched.items) |t| {
            var i = base + t[0];
            while (i <= base + t[1]) : (i += 1) {
                const at = h.atOf(i) orelse continue;
                h.done.items[at] = false;
                // The boxes it is in, out of the range (in the tree's
                // order, those of a box in it are in it or the first's).
                const p = nodes[i].parent;
                if (i != base + t[0] and p >= base + t[0] and p <= base + t[1]) continue;
                var a = p;
                while (a != none) : (a = nodes[a].parent) h.done.items[h.atOf(a) orelse break] = false;
            }
        }
        h.touched.clearRetainingCapacity();
    }

    /// Forgets the ink of box `i`, those inside it and those it is in:
    /// laid out or left out anew (`layout_shift.zig`).
    pub fn forget(h: *Held, nodes: []const Node, i: u32) void {
        if (h.atOf(i) == null) return;
        down(h, nodes, i);
        var a = nodes[i].parent;
        while (a != none) : (a = nodes[a].parent) h.done.items[h.atOf(a) orelse break] = false;
    }

    /// Forgets the inks of box `i` and of those it is in, not of those
    /// inside it: they moved otherwise than it.
    pub fn forgetUp(h: *Held, nodes: []const Node, i: u32) void {
        var a = i;
        while (a != none) : (a = nodes[a].parent) h.done.items[h.atOf(a) orelse break] = false;
    }

    /// Box `i` moved by (dx, dy), with all it holds: so does its ink.
    pub fn move(h: *Held, i: u32, dx: f32, dy: f32) void {
        const at = h.atOf(i) orelse return;
        if (!h.done.items[at]) return;
        const k = &h.ink.items[at].b;
        k.* = .{ k[0] + dx, k[1] + dy, k[2] + dx, k[3] + dy };
    }

    fn down(h: *Held, nodes: []const Node, i: u32) void {
        h.done.items[h.atOf(i).?] = false;
        var ch = nodes[i].first_child;
        while (ch != none and h.atOf(ch) != null) : (ch = nodes[ch].next) down(h, nodes, ch);
    }

    /// Where box `i`'s ink is held, if it is one of the island's.
    fn atOf(h: *const Held, i: u32) ?usize {
        if (h.done.items.len == 0 or i -% h.lo >= h.done.items.len - 1) return null;
        return i - h.lo + 1;
    }
};

pub const Inks = struct {
    nodes: []const Node,
    ink: []Ink,
    done: []bool,
    /// The boxes the first retained island keeps (`retained.zig`): `lo`
    /// to `lo + kept - 1`.
    kept: usize,
    lo: u32 = 1,
    /// The island's inks (boxes 1 to `kept`), and how far its box moved
    /// since they were found.
    held: ?*Held = null,
    dx: f32 = 0,
    dy: f32 = 0,

    fn inKept(s: *const Inks, i: u32) bool {
        return i -% s.lo < s.kept;
    }

    /// Box `i`'s ink kept from an earlier frame, moved with the island.
    fn heldOf(s: *const Inks, i: u32) ?Ink {
        const h = s.held orelse return null;
        if (i -% s.lo >= s.kept) return null;
        const at = i - s.lo + 1;
        if (!h.done.items[at]) return null;
        const k = h.ink.items[at];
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
        return s.with(i, sel, own(n, i, sel, s.inKept(i)));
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
        if (s.held) |h| if (s.inKept(i)) {
            const at = i - s.lo + 1;
            h.ink.items[at] = .{ .b = .{ k.b[0] - s.dx, k.b[1] - s.dy, k.b[2] - s.dx, k.b[3] - s.dy }, .keep = k.keep };
            h.done.items[at] = true;
        };
        return k;
    }

    /// Whether box `i` may paint in `clip`: its own ink meeting it says
    /// so without asking the boxes inside it (a list's thousand rows).
    pub fn shows(s: *Inks, i: u32, up: bool, clip: types.Rect) bool {
        const k = if (s.done[i]) s.ink[i] else if (s.heldOf(i)) |h| h else full: {
            const n = &s.nodes[i];
            const sel = (up or n.style.selectable) and !n.style.control;
            const o = own(n, i, sel, s.inKept(i));
            if (meets(o.b, clip)) return true;
            break :full s.with(i, sel, o);
        };
        return k.keep or meets(k.b, clip);
    }
};

/// Kept wherever they are: transformed boxes, which paint elsewhere, and
/// selectable text, whose place counts for selecting out of view.
fn own(n: *const Node, i: u32, sel: bool, kept: bool) Ink {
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
        .keep = turned or (sel and n.content == .text) or n.parent >= i and n.parent != none and !kept,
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
    var inks: Inks = .{ .nodes = nodes, .ink = ink, .done = done, .kept = c.island.kept, .lo = c.island.lo };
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
    const ok = box != none and box < s.nodes.len and kept > 0 and (c.island.placed or c.island.shifted);
    defer h.seq = c.layout_seq;
    if (!ok) {
        h.stale = true;
        h.touched.clearRetainingCapacity();
        return;
    }
    const r = s.nodes[box].rect;
    if (h.stale or h.seq +% 1 != c.layout_seq or h.done.items.len != kept + 1 or h.lo != c.island.lo) {
        const gpa = isl.events.gpa;
        h.ink.resize(gpa, kept + 1) catch return;
        h.done.resize(gpa, kept + 1) catch return;
        @memset(h.done.items, false);
        h.at = .{ r.x, r.y };
        h.lo = c.island.lo;
        h.stale = false;
        h.touched.clearRetainingCapacity();
    } else h.forgetTouched(s.nodes, isl.base);
    s.held = h;
    s.dx = r.x - h.at[0];
    s.dy = r.y - h.at[1];
}
