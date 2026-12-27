//! A retained island's paint, kept (`retained.zig`): the instances and
//! hits its boxes made last frame, and where each box's own instances
//! lie in them. While its boxes stay where they were, in the same clip,
//! the frame takes them again and paints anew only the boxes its
//! bindings and handlers reached (`State.touch`), each in the place its
//! instances had. When a box would paint other instances there (more or
//! fewer of them, another name), or was not painted last frame, the
//! island is painted whole again.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const paint = @import("paint.zig");
const Hit = @import("hit.zig").Hit;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;
const Painter = paint.Painter;
const replay = @import("island_replay.zig");

/// What a box painted of its own last frame, and how.
const Rec = struct {
    /// Its instances, from the island's first.
    start: u32,
    len: u32,
    clip: types.Rect,
    opacity: f32,
    id: u64,
    interactive: bool,
    /// What else decides what the boxes inside it paint.
    look: Look,
};

/// A box's style that reaches the boxes inside it.
const Look = struct { opacity: f32, clip: bool, selectable: bool, control: bool };

fn lookOf(n: *const Node) Look {
    return .{ .opacity = n.style.opacity, .clip = n.style.clip, .selectable = n.style.selectable, .control = n.style.control };
}

/// What the island's box paints in.
const Env = struct {
    rect: types.Rect,
    clip: types.Rect,
    opacity: f32,
    selectable: bool,
    scale: f32,
    resets: u32,
    drops: u32,
    len: u32,
    /// Boxes out of the clip are skipped (`paint_ink.zig`).
    cull: bool,
};

pub const State = struct {
    /// `seg`, `hits` and `recs` hold last frame's paint, in `env`.
    ok: bool = false,
    env: Env = undefined,
    seg: std.ArrayList(gpu.Instance) = .empty,
    hits: std.ArrayList(Hit) = .empty,
    recs: std.AutoHashMapUnmanaged(u32, Rec) = .empty,
    /// The boxes changed since, from the island's first: first and last.
    dirty: std.ArrayList([2]u32) = .empty,
    /// Frames painted from last frame's paint, and painted whole.
    patched: u64 = 0,
    recorded: u64 = 0,
    /// Its boxes' inks, kept while they move with the island.
    inks: @import("paint_ink.zig").Held = .{},
    /// What each box painted of its own (`island_replay.zig`).
    again: replay.Recs = .{},

    /// Boxes `first` to `last` (from the island's first) may paint
    /// otherwise.
    pub fn touch(s: *State, gpa: std.mem.Allocator, first: u32, last: u32) void {
        s.inks.touch(gpa, first, last);
        s.again.touch(first, last);
        if (!s.ok) return;
        if (s.dirty.items.len >= 256) return s.drop();
        s.dirty.append(gpa, .{ first, last }) catch s.drop();
    }

    /// Paints the island whole next frame.
    pub fn drop(s: *State) void {
        s.ok = false;
        s.dirty.clearRetainingCapacity();
    }

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.seg.deinit(gpa);
        s.hits.deinit(gpa);
        s.recs.deinit(gpa);
        s.dirty.deinit(gpa);
        s.inks.deinit(gpa);
        s.again.deinit(gpa);
        s.* = .{};
    }
};

/// Reached through the island (`Island.painter`): apps without one do not
/// carry it.
pub const Fns = struct { children: *const @TypeOf(children) };
pub const fns: Fns = .{ .children = children };

/// Paints the boxes in the island's box `box`.
fn children(p: *Painter, box: u32, clip: types.Rect, opacity: f32, selectable: bool) void {
    const c = p.c;
    const isl = c.island.island.?;
    const s = &isl.paint;
    const env: Env = .{
        .rect = c.node(box).rect,
        .clip = clip,
        .opacity = opacity,
        .selectable = selectable,
        .scale = c.scale,
        .resets = c.text.atlas.resets,
        .drops = c.text.drops,
        .len = isl.len,
        .cull = p.ink != null,
    };
    // What paints otherwise than the tree says: moved, transformed,
    // gone boxes, web views, canvases, painting all of it.
    const can = c.island.placed and c.island.kept > 0 and p.sp.mode == .plain and !selectable and
        c.web == null and c.canvas_record == null and c.motion.boxes.count() == 0 and c.motion.moving_boxes == 0 and p.going.n == 0;
    if (can and s.ok and std.meta.eql(s.env, env)) {
        if (patch(p, isl.base, s)) {
            s.patched += 1;
            s.dirty.clearRetainingCapacity();
            return;
        }
    }
    record(p, isl.events.gpa, s, box, env, can);
}

