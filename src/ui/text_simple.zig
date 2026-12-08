//! A fast path for shaping simple text where a text engine shapes it
//! (DirectWrite, HarfBuzz), as `shaper.zig` is for CoreText: each
//! character's glyph and advance, and each pair's kerning, are learned once
//! from the engine and cached, so laying out "Row 1234" again with other
//! digits costs lookups, not an engine's layout. Simple characters are those
//! of scripts that need no shaping beyond pairs (Latin, Greek, Cyrillic,
//! punctuation, currency): a pair the engine turns into one glyph (a
//! ligature), a character its font lacks (drawn by a fallback font) or
//! anything else falls back to the engine; tests check the fast path
//! places glyphs exactly as the engine does.
const std = @import("std");
const runs = @import("text_runs.zig");
const utf8 = @import("utf8.zig");

/// What the engine makes of one to five characters.
pub const Short = struct {
    n: usize = 0,
    /// The run font of the first glyph, as text systems number them.
    font: u16 = 0xffff,
    /// Every glyph is in that font.
    one_font: bool = true,
    glyphs: [5]u16 = @splat(0),
    x: [5]f32 = @splat(0),
    width: f32 = 0,
};

/// Characters shaped one at a time as they are shaped together.
pub fn simple(cp: u21) bool {
    return (cp >= 0x20 and cp < 0x7f) or
        (cp >= 0xa0 and cp < 0x300 and cp != 0xad) or
        (cp >= 0x370 and cp < 0x530 and !(cp >= 0x483 and cp <= 0x489)) or
        (cp >= 0x1e00 and cp < 0x1f00) or
        (cp >= 0x2010 and cp <= 0x2027) or
        (cp >= 0x2030 and cp <= 0x205e) or
        (cp >= 0x20a0 and cp <= 0x20c0) or
        (cp >= 0x2100 and cp < 0x2150);
}

/// Punctuation and symbols: a font may draw them otherwise beside capitals
/// or figures (Inter's raised dashes, "42 \u{2014} a").
fn symbol(cp: u21) bool {
    if (cp < 0x80) return !std.ascii.isAlphanumeric(@intCast(cp)) and cp != ' ';
    return (cp >= 0xa0 and cp < 0xc0) or cp >= 0x2010;
}

/// Whether `ch`, the bytes of one character, keeps `glyph` a space away
/// from a capital and from a figure, before and after: the contexts the
/// pairs a line is checked by do not reach. One that does not is placed
/// from its own surroundings, learned (`Table.variant`).
fn alike(shaper: anytype, ch: []const u8, glyph: u16) bool {
    for ([_][]const u8{ "H", "0" }) |other| for ([_]bool{ false, true }) |after| {
        var buf: [8]u8 = undefined;
        const s = if (after)
            std.fmt.bufPrint(&buf, "{s} {s}", .{ other, ch }) catch return false
        else
            std.fmt.bufPrint(&buf, "{s} {s}", .{ ch, other }) catch return false;
        const r = shaper.short(s);
        if (r.n != 3 or !r.one_font) return false;
        if (r.glyphs[if (after) 2 else 0] != glyph) return false;
    };
    return true;
}

/// `ctx`: a symbol whose glyph follows what is a space away (`alike`).
const Char = struct { glyph: u16 = 0, advance: f32 = 0, ok: bool = false, ctx: bool = false };

/// A context symbol as the engine shapes it among its surroundings: its
/// glyph, its offset from the space before it (past the space's advance),
/// and the distance from it to what follows (or to the line's end).
const Variant = struct { glyph: u16 = 0, before: f32 = 0, step: f32 = 0, ok: bool = false };

/// What lies two characters to a side of a context symbol: the line's
/// edge, a space then the edge, or a character.
fn side(cps: []const u21, k: usize, comptime dir: enum { left, right }) u32 {
    const n = cps.len;
    const d: usize = switch (dir) {
        .left => if (k >= 2) return @as(u32, cps[k - 2]) + 2 else k,
        .right => if (k + 2 < n) return @as(u32, cps[k + 2]) + 2 else n - 1 - k,
    };
    return @intCast(d);
}
const Pair = struct { kern: f32, complex: bool };

const max_chars = 512;

