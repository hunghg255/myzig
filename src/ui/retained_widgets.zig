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
const textfield = @import("textfield.zig");
const TextBuffer = textfield.TextBuffer;
const ids = @import("context_ids.zig");
const motion = @import("motion.zig");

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
            ev.rest(cx, it.id, 1, 0);
            // `ui.button`'s hover track's way (`ButtonHover`).
            const hover = motion.fade(cx, it.id, "hover", 0, if (it.hovered) 1 else 0, 20);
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

pub const FieldOptions = textfield.Options;
pub const FieldResult = textfield.Result;

/// `ui.textField` in an island, editing `buffer`: `on_edit(ctx, result)`
/// runs when its text changed, Return was pressed or the suggestion was
/// taken. It shows what its buffer's functions change (not its bytes
/// written directly) in the next frame it builds. Returns its box.
pub fn textField(c: *Context, isl: *Island, buffer: *TextBuffer, opts: FieldOptions, ctx: anytype, comptime on_edit: fn (@TypeOf(ctx), FieldResult) void) u32 {
    const base = textfield.boxStyle(opts);
    const i = c.open(base, null);
    // Its boxes, all made now: those a frame does not show have no size
    // and nothing to paint, out of the row's flow.
    var leaves: [5]u32 = undefined;
    for (&leaves) |*l| l.* = c.leaf(hidden, .none, null) - isl.base;
    c.end();
    const F = struct {
        base: types.Style,
        opts: FieldOptions,
        buffer: *TextBuffer,
        ctx: @TypeOf(ctx),
        isl: *Island,
        leaves: [5]u32,
        /// The buffer's `gen` it last showed.
        gen: u32 = 0,

        fn watch(p: *anyopaque) bool {
            const f: *@This() = @ptrCast(@alignCast(p));
            return f.buffer.want_caret != null or f.buffer.gen != f.gen;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it: retained.Interaction) bool {
            const f: *@This() = @ptrCast(@alignCast(p));
            if (f.opts.disabled and cx.focus == it.id) cx.focus = 0;
            // Answered again after a while, its ring moves from rest.
            ev.rest(cx, it.id, 0, 0);
            const fr = f.show(cx, index, it) orelse return false;
            const r = fr.result;
            if (r.changed or r.submitted or r.accepted) on_edit(f.ctx, r);
            return it.hovered or it.pressed or it.focused or fr.focus != 0;
        }

        fn show(f: *@This(), cx: *Context, index: u32, it: retained.Interaction) ?textfield.Frame {
            // Its text changed in place (the same slice, other bytes), or
            // its app moves the caret.
            const set = f.buffer.want_caret != null or f.buffer.gen != f.gen;
            // Its look is painted: nothing is measured again for it.
            cx.node(index).style = f.base;
            const fr = textfield.frame(cx, index, it, f.buffer, f.opts) orelse return null;
            const parts = textfield.parts(cx, it, f.buffer, fr.edit, f.opts, fr.result.focused);
            var k: u32 = 0;
            for (f.leaves, parts.leaves, 0..) |rel, leaf, j| {
                const m = f.isl.node(rel);
                const l: textfield.Leaf = leaf orelse .{ .style = hidden };
                // As the immediate field's boxes are named: by their place.
                const id = if (leaf != null) ids.mixId(it.id, k) else ids.mixId(it.id, 64 + @as(u32, @intCast(j)));
                if (leaf != null) k += 1;
                if (m.id != id or !std.meta.eql(m.style, l.style) or !std.meta.eql(m.content, l.content)) {
                    m.id = id;
                    m.style = l.style;
                    m.content = l.content;
                    f.isl.resized(rel);
                }
            }
            // Its text's bytes changed, in the same slice.
            if (set or fr.result.changed) f.isl.resized(f.leaves[1]);
            f.gen = f.buffer.gen;
            textfield.tell(cx, it, f.buffer, fr.edit, f.opts, fr.result.focused);
            return fr;
        }
    };
    const f = c.alloc().create(F) catch @panic("OOM");
    f.* = .{ .base = base, .opts = opts, .buffer = buffer, .ctx = ctx, .isl = isl, .leaves = leaves, .gen = buffer.gen };
    // Its texts live with the island.
    f.opts.placeholder = c.alloc().dupe(u8, opts.placeholder) catch @panic("OOM");
    f.opts.suggestion = c.alloc().dupe(u8, opts.suggestion) catch @panic("OOM");
    f.opts.label = c.alloc().dupe(u8, opts.label) catch @panic("OOM");
    for (&f.leaves) |*rel| isl.track(rel);
    const id = c.node(i).id;
    _ = f.show(c, i, .{ .id = id, .rect = null, .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id });
    isl.handle(i, .{ .focusable = !opts.disabled, .watch = F.watch }, f, F.answer);
    return i;
}

/// A field's box it does not show this frame.
const hidden: types.Style = .{ .absolute = true };

const controls = @import("retained_controls.zig");
pub const checkbox = controls.checkbox;
pub const toggle = controls.toggle;
pub const radio = controls.radio;
pub const slider = controls.slider;
pub const SliderOptions = controls.SliderOptions;
pub const select = @import("retained_select.zig").select;
const overlays = @import("retained_overlays.zig");
pub const menuButton = overlays.menuButton;
pub const popover = overlays.popover;
const table_mod = @import("retained_table.zig");
pub const table = table_mod.table;
pub const TableState = table_mod.TableState;
pub const TableOptions = table_mod.TableOptions;
pub const Sort = table_mod.Sort;
pub const KeySet = table_mod.KeySet;
pub const TableCellMenu = table_mod.CellMenu;
pub const MenuCell = table_mod.MenuCell;
