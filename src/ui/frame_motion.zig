//! Motion frames (`rfc/motion-frames.md`): a frame only tracks asked for
//! keeps the last frame's tree and paints it again, the tracks' values
//! written at this frame's time. The view does not run and nothing is
//! laid out; the instances are those a full frame would make, from the
//! same `paint.zig` on the same boxes.
//!
//! Tracks of sizes (`width`, `height`, `grow`) that moved make the motion
//! frame lay the kept tree out again before it paints, unless islands or
//! kept parts (`ui.memo`) are shown: those frames run the view.
//!
//! A frame is one when, and only when:
//!
//! - only the clock asked for it (`Cause.onlyTime`): no input, resize,
//!   redraw, change of the box under the pointer;
//! - the last frame's animations were all tracks: nothing called
//!   `animationFrame`, `Context.animate` or `motion.animateTo` moving
//!   (`Context.view_animating`), and the view's own `frameIn` is not due;
//! - the tree is a full frame's, no retained island paints from what it
//!   kept, and no web view is shown (they are placed after a full frame).
//!
//! Transitions' moves and exits are painted at the frame's time, and so
//! move on in motion frames; enters that do not collapse are tracks.
//!
//! In check mode (tests; `MYZIG_MOTION_CHECK=1` in Debug builds) each
//! motion frame is followed by the full frame it stands for, at the same
//! time, from the same state: their instances and hits must be the same,
//! or it panics.
//! `MYZIG_MOTION_FRAMES=0` turns motion frames off.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const text = @import("text.zig");
const frame = @import("frame.zig");
const apply_mod = @import("motion_track_apply.zig");
const cause_mod = @import("frame_cause.zig");
const Cause = @import("frame_stats.zig").Cause;
const Hit = @import("hit.zig").Hit;
const Theme = @import("theme.zig").Theme;
const Context = @import("context.zig").Context;
const View = @import("ui.zig").View;
const now = @import("clock.zig").now;

/// Check mode is in tests and Debug builds only.
pub const checks = @import("builtin").is_test or @import("builtin").mode == .debug;

/// What `frame.run` was given.
pub const Args = struct {
    c: *Context,
    view: View,
    ts: *text.TextSystem,
    instances: *std.ArrayList(gpu.Instance),
    size: types.Size,
    scale: f32,
    theme: Theme,
    dt: f32,
    time: f64,
    cause: Cause,
};

/// Whether the frame of `a` may keep the tree.
pub fn qualifies(c: *const Context, a: *const Args) bool {
    const t = c.tracks orelse return false;
    if (!t.on or !t.kept) return false;
    if (!a.cause.onlyTime() or c.seen.view_animating) return false;
    if (a.time >= c.seen.view_due - 0.002) return false;
    // Islands and kept parts lay out from what they kept, in a frame that
    // built them: a size that moves lays out in a full frame there.
    if (c.island.fns != null and apply_mod.movesLayout(t)) return false;
    // Web views are placed, and their covers drawn, after a full frame.
    if (c.web) |l| if (l.built.items.len != 0) return false;
    // Its boxes paint from what they painted (`island_paint.zig`).
    return c.island.island == null;
}

/// Runs the frame as a motion frame if it may: whether the box under the
/// pointer changed, or null when the frame must run the view.
pub fn run(a: *const Args) ?bool {
    const c = a.c;
    if (!qualifies(c, a)) return null;
    const t = c.tracks.?;
    const hot = c.hot;
    var path: std.ArrayList(u64) = .empty;
    defer path.deinit(t.gpa);
    if (checks and t.check) path.appendSlice(t.gpa, c.hot_path.items) catch {};
    paintAgain(a);
    if (checks and t.check) return check(a, hot, path.items);
    return c.hot != hot;
}

fn paintAgain(a: *const Args) void {
    const c = a.c;
    const t = c.tracks.?;
    const t0 = now();
    c.dt = a.dt;
    c.time = a.time;
    c.animating = false;
    c.view_animating = false;
    c.frame_in = null;
    a.ts.atlas.reset_during_frame = false;
    c.next_hits.clearRetainingCapacity();
    // The tree's text and gradients are in the frame's arena: paint's own
    // memory goes elsewhere, let go of after the frame.
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &t.scratch);
    // Painted as in the frame that built the tree: its boxes were built in
    // it (transitions, `motion_transition.zig`).
    c.frame -%= 1;
    // Sizes that moved: the kept tree is laid out again.
    if (t.fns.layout(c)) t.fns.relayout(c, a.size);
    const t1 = now();
    t.fns.apply(c);
    frame.paintTree(c, a.ts, a.instances);
    c.frame +%= 1;
    std.mem.swap(std.heap.ArenaAllocator, &c.arena, &t.scratch);
    _ = t.scratch.reset(.retain_capacity);
    c.stats = .{
        .layout_ms = (t1 - t0) * 1000,
        .paint_ms = (now() - t1) * 1000,
        .nodes = c.nodes.items.len,
        .instances = a.instances.items.len,
    };
    frame.commit(c, a.instances);
    // The view runs when it asked to.
    if (std.math.isFinite(c.seen.view_due)) {
        const due: f32 = @floatCast(@max(0.001, c.seen.view_due - c.time));
        c.frame_in = if (c.frame_in) |f| @min(f, due) else due;
    }
    cause_mod.end(c, a.cause, true, null);
}

/// The full frame a motion frame stands for, at its time from the state it
/// started from, must draw and hit the same.
fn check(a: *const Args, hot: u64, path: []const u64) bool {
    const c = a.c;
    const gpa = c.gpa;
    const drawn = gpa.dupe(gpu.Instance, a.instances.items) catch return c.hot != hot;
    defer gpa.free(drawn);
    const hits = gpa.dupe(Hit, c.hits.items) catch return c.hot != hot;
    defer gpa.free(hits);
    const animating = c.animating;
    c.hot = hot;
    c.hot_path.clearRetainingCapacity();
    c.hot_path.appendSlice(gpa, path) catch {};
    apply_mod.restore(c);
    _ = frame.full(c, a.view, a.ts, a.instances, a.size, a.scale, a.theme, a.dt, a.time, a.cause);
    compare(drawn, a.instances.items, hits, c.hits.items, animating, c.animating);
    return c.hot != hot;
}

fn compare(drawn: []const gpu.Instance, full: []const gpu.Instance, hits: []const Hit, full_hits: []const Hit, animating: bool, full_animating: bool) void {
    const msg = "a motion frame differs from the full frame at its time: a view reads the time, or a value that moves, other than through tracks (`rfc/motion-frames.md`; MYZIG_MOTION_FRAMES=0 turns motion frames off)";
    if (drawn.len != full.len) std.debug.panic("myzig: {s}: {d} instances, not {d}", .{ msg, drawn.len, full.len });
    for (drawn, full, 0..) |x, y, i| {
        if (!std.mem.eql(u8, std.mem.asBytes(&x), std.mem.asBytes(&y)))
            std.debug.panic("myzig: {s}: instance {d} of {d}", .{ msg, i, drawn.len });
    }
    if (hits.len != full_hits.len) std.debug.panic("myzig: {s}: {d} hits, not {d}", .{ msg, hits.len, full_hits.len });
    for (hits, full_hits) |x, y| {
        if (!std.meta.eql(x, y)) std.debug.panic("myzig: {s}: the hit of box {x}", .{ msg, x.id });
    }
    if (animating != full_animating) std.debug.panic("myzig: {s}: animating {}, not {}", .{ msg, animating, full_animating });
}
