//! A retained island (`rfc/retained-ui.md`, phase 3): a box of a frame's
//! tree whose children a view makes once and keeps. Signals change them
//! through bindings, effects that write the properties of one box; the
//! view never runs again. Layout and paint are today's, over the kept
//! boxes, and the island's size is measured again only after a binding
//! that changes layout ran.
//!
//! The kept boxes lie at the start of `Context.nodes`, after the root
//! (indices 1 to `Slot.kept`): a frame starts by keeping them rather than
//! clearing them, and the island's box links to them. Their children come
//! after them, as the tree's order wants; only the island's own boxes come
//! before the box holding them, which paint keeps wherever they are, as
//! it does overlays.
//!
//! For now a window has one island, and an island holds boxes and text:
//! no wrapping text (its lines are the frame's) and no widgets (they run
//! every frame).
const std = @import("std");
const signals = @import("signals");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;
const cull = @import("layout_cull.zig");
const shift = @import("layout_shift.zig");
const ev = @import("retained_events.zig");
const each_mod = @import("retained_each.zig");
pub const Interaction = ev.Interaction;
pub const EventOptions = ev.Options;

/// What a Context keeps of its islands between frames. The first island
/// shown (`island`) is painted and placed from what it kept; the others
/// (`more`) are only not built again.
pub const Slot = struct {
    /// What a frame does for islands, set by the first `retained` or
    /// `ui.memo`: an app with neither links none of it.
    fns: ?*const Fns = null,
    island: ?*Island = null,
    /// The island's boxes, kept after the root: indices `lo` to
    /// `lo + kept - 1`.
    kept: u32 = 0,
    lo: u32 = 1,
    /// The other islands, and where the boxes kept for all of them end.
    more: std.ArrayList(*Island) = .empty,
    end: u32 = 1,
    /// Kept boxes of no island, taken out once they outnumber the others.
    holes: u32 = 0,
    /// Grids kept by islands: none spares layout a search per box.
    grids: u32 = 0,
    /// The island whose view runs now.
    building: ?*Island = null,
    /// The parts of immediate views kept (`memo.zig`), by their boxes' ids.
    memos: @import("memo.zig").Map = .empty,
    /// The box holding the island this frame, else none.
    box: u32 = none,
    /// Kept boxes no binding resized are as last measured (`layout.zig`).
    reuse: bool = false,
    /// The island's boxes are where the last frame arranged them.
    placed: bool = false,
    /// They moved with its box (`layout_shift.zig`).
    shifted: bool = false,

    /// Whether box `i` is one the first island kept.
    pub fn inKept(s: *const Slot, i: u32) bool {
        return i -% s.lo < s.kept;
    }

    /// Whether box `i` is one an island kept.
    pub fn inAny(s: *const Slot, i: u32) bool {
        return i -% 1 < s.end - 1;
    }
};

/// What a binding changes: how the box looks, or its size or place.
pub const Change = enum { paint, layout };

