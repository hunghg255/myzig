//! A select in a retained island (`retained.zig`) over a signal: its box
//! made once, as `ui.select` makes it, and its popup, an overlay, built
//! each frame it shows by the code `ui.select` builds it with, while the
//! select is answered: an immediate part of a retained view.
const std = @import("std");
const Context = @import("context.zig").Context;
const widgets = @import("widgets.zig");
const sel = @import("select.zig");
const retained = @import("retained.zig");
const controls = @import("retained_controls.zig");
const ev = @import("retained_events.zig");
const Signal = @import("signals").Signal;
const Island = retained.Island;
const Interaction = retained.Interaction;

pub const SelectState = sel.SelectState;
pub const SelectOptions = sel.SelectOptions;

/// `ui.select` in an island: `selected` holds the chosen option of
/// `options` (which live as long as the island), and choosing sets it.
/// `state` is kept by the app, as `ui.select`'s is. Returns its box.
pub fn select(c: *Context, isl: *Island, selected: *Signal(usize), options: []const []const u8, state: *SelectState, opts: SelectOptions) u32 {
    const box = c.open(sel.boxStyle(c, opts), null);
    const inner = c.open(.{ .grow = 1, .clip = true }, null);
    const label = c.leaf(controls.hidden, .none, null);
    c.end();
    widgets.icon(c, "chevron.up.chevron.down", .{ .size = opts.size * 0.8, .color = c.theme.muted });
    c.end();
    const S = struct {
        selected: *Signal(usize),
        options: []const []const u8,
        state: *SelectState,
        opts: SelectOptions,
        isl: *Island,
        inner: u32,
        label: u32,
        shown: usize,

        fn watch(p: *anyopaque) bool {
            const s: *@This() = @ptrCast(@alignCast(p));
            return s.selected.peek() != s.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it_in: Interaction) bool {
            const s: *@This() = @ptrCast(@alignCast(p));
            ev.rest(cx, it_in.id, 0, 0);
            ev.rest(cx, it_in.id, 1, 0);
            var it = it_in;
            const away = s.show(cx, index, &it);
            // Its popup is an overlay: built now, with this frame's boxes.
            var v = s.selected.peek();
            const r = sel.answer(cx, it, &v, s.options, s.state, s.opts);
            if (r.changed) s.selected.set(v);
            // Open, it eases to hovered: answered while its popup shows.
            return it.hovered or it.pressed or it.focused or away != 0;
        }

        /// Its look and its option's text this frame; returns how far it
        /// is from rest.
        fn show(s: *@This(), cx: *Context, index: u32, it: *Interaction) f32 {
            s.shown = s.selected.peek();
            cx.node(index).style = sel.boxStyle(cx, s.opts);
            const away = sel.look(cx, index, it, &s.state.list, s.opts);
            const text = sel.label(cx, s.shown, s.options, s.opts);
            controls.put(s.isl, s.label, s.isl.node(s.inner).id, 0, text, .layout);
            return away;
        }
    };
    const s = c.alloc().create(S) catch @panic("OOM");
    s.* = .{ .selected = selected, .options = options, .state = state, .opts = opts, .isl = isl, .inner = inner - isl.base, .label = label - isl.base, .shown = selected.peek() };
    s.opts.placeholder = c.alloc().dupe(u8, opts.placeholder) catch @panic("OOM");
    s.opts.label = c.alloc().dupe(u8, opts.label) catch @panic("OOM");
    isl.track(&s.inner);
    isl.track(&s.label);
    const id = c.node(box).id;
    var it: Interaction = .{ .id = id, .rect = null, .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id };
    _ = s.show(c, box, &it);
    isl.handle(box, .{ .focusable = !opts.disabled, .watch = S.watch }, s, S.answer);
    return box;
}
