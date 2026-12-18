//! Where a line may break other than at spaces: a practical subset of
//! UAX #14 for Chinese and Japanese, which put no spaces between words.
//! A line may break before or after an ideograph, kana or CJK symbol
//! (between two of them, and between them and Latin text), except by
//! kinsoku shori: never before closing punctuation, small kana, the
//! prolonged sound mark and iteration marks (、。」ー っ ゝ …), nor after
//! opening brackets (「『（【), nor before a combining mark. Korean puts
//! spaces between words: hangul breaks at spaces, as Latin does. Text
//! without CJK characters keeps its breaks (only at spaces), so line
//! breaking costs it one comparison a character.
const std = @import("std");
const utf8 = @import("utf8.zig");

/// Whether a line may break before byte `i` of `s` (a character's first
/// byte), for its CJK characters; spaces are the caller's. ASCII on both
/// sides answers inline; the tables are looked at past it.
pub inline fn before(s: []const u8, i: usize) bool {
    if (i == 0 or i >= s.len) return false;
    if (s[i] < 0x80 and s[i - 1] < 0x80) return false;
    return beforeWide(s, i);
}

noinline fn beforeWide(s: []const u8, i: usize) bool {
    var j = i - 1;
    while (j > 0 and (s[j] & 0xc0) == 0x80) j -= 1;
    return between(decodeAt(s, j), decodeAt(s, i));
}

/// The character at byte `i`, unchecked: a malformed sequence gives some
/// code point, which only moves a break.
fn decodeAt(s: []const u8, i: usize) u21 {
    const b = s[i];
    if (b < 0x80) return b;
    const n: u3 = if (b >= 0xf0) 4 else if (b >= 0xe0) 3 else 2;
    var cp: u21 = b & (@as(u8, 0x7f) >> n);
    for (i + 1..@min(i + n, s.len)) |k| cp = cp << 6 | (s[k] & 0x3f);
    return cp;
}

/// Whether a line may break between `prev` and `cur` (neither a space).
pub fn between(prev: u21, cur: u21) bool {
    if (closes(cur) or opens(prev) or mark(cur) or prev == 0x200d) return false;
    return cjk(prev) or cjk(cur);
}

/// Ideographs, kana, bopomofo, CJK symbols and punctuation, fullwidth
/// forms; not hangul.
pub fn cjk(cp: u21) bool {
    return switch (cp) {
        0x2e80...0x2fff, // radicals, Kangxi, description characters
        0x3000...0x312f, // symbols and punctuation, hiragana, katakana, bopomofo
        0x3190...0x31ff, // kanbun, bopomofo extended, strokes, small katakana
        0x3200...0x4dbf, // enclosed, compatibility, extension A
        0x4e00...0x9fff, // unified ideographs
        0xa000...0xa4cf, // Yi
        0xf900...0xfaff, // compatibility ideographs
        0xfe30...0xfe4f, // compatibility forms
        0xff00...0xff9f, // fullwidth forms, halfwidth katakana
        0xffe0...0xffe6, // fullwidth signs
        0x1b000...0x1b16f, // kana supplement and extended
        0x20000...0x3ffff, // extensions B onwards
        => true,
        else => false,
    };
}

/// Characters a line never starts with: closing punctuation (、。」』）
/// ，．！？：；), small kana (っゃァ), marks of iteration and prolonged
/// sound (々ゝー), the middle dot (・), and Latin closers.
pub fn closes(cp: u21) bool {
    return within(cp, &close_set);
}

/// Characters a line never ends with: opening brackets and quotes (「『（【
/// 〈《), and signs that go before a number ($ ¥ £).
pub fn opens(cp: u21) bool {
    return within(cp, &open_set);
}

/// A set of characters: a bitmap for each of the blocks most of them are
/// in (U+30xx, U+FExx, U+FFxx), and the few others as ranges. Built from
/// the range tables at compile time; only the set is in the binary.
const Set = struct { bits: [3][32]u8, rest: []const [2]u16 };

fn block(cp: u21) ?usize {
    return switch (cp >> 8) {
        0x30 => 0,
        0xfe => 1,
        0xff => 2,
        else => null,
    };
}

fn within(cp: u21, set: *const Set) bool {
    if (block(cp)) |b| return set.bits[b][(cp & 0xff) >> 3] >> @intCast(cp & 7) & 1 != 0;
    for (set.rest) |r| if (cp >= r[0] and cp <= r[1]) return true;
    return false;
}

