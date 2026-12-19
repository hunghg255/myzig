//! A line's glyph instances kept from one frame to the next, after Rune's
//! measurements (research/33, /38): in an immediate frame, emitting every
//! visible glyph again was a fifth to a third of a scrolling frame, while
//! shaping, which the layout cache already spares, was almost nothing.
//!
//! Paint looks up each glyph's sprite in the atlas and works out its
//! subpixel bin and place. A line of plain text drawn where it was, or
//! only moved up or down, has the same sprites and the same horizontal
//! places: they are kept per line, by its box's id and its row, and
//! replayed. A line is replayed only when its layout (by its key), its x,
//! its color, the scale, the fonts and the glyph atlas are as they were,
//! and no glyph of it reaches past its clip's right edge, where painting
//! stops. Each instance's y is worked out from the new baseline as paint
//! works it out, so a replayed line's instances are the ones paint would
//! make, bit for bit (`tests_paint_glyphs.zig`).
//!
//! Two frames are kept, swapped as paint begins: what the last frame
//! painted, read, and what this one paints, written. Each is one list of
//! instances, a line's head then its glyphs, looked up in paint's order
//! (a frame paints its lines in the last one's order, less those gone,
//! plus new ones): the instances' own list, made on the first paint, so
//! that apps pay for little code.
const std = @import("std");
const gpu = @import("gpu.zig");

/// Whether lines are kept and replayed (tests turn it off to compare),
/// and how many were replayed.
pub var on = true;
pub var replayed: usize = 0;

/// What a line was drawn with, kept in an instance's room ahead of its
/// glyphs. A kept glyph is its instance with the glyph's and its sprite's
/// offsets from the baseline in `border_color` (0 in every glyph drawn,
/// once its line is): its y is `baseline - border_color[0] + border_color[1]`.
pub const Head = extern struct {
    /// The layout's key (`TextSystem.key`).
    key: u64 align(4),
    /// The glyph atlas's state (`damage.atlasKey`).
    atlas: u64 align(4),
    color: [4]f32,
    x: f32,
    scale: f32,
    /// The text system's drops of its fonts and layouts.
    drops: u32,
    /// The rightmost glyph's x in the line: no glyph reaches past the
    /// clip while `x + right` does not. Infinite in a line cut short.
    right: f32,
    /// Its glyphs, which follow it (set as it is kept).
    n: u32 = undefined,
    /// Which line it is: its box's id plus its row.
    slot: u64 align(4),
    _pad: [36]u8 = undefined,

    /// Drawn the same way: the fields up to `right`, bit for bit.
    fn same(a: *const Head, b: *const Head) bool {
        const n = @offsetOf(Head, "right");
        return std.mem.eql(u8, std.mem.asBytes(a)[0..n], std.mem.asBytes(b)[0..n]);
    }
};

comptime {
    std.debug.assert(@sizeOf(Head) == @sizeOf(gpu.Instance) and @alignOf(Head) <= @alignOf(gpu.Instance));
}

/// Two frames' lines, swapped as paint begins: what the last frame
/// painted, read, and what this one paints, written.
pub const Cache = struct {
    gpa: std.mem.Allocator,
    last: std.ArrayList(gpu.Instance) = .empty,
    now: std.ArrayList(gpu.Instance) = .empty,
    /// Where in `last` the next line is looked for: a frame paints its
    /// lines in the last one's order, less those gone, plus new ones.
    next: usize = 0,

    fn head(list: []gpu.Instance, at: usize) *Head {
        return @ptrCast(&list[at]);
    }

    /// The line kept under `want.slot`, among the next few of `last`,
    /// if it was drawn as `want` is. A list scrolled by more lines than
    /// that in a frame is painted anew.
    fn find(k: *Cache, want: *const Head) ?usize {
        var at = k.next;
        var tries: u32 = 8;
        while (at < k.last.items.len and tries > 0) : (tries -= 1) {
            const h = head(k.last.items, at);
            const next = at + h.n + 1;
            if (h.slot == want.slot) {
                k.next = next;
                return if (h.same(want)) at else null;
            }
            at = next;
        }
        return null;
    }

    /// Paints the line kept under `want.slot` again at `baseline`, if it
    /// is the same line drawn the same way, and keeps it for the next
    /// frame: false, having painted nothing, when it is not.
    pub fn replay(k: *Cache, want: *const Head, baseline: f32, clip4: [4]f32, out: *std.ArrayList(gpu.Instance)) bool {
        if (!on) return false;
        const at = k.find(want) orelse return false;
        const h = head(k.last.items, at);
        // As paint stops: at the first glyph whose pen is past the clip.
        if ((want.x + h.right) * want.scale / want.scale > clip4[2]) return false;
        const kept = k.last.items[at..][0 .. h.n + 1];
        const first = out.items.len;
        out.appendSlice(k.gpa, kept[1..]) catch return false;
        for (out.items[first..]) |*i| {
            i.rect[1] = baseline - i.border_color[0] + i.border_color[1];
            i.border_color = .{ 0, 0, 0, 0 };
            i.clip = clip4;
        }
        replayed += 1;
        k.now.appendSlice(k.gpa, kept) catch {};
        return true;
    }

    /// Keeps a line paint drew, its glyphs with their offsets from the
    /// baseline in `border_color`.
    pub fn keep(k: *Cache, h: *const Head, drawn: []const gpu.Instance) void {
        if (!on) return;
        const at = k.now.items.len;
        k.now.ensureUnusedCapacity(k.gpa, drawn.len + 1) catch return;
        k.now.appendAssumeCapacity(undefined);
        k.now.appendSliceAssumeCapacity(drawn);
        const kept = head(k.now.items, at);
        kept.* = h.*;
        kept.n = @intCast(drawn.len);
    }
};

/// Paint begins: what the last paint kept is read, and the rest is let
/// go. The cache is made on the first paint.
pub fn begin(cache: *?*Cache, gpa: std.mem.Allocator) void {
    if (!on) return;
    const k = cache.* orelse made: {
        const k = gpa.create(Cache) catch return;
        k.* = .{ .gpa = gpa };
        cache.* = k;
        break :made k;
    };
    std.mem.swap(std.ArrayList(gpu.Instance), &k.last, &k.now);
    k.now.clearRetainingCapacity();
    k.next = 0;
}

pub fn deinit(cache: ?*Cache, gpa: std.mem.Allocator) void {
    const k = cache orelse return;
    k.last.deinit(gpa);
    k.now.deinit(gpa);
    gpa.destroy(k);
}
