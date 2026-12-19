//! Settled blocks kept by `ui.memo`, in chunks: a block closed before
//! the document's restart point (`restart.zig`) is never parsed again, so
//! what a view builds of it stays the same while the look does. The
//! top-level blocks go in chunks of `chunk_blocks`; a chunk whose blocks
//! have all settled is a memo, its boxes kept from frame to frame, and
//! only the blocks still being written are built each frame. (A table's
//! rows go the same way, in `view_table.zig`.)
//!
//! A memo runs again when its deps change (the look, the width, a link
//! definition coming or going, the text replaced) and when the pointer is
//! over one of its links or buttons, or presses it: links, hover and Copy
//! answer as they do in blocks built each frame. A chunk whose image the
//! app has not read yet runs every frame until it has.
const std = @import("std");
const memo_mod = @import("../memo.zig");
const Context = @import("../context.zig").Context;
const view = @import("view.zig");
const doc = @import("document.zig");

/// Top-level blocks per chunk (Rune keeps as many per chunk).
pub const chunk_blocks = 32;

/// What a chunk's (or a group of table rows') memo depends on besides
/// its blocks: the look, the width and the document's version.
pub fn look(v: *const view.V) u64 {
    const o = v.opts;
    return memo_mod.hashOf(.{
        v.key,             v.c.theme.accent_text, v.c.theme.text,   o.leading,
        o.selectable,      o.wrap_code,           o.syntax,         o.max_column_width,
        o.max_table_cells, o.highlighter != null, o.images != null, v.c.size.w,
        v.d.refs_rev,      v.d.generation,
    });
}

/// Whether blocks `[from, to)` are settled: closed, before the restart
/// point, and not the end being healed.
pub fn settled(d: *const doc.Document, from: u32, to: u32) bool {
    if (to > d.rs.at) return false;
    if (d.tail != doc.none and d.tail >= from and d.tail < to) return false;
    var i = from;
    while (i < to) : (i = d.block(i).next) if (d.block(i).open) return false;
    return true;
}

const Chunk = struct {
    v: *view.V,
    from: u32,
    to: u32,
    n: u32,

    fn run(ch: Chunk, _: *Context) void {
        const v = ch.v;
        const saved = v.in_memo;
        v.in_memo = true;
        v.images_pending = false;
        var i = ch.from;
        while (i < ch.to) : (i = v.d.block(i).next) v.block(i);
        v.in_memo = saved;
        v.state.?.setVolatile(ch.n, v.images_pending);
    }
};

/// The root's children: chunks of settled blocks kept, the rest built.
pub fn blocks(v: *view.V) void {
    const d = v.d;
    const st = v.state orelse return v.children(0);
    const lk = look(v);
    var it = d.children(0);
    var n: u32 = 0;
    var first: ?u32 = it.next();
    while (first) |a| : (n += 1) {
        // The chunk: up to `chunk_blocks` top-level blocks from `a`.
        var b = a;
        var last = a;
        var count: u32 = 0;
        var next: ?u32 = a;
        while (next) |x| : (count += 1) {
            if (count == chunk_blocks) break;
            last = x;
            b = d.block(x).next;
            next = it.next();
        }
        first = next;
        if (count == chunk_blocks and settled(d, a, b)) {
            const c = v.c;
            c.keyed(.{ d.block(a).start, @as(u32, 0x6d6b) });
            const ch: Chunk = .{ .v = v, .from = a, .to = b, .n = n };
            const vol: u64 = if (st.isVolatile(n)) c.frame else 0;
            memo_mod.memo(c, .{ .width = .fill, .gap = v.opts.size * 0.8 }, .{ lk, a, b, d.block(a).start, d.block(last).end, vol }, ch, Chunk.run);
        } else {
            var i = a;
            while (i < b) : (i = d.block(i).next) v.block(i);
        }
    }
}