fn build(comptime ranges: []const [2]u16) Set {
    comptime {
        @setEvalBranchQuota(100_000);
        var bits: [3][32]u8 = @splat(@splat(0));
        var rest: []const [2]u16 = &.{};
        for (ranges) |r| if (block(r[0])) |b| {
            std.debug.assert(block(r[1]) == b);
            for (r[0]..r[1] + 1) |cp| bits[b][(cp & 0xff) >> 3] |= 1 << (cp & 7);
        } else {
            rest = rest ++ .{r};
        };
        const kept = rest[0..rest.len].*;
        return .{ .bits = bits, .rest = &kept };
    }
}

const close_set = build(&close_ranges);
const open_set = build(&open_ranges);

const close_ranges = [_][2]u16{
    .{ 0x0021, 0x0021 }, .{ 0x0025, 0x0025 }, .{ 0x0029, 0x0029 }, .{ 0x002c, 0x002c },
    .{ 0x002e, 0x002e }, .{ 0x003a, 0x003b }, .{ 0x003f, 0x003f }, .{ 0x005d, 0x005d },
    .{ 0x007d, 0x007d }, .{ 0x00b0, 0x00b0 }, .{ 0x2019, 0x2019 }, .{ 0x201d, 0x201d },
    .{ 0x2025, 0x2026 }, .{ 0x2030, 0x2030 }, .{ 0x2032, 0x2033 }, .{ 0x203c, 0x203c },
    .{ 0x2047, 0x2049 }, .{ 0x2103, 0x2103 }, .{ 0x3001, 0x3003 }, .{ 0x3005, 0x3005 },
    .{ 0x3009, 0x3009 }, .{ 0x300b, 0x300b }, .{ 0x300d, 0x300d }, .{ 0x300f, 0x300f },
    .{ 0x3011, 0x3011 }, .{ 0x3015, 0x3015 }, .{ 0x3017, 0x3017 }, .{ 0x3019, 0x3019 },
    .{ 0x301b, 0x301c }, .{ 0x301e, 0x301f }, .{ 0x303b, 0x303b }, .{ 0x3041, 0x3041 },
    .{ 0x3043, 0x3043 }, .{ 0x3045, 0x3045 }, .{ 0x3047, 0x3047 }, .{ 0x3049, 0x3049 },
    .{ 0x3063, 0x3063 }, .{ 0x3083, 0x3083 }, .{ 0x3085, 0x3085 }, .{ 0x3087, 0x3087 },
    .{ 0x308e, 0x308e }, .{ 0x3095, 0x3096 }, .{ 0x3099, 0x309e }, .{ 0x30a0, 0x30a1 },
    .{ 0x30a3, 0x30a3 }, .{ 0x30a5, 0x30a5 }, .{ 0x30a7, 0x30a7 }, .{ 0x30a9, 0x30a9 },
    .{ 0x30c3, 0x30c3 }, .{ 0x30e3, 0x30e3 }, .{ 0x30e5, 0x30e5 }, .{ 0x30e7, 0x30e7 },
    .{ 0x30ee, 0x30ee }, .{ 0x30f5, 0x30f6 }, .{ 0x30fb, 0x30fe }, .{ 0x31f0, 0x31ff },
    .{ 0xfe10, 0xfe19 }, .{ 0xfe36, 0xfe36 }, .{ 0xfe38, 0xfe38 }, .{ 0xfe3a, 0xfe3a },
    .{ 0xfe3c, 0xfe3c }, .{ 0xfe3e, 0xfe3e }, .{ 0xfe40, 0xfe40 }, .{ 0xfe42, 0xfe42 },
    .{ 0xfe44, 0xfe44 }, .{ 0xfe48, 0xfe48 }, .{ 0xfe50, 0xfe57 }, .{ 0xfe5a, 0xfe5a },
    .{ 0xfe5c, 0xfe5c }, .{ 0xfe5e, 0xfe5e }, .{ 0xff01, 0xff01 }, .{ 0xff05, 0xff05 },
    .{ 0xff09, 0xff09 }, .{ 0xff0c, 0xff0c }, .{ 0xff0e, 0xff0e }, .{ 0xff1a, 0xff1b },
    .{ 0xff1f, 0xff1f }, .{ 0xff3d, 0xff3d }, .{ 0xff5d, 0xff5d }, .{ 0xff60, 0xff61 },
    .{ 0xff63, 0xff65 }, .{ 0xff67, 0xff70 }, .{ 0xff9e, 0xff9f }, .{ 0xffe0, 0xffe0 },
};

