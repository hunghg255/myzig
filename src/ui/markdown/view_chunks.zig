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
const estimate = @import("view_estimate.zig");

/// Top-level blocks per chunk (Rune keeps as many per chunk).
pub const chunk_blocks = 32;

/// What a chunk's (or a group of table rows') memo depends on besides
/// its blocks: the look, the width and the document's version.
pub fn look(v: *const view.V) u64 {
    const o = v.opts;
    // Finding marks text: its query and current match.
    const find = if (v.find) |f| memo_mod.hashOf(.{ f.query, f.current, f.total }) else 0;
    return memo_mod.hashOf(.{
        v.key,             v.c.theme.accent_text, v.c.theme.text,   o.leading,
        o.selectable,      o.wrap_code,           o.syntax,         o.max_column_width,
        o.max_table_cells, o.highlighter != null, o.images != null, v.c.size.w,
        v.d.refs_rev,      v.d.generation,        find,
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

/// The root's children: chunks of settled blocks kept, the rest built,
/// and those well out of the window not built (`Options.virtualize`).
pub fn blocks(v: *view.V) void {
    const d = v.d;
    const st = v.state orelse return v.children(0);
    const c = v.c;
    const lk = look(v);
    var win = Window.of(v, st);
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
            if (win) |*w| if (w.skip(v, st, n, a, b, last)) continue;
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

/// The part of the window chunks are built in: the window, and a window's
/// height above and below it, so a scroll of less than that finds them
/// built. Chunks are placed where they were last frame (as a memo, or as
/// the box standing in for it: ids of their own, as a memo's id is its
/// kept boxes'), or after the one before.
const Window = struct {
    top: f32,
    bottom: f32,
    /// The bottom of the chunk before, last frame, as the next is placed.
    y: f32,
    width: f32,

    /// Null when every chunk is to be built: no state, too short to bother,
    /// a selection that may run through any of them, a screen reader.
    fn of(v: *view.V, st: *view.Markdown) ?Window {
        const c = v.c;
        if (!v.opts.virtualize or c.access.enabled) return null;
        if (c.selection.anchor != null and c.selection.focus != null) return null;
        // Two chunks or fewer: all of it is cheap.
        if (v.d.len() < 3 * chunk_blocks) return null;
        const box = c.rects.get(v.box);
        const h = c.size.h;
        // Not laid out yet: placed at the window's top, then again next frame.
        const y0 = if (box) |r| r.y else 0;
        if (box == null or y0 != st.last_y) c.animationFrame();
        st.last_y = y0;
        return .{ .top = -h, .bottom = 2 * h, .y = y0, .width = if (box) |r| r.w else c.size.w };
    }

    /// Whether chunk `n` (blocks `[a, b)`, `last` the last) stays out:
    /// then a box of its height is there instead.
    fn skip(w: *Window, v: *view.V, st: *view.Markdown, n: u32, a: u32, b: u32, last: u32) bool {
        const c = v.c;
        const gpa = v.gpa();
        if (n >= st.seen.items.len) st.seen.appendNTimes(gpa, .{}, n + 1 - st.seen.items.len) catch return false;
        const seen = &st.seen.items[n];
        const start = v.d.block(a).start;
        const text = memo_mod.hashOf(.{ v.d.generation, start, v.d.block(last).end });
        if (seen.of != text) seen.* = .{ .of = text };
        c.keyed(.{ start, @as(u32, 0x6d6b) });
        const shown = c.rects.get(c.peekId(null));
        c.keyed(.{ start, @as(u32, 0x7370) });
        const stood = c.rects.get(c.peekId(null));
        // Its height as it showed, at this width; else reckoned.
        if (shown) |r| if (r.w == w.width and !seen.stood) {
            seen.h = r.h;
            seen.w = r.w;
        };
        const prev = if (seen.stood) stood orelse shown else shown orelse stood;
        if (seen.guess_w != w.width) {
            seen.guess = estimate.chunk(v, a, b, w.width);
            seen.guess_w = w.width;
        }
        const h = if (seen.w == w.width and seen.h > 0) seen.h else seen.guess;
        const top = if (prev) |r| r.y else w.y;
        w.y = top + h + v.opts.size * 0.8;
        // The current match's chunk is built wherever it is.
        const finding = if (v.find) |f| f.total > 0 and f.block >= a and f.block < b else false;
        if (finding or (top + h >= w.top and top <= w.bottom)) {
            seen.stood = false;
            c.next_key_int = null;
            return false;
        }
        seen.stood = true;
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = h } }, .none, null);
        return true;
    }
};
