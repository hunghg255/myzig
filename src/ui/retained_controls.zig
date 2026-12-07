//! Form controls for retained islands (`retained.zig`): checkboxes,
//! switches, radio buttons and sliders over signals. Each is made once
//! with the boxes of its immediate twin (`widgets.zig`), looks as it does
//! frame for frame, and is answered when the pointer, the keys or its
//! signal (set by the app) may have changed it.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const widgets = @import("widgets.zig");
const retained = @import("retained.zig");
const ev = @import("retained_events.zig");
const ids = @import("context_ids.zig");
const Signal = @import("signals").Signal;
const Island = retained.Island;
const Interaction = retained.Interaction;
const Leaf = widgets.Leaf;

pub const SliderOptions = widgets.SliderOptions;

/// A box of a control a frame does not show: no size, nothing to paint,
/// out of the flow.
pub const hidden: types.Style = .{ .absolute = true };

/// Writes box `rel` as `leaf` shows it (hidden when null), named as the
/// immediate twin's box at `place` in box `parent` is. Measured again
/// when it changed and `change` is `.layout`.
pub fn put(isl: *Island, rel: u32, parent: u64, place: u32, leaf: ?Leaf, change: retained.Change) void {
    const m = isl.node(rel);
    const l: Leaf = leaf orelse .{ .style = hidden };
    const id = if (leaf != null) ids.mixId(parent, place) else ids.mixId(parent, 64 + place);
    if (m.id == id and std.meta.eql(m.style, l.style) and std.meta.eql(m.content, l.content)) return;
    // Named again, it is placed again (`Context.rects`).
    const renamed = m.id != id;
    m.id = id;
    m.style = l.style;
    m.content = l.content;
    if (change == .layout or renamed) isl.resized(rel);
}

/// The box a control is pressed through, as `widgets.pressable` makes it.
const row: types.Style = .{ .direction = .row, .align_items = .center, .control = true };

fn atRest(c: *Context, index: u32) Interaction {
    const id = c.node(index).id;
    return .{ .id = id, .rect = null, .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id };
}

/// A checkbox (`radius` 5) or a switch over `value`, and its label.
fn checkOrSwitch(c: *Context, isl: *Island, title: []const u8, value: *Signal(bool), comptime kind: enum { check, switch_ }) u32 {
    var base = row;
    base.gap = if (kind == .check) 8 else 10;
    const i = c.open(base, null);
    const inner = c.open(.{}, null);
    const leaf = c.leaf(hidden, .none, null);
    c.end();
    widgets.text(c, title, .{});
    c.end();
    const T = struct {
        base: types.Style,
        value: *Signal(bool),
        title: []const u8,
        isl: *Island,
        inner: u32,
        leaf: u32,
        /// The value it last showed.
        shown: bool,

        fn watch(p: *anyopaque) bool {
            const t: *@This() = @ptrCast(@alignCast(p));
            return t.value.peek() != t.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it: Interaction) bool {
            const t: *@This() = @ptrCast(@alignCast(p));
            ev.rest(cx, it.id, 0, if (t.shown) 1 else 0);
            if (kind == .check) ev.rest(cx, it.id, 1, 0);
            if (it.clicked) {
                t.value.set(!t.value.peek());
                cx.changed = true;
            }
            const goal: f32 = if (t.value.peek()) 1 else 0;
            const done = t.show(cx, index, it);
            return it.hovered or it.pressed or it.focused or done != goal;
        }

        /// Its look this frame; returns how far it is on.
        fn show(t: *@This(), cx: *Context, index: u32, it: Interaction) f32 {
            const on = t.value.peek();
            t.shown = on;
            const n = cx.node(index);
            n.style = t.base;
            widgets.focusRing(cx, index, it);
            const inner_id = t.isl.node(t.inner).id;
            if (kind == .check) {
                cx.describe(it.id, .{ .role = .checkbox, .label = t.title, .checked = if (on) .on else .off });
                const k = cx.animate(it.id, 0, if (on) 1 else 0, 22);
                const hover = cx.animate(it.id, 1, if (it.hovered) 1 else 0, 20);
                const look = widgets.checkLook(cx, k, hover, 5);
                t.isl.node(t.inner).style = look.box;
                put(t.isl, t.leaf, inner_id, 0, look.mark, .layout);
                return if (hover != 0) -1 else k;
            }
            cx.describe(it.id, .{ .role = .switch_, .label = t.title, .checked = if (on) .on else .off });
            const k = cx.animate(it.id, 0, if (on) 1 else 0, 16);
            const look = widgets.switchLook(cx, k);
            const track = t.isl.node(t.inner);
            const moved = !std.meta.eql(track.style.padding, look.track.padding);
            track.style = look.track;
            // The knob moves with the track's padding.
            if (moved) t.isl.resized(t.inner);
            put(t.isl, t.leaf, inner_id, 0, .{ .style = look.knob }, .paint);
            return k;
        }
    };
    const t = c.alloc().create(T) catch @panic("OOM");
    t.* = .{ .base = base, .value = value, .title = c.alloc().dupe(u8, title) catch @panic("OOM"), .isl = isl, .inner = inner - isl.base, .leaf = leaf - isl.base, .shown = value.peek() };
    isl.track(&t.inner);
    isl.track(&t.leaf);
    _ = t.show(c, i, atRest(c, i));
    isl.handle(i, .{ .focusable = true, .keys = true, .watch = T.watch }, t, T.answer);
    return i;
}

/// `ui.checkbox` in an island, over `value`: a click flips it. Returns
/// its box.
pub fn checkbox(c: *Context, isl: *Island, title: []const u8, value: *Signal(bool)) u32 {
    return checkOrSwitch(c, isl, title, value, .check);
}