pub const Island = struct {
    c: ?*Context = null,
    /// The island's text and handlers, which outlive frames.
    arena: std.heap.ArenaAllocator,
    /// Owns the bindings: disposed with the island.
    scope: ?*signals.Effect = null,
    /// Its lines' glyphs as painted (`paint_keep.zig`), and the code
    /// that paints them.
    texts: @import("paint_keep.zig").Texts = .{},
    lines: ?*const @import("paint_keep.zig").Fns = null,
    /// What its boxes painted last frame (`island_paint.zig`), and the
    /// code that paints them again.
    paint: @import("island_paint.zig").State = .{},
    painter: ?*const @import("island_paint.zig").Fns = null,
    /// The code that moves its boxes with its box (`layout_shift.zig`).
    shifter: ?*const shift.Fns = null,
    built: bool = false,
    /// The index of the island's first box, and how many there are.
    base: u32 = 0,
    len: u32 = 0,
    /// The boxes directly in the island's box, from `base`.
    first: u32 = none,
    last: u32 = none,
    count: u32 = 0,
    /// The frame that last showed it, and its box in that frame.
    seen: u64 = 0,
    box: u32 = none,
    /// It holds a part of an immediate view (`memo.zig`): never the first
    /// island. `once`: it opened an overlay, and is let go of next frame.
    memo: bool = false,
    once: bool = false,
    /// Frames it may go unshown and keep its boxes: a kept part's rows
    /// that a search hides and shows again come back as they were.
    linger: u8 = 1,
    /// Its place in `Slot.more`, if it is there.
    at: ?u32 = null,
    /// Something inside it is laid out wherever it is (`layout_cull.zig`).
    pinned: bool = false,
    /// Its size may be kept: nothing inside it is laid out per frame.
    keeps_size: bool = false,
    /// A binding changed its size or place since it was measured.
    dirty: bool = true,
    size: ?Size = null,
    /// Holds a scrolling box, whose offset arranging reads.
    scrolls: bool = false,
    /// Its scrolling boxes as last arranged: while their offsets stay,
    /// its places are kept (`keptPlaces`) and their limits put again.
    /// `follows`: one follows its end, and is arranged each frame.
    marks: std.ArrayList(Mark) = .empty,
    follows: bool = false,
    /// The boxes `offsetTo` moved since they were arranged.
    offsets: std.ArrayList(Offset) = .empty,
    /// A binding changed a size or a place since it was arranged.
    moved: bool = true,
    places: ?Places = null,
    /// How far from the origin its boxes are placed, when all are on the
    /// grid `layout_shift.zig` moves them on; else null.
    reach: ?f32 = null,
    /// The boxes answering the pointer and the keys (`retained_events.zig`).
    events: ev.Events,
    /// Its keyed lists (`retained_each.zig`), and whether one changed.
    eaches: std.ArrayList(*each_mod.Each) = .empty,
    /// Set by the first list: apps without lists do not link their code.
    lists: ?*const each_mod.Fns = null,
    pending: bool = false,
    /// The frame whose build last started with its boxes: a list changed
    /// after that is built again in the same frame.
    restarted: u64 = std.math.maxInt(u64),
    /// The row being made, which owns what is made in it.
    cur_row: ?*each_mod.Row = null,
    /// Where the bindings outside rows write (rows keep their own).
    refs: std.ArrayList(*u32) = .empty,
    /// Boxes of rows let go of, not yet taken out.
    dead: u32 = 0,
    /// Its grids (`grid.zig`), whose places the frame does not keep.
    grids: std.ArrayList(KeptGrid) = .empty,

    const KeptGrid = struct { id: u64, spec: @import("grid.zig").Spec };
    const Mark = struct { id: u64, rel: u32, offset: f32, limit: ?f32 };
    /// A box `offsetTo` moved by (dx, dy) since it was arranged.
    pub const Offset = struct { rel: u32, dx: f32, dy: f32 };

    const Size = struct { avail: f32, scale: f32, measured: types.Size, base: types.Size, flexible: bool };
    /// Where its box was arranged, in what view, culling or not.
    const Places = struct { rect: types.Rect, view: types.Rect, culling: bool };

    pub fn init(gpa: std.mem.Allocator) Island {
        return .{ .arena = .init(gpa), .events = .{ .gpa = gpa } };
    }

    /// Whether box `index` is being made by the island's view, outside
    /// its lists' rows.
    pub fn building(isl: *const Island, index: u32) bool {
        if (isl.built or index < isl.base) return false;
        if (isl.cur_row != null) @panic("myzig: a retained list's rows hold no grids for now");
        return true;
    }

    /// Keeps grid `id`, made by the island's view, in `arena` (its own).
    pub fn keepGrid(isl: *Island, arena: std.mem.Allocator, id: u64, spec: @import("grid.zig").Spec) !void {
        try isl.grids.append(arena, .{ .id = id, .spec = spec });
        isl.c.?.island.grids += 1;
    }

    /// The grid box `index` is, if the island made it.
    fn grid(isl: *const Island, c: *Context, index: u32) ?*const @import("grid.zig").Spec {
        if (index < isl.base or index >= isl.base + isl.len) return null;
        const n = &c.nodes.items[index];
        for (isl.grids.items) |*g| if (g.id == n.id) {
            if (n.child_count != g.spec.kept.len) return null;
            return &g.spec;
        };
        return null;
    }

    pub fn deinit(isl: *Island) void {
        isl.drop();
        isl.arena.deinit();
    }

    /// Box `rel` of the island, counted from its first.
    pub fn node(isl: *Island, rel: u32) *Node {
        // Whatever writes it, it may paint otherwise.
        isl.paint.touch(isl.events.gpa, rel, rel);
        return &isl.c.?.nodes.items[isl.base + rel];
    }

    /// Binds box `index` (as `open` or `leaf` returned it, in the
    /// island's view) to `f`, which writes its properties from signals:
    /// `f` runs now, and again whenever a signal it read changes.
    pub fn bind(isl: *Island, index: u32, change: Change, ctx: anytype, comptime f: fn (@TypeOf(ctx), *Node) void) void {
        const B = struct {
            isl: *Island,
            rel: u32,
            change: Change,
            ctx: @TypeOf(ctx),
            fn run(b: *@This()) void {
                f(b.ctx, b.isl.node(b.rel));
                if (b.change == .layout) b.isl.resized(b.rel);
            }
        };
        // The view runs with the island's memory as the frame's.
        const b = isl.c.?.alloc().create(B) catch @panic("OOM");
        b.* = .{ .isl = isl, .rel = index - isl.base, .change = change, .ctx = ctx };
        isl.track(&b.rel);
        _ = signals.effectWith(b, B.run);
    }

    /// `rel`, an index of the island's boxes counted from its first, is
    /// moved with its box when dead boxes are taken out (`each`).
    pub fn track(isl: *Island, rel: *u32) void {
        const refs = if (isl.cur_row) |r| &r.refs else &isl.refs;
        refs.append(isl.events.gpa, rel) catch @panic("OOM");
    }

    /// Answers box `index` (in the island's view) as an immediate view's
    /// `interact` does: `f` gets how the pointer and the keys relate to
    /// it each frame they may have changed, and writes signals or boxes.
    pub fn on(isl: *Island, index: u32, opts: EventOptions, ctx: anytype, comptime f: fn (@TypeOf(ctx), Interaction) void) void {
        const H = struct {
            fn answer(p: *anyopaque, _: *Context, _: u32, it: Interaction) bool {
                f(@ptrCast(@alignCast(p)), it);
                return it.hovered or it.pressed or it.focused;
            }
        };
        isl.handle(index, opts, ctx, H.answer);
    }

    /// `on` with the handler's own answer, for widgets.
    pub fn handle(isl: *Island, index: u32, opts: EventOptions, ctx: anytype, f: ev.Fn) void {
        const k: u32 = @intCast(isl.events.handlers.items.len);
        isl.events.add(isl.c.?, isl.base, index, opts, @ptrCast(@constCast(ctx)), f);
        if (isl.cur_row) |r| r.handlers.append(isl.events.gpa, k) catch @panic("OOM");
    }

    /// A box of `style` with a row per item of `items(ctx)`, made by
    /// `row(ctx, c, isl, item)` and kept by `key(ctx, item)`: when what
    /// `items` reads changes, rows are made, kept, moved or let go of by
    /// their keys, at the start of the next frame. A row is one box; the
    /// items must live until then. Returns the list's box.
    pub fn each(
        isl: *Island,
        c: *Context,
        comptime T: type,
        style: types.Style,
        ctx: anytype,
        comptime items: fn (@TypeOf(ctx)) []const T,
        comptime key: fn (@TypeOf(ctx), T) u64,
        comptime row: fn (@TypeOf(ctx), *Context, *Island, T) void,
    ) u32 {
        return each_mod.each(c, isl, T, style, ctx, items, key, row);
    }

    /// Box `rel` changed its size: it and the boxes it is in are measured
    /// and arranged again, the others are kept.
    pub fn resized(isl: *Island, rel: u32) void {
        isl.dirty = true;
        isl.moved = true;
        if (!isl.built) return;
        const nodes = isl.c.?.nodes.items;
        var i = isl.base + rel;
        while (i >= isl.base and i < isl.base + isl.len and !nodes[i].stale) : (i = nodes[i].parent) {
            nodes[i].stale = true;
        }
    }

    /// Box `rel` moved to `offset` (`Style.offset`), as large as it was:
    /// it and the boxes inside it move by as much, without arranging the
    /// island again (`layout_scroll.zig`). It is laid out wherever it is.
    pub fn offsetTo(isl: *Island, rel: u32, offset: types.Point) void {
        // Not touched (`node`): what it paints moves with it, its ink too
        // (`layout_scroll.zig`), and arranged again, all paint anew.
        const nodes = isl.c.?.nodes.items;
        const n = &nodes[isl.base + rel];
        const from = n.style.offset;
        if (std.meta.eql(from, offset)) return;
        n.style.offset = offset;
        var i = isl.base + rel;
        if (offset.x != 0 or offset.y != 0) while (i != none and !nodes[i].pinned) : (i = nodes[i].parent) {
            nodes[i].pinned = true;
        };
        if (!isl.built or isl.moved) return;
        isl.offsets.append(isl.events.gpa, .{ .rel = rel, .dx = offset.x - from.x, .dy = offset.y - from.y }) catch {
            isl.moved = true;
        };
    }

    /// Binds box `index`'s text to what `f` returns, which must live
    /// while it shows (state's, or static).
    pub fn bindText(isl: *Island, index: u32, ctx: anytype, comptime f: fn (@TypeOf(ctx)) []const u8) void {
        isl.bind(index, .layout, ctx, struct {
            fn set(x: @TypeOf(ctx), n: *Node) void {
                n.content.text.str = f(x);
            }
        }.set);
    }

    /// Lets go of the island's boxes and bindings: it is built again when
    /// next shown.
    pub fn drop(isl: *Island) void {
        // Rows first: their scopes may be the island's scope's.
        if (isl.lists) |l| l.deinit(isl);
        isl.eaches.deinit(isl.events.gpa);
        isl.eaches = .empty;
        isl.texts.deinit(isl.events.gpa);
        isl.texts = .{};
        isl.paint.deinit(isl.events.gpa);
        isl.refs.deinit(isl.events.gpa);
        isl.refs = .empty;
        isl.marks.deinit(isl.events.gpa);
        isl.offsets.deinit(isl.events.gpa);
        isl.offsets = .empty;
        isl.marks = .empty;
        isl.dead = 0;
        if (isl.c) |c| c.island.grids -= @intCast(isl.grids.items.len);
        isl.grids = .empty;
        isl.pending = false;
        if (isl.scope) |s| s.dispose();
        isl.scope = null;
        isl.events.deinit();
        if (isl.c) |c| {
            if (c.island.island == isl) c.island.island = null;
            if (isl.at) |i| {
                const more = &c.island.more;
                _ = more.swapRemove(i);
                if (i < more.items.len) more.items[i].at = i;
                isl.at = null;
            }
        }
        _ = isl.arena.reset(.free_all);
        isl.built = false;
        isl.once = false;
        isl.dirty = true;
        isl.size = null;
        isl.moved = true;
        isl.places = null;
    }
};

