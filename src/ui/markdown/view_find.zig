//! Finding in a document (`Options.find`): every match of the query, its
//! case ignored (ASCII), counted over the whole document, built or not
//! (`Result.matches`); those shown marked, the current one
//! (`Options.find_current`) brighter, and the box holding it reported
//! (`Result.found`) for the app to scroll to. The chunk holding it is
//! built even out of the window (`view_chunks.zig`).
//!
//! Text is searched as it shows: paragraphs, headings and table cells
//! their rendered text, code and HTML blocks their lines. The count goes
//! by each block's first match (`Find.base`), kept with the state until
//! the query or the document changes.
const std = @import("std");
const types = @import("../types.zig");
const memo_mod = @import("../memo.zig");
const view = @import("view.zig");
const Span = types.Span;
const Color = types.Color;

pub const Find = struct {
    query: []const u8,
    /// Block `i`'s first match is match `base[i]`; `base[len]` is the count.
    base: []const u32,
    total: u32,
    /// The current match, and the block holding it.
    current: u32,
    block: u32,
};

/// Where `q` matches in `s`, case ignored, from `from`.
pub fn next(s: []const u8, q: []const u8, from: usize) ?usize {
    if (q.len == 0 or s.len < q.len) return null;
    var i = from;
    while (i + q.len <= s.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(s[i .. i + q.len], q)) return i;
    }
    return null;
}

pub fn count(s: []const u8, q: []const u8) u32 {
    var n: u32 = 0;
    var at: usize = 0;
    while (next(s, q, at)) |i| : (n += 1) at = i + q.len;
    return n;
}

/// The text block `i` is searched in, if any.
fn textOf(v: *view.V, i: u32) ?[]const u8 {
    const d = v.d;
    return switch (d.block(i).kind) {
        .paragraph, .heading, .table_cell => v.rendered(i).text,
        .code_block => if (std.ascii.eqlIgnoreCase(d.language(i), "math")) null else d.cacheOf(i).content,
        .html_block => d.cacheOf(i).content,
        else => null,
    };
}

/// The find this frame, or null without a query.
pub fn prepare(v: *view.V) ?Find {
    const q = v.opts.find;
    if (q.len == 0) return null;
    const d = v.d;
    const n = d.len();
    const key = memo_mod.hashOf(.{ q, d.generation, d.source().len, n, v.pal.key() });
    var base: []u32 = undefined;
    if (v.state) |st| {
        if (st.find_key != key or st.find_base.items.len != n + 1) {
            st.find_base.resize(v.gpa(), n + 1) catch return null;
            fill(v, st.find_base.items, q);
            st.find_key = key;
        }
        base = st.find_base.items;
    } else {
        base = v.c.alloc().alloc(u32, n + 1) catch return null;
        fill(v, base, q);
    }
    const total = base[n];
    if (total == 0) return .{ .query = q, .base = base, .total = 0, .current = 0, .block = @import("document.zig").none };
    const cur: u32 = @intCast(v.opts.find_current % total);
    // The block whose matches hold it: the last with base <= cur (the
    // next one's base is past it).
    var lo: usize = 0;
    var hi: usize = n;
    while (lo + 1 < hi) {
        const mid = (lo + hi) / 2;
        if (base[mid] <= cur) lo = mid else hi = mid;
    }
    return .{ .query = q, .base = base, .total = total, .current = cur, .block = @intCast(lo) };
}

fn fill(v: *view.V, base: []u32, q: []const u8) void {
    var total: u32 = 0;
    for (0..base.len - 1) |k| {
        base[k] = total;
        if (textOf(v, @intCast(k))) |s| total += count(s, q);
    }
    base[base.len - 1] = total;
}

/// A box of text of block `i`, its matches marked: `first` is how many
/// of the block's matches came before `str`. Returns the box's index and
/// how many matches `str` holds.
pub fn leaf(v: *view.V, i: u32, first: u32, str: []const u8, spans: []const Span, style: types.TextStyle, color: Color) struct { idx: u32, n: u32 } {
    const f = v.find orelse return .{ .idx = v.textLeaf(str, spans, style, color), .n = 0 };
    const n = count(str, f.query);
    if (n == 0) return .{ .idx = v.textLeaf(str, spans, style, color), .n = 0 };
    const ord0 = f.base[i] + first;
    const marked = mark(v, str, spans, f, ord0) catch spans;
    const idx = v.textLeaf(str, marked, style, color);
    if (f.current >= ord0 and f.current < ord0 + n) if (v.state) |st| {
        st.find_box = v.c.node(idx).id;
    };
    return .{ .idx = idx, .n = n };
}

/// `spans` with each match's background over them, as spans that never
/// overlap (as painting reads them), in the frame's memory.
fn mark(v: *view.V, str: []const u8, spans: []const Span, f: Find, ord0: u32) ![]const Span {
    const a = v.c.alloc();
    const dark = v.pal.dark;
    const hit = if (dark) Color.hex(0x854d0e) else Color.hex(0xfde68a);
    const now = if (dark) Color.hex(0xc2410c) else Color.hex(0xfb923c);
    // The boundaries of spans and matches, in order.
    var cuts: std.ArrayList(u32) = .empty;
    for (spans) |sp| try cuts.appendSlice(a, &.{ sp.start, sp.end });
    var hits: std.ArrayList([2]u32) = .empty;
    var at: usize = 0;
    while (next(str, f.query, at)) |k| {
        try hits.append(a, .{ @intCast(k), @intCast(k + f.query.len) });
        try cuts.appendSlice(a, &.{ @intCast(k), @intCast(k + f.query.len) });
        at = k + f.query.len;
    }
    std.mem.sort(u32, cuts.items, {}, std.sort.asc(u32));
    var out: std.ArrayList(Span) = .empty;
    var si: usize = 0;
    var hi: usize = 0;
    for (cuts.items[0..cuts.items.len -| 1], cuts.items[1..]) |p, q| {
        if (p == q) continue;
        while (si < spans.len and spans[si].end <= p) si += 1;
        while (hi < hits.items.len and hits.items[hi][1] <= p) hi += 1;
        const in_span = si < spans.len and spans[si].start <= p;
        const in_hit = hi < hits.items.len and hits.items[hi][0] <= p;
        if (!in_span and !in_hit) continue;
        var sp: Span = if (in_span) spans[si] else .{ .start = 0, .end = 0 };
        sp.start = p;
        sp.end = q;
        if (in_hit) sp.background = if (ord0 + hi == f.current) now else hit;
        try out.append(a, sp);
    }
    return out.items;
}

test "matches, case ignored" {
    try std.testing.expectEqual(@as(u32, 3), count("Find, find, FIND", "find"));
    try std.testing.expectEqual(@as(u32, 2), count("aaaa", "aa"));
    try std.testing.expectEqual(@as(u32, 0), count("abc", ""));
    try std.testing.expectEqual(@as(?usize, 4), next("abc abc", "ABC", 1));
}
