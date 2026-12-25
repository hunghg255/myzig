//! Scrolling content too tall for the 32-bit places boxes are laid out at.
//! Past 16 million points an `f32` counts in twos, and before that in
//! parts of a pixel: a table's millionth row could not move by one point.
//!
//! Offsets are 64-bit (`Context.scroll`), and a list keeps its boxes near
//! its view: of the room its rows out of view take, whole `step`s are left
//! to this map, and only the rest is a spacer's height. Layout adds them to
//! the content's height and takes those before from the offset, so every
//! place it works out is small. Content shorter than `least` is laid out as
//! any other.
const std = @import("std");
const Context = @import("context.zig").Context;

/// The room before and after a box's children that no child takes.
pub const Base = struct { before: f64 = 0, after: f64 = 0 };
pub const Map = std.AutoHashMapUnmanaged(u64, Base);

/// Room below this is all a spacer's.
const least: f64 = 1 << 20;
const step: f64 = 1 << 16;

fn whole(room: f64) f64 {
    return if (room < least) 0 else @floor(room / step) * step;
}

/// Box `index`, scrolling down, has `room` before the children built: how
/// tall a spacer it needs.
pub fn before(c: *Context, index: u32, room: f64) f32 {
    const w = whole(room);
    return put(c, index, .{ .before = w }, room - w);
}

/// And `room` after them, once `before` was asked.
pub fn after(c: *Context, index: u32, room: f64) f32 {
    const w = whole(room);
    return put(c, index, .{ .before = of(c, index).before, .after = w }, room - w);
}

fn put(c: *Context, index: u32, b: Base, rest: f64) f32 {
    const n = c.node(index);
    n.based = b.before > 0 or b.after > 0;
    if (n.based) c.scroll_base.put(c.gpa, n.id, b) catch {
        n.based = false;
    };
    return @floatCast(rest);
}

pub fn of(c: *const Context, index: u32) Base {
    const n = &c.nodes.items[index];
    return if (n.based) c.scroll_base.get(n.id) orelse .{} else .{};
}
