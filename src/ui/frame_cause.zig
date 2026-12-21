//! Why a frame runs (`frame_stats.Cause`): what a context saw at the end
//! of the last frame, compared with what it holds at the start of this
//! one. Input reaches a context between frames by its fields
//! (`Context.input`) and its methods; a change from outside the view by
//! a surface's `requestFrame` (`Seen.wanted`).
const std = @import("std");
const types = @import("types.zig");
const stats = @import("frame_stats.zig");
const Theme = @import("theme.zig").Theme;
const Context = @import("context.zig").Context;
const Input = @import("input.zig").Input;

/// What the last frame left, kept by the context (`Context.seen`).
pub const Seen = struct {
    input: Input = .{},
    hot: u64 = 0,
    hot_len: usize = 0,
    focus: u64 = 0,
    active: u64 = 0,
    zoom: f32 = 1,
    /// Set from outside the view: the next frame runs it
    /// (`Context.wantView`).
    wanted: bool = true,
    /// Bumped by scrolling, the wheel and glides between frames.
    events: u32 = 0,
    events_seen: u32 = 0,
    animating: bool = false,
    view_animating: bool = false,
    /// When the view asked to run again (`frameIn`), on the context's clock.
    view_due: f64 = std.math.inf(f64),
    /// When the frame asked for another, the view or a clock's track.
    due: f64 = std.math.inf(f64),
    counts: stats.Counts = .{},
};

/// Why the frame about to run at `time` runs, before the context takes
/// this frame's size, scale and theme.
pub fn of(c: *const Context, size: types.Size, scale: f32, theme: *const Theme, time: f64) stats.Cause {
    const s = &c.seen;
    return .{
        .first = s.counts.frames == 0,
        .input = !same(&c.input, &s.input) or s.events != s.events_seen or
            c.focus != s.focus or c.active != s.active or c.bar_drag != null or
            c.access.press != 0 or c.access.expand != 0,
        .resize = size.w != c.size.w or size.h != c.size.h or scale != c.scale or
            c.text.zoom != s.zoom or !std.meta.eql(theme.*, c.theme),
        .redraw = s.wanted,
        .hot = c.hot != s.hot or c.hot_path.items.len != s.hot_len,
        .animation = s.animating,
        .timer = time >= s.due - 0.002,
    };
}

/// Byte for byte: a copy is the same, and a field written again may
/// differ only where it changed (a frame too many, never one too few).
/// Not for a value passed in anew each frame: its padding is whatever
/// was there (a theme, after its `dark`, compared by its fields).
fn same(a: anytype, b: @TypeOf(a)) bool {
    return std.mem.eql(u8, std.mem.asBytes(a), std.mem.asBytes(b));
}

/// Notes the box under the pointer the view builds with: once the last
/// frame's hits make another one hot, the view runs again.
pub fn sawHot(c: *Context) void {
    c.seen.hot = c.hot;
    c.seen.hot_len = c.hot_path.items.len;
}

/// Notes what the frame that ran left: `view_frame_in` is what the view
/// asked for in a while (tracks' own requests apart).
pub fn end(c: *Context, cause: stats.Cause, motion: bool, view_frame_in: ?f32) void {
    const s = &c.seen;
    s.input = c.input;
    s.focus = c.focus;
    s.active = c.active;
    s.zoom = c.text.zoom;
    s.wanted = false;
    s.events_seen = s.events;
    s.animating = c.animating;
    s.view_animating = c.view_animating;
    if (!motion) s.view_due = if (view_frame_in) |f| c.time + f else std.math.inf(f64);
    s.due = if (c.frame_in) |f| c.time + f else std.math.inf(f64);
    s.counts.add(cause, motion, c.view_animating);
    c.stats.cause = cause;
    c.stats.motion = motion;
    c.stats.view_animating = c.view_animating;
}
