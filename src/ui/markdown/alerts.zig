//! GitHub's alerts: a block quote whose first line is `[!NOTE]`, `[!TIP]`,
//! `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` (any case, alone on the
//! line) is an alert of that kind. The line is its title, not its text:
//! the quote's first paragraph starts after it.
//!
//!     > [!WARNING]
//!     > Back up first.
//!
//! Told from the blocks as they are, so a quote being written becomes an
//! alert as soon as its marker line is complete.
const std = @import("std");
const doc = @import("document.zig");

pub const Alert = enum(u8) {
    note,
    tip,
    important,
    warning,
    caution,

    /// The title GitHub shows.
    pub fn title(a: Alert) []const u8 {
        return switch (a) {
            .note => "Note",
            .tip => "Tip",
            .important => "Important",
            .warning => "Warning",
            .caution => "Caution",
        };
    }
};

/// The kind `line` marks, if it is a marker alone.
pub fn marker(line: []const u8) ?Alert {
    const s = std.mem.trim(u8, line, " \t\r");
    if (s.len < 4 or !std.mem.startsWith(u8, s, "[!") or s[s.len - 1] != ']') return null;
    const word = s[2 .. s.len - 1];
    inline for (@typeInfo(Alert).@"enum".field_names) |name| {
        if (std.ascii.eqlIgnoreCase(word, name)) return @field(Alert, name);
    }
    return null;
}

/// Whether paragraph `i` starts with an alert's marker line: the first
/// block of a block quote.
pub fn marked(d: *const doc.Document, i: u32) bool {
    if (!d.ext.alerts) return false;
    const b = d.blocks.items[i];
    if (b.kind != .paragraph or b.parent == doc.none or b.parent + 1 != i) return false;
    if (d.blocks.items[b.parent].kind != .quote or b.seg_b == b.seg_a) return false;
    const sg = d.segs.items[b.seg_a];
    return marker(d.src.items[sg.start..sg.end]) != null;
}

/// The alert block quote `i` is, if it is one.
pub fn of(d: *const doc.Document, i: u32) ?Alert {
    if (i + 1 >= d.blocks.items.len or !marked(d, i + 1)) return null;
    const sg = d.segs.items[d.blocks.items[i + 1].seg_a];
    return marker(d.src.items[sg.start..sg.end]);
}

test "markers" {
    const t = std.testing;
    try t.expectEqual(Alert.note, marker("[!NOTE]").?);
    try t.expectEqual(Alert.warning, marker("  [!warning] \r").?);
    try t.expectEqual(Alert.caution, marker("[!Caution]").?);
    try t.expect(marker("[!NOTE] text") == null);
    try t.expect(marker("[!DANGER]") == null);
    try t.expect(marker("[NOTE]") == null);
    try t.expect(marker("[!]") == null);
}
