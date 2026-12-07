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
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
pub const Interaction = ctx_mod.Interaction;

pub const Options = struct {
    /// Takes the focus when pressed, and with Tab.
    focusable: bool = false,
    /// Focused, Enter and Space click it.
    keys: bool = false,
};

/// Answers box `index` with `it`; true while it needs answering again
/// (still hovered, pressed, focused, or animating).
pub const Fn = *const fn (ctx: *anyopaque, c: *Context, index: u32, it: Interaction) bool;

const Handler = struct {
    rel: u32,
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
    live: std.ArrayList(u32) = .empty,
    next_live: std.ArrayList(u32) = .empty,
    round: u64 = 0,

    pub fn deinit(e: *Events) void {
        const gpa = e.gpa;
        e.handlers.deinit(gpa);
        e.by_id.deinit(gpa);
        e.focusables.deinit(gpa);
        e.live.deinit(gpa);
        e.next_live.deinit(gpa);
        e.* = .{ .gpa = gpa };
    }

    /// Answers box `index` (of the island, from `base`) from now on.
    pub fn add(e: *Events, c: *Context, base: u32, index: u32, opts: Options, ctx: *anyopaque, f: Fn) void {
        const id = c.nodes.items[index].id;
        c.nodes.items[index].interactive = true;
        const k: u32 = @intCast(e.handlers.items.len);
        e.handlers.append(e.gpa, .{ .rel = index - base, .opts = opts, .ctx = ctx, .f = f }) catch @panic("OOM");
        e.by_id.put(e.gpa, id, k) catch @panic("OOM");
        if (opts.focusable) e.focusables.append(e.gpa, id) catch @panic("OOM");
    }

    /// This frame's answers, where the island is in the tree.
    pub fn run(e: *Events, c: *Context, base: u32) void {
        if (e.handlers.items.len == 0) return;
        e.round += 1;
        c.focus_order.appendSlice(c.gpa, e.focusables.items) catch {};
        e.next_live.clearRetainingCapacity();
        if (c.access.enabled) {
            for (0..e.handlers.items.len) |k| e.answer(c, base, @intCast(k));
        } else {
            for (e.live.items) |k| e.answer(c, base, k);
            for ([_]u64{ c.hot, c.active, c.focus }) |id| if (e.by_id.get(id)) |k| e.answer(c, base, k);
            for (c.hot_path.items) |id| if (e.by_id.get(id)) |k| e.answer(c, base, k);
        }
        std.mem.swap(std.ArrayList(u32), &e.live, &e.next_live);
    }

    fn answer(e: *Events, c: *Context, base: u32, k: u32) void {
        const h = &e.handlers.items[k];
        if (h.round == e.round) return;
        h.round = e.round;
        const index = base + h.rel;
        // The island's focusable boxes are in the order already.
        const order = c.focus_order.items.len;
        const it = c.interact(index, .{ .focusable = h.opts.focusable, .keys = h.opts.keys });
        c.focus_order.shrinkRetainingCapacity(order);
        if (h.f(h.ctx, c, index, it)) e.next_live.append(e.gpa, k) catch {};
    }
};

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
