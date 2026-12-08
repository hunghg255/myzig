//! How the pointer, the keys and assistive technology reach a retained
//! island's boxes (`retained.zig`), whose view does not run again.
//!
//! A box handed to `Island.on` is answered as an immediate view answers
//! it (`Context.interact`), in its place in the tree: hovered, pressed,
//! clicked, focused, Enter and Space. A frame answers only the boxes that
//! may have changed: those the pointer is over, pressed or focused, and
//! those that were so in the last frame (`live`), to see them leave. The
//! island's focusable boxes are in the order Tab follows each frame, and
//! with assistive technology on, every box is answered, as it reads them.
const std = @import("std");
const none = @import("node.zig").none;
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
pub const Interaction = ctx_mod.Interaction;

pub const Options = struct {
    /// Takes the focus when pressed, and with Tab.
    focusable: bool = false,
    /// Focused, Enter and Space click it.
    keys: bool = false,
    /// Asked each frame, with the handler's `ctx`: true answers the box
    /// though nothing of the pointer or the keys changed (its app changed
    /// what it shows).
    watch: ?*const fn (ctx: *anyopaque) bool = null,
    /// Answered only through `watch` and while it asks to be, with where
    /// its box is, not how the pointer relates to it: for what a box
    /// with a handler of its own also opens (a popover beside a button).
    passive: bool = false,
    /// Its answer may write its boxes (and those inside it), which are
    /// then painted again; false for one that writes none (a table's
    /// keys, which move its choice through its rows' own handlers).
    paints: bool = true,
};

/// Answers box `index` with `it`; true while it needs answering again
/// (still hovered, pressed, focused, or animating).
pub const Fn = *const fn (ctx: *anyopaque, c: *Context, index: u32, it: Interaction) bool;

const Handler = struct {
    id: u64,
    rel: u32,
    /// Its place in the tree among the handlers' boxes: answers come in
    /// that order, as an immediate view's would.
    seq: u32,
    /// Its row was let go of (`retained_each.zig`).
    dead: bool = false,
    opts: Options,
    ctx: *anyopaque,
    f: Fn,
    /// The `round` that last answered it.
    round: u64 = 0,
};

/// Marks a handler in `due` to answer only if its `watch` says so.
const ask: u32 = 1 << 31;