/// The grid box `index` is, if an island made it.
pub fn keptGrid(c: *Context, index: u32) ?*const @import("grid.zig").Spec {
    if (c.island.island) |isl| if (isl.grid(c, index)) |g| return g;
    for (c.island.more.items) |isl| if (isl.grid(c, index)) |g| return g;
    return null;
}

/// A box of `style` holding `isl`: built by `view` the first time, kept
/// after that.
pub fn retained(c: *Context, isl: *Island, style: types.Style, state: anytype, comptime view: fn (@TypeOf(state), *Context, *Island) void) void {
    const box = c.open(style, null);
    defer c.end();
    // The first island shown is the one placed and painted from what it kept.
    c.island.fns = &fns;
    if (c.island.island == null and !isl.built and !isl.memo) c.island.island = isl;
    if (c.island.island == isl) c.island.box = box else if (isl.at == null) {
        isl.at = @intCast(c.island.more.items.len);
        c.island.more.append(c.gpa, isl) catch @panic("OOM");
    }
    c.nodes.items[box].island = true;
    isl.seen = c.frame;
    isl.box = box;
    if (!isl.built) {
        isl.lines = &@import("paint_keep.zig").fns;
        isl.painter = &@import("island_paint.zig").fns;
        isl.shifter = &shift.fns;
        build(c, isl, box, state, view);
        return isl.events.run(c, isl.base);
    }
    defer isl.events.run(c, isl.base);
    if (isl.count == 0) return;
    const n = &c.nodes.items[box];
    n.first_child = isl.first +% isl.base;
    n.last_child = isl.last +% isl.base;
    n.child_count = isl.count;
    // Linked to the box last frame, if it is where it was: what lets go of
    // the links (`relocate`, `rects`) lets go of them all.
    const items = c.nodes.items;
    if (items[n.first_child].parent != box or items[n.last_child].parent != box) {
        var ch = n.first_child;
        while (ch != none) : (ch = items[ch].next) items[ch].parent = box;
    }
    if (isl.pinned) cull.pinOpen(c);
}

