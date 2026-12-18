//! Link labels as definitions and references match them.
const std = @import("std");
const utf8 = @import("../utf8.zig");

/// A label as definitions match it: case folded (ASCII, Latin, Greek and
/// Cyrillic), runs of whitespace one space, trimmed. Null if it is too
/// long for `buf`.
pub fn normalizeLabel(label: []const u8, buf: []u8) ?[]const u8 {
    var n: usize = 0;
    var space = false;
    const t = std.mem.trim(u8, label, &std.ascii.whitespace);
    var i: usize = 0;
    while (i < t.len) {
        const c = t[i];
        if (std.ascii.isWhitespace(c)) {
            space = true;
            i += 1;
            continue;
        }
        if (n + 8 >= buf.len) return null;
        if (space) {
            buf[n] = ' ';
            n += 1;
            space = false;
        }
        if (c < 0x80) {
            buf[n] = std.ascii.toLower(c);
            n += 1;
            i += 1;
            continue;
        }
        const len = @min(t.len - i, std.unicode.utf8ByteSequenceLength(c) catch 1);
        const cp = utf8.decode(t[i .. i + len]) catch {
            buf[n] = c;
            n += 1;
            i += 1;
            continue;
        };
        i += len;
        if (cp == 0xdf or cp == 0x1e9e) {
            @memcpy(buf[n .. n + 2], "ss");
            n += 2;
            continue;
        }
        const f: u21 = switch (cp) {
            0xc0...0xd6, 0xd8...0xde, 0x391...0x3a1, 0x3a3...0x3a9, 0x410...0x42f => cp + 0x20,
            0x400...0x40f => cp + 0x50,
            0x100...0x17f => if (cp % 2 == 0) cp + 1 else cp,
            else => cp,
        };
        n += std.unicode.utf8Encode(f, buf[n .. n + 4]) catch 0;
    }
    return buf[0..n];
}
