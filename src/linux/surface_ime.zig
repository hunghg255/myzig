//! Input methods in native UI on Linux (IBus, Fcitx, through GTK's
//! GtkIMContext): what is being composed (the preedit) shows in the focused
//! field as its marked text, as AppKit's `setMarkedText` does on macOS; a
//! commit replaces it; while composing, keys go to the input method first
//! (Backspace, Enter and arrows edit the composition); and the candidate
//! window is placed at the caret after each frame. A commit outside a key
//! press (an input method that answers later) is a frame of its own.
const std = @import("std");
const gtk = @import("gtk.zig");
const ctx_mod = @import("../ui/context.zig");
const Surface = @import("surface.zig").Surface;

pub const State = struct {
    /// Within a key press: commits wait for its frame (`Surface.committed`).
    in_key: bool = false,
    /// The input method is composing.
    composing: bool = false,
    /// The field it composes in.
    field: u64 = 0,
    /// The caret's place last told to the input method.
    placed: gtk.Rectangle = .{ .x = -1, .y = -1, .width = 0, .height = 0 },
};

pub fn install(s: *Surface) void {
    gtk.connect(s.im, "commit", @ptrCast(&onCommit), s);
    gtk.connect(s.im, "preedit-changed", @ptrCast(&onPreedit), s);
    gtk.connect(s.im, "preedit-end", @ptrCast(&onPreedit), s);
}

fn of(data: ?*anyopaque) *Surface {
    return @ptrCast(@alignCast(data));
}

/// Gives a key press to the input method; nonzero if it took it.
pub fn filter(s: *Surface, e: *gtk.Event) c_int {
    s.ime.in_key = true;
    defer s.ime.in_key = false;
    return gtk.api.gtk_im_context_filter_keypress(s.im, e);
}

/// While composing, a key press goes to the input method before the view;
/// true if it took it (its commit, if any, applied).
pub fn composingKey(s: *Surface, e: *gtk.Event) bool {
    if (!s.ime.composing or s.ctx.focused_text == null) return false;
    s.committed.clearRetainingCapacity();
    if (filter(s, e) == 0) return false;
    if (s.committed.items.len > 0) {
        s.ctx.input.chars = s.committed.items;
        s.frame();
    }
    return true;
}

fn run(s: *Surface, op: ctx_mod.TextOp) void {
    var ops = [1]ctx_mod.TextOp{op};
    s.ctx.input.ops = &ops;
    s.frame();
    s.ctx.input.ops = &.{};
}

fn onCommit(_: *anyopaque, str: [*:0]const u8, data: ?*anyopaque) callconv(.c) void {
    const s = of(data);
    const t = std.mem.span(str);
    if (s.ime.in_key) {
        s.committed.appendSlice(s.gpa, t) catch {};
    } else if (s.ctx.focused_text != null and t.len > 0) run(s, .{ .insert = t });
}

fn onPreedit(_: *anyopaque, data: ?*anyopaque) callconv(.c) void {
    const s = of(data);
    var str: ?[*:0]u8 = null;
    var cursor: c_int = 0;
    gtk.api.gtk_im_context_get_preedit_string(s.im, &str, null, &cursor);
    defer gtk.api.g_free(str);
    const t: []const u8 = if (str) |p| std.mem.span(p) else "";
    const was = s.ime.composing;
    s.ime.composing = t.len > 0;
    if (s.ctx.focused_text == null or (!was and t.len == 0)) return;
    run(s, .{ .set_marked = .{ .text = t, .sel_start = byteOf(t, cursor), .sel_len = 0 } });
}

/// The byte of character `chars` of `t`.
fn byteOf(t: []const u8, chars: c_int) usize {
    var i: usize = 0;
    var n: c_int = 0;
    while (i < t.len and n < chars) : (n += 1) i += @import("../ui/utf8.zig").seqLen(t[i]);
    return @min(i, t.len);
}

/// Tells the input method where the caret is, when it moved, so that its
/// candidate window sits by it; a composition is dropped when its field
/// loses the focus.
pub fn place(s: *Surface) void {
    const id: u64 = if (s.ctx.focused_text) |f| f.id else 0;
    if (id != s.ime.field) {
        s.ime.field = id;
        if (s.ime.composing) {
            s.ime.composing = false;
            reset(s.im);
        }
    }
    const f = s.ctx.focused_text orelse return;
    const r = f.caret_rect;
    const rect: gtk.Rectangle = .{ .x = px(r.x), .y = px(r.y), .width = @max(1, px(r.w)), .height = @max(1, px(r.h)) };
    if (std.meta.eql(rect, s.ime.placed)) return;
    s.ime.placed = rect;
    gtk.api.gtk_im_context_set_cursor_location(s.im, &rect);
}

/// gtk_im_context_reset, looked up the first time a composition is dropped.
fn reset(im: *anyopaque) void {
    const lib = std.c.dlopen("libgtk-3.so.0", .{ .NOW = true }) orelse return;
    const f: *const fn (im: *anyopaque) callconv(.c) void = @ptrCast(@alignCast(std.c.dlsym(lib, "gtk_im_context_reset") orelse return));
    f(im);
}

fn px(v: f32) c_int {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, -1e6, 1e6)));
}

test byteOf {
    try std.testing.expectEqual(@as(usize, 6), byteOf("にほん", 2));
    try std.testing.expectEqual(@as(usize, 9), byteOf("にほん", 7));
    try std.testing.expectEqual(@as(usize, 0), byteOf("", 1));
}