fn build(c: *Context, isl: *Island, box: u32, state: anytype, comptime view: fn (@TypeOf(state), *Context, *Island) void) void {
    isl.c = c;
    isl.base = box + 1;
    c.island.building = isl;
    defer c.island.building = null;
    const overlays = c.overlays.items.len;
    const Run = struct {
        s: @TypeOf(state),
        c: *Context,
        isl: *Island,
        fn run(r: *@This()) void {
            view(r.s, r.c, r.isl);
        }
    };
    const r = isl.arena.allocator().create(Run) catch @panic("OOM");
    r.* = .{ .s = state, .c = c, .isl = isl };
    // What the view copies into the frame's memory goes in the island's.
    // Its texts too, in blocks of its own.
    const frame_bytes = c.bytes;
    c.bytes = .{};
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &isl.arena);
    isl.scope = signals.effectScopeWith(r, Run.run);
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &isl.arena);
    c.bytes = frame_bytes;
    if (c.overlays.items.len != overlays) {
        if (!isl.memo) @panic("myzig: a retained island holds no overlays for now");
        isl.once = true;
    }
    isl.len = @intCast(c.nodes.items.len - isl.base);
    const n = &c.nodes.items[box];
    isl.first = n.first_child -% isl.base;
    isl.last = n.last_child -% isl.base;
    isl.count = n.child_count;
    isl.pinned = n.pinned;
    isl.keeps_size = for (c.nodes.items[isl.base..]) |m| {
        if (m.content == .text and m.content.text.style.wrap) break false;
    } else true;
    isl.scrolls = for (c.nodes.items[isl.base..]) |m| {
        if (m.style.scroll) break true;
    } else false;
    isl.built = true;
}