/// The cached shaping of one font's simple characters.
pub const Table = struct {
    /// The run font the engine draws these characters in.
    font: u16,
    ascii: [95]?Char = @splat(null),
    others: std.AutoHashMapUnmanaged(u21, Char) = .empty,
    pairs: std.AutoHashMapUnmanaged(u64, Pair) = .empty,
    /// Context symbols by (what is two to the left, the symbol, two to the right).
    variants: std.AutoHashMapUnmanaged([3]u32, Variant) = .empty,

    pub fn deinit(t: *Table, gpa: std.mem.Allocator) void {
        t.others.deinit(gpa);
        t.pairs.deinit(gpa);
        t.variants.deinit(gpa);
    }

    fn learn(t: *Table, shaper: anytype, cp: u21) Char {
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch return .{};
        const s = shaper.short(buf[0..n]);
        if (s.n != 1 or s.font != t.font or !s.one_font) return .{};
        const c: Char = .{ .glyph = s.glyphs[0], .advance = s.width, .ok = true };
        if (symbol(cp) and !alike(shaper, buf[0..n], c.glyph)) return .{ .glyph = c.glyph, .advance = c.advance, .ok = true, .ctx = true };
        return c;
    }

    fn char(t: *Table, gpa: std.mem.Allocator, shaper: anytype, cp: u21) ?Char {
        if (cp >= 0x20 and cp < 0x7f) {
            const slot = &t.ascii[cp - 0x20];
            if (slot.* == null) slot.* = t.learn(shaper, cp);
            return if (slot.*.?.ok) slot.*.? else null;
        }
        if (t.others.get(cp)) |c| return if (c.ok) c else null;
        const c = t.learn(shaper, cp);
        t.others.put(gpa, cp, c) catch {};
        return if (c.ok) c else null;
    }

    fn pair(t: *Table, gpa: std.mem.Allocator, shaper: anytype, a: u21, ca: Char, b: u21, cb: Char) Pair {
        const key = (@as(u64, a) << 21) | b;
        if (t.pairs.get(key)) |p| return p;
        var buf: [8]u8 = undefined;
        const na = std.unicode.utf8Encode(a, &buf) catch 0;
        const nb = std.unicode.utf8Encode(b, buf[na..]) catch 0;
        const s = shaper.short(buf[0 .. na + nb]);
        const p: Pair = if (s.n == 2 and s.one_font and s.font == t.font and s.glyphs[0] == ca.glyph and s.glyphs[1] == cb.glyph)
            .{ .kern = s.x[1] - ca.advance, .complex = false }
        else
            .{ .kern = 0, .complex = true };
        t.pairs.put(gpa, key, p) catch {};
        return p;
    }

    /// Context symbol `k` of a line, learned from the engine shaping the
    /// characters two to each side; the next to it must be spaces.
    fn variant(t: *Table, gpa: std.mem.Allocator, shaper: anytype, cps: []const u21, info: []const Char, k: usize) ?Variant {
        const n = cps.len;
        if (k > 0 and cps[k - 1] != ' ') return null;
        if (k + 1 < n and cps[k + 1] != ' ') return null;
        const key: [3]u32 = .{ side(cps, k, .left), cps[k], side(cps, k, .right) };
        if (t.variants.get(key)) |v| return if (v.ok) v else null;
        const lo = k -| 2;
        const hi = @min(n, k + 3);
        var v: Variant = .{};
        learn: {
            var buf: [20]u8 = undefined;
            var len: usize = 0;
            for (cps[lo..hi], lo..) |cp, j| {
                // Another context symbol beside it: the engine places both.
                if (j != k and info[j].ctx) break :learn;
                len += std.unicode.utf8Encode(cp, buf[len..]) catch break :learn;
            }
            const s = shaper.short(buf[0..len]);
            const m = hi - lo;
            if (s.n != m or !s.one_font or s.font != t.font) break :learn;
            const p = k - lo;
            for (0..m) |j| if (j != p and s.glyphs[j] != info[lo + j].glyph) break :learn;
            v = .{
                .glyph = s.glyphs[p],
                .before = if (p > 0) s.x[p] - s.x[p - 1] - info[k - 1].advance else 0,
                .step = if (p + 1 < m) s.x[p + 1] - s.x[p] else s.width - s.x[p],
                .ok = true,
            };
        }
        t.variants.put(gpa, key, v) catch {};
        return if (v.ok) v else null;
    }

    /// `s` laid out as the engine would, its glyphs in `gpa`; null when it
    /// needs the engine itself.
    pub fn layout(t: *Table, gpa: std.mem.Allocator, shaper: anytype, s: []const u8) ?runs.Layout {
        var cps: [max_chars]u21 = undefined;
        var at: [max_chars]u32 = undefined;
        var info: [max_chars]Char = undefined;
        var n: usize = 0;
        var i: usize = 0;
        while (i < s.len) : (n += 1) {
            if (n == max_chars) return null;
            const len = @min(utf8.seqLen(s[i]), s.len - i);
            const cp = utf8.decode(s[i .. i + len]) catch return null;
            if (!simple(cp)) return null;
            cps[n] = cp;
            at[n] = @intCast(i);
            info[n] = t.char(gpa, shaper, cp) orelse return null;
            i += len;
        }
        // Context symbols take their glyphs and places from their own
        // surroundings, learned once.
        var vars: [max_chars]Variant = undefined;
        for (0..n) |k| if (info[k].ctx) {
            vars[k] = t.variant(gpa, shaper, cps[0..n], info[0..n], k) orelse return null;
        };
        var x: f32 = 0;
        var xs: [max_chars]f32 = undefined;
        for (0..n) |k| {
            if (k > 0) {
                if (info[k].ctx) {
                    x += vars[k].before;
                } else if (!info[k - 1].ctx) {
                    const p = t.pair(gpa, shaper, cps[k - 1], info[k - 1], cps[k], info[k]);
                    if (p.complex) return null;
                    x += p.kern;
                }
            }
            xs[k] = x;
            x += if (info[k].ctx) vars[k].step else info[k].advance;
        }
        for (0..n) |k| if (info[k].ctx) {
            info[k].glyph = vars[k].glyph;
        };
        const glyphs = gpa.alloc(runs.Glyph, n) catch return null;
        for (glyphs, 0..) |*g, k| g.* = .{ .font = t.font, .glyph = info[k].glyph, .x = xs[k], .y = 0, .index = at[k] };
        return .{ .width = x, .glyphs = glyphs };
    }
};

