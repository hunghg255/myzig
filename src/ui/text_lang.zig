//! The language text is in, as fonts are chosen for it: Chinese, Japanese
//! and Korean share many code points whose glyphs differ (骨, 直, 誤 are
//! drawn otherwise in Japan and in China), so the face that draws them
//! is the language's. A theme names the language (`Theme.language`, a
//! BCP 47 tag such as "ja", "zh-Hant", "ko-KR"); without one it is the
//! user's locale's (`LC_ALL`, `LC_CTYPE`, `LANG` on Linux; the user's
//! default locale on Windows; the preferred languages on macOS).
const std = @import("std");
const builtin = @import("builtin");

/// Which forms of Han characters a language takes.
pub const Cjk = enum { none, ja, zh_hans, zh_hant, ko };

/// The CJK forms of a BCP 47 tag or a POSIX locale ("ja_JP.UTF-8",
/// "zh-TW", "zh-Hant-HK", "zh_CN", "ko").
pub fn cjkOf(tag: []const u8) Cjk {
    var it = std.mem.tokenizeAny(u8, tag, "-_.@");
    const lang = it.next() orelse return .none;
    if (std.ascii.eqlIgnoreCase(lang, "ja")) return .ja;
    if (std.ascii.eqlIgnoreCase(lang, "ko")) return .ko;
    if (!std.ascii.eqlIgnoreCase(lang, "zh") and !std.ascii.eqlIgnoreCase(lang, "yue")) return .none;
    // The script, where the tag names it, else the region's.
    var script: ?Cjk = null;
    var hant = std.ascii.eqlIgnoreCase(lang, "yue");
    while (it.next()) |sub| {
        const eq = std.ascii.eqlIgnoreCase;
        if (eq(sub, "hant")) script = .zh_hant;
        if (eq(sub, "hans")) script = .zh_hans;
        if (eq(sub, "tw") or eq(sub, "hk") or eq(sub, "mo")) hant = true;
    }
    return script orelse if (hant) .zh_hant else .zh_hans;
}

extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;

/// The user's locale's language as POSIX names it ("ja_JP.UTF-8"), on
/// systems where the environment says; null elsewhere, or for "C".
pub fn fromEnv() ?[]const u8 {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi or builtin.os.tag == .freestanding) return null;
    if (!builtin.link_libc) return null;
    for ([_][*:0]const u8{ "LC_ALL", "LC_CTYPE", "LANG" }) |name| {
        const v = std.mem.span(getenv(name) orelse continue);
        if (v.len == 0) continue;
        if (std.mem.eql(u8, v, "C") or std.mem.startsWith(u8, v, "C.") or std.mem.eql(u8, v, "POSIX")) return null;
        return v;
    }
    return null;
}

/// fontconfig's name of a language ("ja", "zh-cn", "zh-tw", "ko", or the
/// tag's first part, lowercase), NUL-terminated in `buf`; null for none.
pub fn fcLang(tag: ?[]const u8, buf: *[16]u8) ?[:0]const u8 {
    const t = tag orelse return null;
    const name: []const u8 = switch (cjkOf(t)) {
        .ja => "ja",
        .ko => "ko",
        .zh_hans => "zh-cn",
        .zh_hant => if (std.ascii.findIgnoreCase(t, "hk") != null) "zh-hk" else "zh-tw",
        .none => blk: {
            var it = std.mem.tokenizeAny(u8, t, "-_.@");
            const first = it.next() orelse return null;
            if (first.len > 3 or first.len < 2) return null;
            break :blk first;
        },
    };
    for (name, 0..) |ch, i| buf[i] = std.ascii.toLower(ch);
    buf[name.len] = 0;
    return buf[0..name.len :0];
}

test cjkOf {
    const t = std.testing;
    try t.expectEqual(Cjk.ja, cjkOf("ja_JP.UTF-8"));
    try t.expectEqual(Cjk.ja, cjkOf("ja"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh-CN"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh"));
    try t.expectEqual(Cjk.zh_hant, cjkOf("zh_TW.UTF-8"));
    try t.expectEqual(Cjk.zh_hant, cjkOf("zh-Hant-CN"));
    try t.expectEqual(Cjk.zh_hans, cjkOf("zh-Hans-HK"));
    try t.expectEqual(Cjk.ko, cjkOf("ko-KR"));
    try t.expectEqual(Cjk.none, cjkOf("vi_VN"));
    try t.expectEqual(Cjk.none, cjkOf(""));
}

test fcLang {
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("ja", fcLang("ja_JP.UTF-8", &buf).?);
    try std.testing.expectEqualStrings("zh-tw", fcLang("zh-Hant", &buf).?);
    try std.testing.expectEqualStrings("zh-hk", fcLang("zh_HK", &buf).?);
    try std.testing.expectEqualStrings("zh-cn", fcLang("zh", &buf).?);
    try std.testing.expectEqualStrings("vi", fcLang("vi-VN", &buf).?);
    try std.testing.expect(fcLang("english", &buf) == null);
    try std.testing.expect(fcLang(null, &buf) == null);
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