pub const restart = @import("retained_prefix.zig").restart;

/// The parts of a frame islands change (`Slot.fns`).
pub const Fns = struct {
    restart: *const fn (*Context, Node) void,
    rects: *const fn (*Context) void,
    deinit: *const fn (*Context) void,
};

pub const fns: Fns = .{ .restart = restart, .rects = rects, .deinit = deinitAll };

/// Lets go of every island and kept part (the context's end).
fn deinitAll(c: *Context) void {
    if (c.island.island) |isl| isl.c = null;
    @import("memo.zig").deinit(c);
    for (c.island.more.items) |isl| isl.c = null;
    c.island.more.deinit(c.gpa);
}

/// The island's size, as last measured, when nothing changed it.
pub fn keptSize(c: *Context, index: u32, avail_w: f32) ?types.Size {
    const isl = c.island.island orelse return null;
    const last = isl.size;
    c.island.reuse = isl.keeps_size and !c.layout_cache.off and last != null and last.?.scale == c.scale;
    // Measured again, it is arranged again.
    if (isl.dirty or !c.island.reuse or last.?.avail != avail_w) {
        isl.moved = true;
        return null;
    }
    const k = last.?;
    const n = c.node(index);
    n.measured = k.measured;
    n.base = k.base;
    n.flexible = k.flexible;
    return k.measured;
}

/// Keeps the island's size, just measured.
pub fn keepSize(c: *Context, index: u32, avail_w: f32) void {
    const isl = c.island.island orelse return;
    const n = c.node(index);
    isl.size = .{ .avail = avail_w, .scale = c.scale, .measured = n.measured, .base = n.base, .flexible = n.flexible };
    isl.dirty = false;
}

/// Whether the island's boxes are where the last frame arranged them:
/// its box arranged in the same place and view, and no binding moved
/// anything since. Else they are arranged again, from what this records.
pub fn keptPlaces(c: *Context, rect: types.Rect) Kept {
    const isl = c.island.island orelse return .again;
    const now: Island.Places = .{ .rect = rect, .view = c.layout_view, .culling = cull.on(c) };
    const last = isl.places;
    const mirrors = @import("direction.zig").mirrors(c);
    const offsets = isl.offsets.items.len > 0;
    const still = !isl.moved and !offsets and (!isl.scrolls or scrolled(c, isl)) and !mirrors;
    // Only scrolled, or boxes offset: they move, without arranging.
    const moves = !isl.moved and !mirrors and !isl.follows and (offsets or isl.marks.items.len > 0);
    isl.places = now;
    isl.moved = false;
    const p = last orelse return again(isl);
    if (!still and moves and std.meta.eql(p, now)) return .scrolled;
    if (!still or p.culling != now.culling) return again(isl);
    if (std.meta.eql(p, now)) {
        c.island.placed = true;
        return .kept;
    }
    // Its box moved, as large: so do its boxes.
    const dx = rect.x - p.rect.x;
    const dy = rect.y - p.rect.y;
    if (p.rect.w != rect.w or p.rect.h != rect.h or !(if (isl.shifter) |f| f.can(isl.reach, dx, dy) else false)) return again(isl);
    c.island.shifted = true;
    return .{ .moved = .{ dx, dy } };
}

