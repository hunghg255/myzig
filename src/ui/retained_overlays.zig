//! Menus and popovers of retained islands (`retained.zig`): the box that
//! opens one is made once; the menu or the popover, an overlay, is built
//! each frame it shows by the immediate code (`menu.zig`, `popover.zig`),
//! with its items or content run as an immediate view: an immediate part
//! of a retained view, for as long as it is open.
const std = @import("std");
const Context = @import("context.zig").Context;
const menu = @import("menu.zig");
const popover_mod = @import("popover.zig");
const base = @import("overlay_base.zig");
const retained = @import("retained.zig");
const ev = @import("retained_events.zig");
const Island = retained.Island;
const Interaction = retained.Interaction;

pub const Menu = menu.Menu;
pub const MenuPanel = menu.MenuPanel;
pub const MenuButtonOptions = menu.MenuButtonOptions;
pub const PopoverOptions = popover_mod.PopoverOptions;
pub const OverlayState = base.OverlayState;

/// `ui.menuButton` in an island: `items(ctx, panel)` builds the menu's
/// items each frame it is open, as an immediate view does (`panel.item`
/// is true for the item chosen). `m` is kept by the app. Returns its box.
pub fn menuButton(c: *Context, isl: *Island, title: []const u8, m: *Menu, opts: MenuButtonOptions, ctx: anytype, comptime items: fn (@TypeOf(ctx), *MenuPanel) void) u32 {
    const box = c.open(menu.menuButtonStyle(c, opts), null);
    menu.menuButtonContent(c, title, opts);
    c.end();
    const B = struct {
        title: []const u8,
        m: *Menu,
        opts: MenuButtonOptions,
        ctx: @TypeOf(ctx),

        fn watch(p: *anyopaque) bool {
            const b: *@This() = @ptrCast(@alignCast(p));
            return b.m.state.open != b.m.state.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, index: u32, it: Interaction) bool {
            const b: *@This() = @ptrCast(@alignCast(p));
            ev.rest(cx, it.id, 0, 0);
            cx.node(index).style = menu.menuButtonStyle(cx, b.opts);
            const hover = menu.menuButtonLook(cx, index, it, b.title, b.m, b.opts);
            if (!b.opts.disabled) if (menu.buttonMenu(cx, b.m, it)) |panel| {
                items(b.ctx, panel);
                panel.end();
            };
            const s = b.m.state;
            return it.hovered or it.pressed or it.focused or hover != 0 or s.open or s.shown;
        }
    };
    const b = c.alloc().create(B) catch @panic("OOM");
    b.* = .{ .title = c.alloc().dupe(u8, title) catch @panic("OOM"), .m = m, .opts = opts, .ctx = ctx };
    const id = c.node(box).id;
    _ = menu.menuButtonLook(c, box, .{ .id = id, .rect = null, .hovered = false, .pressed = false, .clicked = false, .focused = c.focus == id }, title, m, opts);
    isl.handle(box, .{ .focusable = !opts.disabled, .watch = B.watch }, b, B.answer);
    return box;
}

/// A popover beside box `anchor` of the island (a button made by
/// `ui.island.button`, say) while `state` is open: `content(ctx, c)`
/// builds what it holds each frame it shows, as an immediate view does.
/// Open it from the anchor's handler (`state.toggle()`).
pub fn popover(isl: *Island, anchor: u32, state: *OverlayState, opts: PopoverOptions, ctx: anytype, comptime content: fn (@TypeOf(ctx), *Context) void) void {
    const P = struct {
        state: *OverlayState,
        opts: PopoverOptions,
        ctx: @TypeOf(ctx),

        fn watch(p: *anyopaque) bool {
            const q: *@This() = @ptrCast(@alignCast(p));
            return q.state.open or q.state.shown;
        }

        fn answer(p: *anyopaque, cx: *Context, _: u32, it: Interaction) bool {
            const q: *@This() = @ptrCast(@alignCast(p));
            if (popover_mod.popover(cx, q.state, it, q.opts)) |panel| {
                content(q.ctx, cx);
                panel.end();
            }
            return q.state.open or q.state.shown;
        }
    };
    const q = isl.c.?.alloc().create(P) catch @panic("OOM");
    q.* = .{ .state = state, .opts = opts, .ctx = ctx };
    isl.handle(anchor, .{ .passive = true, .watch = P.watch }, q, P.answer);
}
