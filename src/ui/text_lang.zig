//! The language text is in, as fonts are chosen for it: Chinese, Japanese
//! and Korean share many code points whose glyphs differ (骨, 直, 誤 are
//! drawn otherwise in Japan and in China), so the face that draws them
//! is the language's. An app names the language (`Context.setLanguage`,
//! a BCP 47 tag such as "ja", "zh-Hant", "ko-KR"), and only an app that
//! does links what applies it; without one it is the
//! user's locale's, as each system finds it (fontconfig's from `LC_ALL`,
//! `LC_CTYPE`, `LANG`; the user's default locale on Windows; the preferred
//! languages on macOS; myzig's own reader reads the same variables when it
//! first looks for a CJK font).
const std = @import("std");

/// Which forms of Han characters a language takes.
pub const Cjk = enum { none, ja, zh_hans, zh_hant, ko };

/// The CJK forms of a BCP 47 tag or a POSIX locale ("ja_JP.UTF-8",
/// "zh-TW", "zh-Hant-HK", "zh_CN", "ko"): the script where the tag names
/// one, else the region's.
pub fn cjkOf(tag: []const u8) Cjk {
    if (tag.len < 2 or (tag.len > 2 and (tag[2] | 0x20) -% 'a' < 26)) return .none;
    switch (pair(tag, 0)) {
        pair("ja", 0) => return .ja,
        pair("ko", 0) => return .ko,
        pair("zh", 0) => {},
        else => return .none,
    }
    var hant = false;
    for (tag[2..], 2..) |ch, i| {
        if ((ch != '-' and ch != '_') or i + 2 >= tag.len) continue;
        switch (pair(tag, i + 1)) {
            pair("ha", 0) => if (i + 4 < tag.len and (tag[i + 3] | 0x20) == 'n')
                return if ((tag[i + 4] | 0x20) == 't') .zh_hant else .zh_hans,
            pair("tw", 0), pair("hk", 0), pair("mo", 0) => hant = true,
            else => {},
        }
    }
    return if (hant) .zh_hant else .zh_hans;
}

/// Two letters at `i`, lowercased, as one number.
fn pair(s: []const u8, i: usize) u16 {
    return @as(u16, s[i] | 0x20) << 8 | (s[i + 1] | 0x20);
}

/// The language a character's own script belongs to, whatever the text's:
/// kana Japanese, hangul Korean, bopomofo Chinese (traditional); none for
/// Han and the rest.
pub fn scriptLang(cp: u21) Cjk {
    return switch (cp) {
        0x3040...0x30ff, 0x31f0...0x31ff => .ja,
        0x1100...0x11ff, 0x3130...0x318f, 0xac00...0xd7af => .ko,
        0x3100...0x312f => .zh_hant,
        else => .none,
    };
}

/// fontconfig's name of a CJK language.
pub fn fcName(c: Cjk) ?[:0]const u8 {
    const names = [_]?[:0]const u8{ null, "ja", "zh-cn", "zh-tw", "ko" };
    return names[@backingInt(c)];
}

test scriptLang {
    try std.testing.expectEqual(Cjk.ja, scriptLang(0x3072));
    try std.testing.expectEqual(Cjk.ko, scriptLang(0xd55c));
    try std.testing.expectEqual(Cjk.none, scriptLang(0x65e5));
    try std.testing.expectEqualStrings("zh-tw", fcName(.zh_hant).?);
}

test cjkOf {
    const t = std.testing;
    try t.expectEqual(Cjk.ja, cjkOf("ja_JP.UTF-8"));
    try t.expectEqual(Cjk.ja, cjkOf("ja"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh-CN"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh"));
    try t.expectEqual(Cjk.zh_hant, cjkOf("zh_TW.UTF-8"));
    try t.expectEqual(Cjk.zh_hant, cjkOf("zh-Hant-CN"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("ZH-hans-TW"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh-Hans-HK"));
    try t.expectEqual(Cjk.ko, cjkOf("ko-KR"));
    try t.expectEqual(Cjk.none, cjkOf("vi_VN"));
    try t.expectEqual(Cjk.none, cjkOf(""));
    try t.expectEqual(Cjk.none, cjkOf("jav"));
    try t.expectEqual(Cjk.zh_hant, cjkOf("zh_HK"));
}

/// The language a text system was last given.
pub const State = struct {
    tag: ?[]const u8 = null,
    set: bool = false,

    /// Records `tag`; true if it differs from the last one.
    pub fn update(st: *State, tag: ?[]const u8) bool {
        if (st.set) {
            if (tag == null and st.tag == null) return false;
            if (tag != null and st.tag != null and std.mem.eql(u8, tag.?, st.tag.?)) return false;
        }
        st.set = true;
        st.tag = tag;
        return true;
    }
};

test State {
    var st: State = .{};
    try std.testing.expect(st.update(null));
    try std.testing.expect(!st.update(null));
    try std.testing.expect(st.update("ja"));
    try std.testing.expect(!st.update("ja"));
    try std.testing.expect(st.update("ko"));
}
