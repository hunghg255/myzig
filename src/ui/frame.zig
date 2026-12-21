//! One frame of native UI, shared by windows (`Surface`) and the headless
//! `Tester`: build the view (again while interactions change state), lay
//! it out, paint it into instances, and update what the pointer is over.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const text = @import("text.zig");
const layout = @import("layout.zig");
const paint = @import("paint.zig");
const selection = @import("selection.zig");
const Theme = @import("theme.zig").Theme;
const Context = @import("context.zig").Context;
const none = @import("node.zig").none;
const View = @import("ui.zig").View;
const now = @import("clock.zig").now;
const frame_log = @import("frame_log.zig");
const cause_mod = @import("frame_cause.zig");
const Cause = @import("frame_stats.zig").Cause;

pub const Result = struct {
    /// The box under a still pointer changed: another frame should follow.
    hot_changed: bool,
};

pub fn run(c: *Context, view: View, ts: *text.TextSystem, instances: *std.ArrayList(gpu.Instance), size: types.Size, scale: f32, theme: Theme, dt: f32, time: f64) Result {
    const cause = cause_mod.of(c, size, scale, &theme, time);
    if (c.tracks) |t| {
        // The tree as built, tracks' last values taken out.
        t.fns.restore(c);
        const args: @import("frame_motion.zig").Args = .{ .c = c, .view = view, .ts = ts, .instances = instances, .size = size, .scale = scale, .theme = theme, .dt = dt, .time = time, .cause = cause };
        if (t.fns.motion(&args)) |hot| return .{ .hot_changed = hot };
    }
    return full(c, view, ts, instances, size, scale, theme, dt, time, cause);
}

/// A frame that runs the view: build, layout, tracks, paint.
pub fn full(c: *Context, view: View, ts: *text.TextSystem, instances: *std.ArrayList(gpu.Instance), size: types.Size, scale: f32, theme: Theme, dt: f32, time: f64, cause: Cause) Result {
    cause_mod.sawHot(c);
    if (c.tracks) |t| t.kept = false;
    c.view_animating = false;
    c.dt = dt;
    c.time = time;
    c.size = size;
    c.scale = scale;
    c.theme = theme;
    c.animating = false;
    c.frame_in = null;
    ts.setFamilies(theme.font, theme.mono_font);
    // A retained island's lines are not used by measuring them again.
    ts.layouts.held = c.island.end - 1;
    ts.beginFrame();
    if (frame_log.enabled) frame_log.begin(c, ts);

    const t0 = now();
    // Notches of a wheel glide on, to this frame's time.
    @import("wheel.zig").glide(c);
    @import("scrollbar.zig").input(c);
    if (c.input.pressed) c.selection.pressed = true;
    c.copy_done = false;
    c.copy_requested = false;
    for (c.input.ops) |op| if (op == .command and op.command == .copy) {
        c.copy_requested = true;
    };
    c.begin();
    // Tab moves the focus when no box takes it (a terminal, an editor).
    const tab = c.tabPressed();
    c.shortcut_taken = false;
    var passes: u32 = 0;
    while (true) : (passes += 1) {
        if (c.tracks) |t| t.uses.clearRetainingCapacity();
        // Each pass's texts map anew (their memory is the pass's).
        c.selection.sources.clearRetainingCapacity();
        view.build(view.ptr, c);
        if (passes == 0) if (tab) |back| if (!c.shortcut_taken) {
            if (c.moveFocus(back)) c.shortcut_taken = true;
        };
        if (c.stack.items.len != 1)
            std.debug.panic("myzig: {d} box(es) left open: every column, row, card, scroll and pressable needs an end", .{c.stack.items.len - 1});
        if (!c.changed or passes >= 3) break;
        c.rebuild();
    }
    c.linkOverlays();

    // Copy with no field's selection to take: the page's selection, as
    // the source it shows where its texts ask (Markdown's).
    if (c.copy_requested and !c.copy_done and c.selection.text.items.len > 0)
        c.clipboard.write(c.clipboard.ctx, c.selection.sourceText(true) orelse c.selection.text.items);

    const t1 = now();
    if (frame_log.enabled) frame_log.mark(1);
    // Tracks of sizes are laid out (`motion_track.zig`).
    if (c.tracks) |t| _ = t.fns.layout(c);
    layoutTree(c, size);

    const t2 = now();
    if (frame_log.enabled) frame_log.mark(2);
    // What the view asked for in a while, before tracks ask for theirs.
    const view_in = c.frame_in;
    if (c.tracks) |t| t.fns.apply(c);
    paintTree(c, ts, instances);
    const t3 = now();
    if (frame_log.enabled) frame_log.mark(3);
    c.stats = .{
        .build_ms = (t1 - t0) * 1000,
        .layout_ms = (t2 - t1) * 1000,
        .paint_ms = (t3 - t2) * 1000,
        .passes = passes + 1,
        .nodes = c.nodes.items.len,
        .instances = instances.items.len,
    };
    if (frame_log.enabled) frame_log.end(c, ts, instances.items);
    const hot_before = c.hot;
    commit(c, instances);
    c.finish();
    cause_mod.end(c, cause, false, view_in);
    if (c.tracks) |t| t.kept = true;
    return .{ .hot_changed = c.hot != hot_before };
}

/// Lays the tree out in the window, and records where its boxes are.
/// Inlined: a motion frame reaches it only once a size is tracked.
pub inline fn layoutTree(c: *Context, size: types.Size) void {
    c.scroll_moved.clearRetainingCapacity();
    c.scroll_limit.clearRetainingCapacity();
    c.layout_seq +%= 1;
    if (c.layout_seq == 0) c.layout_seq = 1;
    c.layout_pass = c.layout_seq;
    @import("layout_cache.zig").beginFrame(c);
    _ = layout.measureRoot(c, size.w);
    layout.arrange(c, 0, .{ .w = size.w, .h = size.h });
    c.layout_pass = 0;
    // Boxes inside one out of view have no place (`layout_cull.zig`).
    if (c.island.fns) |f| f.rects(c) else rects(c);
}

/// Paints the tree into `instances`, and notes where text can be selected.
pub fn paintTree(c: *Context, ts: *text.TextSystem, instances: *std.ArrayList(gpu.Instance)) void {
    ts.images.reset_during_frame = false;
    selection.beginPaint(c);
    paint.paint(c, instances);
    if (ts.atlas.reset_during_frame or ts.images.reset_during_frame) {
        // An atlas filled up and was reset: earlier sprites are stale.
        c.next_hits.clearRetainingCapacity();
        selection.beginPaint(c);
        paint.paint(c, instances);
    }
    selection.afterPaint(c);
}

/// What the frame painted takes the pointer, and places web views.
pub fn commit(c: *Context, instances: *std.ArrayList(gpu.Instance)) void {
    c.commitHits();
    if (c.snap_update) |update| update(c);
    // Web views go where the frame shows them (`webview.zig`).
    if (c.web) |l| l.place(c, instances.items);
}

/// Each laid out box's place in `Context.rects`, in a tree with no
/// islands: boxes inside one out of view have none.
fn rects(c: *Context) void {
    c.rects.clearRetainingCapacity();
    const nodes = c.nodes.items;
    var i: usize = 0;
    while (i < nodes.len) : (i += 1) {
        c.rects.put(c.gpa, nodes[i].id, nodes[i].rect) catch {};
        if (nodes[i].culled) while (nodes[i].last_child != none) {
            i = nodes[i].last_child;
        };
    }
    c.rects.dropIsland();
}