/// Paints the island whole, keeping what each box paints.
fn record(p: *Painter, gpa: std.mem.Allocator, s: *State, box: u32, env: Env, can: bool) void {
    const c = p.c;
    s.drop();
    s.recs.clearRetainingCapacity();
    const R = struct {
        s: *State,
        gpa: std.mem.Allocator,
        seg0: usize,
        ok: bool,
        base: u32,
        /// What each box paints is kept to paint it again next frame.
        note: bool,

        fn node(ctx: *anyopaque, q: *Painter, index: u32, clip: types.Rect, opacity: f32, sel: bool, first: usize, unusual: bool) void {
            const r: *@This() = @ptrCast(@alignCast(ctx));
            if (r.note) replay.note(&r.s.again, q, r.base, index, clip, opacity, sel, first, unusual);
            if (!r.ok) return;
            const n = q.c.node(index);
            if (unusual or sel or odd(n)) {
                r.ok = false;
                return;
            }
            r.s.recs.put(r.gpa, index, .{
                .start = @intCast(first - r.seg0),
                .len = @intCast(q.out.items.len - first),
                .clip = clip,
                .opacity = opacity,
                .id = n.id,
                .interactive = n.interactive,
                .look = lookOf(n),
            }) catch {
                r.ok = false;
            };
        }
    };
    const isl = c.island.island.?;
    // Its lines are kept (`paint.paintText`): so is what its boxes paint,
    // painted again while nothing paints otherwise than the tree says.
    const note = c.island.placed or c.island.shifted;
    const fresh = note and s.again.begin(gpa, isl.len, c.layout_seq);
    if (!note) s.again.prev = 0;
    var r: R = .{ .s = s, .gpa = gpa, .seg0 = p.out.items.len, .ok = can, .base = isl.base, .note = note };
    const h0 = c.next_hits.items.len;
    const rec: paint.Recorder = .{ .ctx = &r, .node = R.node };
    const prev = p.rec;
    p.rec = &rec;
    defer p.rec = prev;
    const F = struct {
        fn node(ctx: *anyopaque, q: *Painter, index: u32, clip: types.Rect, opacity: f32, sel: bool) bool {
            const rr: *R = @ptrCast(@alignCast(ctx));
            return replay.node(&rr.s.again, q, rr.base, index, clip, opacity, sel, rr.ok);
        }
    };
    const fast: paint.Fast = .{ .ctx = &r, .node = F.node };
    const prev_fast = p.fast;
    if (fresh and p.sp.mode == .plain and !env.selectable and c.web == null and c.canvas_record == null and
        c.motion.boxes.count() == 0 and c.motion.moving_boxes == 0 and p.going.n == 0) p.fast = &fast;
    defer p.fast = prev_fast;
    const n = c.node(box);
    paint.paintChildren(p, n, env.clip, env.opacity, env.selectable);
    if (!r.ok) return;
    s.seg.clearRetainingCapacity();
    s.hits.clearRetainingCapacity();
    s.seg.appendSlice(gpa, p.out.items[r.seg0..]) catch return;
    s.hits.appendSlice(gpa, c.next_hits.items[h0..]) catch return;
    s.env = env;
    s.ok = true;
    s.recorded += 1;
}

/// What a box paints that `paintOwn` does not make alone: rows of data
/// (effects, gradients, layers), scroll bars, pictures, input of its own.
fn odd(n: *const Node) bool {
    const st = &n.style;
    return st.effect != null or st.gradient != null or st.blur > 0 or st.scroll or st.transform != null or
        (st.clip and st.radius > 0) or n.input_handler != null or n.content == .image;
}

/// Last frame's paint, with the boxes touched since painted anew.
fn patch(p: *Painter, base: u32, s: *State) bool {
    const c = p.c;
    const out = p.out;
    const seg0 = out.items.len;
    const h0 = c.next_hits.items.len;
    out.appendSlice(c.gpa, s.seg.items) catch return false;
    c.next_hits.appendSlice(c.gpa, s.hits.items) catch {
        out.shrinkRetainingCapacity(seg0);
        return false;
    };
    for (s.dirty.items) |d| {
        var rel = d[0];
        while (rel <= d[1]) : (rel += 1) if (!again(p, s, base + rel, seg0)) {
            out.shrinkRetainingCapacity(seg0);
            c.next_hits.shrinkRetainingCapacity(h0);
            return false;
        };
    }
    return true;
}

/// Paints box `index` anew where its instances lie, if it paints as many
/// as it did, with the same name. (Its ink may differ: it was painted, so
/// its box, or one inside it, meets the clip, and paints the same.)
fn again(p: *Painter, s: *State, index: u32, seg0: usize) bool {
    const c = p.c;
    const out = p.out;
    if (!c.island.inKept(index)) return false;
    const n = c.node(index);
    const rec = s.recs.get(index) orelse return unseen(s, c.nodes.items, index);
    if (n.id != rec.id or n.interactive != rec.interactive or odd(n)) return false;
    if (!std.meta.eql(lookOf(n), rec.look)) return false;
    const t0 = out.items.len;
    paint.paintOwn(p, index, n, rec.clip, rec.opacity, false);
    const made = out.items[t0..];
    defer out.shrinkRetainingCapacity(t0);
    if (made.len != rec.len) return false;
    @memcpy(out.items[seg0 + rec.start ..][0..made.len], made);
    @memcpy(s.seg.items[rec.start..][0..made.len], made);
    return true;
}

/// Whether box `index`, not painted last frame, is not painted now: a
/// box it is in is out of view, so nothing inside it was laid out; or,
/// out of view itself (nothing inside it laid out), it is out of the
/// clip the nearest box painted around it gives.
fn unseen(s: *const State, nodes: []const Node, index: u32) bool {
    const n = &nodes[index];
    var i = n.parent;
    while (i != none and i < nodes.len) : (i = nodes[i].parent) {
        if (nodes[i].culled) return true;
        const a = s.recs.get(i) orelse continue;
        const clip = if (nodes[i].style.clip) paint.padBox(&nodes[i].style, nodes[i].rect).intersect(a.clip) else a.clip;
        const v = n.rect.intersect(clip);
        return n.culled and !(v.w > 0 and v.h > 0);
    }
    return false;
}
