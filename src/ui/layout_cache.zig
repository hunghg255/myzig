//! What layout keeps of texts from frame to frame, after mygo's layout
//! cache: each text box's text, its width and its last two wraps, found
//! again by its id and compared, rather than hashed into the text
//! system's caches (as Taffy keeps a node's measurements, and Blink the
//! layout result of a box). The view builds the tree anew every frame, so
//! a box whose text is as it was, as most are, as the rows of a list
//! scrolling, asks the text system nothing; one whose text changed asks
//! it once. Texts styled by their spans (weights, italics, code) are
//! measured as before. A change of zoom or fonts forgets everything, and
//! boxes gone for a while are forgotten.
//!
//! Within a frame, `layout.zig` measures a box once per width it is
//! measured at (`Node.measured_at`), so deep trees are not measured again
//! for every level around them.
const std = @import("std");
const types = @import("types.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const text = @import("text.zig");
const rich = text.rich;

/// A wrap of a held text at a width.
const Wrap = struct {
    avail: f32 = -1,
    lines: std.ArrayListUnmanaged(text.Line) = .empty,
};

/// What a text box keeps. Its buffers stay as its text changes, so a
/// text changing every frame (a counter) allocates nothing.
pub const Held = struct {
    /// Its box's id, and its place in the order the last frame that
    /// asked for it went (`Store`).
    id: u64 = 0,
    at: u32 = std.math.maxInt(u32),
    str: std.ArrayListUnmanaged(u8) = .empty,
    style: types.TextStyle = .{},
    frame: u64 = 0,
    pass: u32 = 0,
    width: ?f32 = null,
    /// The text system's key of the line `width` came from, which a frame
    /// that measures the box from here tells it is still in use.
    line_key: u64 = 0,
    line_mark: text.TextSystem.Mark = .{},
    line_height: ?f32 = null,
    wraps: [2]Wrap = .{ .{}, .{} },
    next: u1 = 0,

    fn deinit(h: *Held, gpa: std.mem.Allocator) void {
        h.str.deinit(gpa);
        for (&h.wraps) |*w| w.lines.deinit(gpa);
    }

    fn same(h: *const Held, s: []const u8, style: types.TextStyle) bool {
        return std.mem.eql(u8, h.str.items, s) and std.meta.eql(h.style, style);
    }

    /// Takes `s` in `style`, forgetting what it held of another.
    fn hold(h: *Held, gpa: std.mem.Allocator, s: []const u8, style: types.TextStyle) bool {
        if (h.same(s, style)) return true;
        h.str.clearRetainingCapacity();
        h.str.appendSlice(gpa, s) catch return false;
        h.style = style;
        h.width = null;
        h.line_height = null;
        for (&h.wraps) |*w| {
            w.avail = -1;
            w.lines.clearRetainingCapacity();
        }
        return true;
    }
};

/// The kept texts: in one array, found by their boxes' ids, and first
/// looked for where the order the last frame asked for them says. A view
/// builds much the same tree each frame, so the texts are read in order,
/// as memory is fastest read, rather than all over a map.
pub const Store = struct {
    items: std.ArrayListUnmanaged(Held) = .empty,
    index: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    /// The texts asked for in the last frame, in order, and in this one.
    last: std.ArrayListUnmanaged(u32) = .empty,
    now: std.ArrayListUnmanaged(u32) = .empty,
    cursor: usize = 0,

    pub fn count(s: *const Store) u32 {
        return @intCast(s.items.items.len);
    }

    pub fn get(s: *const Store, id: u64) ?Held {
        const i = s.index.get(id) orelse return null;
        return s.items.items[i];
    }

    pub const Iterator = struct {
        items: []Held,
        i: usize = 0,

        pub fn next(it: *Iterator) ?*Held {
            if (it.i == it.items.len) return null;
            it.i += 1;
            return &it.items[it.i - 1];
        }
    };

    pub fn valueIterator(s: *const Store) Iterator {
        return .{ .items = s.items.items };
    }

    fn deinit(s: *Store, gpa: std.mem.Allocator) void {
        for (s.items.items) |*h| h.deinit(gpa);
        s.items.deinit(gpa);
        s.index.deinit(gpa);
        s.last.deinit(gpa);
        s.now.deinit(gpa);
    }

    fn clear(s: *Store, gpa: std.mem.Allocator) void {
        for (s.items.items) |*h| h.deinit(gpa);
        s.items.clearRetainingCapacity();
        s.index.clearRetainingCapacity();
        s.last.clearRetainingCapacity();
        s.now.clearRetainingCapacity();
    }

    /// A frame starts: the texts it asks for are first looked for in the
    /// order the last one asked for them.
    fn begin(s: *Store) void {
        std.mem.swap(std.ArrayListUnmanaged(u32), &s.last, &s.now);
        s.now.clearRetainingCapacity();
        s.cursor = 0;
    }

    /// What box `id` holds, made if new; null without memory.
    fn find(s: *Store, gpa: std.mem.Allocator, id: u64, frame: u64) ?*Held {
        if (s.cursor < s.last.items.len) {
            const i = s.last.items[s.cursor];
            if (i < s.items.items.len and s.items.items[i].id == id) {
                s.cursor += 1;
                return s.mark(gpa, i, frame);
            }
        }
        const g = s.index.getOrPut(gpa, id) catch return null;
        if (!g.found_existing) {
            s.items.append(gpa, .{ .id = id }) catch {
                s.index.removeByPtr(g.key_ptr);
                return null;
            };
            g.value_ptr.* = @intCast(s.items.items.len - 1);
        } else {
            // Out of the last frame's order: it goes on from here.
            const h = &s.items.items[g.value_ptr.*];
            if (h.frame != frame and h.at < s.last.items.len) s.cursor = h.at + 1;
        }
        return s.mark(gpa, g.value_ptr.*, frame);
    }

    /// Text `i`, asked for: its place in this frame's order, the first time.
    fn mark(s: *Store, gpa: std.mem.Allocator, i: u32, frame: u64) *Held {
        const h = &s.items.items[i];
        if (h.frame != frame) {
            h.at = @intCast(s.now.items.len);
            s.now.append(gpa, i) catch {};
        }
        return h;
    }

    /// Lets go of the texts not asked for since frame `since`.
    fn sweep(s: *Store, gpa: std.mem.Allocator, since: u64) void {
        const before = s.items.items.len;
        var i = before;
        while (i > 0) {
            i -= 1;
            const h = &s.items.items[i];
            if (h.frame >= since) continue;
            _ = s.index.remove(h.id);
            h.deinit(gpa);
            const last = s.items.items.len - 1;
            if (i != last) {
                h.* = s.items.items[last];
                s.index.getPtr(h.id).?.* = @intCast(i);
            }
            s.items.items.len = last;
        }
        // Removed ids leave marks that fill the index as rows scroll by,
        // until looking for a new one walks all of it.
        if (s.items.items.len < before) s.index.rehash(std.hash_map.AutoContext(u64){});
    }
};

pub const Cache = struct {
    held: Store = .{},
    /// What laid the texts out: the text system's zoom and fonts.
    gen: u64 = 0,
    /// Turned off, every text is measured anew (to compare, in tests).
    off: bool = false,

    pub fn deinit(k: *Cache, gpa: std.mem.Allocator) void {
        k.held.deinit(gpa);
    }
};

/// What texts are measured with: the text system's zoom, the scale and
/// the theme's fonts. A text's width kept apart from the text system (a
/// table's columns) is good while this is the same.
pub fn generation(c: *const Context) u64 {
    var h = std.hash.Wyhash.init(0);
    h.update(std.mem.asBytes(&c.text.zoom));
    h.update(std.mem.asBytes(&c.scale));
    h.update(c.theme.font orelse "");
    h.update("\x00");
    h.update(c.theme.mono_font orelse "");
    return h.final();
}

/// Before a frame's layout: forgets everything if the fonts or the zoom
/// changed, and, now and then, the boxes gone a while.
pub fn beginFrame(c: *Context) void {
    const k = &c.layout_cache;
    const gen = generation(c);
    if (gen != k.gen) {
        k.held.clear(c.gpa);
        k.gen = gen;
    }
    k.held.begin();
    // Now and then, the boxes gone a while.
    if (c.frame % 60 == 0 and c.frame >= 2) k.held.sweep(c.gpa, c.frame - 2);
}

/// The text box `index` holds, kept, or null where nothing is kept.
pub fn heldOf(c: *Context, index: u32, t: *const ctx_mod.Content.Text) ?*Held {
    if (c.layout_pass == 0 or c.layout_cache.off or rich.styled(t.spans)) return null;
    const h = c.layout_cache.held.find(c.gpa, c.node(index).id, c.frame) orelse return null;
    // Another box of this frame with its id (two with one key) holds it:
    // its lines are in use, and this one keeps nothing.
    if (h.pass == c.layout_pass and !h.same(t.str, t.style)) return null;
    h.frame = c.frame;
    h.pass = c.layout_pass;
    if (!h.hold(c.gpa, t.str, t.style)) return null;
    return h;
}

/// The height of a line of the held text's style, as kept: the text
/// system's fonts are a lookup a text, and a frame has thousands.
pub fn lineHeight(c: *Context, held: ?*Held, t: *const ctx_mod.Content.Text) f32 {
    const h = held orelse return c.text.lineHeight(t.style);
    if (h.line_height) |lh| return lh;
    const lh = c.text.lineHeight(t.style);
    h.line_height = lh;
    return lh;
}

/// The width of text box `index`'s text on one line, rounded up, as
/// kept; null where nothing is kept (it is measured as before).
pub fn width(c: *Context, held: ?*Held, t: *const ctx_mod.Content.Text) ?f32 {
    const h = held orelse return null;
    if (h.width) |w| {
        // The line stays kept while its box shows: a sort or a filter that
        // moves the text to another box finds it shaped.
        c.text.touchAt(h.line_key, &h.line_mark);
        return w;
    }
    const k = text.TextSystem.key(t.str, t.style, 1);
    const w = @ceil(c.text.layoutKeyed(k, t.str, t.style).width);
    h.width = w;
    h.line_key = k;
    h.line_mark = .{};
    return w;
}

/// The lines of text box `index`'s wrapping text within `inner_w`, as
/// kept for its last two widths.
pub fn wrap(c: *Context, held: ?*Held, t: *const ctx_mod.Content.Text, inner_w: f32) []const text.Line {
    const h = held orelse return c.text.wrapAttributed(t.str, t.style, t.spans, inner_w);
    for (h.wraps) |w| if (w.avail == inner_w) return w.lines.items;
    const lines = c.text.wrapAttributed(t.str, t.style, t.spans, inner_w);
    const w = &h.wraps[h.next];
    w.avail = -1;
    w.lines.clearRetainingCapacity();
    w.lines.appendSlice(c.gpa, lines) catch return lines;
    w.avail = inner_w;
    h.next +%= 1;
    return w.lines.items;
}

test "texts that scroll by leave the index room to end a search" {
    const gpa = std.testing.allocator;
    var s: Store = .{};
    defer s.deinit(gpa);
    // 20 new boxes a frame, swept as the frames do.
    for (1..2000) |frame| {
        s.begin();
        for (0..20) |k| s.find(gpa, frame * 100 + k, frame).?.frame = frame;
        if (frame % 60 == 0) s.sweep(gpa, frame - 2);
    }
    for (s.items.items, 0..) |h, i| try std.testing.expectEqual(@as(?u32, @intCast(i)), s.index.get(h.id));
    var free: usize = 0;
    for (s.index.metadata.?[0..s.index.capacity()]) |m| free += @intFromBool(m.isFree());
    try std.testing.expect(free * 10 >= s.index.capacity());
}
