//! Keyed lists in a retained island (`Island.each`): a box with a row per
//! item, made by a function of the item, kept by the item's key. When
//! the items change, rows whose key stays are kept and moved, rows of new
//! keys are made, and rows whose key went are let go of, bindings and
//! memory with them; nothing else runs again.
//!
//! A row's boxes lie together in the island's boxes. The items are read
//! by an effect, which marks the list; the next frame makes and drops
//! rows as it starts (`flush`, from `retained.restart`), where the tree
//! holds only the island's boxes, so new rows go at their end. Dropped
//! rows leave dead boxes, which `compact` takes out once they are many.
const std = @import("std");
const signals = @import("signals");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;
const Island = @import("retained.zig").Island;

/// A row of a list: its boxes (from the island's first, `start` to
/// `start + len`), its bindings' owner, its memory, and what refers to
/// its boxes by index.
pub const Row = struct {
    key: u64,
    start: u32 = 0,
    len: u32 = 0,
    gen: u32 = 0,
    /// What its row function keeps of it (`retained_table.zig`'s row).
    data: ?*anyopaque = null,
    scope: ?*signals.Effect = null,
    arena: std.heap.ArenaAllocator,
    /// Its bindings' boxes, and its handlers (`retained_events.zig`).
    refs: std.ArrayList(*u32) = .empty,
    handlers: std.ArrayList(u32) = .empty,

    fn free(row: *Row, gpa: std.mem.Allocator) void {
        if (row.scope) |s| s.dispose();
        row.scope = null;
        row.refs.deinit(gpa);
        row.handlers.deinit(gpa);
        row.arena.deinit();
        gpa.destroy(row);
    }
};

/// A list, whatever its items' type.
pub const Each = struct {
    isl: *Island,
    /// Its box, from the island's first.
    rel: u32,
    rows: std.AutoHashMapUnmanaged(u64, *Row) = .empty,
    order: std.ArrayList(*Row) = .empty,
    /// Rows let go of, kept with their memory for rows to come: a list
    /// whose items come and go makes rows without asking for memory.
    spare: std.ArrayList(*Row) = .empty,
    gen: u32 = 0,
    /// The items changed since the rows were made.
    pending: bool = false,
    ready: bool = false,
    /// Told when its rows were made, kept, moved or let go of.
    after: ?After = null,
    /// Which of the items have rows: all, else those `window` says.
    window: ?Window = null,
    /// The items' count, and the first that has a row (`order[0]`).
    count: usize = 0,
    lo: usize = 0,
    /// The key of item `i` of the items last read.
    key_at: *const fn (e: *Each, i: usize) u64,
    sync: *const fn (e: *Each, c: *Context) void,
    destroy: *const fn (e: *Each, gpa: std.mem.Allocator) void,

    fn deinit(e: *Each, gpa: std.mem.Allocator) void {
        for (e.order.items) |row| row.free(gpa);
        for (e.spare.items) |row| row.free(gpa);
        e.rows.deinit(gpa);
        e.order.deinit(gpa);
        e.spare.deinit(gpa);
        e.destroy(e, gpa);
    }
};

pub const After = struct {
    ctx: *anyopaque,
    f: *const fn (ctx: *anyopaque, e: *Each) void,
};

/// The items that have rows, `lo` to `hi` (excluded), of `count`: a
/// list that makes rows only for those in view.
pub const Window = struct {
    ctx: *anyopaque,
    f: *const fn (ctx: *anyopaque, count: usize) [2]usize,
};

pub const Options = struct {
    after: ?After = null,
    window: ?Window = null,
};

/// `Island.each`: a box of `style` with a row per item of `items(ctx)`.
pub fn each(
    c: *Context,
    isl: *Island,
    comptime T: type,
    style: types.Style,
    ctx: anytype,
    comptime items: fn (@TypeOf(ctx)) []const T,
    comptime key: fn (@TypeOf(ctx), T) u64,
    comptime row: fn (@TypeOf(ctx), *Context, *Island, T) void,
) u32 {
    return eachWith(c, isl, T, style, ctx, items, key, row, .{});
}