const open_ranges = [_][2]u16{
    .{ 0x0024, 0x0024 }, .{ 0x0028, 0x0028 }, .{ 0x005b, 0x005b }, .{ 0x007b, 0x007b },
    .{ 0x00a3, 0x00a3 }, .{ 0x00a5, 0x00a5 }, .{ 0x2018, 0x2018 }, .{ 0x201c, 0x201c },
    .{ 0x20ac, 0x20ac }, .{ 0x3008, 0x3008 }, .{ 0x300a, 0x300a }, .{ 0x300c, 0x300c },
    .{ 0x300e, 0x300e }, .{ 0x3010, 0x3010 }, .{ 0x3014, 0x3014 }, .{ 0x3016, 0x3016 },
    .{ 0x3018, 0x3018 }, .{ 0x301a, 0x301a }, .{ 0x301d, 0x301d }, .{ 0xfe35, 0xfe35 },
    .{ 0xfe37, 0xfe37 }, .{ 0xfe39, 0xfe39 }, .{ 0xfe3b, 0xfe3b }, .{ 0xfe3d, 0xfe3d },
    .{ 0xfe3f, 0xfe3f }, .{ 0xfe41, 0xfe41 }, .{ 0xfe43, 0xfe43 }, .{ 0xfe47, 0xfe47 },
    .{ 0xfe59, 0xfe59 }, .{ 0xfe5b, 0xfe5b }, .{ 0xfe5d, 0xfe5d }, .{ 0xff04, 0xff04 },
    .{ 0xff08, 0xff08 }, .{ 0xff3b, 0xff3b }, .{ 0xff5b, 0xff5b }, .{ 0xff5f, 0xff5f },
    .{ 0xff62, 0xff62 }, .{ 0xffe1, 0xffe1 }, .{ 0xffe5, 0xffe5 },
};

/// Combining marks, joiners and variation selectors: they stay with the
/// character before them.
fn mark(cp: u21) bool {
    return switch (cp) {
        0x0300...0x036f, 0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x200c, 0x200d, 0x20d0...0x20ff, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0100...0xe01ef, 0x1f3fb...0x1f3ff => true,
        else => false,
    };
}

fn breaks(s: []const u8) [16]usize {
    var out: [16]usize = @splat(0);
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += utf8.seqLen(s[i])) {
        if (before(s, i)) {
            out[n] = i;
            n += 1;
        }
    }
    return out;
}

test "breaks between ideographs and kana, by kinsoku" {
    const t = std.testing;
    // 日本語 breaks between each; not before 。 nor after 「.
    try t.expect(before("日本", 3));
    try t.expect(!before("本。", 3));
    try t.expect(!before("「本", 3));
    try t.expect(before("。本", 3));
    // Small kana and ー stay with what comes before them.
    try t.expect(!before("きょ", 3));
    try t.expect(!before("カー", 3));
    try t.expect(!before("まっ", 3));
    // Between CJK and Latin both ways, not inside Latin or Vietnamese.
    try t.expect(before("aは", 1));
    try t.expect(before("はa", 3));
    try t.expect(!before("ab", 1));
    try t.expect(!before("Việt", 2));
    try t.expect(!before("Vi\xe1\xbb\x87t", 5));
    // A Latin closer after an ideograph, a variation selector: no.
    try t.expect(!before("字,", 3));
    try t.expect(!before("字\xef\xb8\x80", 3));
    // Hangul breaks at spaces only.
    try t.expect(!before("한국", 3));
    try t.expect(!before("a한", 1));
    // Every break of a sentence.
    const s = "「東京」へ行った。";
    const got = breaks(s);
    // 「東|京」|へ|行っ|た。
    try t.expectEqualSlices(usize, &.{ 6, 12, 15, 21 }, got[0..4]);
    try t.expectEqual(@as(usize, 0), got[4]);
}

test "the sets hold what their range tables list" {
    for (0..0x10000) |cp| {
        var in_close = false;
        var in_open = false;
        for (close_ranges) |r| in_close = in_close or (cp >= r[0] and cp <= r[1]);
        for (open_ranges) |r| in_open = in_open or (cp >= r[0] and cp <= r[1]);
        try std.testing.expectEqual(in_close, closes(@intCast(cp)));
        try std.testing.expectEqual(in_open, opens(@intCast(cp)));
    }
}

test decodeAt {
    const s = "aé東𠀋";
    try std.testing.expectEqual(@as(u21, 'a'), decodeAt(s, 0));
    try std.testing.expectEqual(@as(u21, 0xe9), decodeAt(s, 1));
    try std.testing.expectEqual(@as(u21, 0x6771), decodeAt(s, 3));
    try std.testing.expectEqual(@as(u21, 0x2000b), decodeAt(s, 6));
    _ = decodeAt(s[0..7], 6); // cut short: some code point, no panic
}
