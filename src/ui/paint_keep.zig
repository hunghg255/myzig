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
const text_mod = @import("text.zig");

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
    /// How `paint.textRun` placed `out`: the three terms of its
    /// baseline, its line's height and width, the furthest a glyph
    /// starts, and each glyph's place (`Glyph`). A line moved is placed
    /// anew from them, as `textRun` would place it, to the bit.
    gs: std.ArrayList(Glyph) = .empty,
    parts: [3]f32 = undefined,
    lh: f32 = 0,
    width: f32 = 0,
    far: f32 = 0,
    /// Shaped and placed whole: no glyph past its clip's right.
    shaped: bool = false,

    fn deinit(e: *Entry, gpa: std.mem.Allocator) void {
        e.str.deinit(gpa);
        e.out.deinit(gpa);
        e.gs.deinit(gpa);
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

/// What `paint.textRun` records of the line being kept, while it draws
/// it (null otherwise).
pub var rec: ?*Rec = null;

/// A glyph's place: its offset in the line (`gx`, `gy`), its picture's
/// (`sx`, `sy`), and which of the pictures for where it falls between
/// pixels (`bin`).
const Glyph = struct { gx: f32, gy: f32, sx: f32, sy: f32, bin: u8 };

pub const Rec = struct {
    e: *Entry,
    gpa: std.mem.Allocator,

    /// The line, shaped and placed: its baseline's terms and height, its
    /// glyphs.
    pub fn line(r: *Rec, parts: [3]f32, lh: f32, lay: text_mod.Layout) void {
        r.e.parts = parts;
        r.e.lh = lh;
        r.e.width = lay.width;
        r.e.far = -std.math.inf(f32);
        for (lay.glyphs) |g| r.e.far = @max(r.e.far, g.x);
        r.e.shaped = true;
    }

    /// Its glyphs past its clip's right were left out.
    pub fn cut(r: *Rec) void {
        r.e.shaped = false;
    }

    /// A glyph painted: `g` with picture `sp`, of `bin`.
    pub fn glyph(r: *Rec, g: text_mod.Glyph, sp: text_mod.Sprite, bin: u8) void {
        r.e.gs.append(r.gpa, .{ .gx = g.x, .gy = g.y, .sx = sp.x, .sy = sp.y, .bin = bin }) catch {
            r.e.shaped = false;
        };
    }
};

/// Whether `a` and `b` differ at most in place: the line's, and its
/// clip.
fn placed(a: Key, b: Key) bool {
    var v = a;
    v.x = b.x;
    v.y = b.y;
    v.clip = b.clip;
    return std.meta.eql(v, b);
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

    /// Whether it paints as it did last frame but moved, or clipped
    /// otherwise.
    fn moved(l: Line, t: *const Text) bool {
        const key = l.e.key orelse return false;
        return l.e.shaped and l.e.gs.items.len == l.e.out.items.len and placed(key, l.key) and std.mem.eql(u8, l.e.str.items, t.str);
    }
};

/// Places line `l`'s instances where it lies now, as `textRun` would;
/// false, having painted nothing, when `textRun` would paint other
/// glyphs: cut at its clip's right, or a glyph falling otherwise
/// between pixels, which takes another picture.
fn shift(c: *Context, l: Line, out: *std.ArrayList(gpu.Instance)) bool {
    const e = l.e;
    const k = l.key;
    const scale = k.scale;
    // Out of its clip: it paints nothing (`textRun`).
    if (k.y > k.clip[3] or k.y + e.lh < k.clip[1] or k.x > k.clip[2] or k.x + e.width < k.clip[0]) {
        e.seen = k;
        e.key = null;
        return true;
    }
    // The glyph furthest right starts out of the clip: it is cut.
    if ((k.x + e.far) * scale / scale > k.clip[2]) return false;
    for (e.gs.items) |g| {
        const pen = (k.x + g.gx) * scale;
        const bin: u8 = @intFromFloat(@min(text_mod.subpixel_bins - 1, @floor((pen - @floor(pen)) * text_mod.subpixel_bins)));
        if (bin != g.bin) return false;
    }
    e.seen = k;
    const baseline = @round((((k.y + e.parts[0]) + e.parts[1]) + e.parts[2]) * scale) / scale;
    for (e.out.items, e.gs.items) |*inst, g| {
        inst.rect[0] = @floor((k.x + g.gx) * scale) / scale + g.sx;
        inst.rect[1] = baseline - g.gy + g.sy;
        inst.clip = k.clip;
    }
    e.key = k;
    out.appendSlice(c.gpa, e.out.items) catch {};
    return true;
}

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
    // Painted there last frame too, or moved since.
    const stays = !l.new and (std.meta.eql(e.seen, l.key) or (e.shaped and placed(e.seen, l.key)));
    e.seen = l.key;
    e.key = null;
    if (!stays) return;
    e.str.clearRetainingCapacity();
    e.out.clearRetainingCapacity();
    e.str.appendSlice(gpa, t.str) catch return k.forget(gpa, index);
    e.out.appendSlice(gpa, out) catch return k.forget(gpa, index);
    e.key = l.key;
}

/// Paints box `index`'s line `t` at (x, y) as it painted last frame,
/// moved, when nothing wrote its box since (its style and color are as
/// they were): false, having painted nothing, when it would paint
/// otherwise (`paint` paints it then).
pub fn again(c: *Context, k: *Texts, index: u32, t: *const Text, x: f32, y: f32, clip4: [4]f32, opacity: f32, out: *std.ArrayList(gpu.Instance)) bool {
    const e = k.entries.getPtr(index) orelse return false;
    var key = e.key orelse return false;
    if (key.opacity != opacity or key.scale != c.scale or key.resets != c.text.atlas.resets or key.drops != c.text.drops) return false;
    if (!std.mem.eql(u8, e.str.items, t.str)) return false;
    if (key.x == x and key.y == y and std.mem.eql(f32, &key.clip, &clip4)) {
        out.appendSlice(c.gpa, e.out.items) catch return false;
        return true;
    }
    if (!e.shaped or e.gs.items.len != e.out.items.len) return false;
    key.x = x;
    key.y = y;
    key.clip = clip4;
    return shift(c, .{ .e = e, .key = key, .new = false }, out);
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
    if (l.moved(t) and shift(c, l, out)) return;
    const first = out.items.len;
    l.e.gs.clearRetainingCapacity();
    l.e.shaped = false;
    var r: Rec = .{ .e = l.e, .gpa = gpa };
    rec = &r;
    draw.run(draw.ctx);
    rec = null;
    keep(gpa, k, index, l, t, out.items[first..]);
}

/// Reached through the island (`Island.lines`): apps without one do not
/// carry it.
pub const Fns = struct { paint: *const @TypeOf(paint) };
pub const fns: Fns = .{ .paint = paint };
