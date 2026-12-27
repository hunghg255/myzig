//! A retained island's boxes painted again from what they painted last
//! frame (`island_paint.zig` keeps it): a plain box, its background and
//! border, maybe a line, that nothing wrote since (`State.touch`) paints
//! the instance it made then, at the place it has now, and its line
//! as `paint_keep.zig` moves it, without asking its style again. Its
//! boxes go on as they would: those inside it, the hits. Anything else,
//! or a box whose instances would differ, is painted as `paint.zig`
//! paints it.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const paint = @import("paint.zig");
const keep = @import("paint_keep.zig");
const xf = @import("paint_xf.zig");
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const Painter = paint.Painter;

/// What a box painted of its own last time.
const Rec = struct {
    /// The paint it was kept in (`Recs.now`); 0 when written since.
    stamp: u32 = 0,
    id: u64 = 0,
    opacity: f32 = 0,
    /// It painted: its box met its clip.
    shown: bool = false,
    /// Its background and border, when it has them.
    bg: ?gpu.Instance = null,
};

/// The island's boxes, from its first, as they last painted.
pub const Recs = struct {
    items: std.ArrayList(Rec) = .empty,
    /// The paint keeping them now, and the layout it is of.
    now: u32 = 0,
    layout: u32 = 0,
    /// The paint before, whose boxes paint again; 0 for none.
    prev: u32 = 0,
    /// Boxes painted again, for tests.
    replayed: u64 = 0,

    pub fn deinit(r: *Recs, gpa: std.mem.Allocator) void {
        r.items.deinit(gpa);
        r.* = .{};
    }

    /// Boxes `first` to `last` (from the island's first) may paint
    /// otherwise.
    pub fn touch(r: *Recs, first: u32, last: u32) void {
        if (first >= r.items.items.len) return;
        const end: usize = @min(@as(usize, last) + 1, r.items.items.len);
        for (r.items.items[first..end]) |*x| x.stamp = 0;
    }

    /// Starts keeping a paint of the island's `len` boxes, in layout
    /// `seq`: whether those of the last one may paint again (it was the
    /// layout before).
    pub fn begin(r: *Recs, gpa: std.mem.Allocator, len: u32, seq: u32) bool {
        const fresh = r.now != 0 and r.layout +% 1 == seq and r.items.items.len == len;
        r.prev = if (fresh) r.now else 0;
        r.now +%= 1;
        if (r.now == 0) r.now = 1;
        r.layout = seq;
        if (r.items.items.len != len) {
            r.items.resize(gpa, len) catch r.items.clearRetainingCapacity();
            @memset(r.items.items, .{});
        }
        return fresh;
    }
};

/// Whether box `n` paints only what `Rec` keeps: no space of its own,
/// nothing besides its background, border and one line of kept text.
fn plain(n: *const Node) bool {
    const st = &n.style;
    if (st.shadow != null or st.effect != null or st.gradient != null or st.blur > 0 or st.scroll or st.transform != null or
        (st.clip and st.radius > 0) or n.input_handler != null) return false;
    return switch (n.content) {
        .none => true,
        .text => |*t| keep.keeps(t, false),
        else => false,
    };
}

fn paintsBg(st: *const types.Style) bool {
    return st.background != null or (st.border != null and st.gradient == null);
}

/// Keeps what box `index` painted of its own: from instance `first` on,
/// in `clip`, at `opacity` (`paint.Recorder`).
pub fn note(r: *Recs, p: *Painter, base: u32, index: u32, clip: types.Rect, opacity: f32, sel: bool, first: usize, unusual: bool) void {
    const rel = index -% base;
    if (rel >= r.items.items.len) return;
    const x = &r.items.items[rel];
    const n = p.c.node(index);
    if (unusual or sel or p.sp.mode != .plain or !plain(n)) {
        x.stamp = 0;
        return;
    }
    const v = n.rect.intersect(clip);
    const shown = v.w > 0 and v.h > 0;
    const bg = paintsBg(&n.style);
    if (shown and bg and first >= p.out.items.len) {
        x.stamp = 0;
        return;
    }
    x.* = .{
        .stamp = r.now,
        .id = n.id,
        .opacity = opacity,
        .shown = shown,
        .bg = if (shown and bg) p.out.items[first] else null,
    };
}

/// Paints box `index` again, in `clip`, at the opacity and selectability
/// of the box it is in, as `paint.paintNode` would: false, having painted
/// nothing, when it may not.
pub fn node(r: *Recs, p: *Painter, base: u32, index: u32, clip: types.Rect, opacity_in: f32, selectable_in: bool, tell: bool) bool {
    const c = p.c;
    if (r.prev == 0 or p.sp.mode != .plain or !c.island.inKept(index)) return false;
    const rel = index -% base;
    if (rel >= r.items.items.len) return false;
    const x = r.items.items[rel];
    if (x.stamp != r.prev) return false;
    const n = c.node(index);
    const st = &n.style;
    if (n.id != x.id) return false;
    const opacity = opacity_in * st.opacity;
    if (opacity <= 0.001) return true;
    const selectable = (selectable_in or st.selectable) and !st.control;
    if (selectable or opacity != x.opacity) return false;
    const rect = n.rect;
    const visible = rect.intersect(clip);
    const shown = visible.w > 0 and visible.h > 0;
    const out = p.out;
    const first = out.items.len;
    if (shown) {
        if (!x.shown) return false;
        const clip4 = gpu.clip4(clip);
        if (x.bg) |bg| {
            var i = bg;
            i.rect = .{ rect.x, rect.y, rect.w, rect.h };
            i.clip = clip4;
            out.append(c.gpa, i) catch return false;
        }
        switch (n.content) {
            .text => |*t| {
                const isl = c.island.island.?;
                const inner = rect.inset(st.padding);
                if (!keep.again(c, &isl.texts, index, t, inner.x, inner.y, clip4, opacity, out)) {
                    out.shrinkRetainingCapacity(first);
                    return false;
                }
            },
            else => {},
        }
    }
    r.replayed += 1;
    // Kept for the next frame as it is (moved, or out of its clip, it is
    // painted from it all the same), unless the recorder wants it too.
    if (tell) {
        if (p.rec) |rec| rec.node(rec.ctx, p, index, clip, opacity, false, first, false);
    } else r.items.items[rel].stamp = r.now;
    if (n.interactive and shown) c.next_hits.append(c.gpa, xf.hit(&p.sp, n.id, index, visible, false)) catch {};
    paint.paintChildren(p, n, if (st.clip) paint.padBox(st, rect).intersect(clip) else clip, opacity, false);
    return true;
}