/// `ui.toggle` (a switch) in an island, over `value`. Returns its box.
pub fn toggle(c: *Context, isl: *Island, title: []const u8, value: *Signal(bool)) u32 {
    return checkOrSwitch(c, isl, title, value, .switch_);
}

/// `ui.radio` in an island: chosen when `selected` holds `value`, and a
/// click sets it there. Returns its box.
pub fn radio(c: *Context, isl: *Island, comptime V: type, selected: *Signal(V), value: V, title: []const u8) u32 {
    var base = row;
    base.gap = 8;
    const i = c.open(base, null);
    const inner = c.open(.{}, null);
    const dot = c.leaf(hidden, .none, null);
    c.end();
    if (title.len > 0) widgets.text(c, title, .{});
    c.end();
    const R = struct {
        base: types.Style,
        selected: *Signal(V),
        value: V,
        title: []const u8,
        isl: *Island,
        inner: u32,
        dot: u32,
        shown: bool,

        fn on(r: *const @This()) bool {
            return std.meta.eql(r.selected.peek(), r.value);
        }

        fn watch(p: *anyopaque) bool {
            const r: *@This() = @ptrCast(@alignCast(p));
            return r.on() != r.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it: Interaction) bool {
            const r: *@This() = @ptrCast(@alignCast(p));
            ev.rest(cx, it.id, 0, if (r.shown) 1 else 0);
            ev.rest(cx, it.id, 1, 0);
            const k = r.show(cx, index, it);
            if (it.clicked and !r.on()) {
                r.selected.set(r.value);
                cx.changed = true;
            }
            const goal: f32 = if (r.shown) 1 else 0;
            return it.hovered or it.pressed or it.focused or k != goal;
        }

        fn show(r: *@This(), cx: *Context, index: u32, it: Interaction) f32 {
            const on_ = r.on();
            r.shown = on_;
            cx.node(index).style = r.base;
            widgets.focusRing(cx, index, it);
            cx.describe(it.id, .{ .role = .radio, .label = r.title, .checked = if (on_) .on else .off, .selected = on_ });
            const k = cx.animate(it.id, 0, if (on_) 1 else 0, 22);
            const hover = cx.animate(it.id, 1, if (it.hovered) 1 else 0, 20);
            const look = widgets.checkLook(cx, k, hover, 9);
            r.isl.node(r.inner).style = look.box;
            put(r.isl, r.dot, r.isl.node(r.inner).id, 0, look.mark, .layout);
            return if (hover != 0) -1 else k;
        }
    };
    const r = c.alloc().create(R) catch @panic("OOM");
    r.* = .{ .base = base, .selected = selected, .value = value, .title = c.alloc().dupe(u8, title) catch @panic("OOM"), .isl = isl, .inner = inner - isl.base, .dot = dot - isl.base, .shown = false };
    r.shown = r.on();
    isl.track(&r.inner);
    isl.track(&r.dot);
    _ = r.show(c, i, atRest(c, i));
    isl.handle(i, .{ .focusable = true, .keys = true, .watch = R.watch }, r, R.answer);
    return i;
}

/// `ui.slider` in an island, over `value`: the pointer and the arrows
/// set it. Returns its box.
pub fn slider(c: *Context, isl: *Island, value: *Signal(f32), opts: SliderOptions) u32 {
    const base: types.Style = .{ .direction = .row, .width = opts.width, .height = .{ .px = 22 }, .align_items = .center, .control = true };
    const i = c.open(base, null);
    var parts: [3]u32 = undefined;
    for (&parts) |*p| p.* = c.leaf(.{}, .none, null) - isl.base;
    c.end();
    const S = struct {
        base: types.Style,
        value: *Signal(f32),
        opts: SliderOptions,
        isl: *Island,
        parts: [3]u32,
        shown: f32,

        fn watch(p: *anyopaque) bool {
            const s: *@This() = @ptrCast(@alignCast(p));
            return s.value.peek() != s.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it: Interaction) bool {
            const s: *@This() = @ptrCast(@alignCast(p));
            ev.rest(cx, it.id, 0, 0);
            if (widgets.sliderInput(cx, it, s.value.peek(), s.opts)) |v| s.value.set(v);
            if (s.opts.held) |h| h.* = it.pressed;
            const hover = s.show(cx, index, it);
            return it.hovered or it.pressed or it.focused or hover != 0;
        }

        fn show(s: *@This(), cx: *Context, index: u32, it: Interaction) f32 {
            const v = s.value.peek();
            s.shown = v;
            cx.node(index).style = s.base;
            widgets.focusRing(cx, index, it);
            const o = s.opts;
            cx.describe(it.id, .{ .role = .slider, .label = o.label, .range = .{ .min = o.min, .max = o.max, .now = v, .step = (o.max - o.min) / 20 } });
            const hover = cx.animate(it.id, 0, if (it.hovered or it.pressed) 1 else 0, 20);
            for (widgets.sliderLook(cx, v, o, hover), s.parts, 0..) |st, rel, k| {
                // The knob's look is painted; the tracks share the row.
                put(s.isl, rel, it.id, @intCast(k), .{ .style = st }, if (k == 1) .paint else .layout);
            }
            return hover;
        }
    };
    const s = c.alloc().create(S) catch @panic("OOM");
    s.* = .{ .base = base, .value = value, .opts = opts, .isl = isl, .parts = parts, .shown = value.peek() };
    s.opts.label = c.alloc().dupe(u8, opts.label) catch @panic("OOM");
    for (&s.parts) |*p| isl.track(p);
    _ = s.show(c, i, atRest(c, i));
    isl.handle(i, .{ .focusable = true, .watch = S.watch }, s, S.answer);
    return i;
}