pub const Events = struct {
    /// The island's allocator, not the window's.
    gpa: std.mem.Allocator,
    handlers: std.ArrayList(Handler) = .empty,
    by_id: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    focusables: std.ArrayList(u64) = .empty,
    /// The handlers with `watch`.
    watched: std.ArrayList(u32) = .empty,
    /// Those this build answers.
    due: std.ArrayList(u32) = .empty,
    live: std.ArrayList(u32) = .empty,
    next_live: std.ArrayList(u32) = .empty,
    round: u64 = 0,

    pub fn deinit(e: *Events) void {
        const gpa = e.gpa;
        e.handlers.deinit(gpa);
        e.by_id.deinit(gpa);
        e.focusables.deinit(gpa);
        e.watched.deinit(gpa);
        e.due.deinit(gpa);
        e.live.deinit(gpa);
        e.next_live.deinit(gpa);
        e.* = .{ .gpa = gpa };
    }

    /// Answers box `index` (of the island, from `base`) from now on.
    pub fn add(e: *Events, c: *Context, base: u32, index: u32, opts: Options, ctx: *anyopaque, f: Fn) void {
        const id = c.nodes.items[index].id;
        const k: u32 = @intCast(e.handlers.items.len);
        e.handlers.append(e.gpa, .{ .id = id, .rel = index - base, .seq = k, .opts = opts, .ctx = ctx, .f = f }) catch @panic("OOM");
        if (!opts.passive) {
            c.nodes.items[index].interactive = true;
            e.by_id.put(e.gpa, id, k) catch @panic("OOM");
            if (opts.focusable) e.focusables.append(e.gpa, id) catch @panic("OOM");
        }
        if (opts.watch != null) e.watched.append(e.gpa, k) catch @panic("OOM");
    }

    /// This frame's answers, where the island is in the tree.
    pub fn run(e: *Events, c: *Context, base: u32) void {
        if (e.handlers.items.len == 0) return;
        e.round += 1;
        c.focus_order.appendSlice(c.gpa, e.focusables.items) catch {};
        e.next_live.clearRetainingCapacity();
        // Those this build answers: those the pointer, the keys or the
        // last frame name, and those watched, asked in their turn.
        e.due.clearRetainingCapacity();
        if (c.access.enabled) {
            for (0..e.handlers.items.len) |k| e.want(@intCast(k));
        } else {
            for (e.live.items) |k| e.want(k);
            for ([_]u64{ c.hot, c.active, c.focus }) |id| if (e.by_id.get(id)) |k| e.want(k);
            for (c.hot_path.items) |id| if (e.by_id.get(id)) |k| e.want(k);
            for (e.watched.items) |k| if (e.handlers.items[k].round != e.round) e.due.append(e.gpa, k | ask) catch {};
        }
        // In the tree's order, as an immediate view runs its widgets: a
        // watched one sees what those before it changed.
        std.mem.sort(u32, e.due.items, e, struct {
            fn lt(x: *Events, a: u32, b: u32) bool {
                return x.handlers.items[a & ~ask].seq < x.handlers.items[b & ~ask].seq;
            }
        }.lt);
        for (e.due.items) |d| {
            const k = d & ~ask;
            const h = &e.handlers.items[k];
            if (d & ask != 0 and (h.dead or !h.opts.watch.?(h.ctx))) continue;
            e.answer(c, base, k);
        }
        std.mem.swap(std.ArrayList(u32), &e.live, &e.next_live);
    }

    fn want(e: *Events, k: u32) void {
        const h = &e.handlers.items[k];
        if (h.round == e.round or h.dead) return;
        h.round = e.round;
        e.due.append(e.gpa, k) catch {};
    }

    fn answer(e: *Events, c: *Context, base: u32, k: u32) void {
        const h = &e.handlers.items[k];
        const index = base + h.rel;
        // What it answers may write its boxes: they may paint otherwise.
        const isl: *@import("retained.zig").Island = @alignCast(@fieldParentPtr("events", e));
        if (h.opts.paints) isl.paint.touch(e.gpa, h.rel, @intCast(@import("layout_cull.zig").lastOf(c.nodes.items, index) - base));
        // The island's focusable boxes are in the order already.
        const order = c.focus_order.items.len;
        const id = c.nodes.items[index].id;
        const it = if (h.opts.passive) Interaction{ .id = id, .rect = c.rects.get(id), .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id } //
            else c.interact(index, .{ .focusable = h.opts.focusable, .keys = h.opts.keys });
        c.focus_order.shrinkRetainingCapacity(order);
        // One that asks for the frame to be built again is answered
        // again: what it changed may change how it looks.
        const changed = c.changed;
        c.changed = false;
        const again = h.f(h.ctx, c, index, it) or c.changed;
        c.changed = c.changed or changed;
        if (again) e.next_live.append(e.gpa, k) catch {};
    }

    pub fn kill(e: *Events, k: u32) void {
        killOf(e, k);
    }

    /// The handlers' order and the focusable boxes' in the tree again,
    /// after lists changed: from the island's boxes `first` on (indices
    /// from `base`).
    pub fn reorder(e: *Events, c: *Context, base: u32, first: u32) void {
        e.focusables.clearRetainingCapacity();
        if (e.handlers.items.len == 0 or first == none) return;
        var seq: u32 = 0;
        var top = first + base;
        while (top != none) : (top = c.nodes.items[top].next) e.gather(c, top, &seq);
        // A passive one comes right after its box's own.
        for (e.handlers.items) |*h| if (h.opts.passive and !h.dead) if (e.by_id.get(h.id)) |k| {
            h.seq = e.handlers.items[k].seq + 1;
        };
    }

    fn gather(e: *Events, c: *Context, i: u32, seq: *u32) void {
        const n = &c.nodes.items[i];
        if (n.interactive) if (e.by_id.get(n.id)) |k| {
            const h = &e.handlers.items[k];
            h.seq = seq.*;
            seq.* += 2;
            if (h.opts.focusable) e.focusables.append(e.gpa, n.id) catch {};
        };
        var ch = n.first_child;
        while (ch != none) : (ch = c.nodes.items[ch].next) e.gather(c, ch, seq);
    }

    /// The handlers of live boxes alone, their boxes where `map` moved
    /// them; returns where each handler went, for those who keep them.
    pub fn compact(e: *Events, map: []const u32) ?[]u32 {
        const kmap = e.gpa.alloc(u32, e.handlers.items.len) catch return null;
        var n: u32 = 0;
        for (e.handlers.items, kmap) |h, *to| {
            to.* = none;
            if (h.dead) continue;
            to.* = n;
            e.handlers.items[n] = h;
            e.handlers.items[n].rel = map[h.rel];
            n += 1;
        }
        e.handlers.shrinkRetainingCapacity(n);
        var it = e.by_id.valueIterator();
        while (it.next()) |k| k.* = kmap[k.*];
        for ([_]*std.ArrayList(u32){ &e.live, &e.next_live, &e.watched }) |list| {
            var w: usize = 0;
            for (list.items) |k| if (kmap[k] != none) {
                list.items[w] = kmap[k];
                w += 1;
            };
            list.shrinkRetainingCapacity(w);
        }
        return kmap;
    }
};

/// Handler `k`'s box was let go of.
pub fn killOf(e: *Events, k: u32) void {
    const h = &e.handlers.items[k];
    h.dead = true;
    if (e.by_id.get(h.id) == k) _ = e.by_id.remove(h.id);
}

/// Puts an animation `animate` has not met at `rest`, as a box answered
/// every frame would have it: a box answered again after a while moves
/// from there, rather than jumping to where it goes.
pub fn rest(c: *Context, id: u64, salt: u32, value: f32) void {
    // `Context.animate`'s key.
    var h = std.hash.Wyhash.init(id);
    h.update(std.mem.asBytes(&salt));
    const gop = c.anims.getOrPut(c.gpa, h.final()) catch return;
    if (!gop.found_existing) gop.value_ptr.* = .{ .value = value, .frame = c.frame };
}
