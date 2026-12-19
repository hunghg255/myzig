//! Where parsing restarts as text is appended. After each complete line
//! the block parser records the latest line parsing can start from again
//! with what it made before that line kept:
//!
//! - nothing open but the root: the next line;
//! - a table open at the top level: the line after its last complete
//!   row, the table kept open with its header and delimiter;
//! - a fenced code block open at the top level: the line after its last
//!   complete line, the block kept open;
//! - a list open at the top level, its last item not its first: that
//!   item's first line, the list and the items before it kept;
//! - else the first line of the top-level block open.
//!
//! A growing table, code block or list then parses its last row, line or
//! item again, not all of it. Only blocks closed before the restart are
//! kept as they were: a closed block never changes (lazy lines continue
//! only open paragraphs; a setext underline or a delimiter row changes
//! only the paragraph open above it). The blocks kept open are opened
//! again, and the list's tightness is worked out again when it closes.
const std = @import("std");
const doc = @import("document.zig");
const Document = doc.Document;
const none = doc.none;

pub const Restart = struct {
    /// The offset of the line parsing restarts at.
    off: u32 = 0,
    /// The index of the first block parsed from there.
    at: u32 = 1,
    /// The deepest block kept open there: the root, or a top-level
    /// table, fenced code block or list.
    keep: u32 = 0,
    /// The end of the line before it: where the blocks that line closes end.
    prev_end: u32 = 0,
    /// The lengths of `segs`, `strings` and `aligns` there.
    segs: u32 = 0,
    strings: u32 = 0,
    aligns: u32 = 0,
};

/// Records where parsing restarts, after a complete line ending at
/// `line_end`, the next line starting at `next`.
pub fn record(d: *Document, next: u32, line_end: u32) void {
    const bl = d.blocks.items;
    var r: Restart = .{
        .off = next,
        .at = @intCast(bl.len),
        .prev_end = line_end,
        .segs = @intCast(d.segs.items.len),
        .strings = @intCast(d.strings.items.len),
        .aligns = @intCast(d.aligns.items.len),
    };
    const top = bl[0].p.last_child;
    if (top != none and bl[top].p.open) {
        const t = bl[top];
        switch (t.kind) {
            .table => r.keep = top,
            .code_block => if (t.fenced) {
                r.keep = top;
            } else {
                r = startOf(d, top, 0);
            },
            .list => {
                const it = t.p.last_child;
                r = if (it != none and it > top + 1 and bl[it].p.open) startOf(d, it, top) else startOf(d, top, 0);
            },
            else => r = startOf(d, top, 0),
        }
    }
    d.rs = r;
}

/// Restarting at block `i`'s first line, `keep` kept open.
fn startOf(d: *const Document, i: u32, keep: u32) Restart {
    const b = d.blocks.items[i];
    const off = b.p.first_line;
    return .{
        .off = off,
        .at = i,
        .keep = keep,
        .prev_end = if (keep == 0) off else lineEndBefore(d.src.items, off),
        .segs = b.p.seg_mark,
        .strings = b.p.str_mark,
        .aligns = b.p.align_mark,
    };
}

/// The end of the line before the one starting at `off`.
fn lineEndBefore(s: []const u8, off: u32) u32 {
    var e = off;
    if (e > 0 and s[e - 1] == '\n') e -= 1;
    if (e > 0 and s[e - 1] == '\r') e -= 1;
    return e;
}

/// Drops what was parsed from the restart on (keeping the caches of
/// blocks dropped to hand back, and dropping definitions from there),
/// and opens again the blocks kept open.
pub fn truncate(d: *Document) void {
    const r = d.rs;
    if (r.at < d.blocks.items.len) {
        for (d.blocks.items[r.at..]) |*x| if (x.cache) |cache| {
            d.keepOld(cache);
            x.cache = null;
        };
        d.blocks.shrinkRetainingCapacity(r.at);
    }
    d.segs.shrinkRetainingCapacity(r.segs);
    d.strings.shrinkRetainingCapacity(r.strings);
    d.aligns.shrinkRetainingCapacity(r.aligns);
    d.dropDefsFrom(r.off);
    var x = r.keep;
    while (true) {
        const b = &d.blocks.items[x];
        b.p.open = true;
        b.open = false;
        b.p.last_child = lastChildBefore(d, x, r.at);
        switch (b.kind) {
            .list => b.tight = true,
            .code_block => {
                // Its content grows: a view takes over what it made of it.
                b.seg_b = r.segs;
                if (b.cache) |cache| d.keepOld(cache);
                b.cache = null;
            },
            else => {},
        }
        if (x == 0) break;
        x = b.parent;
    }
    d.blocks.items[0].next = @intCast(d.blocks.items.len);
    d.tail = none;
}

/// The last child of block `x` among the blocks before `at`.
fn lastChildBefore(d: *const Document, x: u32, at: u32) u32 {
    if (at == 0) return none;
    var j = at - 1;
    while (j > x) {
        const pj = d.blocks.items[j].parent;
        if (pj == x) return j;
        j = pj;
    }
    return none;
}
