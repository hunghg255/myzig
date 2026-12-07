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
        c.nodes.items[index].interactive = true;
        const k: u32 = @intCast(e.handlers.items.len);
        e.handlers.append(e.gpa, .{ .id = id, .rel = index - base, .seq = k, .opts = opts, .ctx = ctx, .f = f }) catch @panic("OOM");
        e.by_id.put(e.gpa, id, k) catch @panic("OOM");
        if (opts.focusable) e.focusables.append(e.gpa, id) catch @panic("OOM");
        if (opts.watch != null) e.watched.append(e.gpa, k) catch @panic("OOM");
    }

    /// This frame's answers, where the island is in the tree.
    pub fn run(e: *Events, c: *Context, base: u32) void {
        if (e.handlers.items.len == 0) return;
        e.round += 1;
        c.focus_order.appendSlice(c.gpa, e.focusables.items) catch {};
        e.next_live.clearRetainingCapacity();
        // Those this build answers, chosen before any is: what the app
        // changed before it, as an immediate view would see it.
        e.due.clearRetainingCapacity();
        if (c.access.enabled) {
            for (0..e.handlers.items.len) |k| e.want(@intCast(k));
        } else {
            for (e.watched.items) |k| {
                const h = &e.handlers.items[k];
                if (!h.dead and h.opts.watch.?(h.ctx)) e.want(k);
            }
            for (e.live.items) |k| e.want(k);
            for ([_]u64{ c.hot, c.active, c.focus }) |id| if (e.by_id.get(id)) |k| e.want(k);
            for (c.hot_path.items) |id| if (e.by_id.get(id)) |k| e.want(k);
        }
        // In the tree's order: one answer may change what the next sees.
        std.mem.sort(u32, e.due.items, e, struct {
            fn lt(x: *Events, a: u32, b: u32) bool {
                return x.handlers.items[a].seq < x.handlers.items[b].seq;
            }
        }.lt);
        for (e.due.items) |k| e.answer(c, base, k);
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
        // The island's focusable boxes are in the order already.
        const order = c.focus_order.items.len;
        const it = c.interact(index, .{ .focusable = h.opts.focusable, .keys = h.opts.keys });
        c.focus_order.shrinkRetainingCapacity(order);
        if (h.f(h.ctx, c, index, it)) e.next_live.append(e.gpa, k) catch {};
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
    }

    fn gather(e: *Events, c: *Context, i: u32, seq: *u32) void {
        const n = &c.nodes.items[i];
        if (n.interactive) if (e.by_id.get(n.id)) |k| {
            const h = &e.handlers.items[k];
            h.seq = seq.*;
            seq.* += 1;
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
