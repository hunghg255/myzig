//! The painted glyphs of a retained island's text (`retained.zig`), kept
//! from frame to frame: a line that paints as it did last frame (the same
//! bytes, style, color, place, clip and opacity, at the same scale, with
//! the same fonts and atlas) takes the instances it made then, without
//! shaping or looking up its glyphs again. What decides them is compared,
//! not trusted: whatever changed a box, it paints anew.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const Context = @import("context.zig").Context;
const Text = @import("node.zig").Content.Text;

/// What a line's instances are made from.
const Key = struct {
    x: f32,
    y: f32,
    clip: [4]f32,
    opacity: f32,
    scale: f32,
    style: types.TextStyle,
    color: types.Color,
    resets: u32,
    drops: u32,
};

const Entry = struct {
    /// What `out` was made from, when it holds a line.
    key: ?Key = null,
    /// Where the line was last painted: a line moving every frame (a
    /// page scrolling) is kept once it stays.
    seen: Key,
    str: std.ArrayList(u8) = .empty,
    out: std.ArrayList(gpu.Instance) = .empty,

    fn deinit(e: *Entry, gpa: std.mem.Allocator) void {
        e.str.deinit(gpa);
        e.out.deinit(gpa);
    }
};

/// Lines kept, by their box's index in the island.
pub const Texts = struct {
    entries: std.AutoHashMapUnmanaged(u32, Entry) = .empty,

    pub fn deinit(k: *Texts, gpa: std.mem.Allocator) void {
        var it = k.entries.valueIterator();
        while (it.next()) |e| e.deinit(gpa);
        k.entries.deinit(gpa);
    }

    /// Lets go of every line: kept many, as a long list scrolled through.
    fn clear(k: *Texts, gpa: std.mem.Allocator) void {
        k.deinit(gpa);
        k.* = .{};
    }

    fn forget(k: *Texts, gpa: std.mem.Allocator, index: u32) void {
        var kv = k.entries.fetchRemove(index) orelse return;
        kv.value.deinit(gpa);
    }
};

/// The most lines an island keeps before it lets go of them all.
const most = 4096;

/// Whether a line can be kept: one line of plain text, of the theme's
/// families, nothing selected in it.
pub fn keeps(t: *const Text, selectable: bool) bool {
    return !selectable and !t.style.wrap and t.spans.len == 0 and t.style.family == null and t.style.features.len == 0;
}

fn keyOf(c: *Context, t: *const Text, x: f32, y: f32, clip4: [4]f32, opacity: f32) Key {
    var style = t.style;
    // Kept only without them (`keeps`): their slices are not compared.
    style.family = null;
    style.features = "";
    return .{
        .x = x,
        .y = y,
        .clip = clip4,
        .opacity = opacity,
        .scale = c.scale,
        .style = style,
        .color = t.color,
        .resets = c.text.atlas.resets,
        .drops = c.text.drops,
    };
}

/// A line being painted: its entry, and what it is painted from now.
pub const Line = struct {
    e: *Entry,
    key: Key,
    new: bool,

    /// The instances it made last frame, if it paints as it did then.
    pub fn made(l: Line, t: *const Text) ?[]const gpu.Instance {
        const key = l.e.key orelse return null;
        if (!std.meta.eql(key, l.key) or !std.mem.eql(u8, l.e.str.items, t.str)) return null;
        return l.e.out.items;
    }
};

/// The line box `index` paints with `t` at (x, y).
fn line(c: *Context, gpa: std.mem.Allocator, k: *Texts, index: u32, t: *const Text, x: f32, y: f32, clip4: [4]f32, opacity: f32) ?Line {
    if (k.entries.count() >= most and !k.entries.contains(index)) k.clear(gpa);
    const key = keyOf(c, t, x, y, clip4, opacity);
    const g = k.entries.getOrPut(gpa, index) catch return null;
    if (!g.found_existing) g.value_ptr.* = .{ .seen = key };
    return .{ .e = g.value_ptr, .key = key, .new = !g.found_existing };
}

/// Keeps `out`, what the line made now, if it painted there last frame
/// too.
fn keep(gpa: std.mem.Allocator, k: *Texts, index: u32, l: Line, t: *const Text, out: []const gpu.Instance) void {
    const e = l.e;
    const stays = !l.new and std.meta.eql(e.seen, l.key);
    e.seen = l.key;
    e.key = null;
    if (!stays) return;
    e.str.clearRetainingCapacity();
    e.out.clearRetainingCapacity();
    e.str.appendSlice(gpa, t.str) catch return k.forget(gpa, index);
    e.out.appendSlice(gpa, out) catch return k.forget(gpa, index);
    e.key = l.key;
}

/// How a box paints its line: `run(ctx)` draws it into the frame.
pub const Draw = struct { ctx: *const anyopaque, run: *const fn (*const anyopaque) void };

/// Paints box `index`'s line `t` at (x, y): what it painted last frame,
/// or what `draw` draws (kept for the frames to come).
fn paint(c: *Context, gpa: std.mem.Allocator, k: *Texts, index: u32, t: *const Text, x: f32, y: f32, clip4: [4]f32, opacity: f32, out: *std.ArrayList(gpu.Instance), draw: Draw) void {
    const l = line(c, gpa, k, index, t, x, y, clip4, opacity) orelse return draw.run(draw.ctx);
    if (l.made(t)) |made| {
        out.appendSlice(c.gpa, made) catch {};
        return;
    }
    const first = out.items.len;
    draw.run(draw.ctx);
    keep(gpa, k, index, l, t, out.items[first..]);
}

/// Reached through the island (`Island.lines`): apps without one do not
/// carry it.
pub const Fns = struct { paint: *const @TypeOf(paint) };
pub const fns: Fns = .{ .paint = paint };
