//! Tracks written into the tree (`motion_track.zig`): just before paint,
//! each use's value at the frame's time goes into its box, and what it
//! overwrote is kept. The next frame starts by putting that back, so the
//! tree is as the view built it again: a motion frame writes the next
//! values over it, a full frame's kept boxes (`ui.memo`) start from it.
const std = @import("std");
const types = @import("types.zig");
const motion = @import("motion.zig");
const track = @import("motion_track.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;

/// What a use overwrote.
pub const Saved = struct {
    index: u32,
    what: enum(u8) { opacity, transform, background, border, text, icon, node, width, height, grow },
    f: f32 = 0,
    len: types.Length = .auto,
    xf: ?types.Affine = null,
    col: ?types.Color = null,
};

/// What a color track shows now.
pub fn colorOf(tr: *const track.Track) types.Color {
    if (!tr.ch.moving and !tr.ch.pending) return tr.to;
    return motion.mixPremultiplied(tr.from, tr.to, @floatCast(std.math.clamp(tr.ch.value, 0, 1)));
}

/// The step of a clock of `period` in `steps` at `time`, or the part of
/// its period; and in how long its next step comes.
pub fn clockAt(u: *const track.Use, time: f64) struct { f32, ?f32 } {
    const p = u.period;
    if (u.steps == 0) {
        const t = time / p;
        return .{ @floatCast(t - @floor(t)), null };
    }
    const n: f64 = @floatFromInt(u.steps);
    const in_turn = @mod(time, p);
    const step: u32 = @min(u.steps - 1, @as(u32, @intFromFloat(in_turn * n / p)));
    const next_at = (@floor(time / (p / n)) + 1) * (p / n);
    return .{ @floatFromInt(step), @floatCast(@max(0.001, next_at - time)) };
}

/// Whether a size track will move this frame: a motion frame lays out.
pub fn movesLayout(t: *const track.Table) bool {
    for (t.uses.items) |*u| if (u.kind == .value and u.prop.layout()) {
        const tr = t.tracks.getPtr(u.key) orelse continue;
        if (tr.ch.moving or tr.ch.pending) return true;
    };
    return false;
}

/// Writes the size tracks' values at `c.time`, before layout; whether one
/// is not what it was the last time. Undone with the others (`restore`).
pub fn applyLayout(c: *Context) bool {
    const t = c.tracks orelse return false;
    t.saved.clearRetainingCapacity();
    t.nodes.clearRetainingCapacity();
    var changed = false;
    var live = false;
    const nodes = c.nodes.items;
    for (t.uses.items) |*u| if (u.kind == .value and u.prop.layout() and u.index < nodes.len) {
        const tr = t.tracks.getPtr(u.key) orelse continue;
        tr.ch.advance(c.time);
        if (tr.ch.moving or tr.ch.pending) live = true;
        const v: f32 = @floatCast(tr.ch.value);
        if (v != u.last) changed = true;
        u.last = v;
        const st = &nodes[u.index].style;
        switch (u.prop) {
            .width => {
                save(t, .{ .index = u.index, .what = .width, .len = st.width });
                st.width = .{ .px = @max(0, v) };
            },
            .height => {
                save(t, .{ .index = u.index, .what = .height, .len = st.height });
                st.height = .{ .px = @max(0, v) };
            },
            else => {
                save(t, .{ .index = u.index, .what = .grow, .f = st.grow });
                st.grow = @max(0, v);
            },
        }
    };
    if (live) c.animating = true;
    return changed;
}

/// What a use's value does to the frame: it moves, or its clock steps in
/// `soon` seconds.
pub const Step = struct { live: bool = false, soon: ?f32 = null };

/// Writes every other use's value at `c.time` into its box, after layout.
/// Asks for frames while a track moves, and at a clock's next step.
pub fn apply(c: *Context) void {
    const t = c.tracks orelse return;
    var live = false;
    var soon: ?f32 = null;
    const nodes = c.nodes.items;
    for (t.uses.items) |*u| {
        if (u.index >= nodes.len) continue;
        const s = u.run(c, t, u, &nodes[u.index]);
        live = live or s.live;
        if (s.soon) |x| soon = if (soon) |y| @min(x, y) else x;
    }
    // Not `animationFrame`: the view reads none of it.
    if (live) c.animating = true;
    if (soon) |s| c.frame_in = if (c.frame_in) |f| @min(f, s) else s;
}

// Each kind of use writes its box by its own function, linked by the
// call that makes such uses: an app pays for the kinds it uses.

fn moved(c: *const Context, t: *track.Table, key: u64) ?*track.Track {
    const tr = t.tracks.getPtr(key) orelse return null;
    tr.ch.advance(c.time);
    return tr;
}

fn moving(tr: *const track.Track) Step {
    return .{ .live = tr.ch.moving or tr.ch.pending };
}

/// `track`'s: sizes were written before layout (`applyLayout`).
pub fn runValue(c: *Context, t: *track.Table, u: *track.Use, n: *Node) Step {
    if (u.prop.layout()) return .{};
    const tr = moved(c, t, u.key) orelse return .{};
    write(t, u.index, n, u.prop, @floatCast(tr.ch.value));
    return moving(tr);
}

/// `trackColor`'s.
pub fn runColor(c: *Context, t: *track.Table, u: *track.Use, n: *Node) Step {
    const tr = moved(c, t, u.key) orelse return .{};
    writeColor(t, u.index, n, u.prop, colorOf(tr));
    return moving(tr);
}

/// `trackWith`'s and `channelWith`'s: a value of `motion`'s store.
pub fn runChannel(c: *Context, t: *track.Table, u: *track.Use, n: *Node) Step {
    const ch = c.motion.channels.getPtr(u.key) orelse return .{};
    ch.advance(c.time);
    keepNode(t, u.index, n);
    u.apply.?(&u.data, @floatCast(ch.value), n);
    return .{ .live = ch.moving or ch.pending };
}

fn clockStep(at: struct { f32, ?f32 }) Step {
    return if (at[1]) |s| .{ .soon = s } else .{ .live = true };
}

/// `spin`'s.
pub fn runSpin(c: *Context, t: *track.Table, u: *track.Use, n: *Node) Step {
    const at = clockAt(u, c.time);
    // In steps, the clock gives the step: a turn is that share of them.
    const turn = if (u.steps == 0) at[0] else at[0] / @as(f32, @floatFromInt(u.steps));
    write(t, u.index, n, .rotation, turn * 360);
    return clockStep(at);
}

/// `clockWith`'s.
pub fn runClock(c: *Context, t: *track.Table, u: *track.Use, n: *Node) Step {
    const at = clockAt(u, c.time);
    keepNode(t, u.index, n);
    u.apply.?(&u.data, at[0], n);
    return clockStep(at);
}

fn save(t: *track.Table, s: Saved) void {
    t.saved.append(t.gpa, s) catch {};
}

fn keepNode(t: *track.Table, index: u32, n: *const Node) void {
    save(t, .{ .index = index, .what = .node, .f = @floatFromInt(t.nodes.items.len) });
    t.nodes.append(t.gpa, n.*) catch {
        _ = t.saved.pop();
    };
}

fn write(t: *track.Table, index: u32, n: *Node, prop: track.Prop, v: f32) void {
    const st = &n.style;
    switch (prop) {
        .opacity => {
            save(t, .{ .index = index, .what = .opacity, .f = st.opacity });
            st.opacity *= v;
        },
        .x, .y, .scale, .rotation => {
            save(t, .{ .index = index, .what = .transform, .xf = st.transform });
            const m: types.Affine = switch (prop) {
                .x => .translation(v, 0),
                .y => .translation(0, v),
                .scale => .scaling(v, v),
                else => .rotation(v),
            };
            st.transform = if (st.transform) |own| own.then(m) else m;
        },
        else => {},
    }
}

fn writeColor(t: *track.Table, index: u32, n: *Node, prop: track.Prop, col: types.Color) void {
    switch (prop) {
        .background => {
            save(t, .{ .index = index, .what = .background, .col = n.style.background });
            n.style.background = col;
        },
        .border => {
            save(t, .{ .index = index, .what = .border, .col = n.style.border });
            n.style.border = col;
        },
        else => switch (n.content) {
            .text => |*x| {
                save(t, .{ .index = index, .what = .text, .col = x.color });
                x.color = col;
            },
            .icon => |*x| {
                save(t, .{ .index = index, .what = .icon, .col = x.color });
                x.color = col;
            },
            else => {},
        },
    }
}

/// Puts back what the last frame's uses overwrote, last first.
pub fn restore(c: *Context) void {
    const t = c.tracks orelse return;
    const nodes = c.nodes.items;
    var i = t.saved.items.len;
    while (i > 0) {
        i -= 1;
        const s = t.saved.items[i];
        if (s.index >= nodes.len) continue;
        const n = &nodes[s.index];
        switch (s.what) {
            .opacity => n.style.opacity = s.f,
            .transform => n.style.transform = s.xf,
            .background => n.style.background = s.col,
            .border => n.style.border = s.col,
            .text => if (n.content == .text) {
                n.content.text.color = s.col.?;
            },
            .icon => if (n.content == .icon) {
                n.content.icon.color = s.col.?;
            },
            .node => n.* = t.nodes.items[@intFromFloat(s.f)],
            .width => n.style.width = s.len,
            .height => n.style.height = s.len,
            .grow => n.style.grow = s.f,
        }
    }
    t.saved.clearRetainingCapacity();
    t.nodes.clearRetainingCapacity();
}