test "the fast path from a fake engine: kerning, ligatures, fallbacks" {
    const gpa = std.testing.allocator;
    // Glyphs are characters, 10 wide; "AV" kerns by -2, "fi" is a ligature,
    // and "é" is in another font.
    const Fake = struct {
        calls: usize = 0,
        fn short(f: *@This(), s: []const u8) Short {
            f.calls += 1;
            if (std.mem.eql(u8, s, "fi")) return .{ .n = 1, .font = 0, .glyphs = .{ 99, 0, 0, 0, 0 }, .width = 10 };
            if (std.mem.indexOf(u8, s, "\xc3\xa9") != null) return .{ .n = 1, .font = 1, .glyphs = .{ 1, 0, 0, 0, 0 }, .width = 10 };
            var out: Short = .{ .n = s.len, .font = 0 };
            for (s, 0..) |c, k| {
                out.glyphs[k] = c;
                out.x[k] = @floatFromInt(10 * k);
            }
            if (std.mem.eql(u8, s, "AV")) out.x[1] = 8;
            out.width = if (std.mem.eql(u8, s, "AV")) 18 else @floatFromInt(10 * s.len);
            return out;
        }
    };
    var fake: Fake = .{};
    var t: Table = .{ .font = 0 };
    defer t.deinit(gpa);
    const l = t.layout(gpa, &fake, "AVA").?;
    defer gpa.free(l.glyphs);
    try std.testing.expectEqual(@as(f32, 28), l.width);
    try std.testing.expectEqual(@as(f32, 8), l.glyphs[1].x);
    try std.testing.expect(t.layout(gpa, &fake, "fit") == null);
    try std.testing.expect(t.layout(gpa, &fake, "caf\xc3\xa9") == null);
    // Learned once: laying out again asks nothing.
    const calls = fake.calls;
    const again = t.layout(gpa, &fake, "VAV").?;
    gpa.free(again.glyphs);
    try std.testing.expectEqual(calls, fake.calls);
}

test "the fast path: a symbol a font draws otherwise near capitals takes that glyph" {
    const gpa = std.testing.allocator;
    // "-" a space after a capital is glyph 200 (as Inter raises dashes),
    // drawn 1 nearer the space; "," is the same everywhere.
    const Fake = struct {
        calls: usize = 0,
        fn short(f: *@This(), s: []const u8) Short {
            f.calls += 1;
            var out: Short = .{ .n = s.len, .font = 0 };
            for (s, 0..) |c, k| {
                out.glyphs[k] = c;
                out.x[k] = @floatFromInt(10 * k);
            }
            if (std.mem.indexOf(u8, s, "H -")) |at| {
                out.glyphs[at + 2] = 200;
                for (out.x[at + 2 .. s.len]) |*x| x.* -= 1;
            }
            out.width = @as(f32, @floatFromInt(10 * s.len)) - @as(f32, if (std.mem.indexOf(u8, s, "H -") != null) 1 else 0);
            return out;
        }
    };
    var fake: Fake = .{};
    var t: Table = .{ .font = 0 };
    defer t.deinit(gpa);
    const raised = t.layout(gpa, &fake, "AH - b").?;
    defer gpa.free(raised.glyphs);
    try std.testing.expectEqual(@as(u16, 200), raised.glyphs[3].glyph);
    try std.testing.expectEqual(@as(f32, 29), raised.glyphs[3].x);
    try std.testing.expectEqual(@as(f32, 49), raised.glyphs[5].x);
    try std.testing.expectEqual(@as(f32, 59), raised.width);
    const plain = t.layout(gpa, &fake, "a - b").?;
    defer gpa.free(plain.glyphs);
    try std.testing.expectEqual(@as(u16, '-'), plain.glyphs[2].glyph);
    try std.testing.expectEqual(@as(f32, 20), plain.glyphs[2].x);
    // Beside a letter, not a space: the engine places it.
    try std.testing.expect(t.layout(gpa, &fake, "H-b") == null);
    // Learned once: the same surroundings again ask nothing.
    const calls = fake.calls;
    const again = t.layout(gpa, &fake, "AH - b").?;
    gpa.free(again.glyphs);
    try std.testing.expectEqual(calls, fake.calls);
    const comma = t.layout(gpa, &fake, "A, b").?;
    gpa.free(comma.glyphs);
}
