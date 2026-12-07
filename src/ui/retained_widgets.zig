//! Widgets for retained islands (`retained.zig`), made once by the
//! island's view: the same boxes as their immediate twins, and the same
//! look frame for frame, kept up by the island's events
//! (`retained_events.zig`) rather than by the view running again.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const widgets = @import("widgets.zig");
const retained = @import("retained.zig");
const ev = @import("retained_events.zig");
const Island = retained.Island;

pub const ButtonOptions = widgets.ButtonOptions;

/// `ui.button` in an island: `on_click(ctx)` runs when it is clicked
/// (with the pointer, or with Enter or Space while it has the focus).
/// Returns its box.
pub fn button(c: *Context, isl: *Island, title: []const u8, opts: ButtonOptions, ctx: anytype, comptime on_click: fn (@TypeOf(ctx)) void) u32 {
    const base = widgets.buttonStyle(opts);
    const i = c.open(base, null);
    defer c.end();
    const id = c.node(i).id;
    const at_rest: retained.Interaction = .{ .id = id, .rect = null, .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id };
    const fg = widgets.buttonLook(c, i, at_rest, opts, 0, 0);
    widgets.buttonContent(c, title, opts, fg);
    const B = struct {
        base: types.Style,
        opts: ButtonOptions,
        title: []const u8,
        ctx: @TypeOf(ctx),
        isl: *Island,

        fn answer(p: *anyopaque, cx: *Context, index: u32, it_in: retained.Interaction) bool {
            const b: *@This() = @ptrCast(@alignCast(p));
            var it = it_in;
            widgets.describeButton(cx, it.id, b.title, b.opts);
            if (b.opts.disabled) {
                it.clicked = false;
                it.hovered = false;
                it.pressed = false;
            }
            // Answered again after a while, it moves from rest.
            ev.rest(cx, it.id, 0, 0);
            ev.rest(cx, it.id, 1, 0);
            const hover = cx.animate(it.id, 0, if (it.hovered) 1 else 0, 20);
            const press = cx.animate(it.id, 1, if (it.pressed) 1 else 0, 30);
            const n = cx.node(index);
            const was = n.style.offset;
            n.style = b.base;
            _ = widgets.buttonLook(cx, index, it, b.opts, hover, press);
            // Pressed, it moves down: its boxes are arranged again.
            if (!std.meta.eql(was, n.style.offset)) b.isl.moved = true;
            if (it.clicked) {
                cx.changed = true;
                on_click(b.ctx);
            }
            return it.hovered or it.pressed or it.focused or hover != 0 or press != 0;
        }
    };
    // The view runs with the island's memory as the frame's.
    const b = c.alloc().create(B) catch @panic("OOM");
    b.* = .{ .base = base, .opts = opts, .title = c.alloc().dupe(u8, title) catch @panic("OOM"), .ctx = ctx, .isl = isl };
    isl.handle(i, .{ .focusable = !opts.disabled, .keys = !opts.disabled }, b, B.answer);
    return i;
}