/// `each`, told of its rows (`after`) or making rows only for the items
/// `window` says.
pub fn eachWith(
    c: *Context,
    isl: *Island,
    comptime T: type,
    style: types.Style,
    ctx: anytype,
    comptime items: fn (@TypeOf(ctx)) []const T,
    comptime key: fn (@TypeOf(ctx), T) u64,
    comptime row: fn (@TypeOf(ctx), *Context, *Island, T) void,
    opts: Options,
) u32 {
    if (isl.cur_row != null) @panic("myzig: a retained island's lists are not in a list's rows for now");
    const gpa = isl.events.gpa;
    const box = c.open(style, null);
    defer c.end();
    const Ctx = @TypeOf(ctx);
    const L = struct {
        base: Each,
        ctx: Ctx,
        list: []const T = &.{},

        /// Reads the items: what they read changing marks the list.
        fn track(l: *@This()) void {
            l.list = items(l.ctx);
            if (!l.base.ready) return;
            l.base.pending = true;
            const il = l.base.isl;
            il.pending = true;
            // Changed by this frame's view: the frame is built again.
            if (il.c) |cx| if (il.restarted == cx.frame) {
                cx.changed = true;
            };
        }

        fn sync(e: *Each, cx: *Context) void {
            const l: *@This() = @alignCast(@fieldParentPtr("base", e));
            const g = e.gen +% 1;
            e.gen = g;
            const n = l.list.len;
            const w = if (e.window) |win| win.f(win.ctx, n) else [2]usize{ 0, n };
            const hi = @min(w[1], n);
            const lo = @min(w[0], hi);
            e.count = n;
            e.lo = lo;
            var next: std.ArrayList(*Row) = .empty;
            next.ensureTotalCapacity(e.isl.events.gpa, hi - lo) catch @panic("OOM");
            for (l.list[lo..hi]) |item| {
                const k = key(l.ctx, item);
                const r = e.rows.get(k) orelse made: {
                    const m = mountItem(cx, e, k, l.ctx, item);
                    e.rows.put(e.isl.events.gpa, k, m) catch @panic("OOM");
                    break :made m;
                };
                if (r.gen == g) @panic("myzig: two items of a retained list have one key");
                r.gen = g;
                next.appendAssumeCapacity(r);
            }
            for (e.order.items) |r| if (r.gen != g) {
                _ = e.rows.remove(r.key);
                kill(e, r);
            };
            e.order.deinit(e.isl.events.gpa);
            e.order = next;
        }

        fn mountItem(cx: *Context, e: *Each, k: u64, x: Ctx, item: T) *Row {
            const Arg = struct {
                x: Ctx,
                item: T,
                fn build(p: *const anyopaque, cy: *Context, isl_: *Island) void {
                    const a: *const @This() = @ptrCast(@alignCast(p));
                    row(a.x, cy, isl_, a.item);
                }
            };
            const arg: Arg = .{ .x = x, .item = item };
            return mount(cx, e, k, &arg, Arg.build);
        }

        fn keyAt(e: *Each, i: usize) u64 {
            const l: *@This() = @alignCast(@fieldParentPtr("base", e));
            return key(l.ctx, l.list[i]);
        }

        fn destroy(e: *Each, g: std.mem.Allocator) void {
            const l: *@This() = @alignCast(@fieldParentPtr("base", e));
            g.destroy(l);
        }
    };
    const l = gpa.create(L) catch @panic("OOM");
    l.* = .{ .base = .{ .isl = isl, .rel = box - isl.base, .sync = L.sync, .destroy = L.destroy, .key_at = L.keyAt, .after = opts.after, .window = opts.window }, .ctx = ctx };
    isl.eaches.append(gpa, &l.base) catch @panic("OOM");
    isl.lists = &fns;
    _ = signals.effectWith(l, L.track);
    // The first rows, where the view makes them.
    L.sync(&l.base, c);
    if (opts.after) |a| a.f(a.ctx, &l.base);
    l.base.ready = true;
    return box;
}