/// Arranged again: what `offsetTo` moved is arranged where it is.
fn again(isl: *Island) Kept {
    isl.offsets.clearRetainingCapacity();
    return .again;
}

/// Whether its scrolling boxes are where it was last arranged with.
fn scrolled(c: *Context, isl: *const Island) bool {
    if (isl.follows or isl.marks.items.len == 0) return false;
    for (isl.marks.items) |m| if ((c.scroll.get(m.id) orelse 0) != m.offset) return false;
    return true;
}

/// Its scrolling boxes' offsets and limits, as arranged this frame; or,
/// kept, their limits again (the frame's, cleared before layout).
fn mark(c: *Context, isl: *Island, kept: bool) void {
    if (kept) {
        for (isl.marks.items) |m| if (m.limit) |l| c.scroll_limit.put(c.gpa, m.id, l) catch {};
        return;
    }
    isl.marks.clearRetainingCapacity();
    isl.follows = false;
    for (c.nodes.items[isl.base..][0..isl.len], 0..) |n, rel| if (n.style.scroll and n.id != 0) {
        if (n.style.follow_end) isl.follows = true;
        isl.marks.append(isl.events.gpa, .{ .id = n.id, .rel = @intCast(rel), .offset = c.scroll.get(n.id) orelse 0, .limit = c.scroll_limit.get(n.id) }) catch {
            isl.follows = true;
            return;
        };
    };
}

/// What becomes of the island's places (`keptPlaces`): kept where they
/// were, moved by (dx, dy), scrolled or offset within (`layout_scroll`),
/// or arranged again.
pub const Kept = union(enum) { kept, moved: [2]f32, scrolled, again };

/// Each laid out box's place in `Context.rects`: boxes inside one out of
/// view have none (`layout_cull.zig`), nor do the island's boxes when its
/// box has none.
pub fn rects(c: *Context) void {
    c.rects.clearRetainingCapacity();
    const slot = &c.island;
    const nodes = c.nodes.items;
    const prefix = @import("retained_prefix.zig");
    // Kept but not shown this frame: let go of at the next.
    if (slot.island) |isl| if (slot.kept > 0 and slot.box == none) prefix.unlink(nodes, isl);
    for (slot.more.items) |isl| {
        if (isl.seen != c.frame and isl.base < slot.end) prefix.unlink(nodes, isl);
    }
    var shown = false;
    var i: usize = 0;
    while (i < nodes.len) : (i += 1) {
        // The kept boxes go with their islands.
        if (i == 1) {
            i = slot.end;
            if (i >= nodes.len) break;
        }
        c.rects.put(c.gpa, nodes[i].id, nodes[i].rect) catch {};
        if (i == slot.box) shown = !nodes[i].culled;
        if (nodes[i].culled) i = prefix.skip(nodes, @intCast(i));
    }
    // The other islands' boxes, as the frame's.
    for (slot.more.items) |isl| if (isl.seen == c.frame and isl.base < slot.end and prefix.laidOut(nodes, isl.box)) {
        var k: usize = isl.base;
        while (k < isl.base + isl.len) : (k += 1) {
            c.rects.put(c.gpa, nodes[k].id, nodes[k].rect) catch {};
            if (nodes[k].culled) k = prefix.skip(nodes, @intCast(k));
        }
    };
    if (!shown) return c.rects.dropIsland();
    if (slot.island.?.scrolls) mark(c, slot.island.?, slot.placed or slot.shifted);
    // Where the last frame put them: their places are kept.
    if ((slot.placed or slot.shifted) and c.rects.island_kept) return;
    // Shown, the island was built, with its code.
    slot.island.?.shifter.?.places(c);
}
