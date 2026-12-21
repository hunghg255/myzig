//! A selection back to the Markdown it shows: each text box a view draws
//! notes how its bytes map to the source (`Selection.sources`), and Copy,
//! with `copy_markdown`, or `ui.selectionSource` take the source between
//! the selection's ends rather than the text drawn.
//!
//! Inside a paragraph an end maps through the inline it falls in: text
//! byte for byte, a code span or math inside its markers. Emphasis, a link
//! or an image wholly selected brings its markers (`**`, `[`…`)`). An end
//! at the start of a block takes the line from its start (a heading's `#`,
//! an item's `-`, a quote's `>`); one at its end, the rest of the block (a
//! fence's closing line).
const std = @import("std");
const doc = @import("document.zig");
const render = @import("render.zig");
const alerts = @import("alerts.zig");

/// How a box's bytes map: `inline_text` a paragraph's (`r`), `code` a
/// code or HTML block's line from content byte `base`, `cell` a table
/// cell's (no line around it), `marker` a list item's bullet or number.
pub const Kind = enum { inline_text, code, cell, marker };

pub const Leaf = struct {
    d: *const doc.Document,
    i: u32,
    kind: Kind,
    r: ?*const render.Rendered = null,
    base: u32 = 0,
    len: u32 = 0,
};

/// Byte `at` of the box (`end`: as a selection's end) in the source.
/// `other`: the selection's other end, when it is in the same box.
pub fn map(ctx: *const anyopaque, at: usize, end: bool, other: ?usize) usize {
    const l: *const Leaf = @ptrCast(@alignCast(ctx));
    const d = l.d;
    const b = d.blocks.items[l.i];
    const src = d.src.items;
    const s: usize = switch (l.kind) {
        .marker => if (end) itemContent(d, l.i) else doc.lineStart(src, b.start),
        .inline_text, .cell => blk: {
            const r = l.r orelse break :blk b.start;
            if (l.kind == .inline_text and at == 0 and !end) break :blk doc.lineStart(src, b.start);
            if (l.kind == .inline_text and at >= r.text.len and end) break :blk b.end;
            break :blk sourceAt(d, l.i, contentAt(r, at, end, other));
        },
        .code => blk: {
            const content_len = d.blocks.items[l.i].cache.?.content.len;
            if (at == 0 and !end) break :blk doc.lineStart(src, if (l.base == 0) b.start else sourceAt(d, l.i, l.base));
            if (at >= l.len and end and l.base + l.len >= content_len) break :blk b.end;
            break :blk sourceAt(d, l.i, l.base + @as(u32, @intCast(@min(at, l.len))));
        },
    };
    return @min(s, src.len);
}

/// Where an item's content starts: its first block's line, after the
/// marker; the item's end when it has none.
fn itemContent(d: *const doc.Document, item: u32) usize {
    var it = d.children(item);
    if (it.next()) |first| return d.blocks.items[first].start;
    return d.blocks.items[item].end;
}

/// Byte `at` of rendered text `r` in its block's content.
pub fn contentAt(r: *const render.Rendered, at: usize, end: bool, other: ?usize) u32 {
    // The leaf it falls in: [ra, rb) holding it, or ending at it for an end.
    var best: ?render.Piece = null;
    for (r.src) |p| if (p.leaf) {
        const inside = if (end) p.ra < at and at <= p.rb else p.ra <= at and at < p.rb;
        if (inside) {
            best = p;
            break;
        }
        // Past every leaf: the last one.
        if (p.rb <= at) best = p;
    };
    const p = best orelse return 0;
    // Its markers come only with all of it.
    const whole = if (end) (other orelse 0) <= p.ra else (other orelse std.math.maxInt(usize)) >= p.rb;
    var out = within(p, at - @min(at, p.ra), whole);
    // Emphasis, links and images the selection wholly takes: with markers.
    for (r.src) |w| if (!w.leaf) {
        const lo = if (end) other orelse 0 else at;
        const hi = if (end) at else other orelse std.math.maxInt(usize);
        if (lo <= w.ra and w.rb <= hi and w.rb > w.ra) out = if (end) @max(out, w.sb) else @min(out, w.sa);
    };
    return out;
}

/// Byte `k` of leaf `p`'s text in the content: inside its markers byte
/// for byte, or in proportion where the text is not the source's (an
/// escape, an entity, TeX); its first or last byte with its markers when
/// the selection takes all of it (`whole`).
fn within(p: render.Piece, k: usize, whole: bool) u32 {
    const len = p.rb - p.ra;
    const a = @min(p.sa + p.pad, p.sb);
    const b = @max(a, p.sb -| p.pad);
    if (k == 0) return if (whole) p.sa else a;
    if (k >= len) return if (whole) p.sb else b;
    const inner = b - a;
    if (inner == len) return a + @as(u32, @intCast(k));
    return a + @as(u32, @intCast(k * inner / len));
}

/// Byte `off` of leaf block `i`'s content (`Document.contentInto`) in the
/// source.
pub fn sourceAt(d: *const doc.Document, i: u32, off: u32) u32 {
    const b = d.blocks.items[i];
    const from = b.seg_a + @intFromBool(alerts.marked(d, i));
    var at: u32 = 0;
    var last: u32 = b.start;
    for (d.segs.items[from..b.seg_b], 0..) |sg, k| {
        if (k > 0 and !sg.cell) {
            if (off == at) return last;
            at += 1;
        }
        if (off < at + sg.pad) return sg.start;
        at += sg.pad;
        const s = d.src.items[sg.start..sg.end];
        var j: usize = 0;
        while (j < s.len) : (j += 1) {
            if (off == at) return sg.start + @as(u32, @intCast(j));
            // A cell's \| is one byte of content.
            if (sg.cell and s[j] == '\\' and j + 1 < s.len and s[j + 1] == '|') j += 1;
            at += 1;
        }
        last = sg.end;
    }
    return last;
}