/// Makes a row: its box keyed by `k`, inside the list's box, which must
/// be the open box.
fn mount(c: *Context, e: *Each, k: u64, arg: *const anyopaque, build: *const fn (*const anyopaque, *Context, *Island) void) *Row {
    const isl = e.isl;
    const gpa = isl.events.gpa;
    const row = e.spare.pop() orelse made: {
        const m = gpa.create(Row) catch @panic("OOM");
        m.* = .{ .key = k, .arena = .init(gpa) };
        break :made m;
    };
    row.key = k;
    row.data = null;
    const box = isl.base + e.rel;
    const tops = c.nodes.items[box].child_count;
    const start: u32 = @intCast(c.nodes.items.len);
    const prev = isl.cur_row;
    isl.cur_row = row;
    defer isl.cur_row = prev;
    // What the row copies into the frame's memory goes in its own.
    // Its texts too, in blocks of its own.
    const frame_bytes = c.bytes;
    c.bytes = .{};
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &row.arena);
    const R = struct {
        arg: *const anyopaque,
        build: *const fn (*const anyopaque, *Context, *Island) void,
        c: *Context,
        isl: *Island,
        fn run(r: *const @This()) void {
            r.build(r.arg, r.c, r.isl);
        }
    };
    const r = c.alloc().create(R) catch @panic("OOM");
    r.* = .{ .arg = arg, .build = build, .c = c, .isl = isl };
    c.keyed(k);
    row.scope = signals.effectScopeWith(@as(*const R, r), R.run);
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &row.arena);
    c.bytes = frame_bytes;
    if (c.nodes.items[box].child_count != tops + 1) @panic("myzig: a retained list's row is one box");
    row.start = start - isl.base;
    row.len = @intCast(c.nodes.items.len - start);
    return row;
}

/// Lets go of a row: its bindings, handlers and memory; its boxes stay,
/// dead, until `compact`.
fn kill(e: *Each, row: *Row) void {
    const isl = e.isl;
    const nodes = isl.c.?.nodes.items[isl.base + row.start ..][0..row.len];
    // Out of the tree; what scans of every box read says it is nothing.
    for (nodes) |*n| {
        n.id = 0;
        n.content = .none;
        n.culled = true;
        n.interactive = false;
        n.style.scroll = false;
    }
    for (row.handlers.items) |k| isl.events.kill(k);
    isl.dead += row.len;
    const gpa = isl.events.gpa;
    if (row.scope) |s| s.dispose();
    row.scope = null;
    row.refs.clearRetainingCapacity();
    row.handlers.clearRetainingCapacity();
    // A row's memory is small: what is more goes back.
    _ = row.arena.reset(.{ .retain_with_limit = 16 << 10 });
    e.spare.append(gpa, row) catch row.free(gpa);
}

/// Marks list `e` to be made again from its items (its window moved):
/// at the next frame's start, or, asked while the view builds, in a
/// build of this frame.
pub fn again(e: *Each) void {
    e.pending = true;
    const il = e.isl;
    il.pending = true;
    if (il.c) |cx| cx.changed = true;
}

/// Makes and drops the rows of the lists whose items changed, at the
/// start of a frame: the tree holds the root and the island's boxes.
pub fn flush(c: *Context, isl: *Island) void {
    isl.pending = false;
    const start = c.nodes.items.len;
    var moved = false;
    for (isl.eaches.items) |e| if (e.pending) {
        e.pending = false;
        const box = isl.base + e.rel;
        c.stack.append(c.gpa, box) catch @panic("OOM");
        e.sync(e, c);
        _ = c.stack.pop();
        relink(c, isl, e);
        if (e.after) |a| a.f(a.ctx, e);
        isl.resized(e.rel);
        // Something in the new rows is laid out wherever it is.
        if (c.nodes.items[box].pinned) {
            var i = box;
            while (i >= isl.base and i < isl.base + isl.len) : (i = c.nodes.items[i].parent) c.nodes.items[i].pinned = true;
            isl.pinned = true;
        }
        moved = true;
    };
    if (!moved) return;
    // Rows came and went: the island is painted whole, its inks found anew.
    isl.paint.drop();
    isl.paint.inks.stale = true;
    isl.len = @intCast(c.nodes.items.len - isl.base);
    for (c.nodes.items[start..]) |m| {
        if (m.content == .text and m.content.text.style.wrap) isl.keeps_size = false;
        if (m.style.scroll) isl.scrolls = true;
    }
    if (isl.dead > 4096 and 2 * isl.dead > isl.len) compact(c, isl);
    isl.events.reorder(c, isl.base, isl.first);
}

