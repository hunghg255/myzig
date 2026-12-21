//! Where retained islands keep their boxes (`retained.zig`): at the start
//! of `Context.nodes`, after the root, one island after another, so that a
//! frame starts by keeping them rather than clearing them. An island built
//! in the last frame, or one whose list grows, moves to the end of them;
//! the room islands let go of is taken back once it outnumbers theirs.
const std = @import("std");
const Context = @import("context.zig").Context;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;
const Island = @import("retained.zig").Island;

/// Starts a frame's tree with `root`, after which the islands' boxes are
/// kept if the last frame (or this one, built again) showed them.
pub fn restart(c: *Context, root: Node) void {
    const slot = &c.island;
    slot.box = none;
    slot.reuse = false;
    slot.placed = false;
    slot.shifted = false;
    @import("memo.zig").sweep(c);
    const old_end = slot.end;
    var live: std.ArrayList(*Island) = .empty;
    // Those not shown in the last frame are let go of.
    if (slot.island) |isl| keepOrDrop(c, isl, &live);
    var m: usize = slot.more.items.len;
    while (m > 0) {
        m -= 1;
        keepOrDrop(c, slot.more.items[m], &live);
    }
    std.mem.sort(*Island, live.items, {}, struct {
        fn lt(_: void, a: *Island, b: *Island) bool {
            return a.base < b.base;
        }
    }.lt);
    // Kept where they are, those built last frame after them.
    var tail: u32 = 1;
    var holes: u32 = 0;
    for (live.items) |isl| {
        if (isl.base < old_end) {
            holes += isl.base - tail;
            tail = isl.base + isl.len;
        } else {
            relocate(c, isl, tail);
            tail += isl.len;
        }
    }
    if (holes > 4096 and 2 * holes > tail) {
        tail = 1;
        holes = 0;
        for (live.items) |isl| {
            if (isl.base != tail) relocate(c, isl, tail);
            tail += isl.len;
        }
    }
    for (live.items) |isl| isl.restarted = c.frame;
    // A list whose window moved makes its rows now, as one that changed.
    for (live.items) |isl| if (isl.lists) |l| l.windows(isl);
    // A list that changed grows its island: it goes last, and grows there.
    for (live.items) |isl| if (isl.pending) if (isl.lists) |l| {
        if (isl.base + isl.len != tail) {
            holes += isl.len;
            if (c.nodes.items.len < tail + isl.len) c.nodes.resize(c.gpa, tail + isl.len) catch @panic("OOM");
            relocate(c, isl, tail);
        }
        c.nodes.shrinkRetainingCapacity(isl.base + isl.len);
        l.flush(c, isl);
        tail = isl.base + isl.len;
    };
    slot.end = tail;
    slot.holes = holes;
    slot.kept = 0;
    if (slot.island) |isl| if (isl.built) {
        slot.lo = isl.base;
        slot.kept = isl.len;
    };
    if (c.nodes.items.len == 0) {
        c.nodes.append(c.gpa, root) catch @panic("OOM");
    } else {
        c.nodes.shrinkRetainingCapacity(tail);
        c.nodes.items[0] = root;
    }
}

fn keepOrDrop(c: *Context, isl: *Island, live: *std.ArrayList(*Island)) void {
    if (isl.built and !isl.once and isl.seen + isl.linger >= c.frame) {
        live.append(c.alloc(), isl) catch @panic("OOM");
    } else {
        blank(c, isl);
        isl.drop();
    }
}

/// Empties the boxes an island let go of: their room stays among the
/// kept boxes until taken back, and their texts were in its memory.
pub fn blank(c: *Context, isl: *const Island) void {
    if (!isl.built or isl.base + isl.len > c.nodes.items.len) return;
    for (c.nodes.items[isl.base..][0..isl.len]) |*n| {
        n.content = .none;
        n.interactive = false;
    }
}

/// Moves an island's boxes to start at `to`, from wherever they are.
pub fn relocate(c: *Context, isl: *Island, to: u32) void {
    isl.paint.drop();
    isl.paint.inks.stale = true;
    const from = isl.base;
    if (from == to) return;
    const items = c.nodes.items;
    const len = isl.len;
    if (to < from) {
        std.mem.copyForwards(Node, items[to .. to + len], items[from .. from + len]);
    } else {
        std.mem.copyBackwards(Node, items[to .. to + len], items[from .. from + len]);
    }
    for (items[to .. to + len]) |*n| {
        // Those directly in the island's box are linked to it each frame.
        n.parent = if (n.parent == none or n.parent -% from >= len) none else n.parent - from + to;
        inline for (.{ "first_child", "last_child", "next" }) |f| {
            if (@field(n, f) != none) @field(n, f) = @field(n, f) - from + to;
        }
    }
    isl.base = to;
}

/// Lets go of the links of an island's boxes to a box of the last frame.
pub fn unlink(nodes: []Node, isl: *const Island) void {
    for (nodes[isl.base..][0..isl.len]) |*n| if (n.parent != none and n.parent -% isl.base >= isl.len) {
        n.parent = none;
    };
}

/// Whether box `i` and the boxes it is in were laid out: none of them
/// was left out as out of view (`layout_cull.zig`).
pub fn laidOut(nodes: []const Node, i: u32) bool {
    var a = i;
    while (a != none) : (a = nodes[a].parent) if (nodes[a].culled) return false;
    return true;
}

/// The last box inside box `i`, in the tree's order: those inside an
/// island's box lie before it, and are not inside it here.
pub fn skip(nodes: []const Node, i: u32) u32 {
    var j = i;
    while (nodes[j].last_child != none and !nodes[j].island) j = nodes[j].last_child;
    return j;
}
