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
//! its color, the scale, the fonts and the glyph atlas are as they were, and no
//! glyph of it reaches past its clip's right edge, where painting stops.
//! Each instance's y is worked out from the new baseline as paint works
//! it out, so a replayed line's instances are the ones paint would make,
//! bit for bit (`tests_paint_glyphs.zig`).
//!
//! Two frames are kept, swapped as paint begins: what the last frame
//! painted, read, and what this one paints, written.
const std = @import("std");
const gpu = @import("gpu.zig");

/// Whether lines are kept and replayed (tests turn it off to compare),
/// and how many were replayed.
pub var on = true;
pub var replayed: usize = 0;

/// A glyph as painted, but for its line's baseline, color and clip.
pub const Glyph = struct {
    x: f32,
    w: f32,
    h: f32,
    /// The glyph's offset from the baseline and its sprite's: the
    /// instance's y is `baseline - gy + sy`.
    gy: f32,
    sy: f32,
    uv: [4]f32,
};

pub const Line = struct {
    /// Where it is kept (`slotOf`); 0 for none.
    slot: u64 = 0,
    /// The layout's key (`TextSystem.key`).
    key: u64,
    x: f32,
    color: [4]f32,
    /// The rightmost glyph's x in the line: no glyph reaches past the
    /// clip while `x + right` does not.
    right: f32,
    scale: f32,
    /// The glyph atlas's state (`damage.atlasKey`), and the text system's
    /// drops of its fonts and layouts (`drops`).
    atlas: u64,
    drops: u32,
    at: u32,
    n: u32,
};

/// Lines by slot, open addressed: slots are spread already (box ids are
/// hashes), and a map of its own would cost every app its code.
const Table = struct {
    lines: []Line = &.{},
    count: usize = 0,

    fn get(t: *const Table, slot: u64) ?Line {
        if (t.lines.len == 0) return null;
        const mask = t.lines.len - 1;
        var i: usize = @intCast(slot & mask);
        while (t.lines[i].slot != 0) : (i = (i + 1) & mask) if (t.lines[i].slot == slot) return t.lines[i];
        return null;
    }

    fn put(t: *Table, gpa: std.mem.Allocator, l: Line) void {
        if (2 * (t.count + 1) > t.lines.len) {
            const old = t.lines;
            const lines = gpa.alloc(Line, @max(64, 2 * old.len)) catch return;
            for (lines) |*e| e.slot = 0;
            t.lines = lines;
            t.count = 0;
            for (old) |e| if (e.slot != 0) t.put(gpa, e);
            gpa.free(old);
        }
        const mask = t.lines.len - 1;
        var i: usize = @intCast(l.slot & mask);
        while (t.lines[i].slot != 0 and t.lines[i].slot != l.slot) i = (i + 1) & mask;
        if (t.lines[i].slot == 0) t.count += 1;
        t.lines[i] = l;
    }

    fn clear(t: *Table) void {
        if (t.count == 0) return;
        for (t.lines) |*e| e.slot = 0;
        t.count = 0;
    }
};

pub const Cache = struct {
    last: Table = .{},
    now: Table = .{},
    last_glyphs: std.ArrayList(Glyph) = .empty,
    now_glyphs: std.ArrayList(Glyph) = .empty,

    pub fn deinit(k: *Cache, gpa: std.mem.Allocator) void {
        gpa.free(k.last.lines);
        gpa.free(k.now.lines);
        k.last_glyphs.deinit(gpa);
        k.now_glyphs.deinit(gpa);
    }

    /// Paint begins: what the last paint kept is read, the rest is let go.
    pub fn begin(k: *Cache) void {
        if (!on) return;
        std.mem.swap(Table, &k.last, &k.now);
        std.mem.swap(std.ArrayList(Glyph), &k.last_glyphs, &k.now_glyphs);
        k.now.clear();
        k.now_glyphs.clearRetainingCapacity();
    }

    /// The line kept under `slot`, if it is the same line drawn the same way.
    pub fn find(k: *const Cache, slot: u64, want: Line, clip_right: f32) ?Line {
        if (!on) return null;
        const l = k.last.get(slot) orelse return null;
        if (l.key != want.key or @as(u32, @bitCast(l.x)) != @as(u32, @bitCast(want.x)) or l.scale != want.scale or l.atlas != want.atlas or l.drops != want.drops) return null;
        if (!std.mem.eql(u32, &@as([4]u32, @bitCast(l.color)), &@as([4]u32, @bitCast(want.color)))) return null;
        // As paint stops: at the first glyph whose pen is past the clip.
        if ((want.x + l.right) * want.scale / want.scale > clip_right) return null;
        return l;
    }

    /// Paints line `l` again at `baseline`, and keeps it for the next frame.
    pub fn replay(k: *Cache, gpa: std.mem.Allocator, l: Line, baseline: f32, clip4: [4]f32, out: *std.ArrayList(gpu.Instance)) void {
        replayed += 1;
        const glyphs = k.last_glyphs.items[l.at..][0..l.n];
        out.ensureUnusedCapacity(gpa, glyphs.len) catch return;
        for (glyphs) |g| out.appendAssumeCapacity(.{
            .rect = .{ g.x, baseline - g.gy + g.sy, g.w, g.h },
            .color = l.color,
            .uv = g.uv,
            .kind = gpu.Kind.text,
            .clip = clip4,
        });
        var kept = l;
        kept.at = @intCast(k.now_glyphs.items.len);
        k.now_glyphs.appendSlice(gpa, glyphs) catch return;
        k.now.put(gpa, kept);
    }

    /// Starts keeping a line paint makes: its glyphs follow (`glyph`), then `end`.
    pub fn start(k: *const Cache) u32 {
        return @intCast(k.now_glyphs.items.len);
    }

    pub fn glyph(k: *Cache, gpa: std.mem.Allocator, g: Glyph) void {
        if (!on) return;
        k.now_glyphs.append(gpa, g) catch {};
    }

    /// The line from `at` on is kept under `slot`, unless a glyph was lost.
    pub fn end(k: *Cache, gpa: std.mem.Allocator, slot: u64, l: Line, at: u32, n: usize) void {
        if (!on) return;
        if (k.now_glyphs.items.len != at + n) return;
        var kept = l;
        kept.slot = slot;
        kept.at = at;
        kept.n = @intCast(n);
        k.now.put(gpa, kept);
    }
};

/// A line's slot: its box's id and its row, never 0.
pub fn slotOf(id: u64, row: usize) u64 {
    return (id +% @as(u64, row) *% 0x9E3779B97F4A7C15) | 1;
}