/// Puts the list's rows in its box in the items' order.
fn relink(c: *Context, isl: *Island, e: *Each) void {
    const nodes = c.nodes.items;
    const box = isl.base + e.rel;
    var prev: u32 = none;
    nodes[box].first_child = none;
    for (e.order.items) |row| {
        const top = isl.base + row.start;
        nodes[top].parent = box;
        nodes[top].next = none;
        if (prev == none) nodes[box].first_child = top else nodes[prev].next = top;
        prev = top;
    }
    nodes[box].last_child = prev;
    nodes[box].child_count = @intCast(e.order.items.len);
}

/// Takes the dead boxes out: the live ones in the tree's order, and
/// every index that refers to them moved with them.
fn compact(c: *Context, isl: *Island) void {
    const gpa = isl.events.gpa;
    const base = isl.base;
    const old = c.nodes.items[base..][0..isl.len];
    const map = gpa.alloc(u32, old.len) catch return;
    defer gpa.free(map);
    @memset(map, none);
    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(gpa);
    order.ensureTotalCapacity(gpa, old.len - isl.dead) catch return;
    if (isl.first == none) return;
    var top = isl.first;
    while (true) {
        walk(old, base, top, &order);
        const next = old[top].next;
        if (next == none) break;
        top = next - base;
    }
    const kept = gpa.alloc(Node, order.items.len) catch return;
    defer gpa.free(kept);
    for (order.items, 0..) |rel, i| map[rel] = @intCast(i);
    const re = struct {
        fn f(m: []const u32, b: u32, i: u32) u32 {
            return if (i == none) none else m[i - b] + b;
        }
    }.f;
    for (order.items, kept) |rel, *n| {
        n.* = old[rel];
        // Those directly in the island's box are linked to it each frame.
        if (n.parent != none and n.parent >= base and n.parent < base + old.len) n.parent = re(map, base, n.parent) else n.parent = none;
        n.first_child = re(map, base, n.first_child);
        n.last_child = re(map, base, n.last_child);
        n.next = re(map, base, n.next);
    }
    @memcpy(old[0..kept.len], kept);
    c.nodes.shrinkRetainingCapacity(base + kept.len);
    isl.first = map[isl.first];
    isl.last = map[isl.last];
    for (isl.refs.items) |p| p.* = map[p.*];
    for (isl.eaches.items) |e| {
        e.rel = map[e.rel];
        for (e.order.items) |row| {
            row.start = map[row.start];
            for (row.refs.items) |p| p.* = map[p.*];
        }
    }
    const kmap = isl.events.compact(map) orelse return;
    defer gpa.free(kmap);
    for (isl.eaches.items) |e| for (e.order.items) |row| {
        for (row.handlers.items) |*k| k.* = kmap[k.*];
    };
    isl.len = @intCast(kept.len);
    isl.dead = 0;
}

/// The tree's order from box `rel`, children after their parent.
fn walk(nodes: []const Node, base: u32, rel: u32, out: *std.ArrayList(u32)) void {
    out.appendAssumeCapacity(rel);
    var ch = nodes[rel].first_child;
    while (ch != none) : (ch = nodes[ch - base].next) walk(nodes, base, ch - base, out);
}

/// Lets go of every list and row (the island is let go of).
/// What the island calls of this file, through `Island.lists`.
pub const Fns = struct {
    flush: *const fn (*Context, *Island) void,
    deinit: *const fn (*Island) void,
    windows: *const fn (*Island) void,
};

const fns: Fns = .{ .flush = flush, .deinit = deinit, .windows = windows };

/// Marks the lists whose window moved (scrolled, resized), at the start
/// of a build: their rows are made before anything is answered.
fn windows(isl: *Island) void {
    for (isl.eaches.items) |e| if (e.window) |w| {
        const r = w.f(w.ctx, e.count);
        const hi = @min(r[1], e.count);
        if (@min(r[0], hi) != e.lo or hi != e.lo + e.order.items.len) {
            e.pending = true;
            isl.pending = true;
        }
    };
}

pub fn deinit(isl: *Island) void {
    const gpa = isl.events.gpa;
    for (isl.eaches.items) |e| e.deinit(gpa);
    isl.eaches.clearRetainingCapacity();
}
