//! Tables: a grid of cells whose columns are as wide as their widest
//! text, up to `Options.max_column_width` (wider text wraps), aligned as
//! the delimiter row says, the header row shaded and bold, rows striped.
//! Too wide for the page, the widest columns wrap first, down to their
//! longest words (`table_layout.zig`, a browser's automatic layout); only
//! then is it wider than the page, and scrolls sideways (Shift and the
//! wheel, or its bar); the wheel alone scrolls the page over it.
//!
//! A table growing as a reply streams measures each cell once (its width
//! is kept with its rendered text), and its settled rows are kept in
//! groups by `ui.memo` (`view_chunks.zig`): a token costs its last row.
//! Past `Options.max_table_cells` cells, the rows left are summed up in a
//! last row whose Copy button copies the whole table's Markdown.
const std = @import("std");
const types = @import("../types.zig");
const table_layout = @import("table_layout.zig");
const text_mod = @import("../text.zig");
const memo_mod = @import("../memo.zig");
const widgets = @import("../widgets.zig");
const Context = @import("../context.zig").Context;
const view = @import("view.zig");
const chunks = @import("view_chunks.zig");

/// Rows per group kept by a memo.
const group_rows = 32;

fn cellStyle(v: *const view.V, header: bool, wrap: bool) types.TextStyle {
    var st = v.body();
    st.leading = 1.3;
    st.wrap = wrap;
    if (header) st.weight = .semibold;
    return st;
}

/// The width of a cell's text on one line, measured once.
fn natural(v: *view.V, cell: u32, header: bool) f32 {
    const r = v.rendered(cell);
    if (r.width >= 0) return r.width;
    const st = cellStyle(v, header, false);
    const w = if (text_mod.rich.styled(r.spans)) text_mod.rich.layout(v.c.text, r.text, st, r.spans, 0).width else v.c.text.width(r.text, st);
    r.width = @ceil(w);
    return r.width;
}

/// The width of a cell's longest word as it is drawn, measured once: in
/// its spans' fonts (code is mono, bold heavier), else a column narrower
/// than a code word lets it run over the next.
fn narrowest(v: *view.V, cell: u32, header: bool) f32 {
    const r = v.rendered(cell);
    if (r.fit >= 0) return r.fit;
    const st = cellStyle(v, header, false);
    const styled = text_mod.rich.styled(r.spans);
    var w: f32 = 0;
    var words = std.mem.tokenizeAny(u8, r.text, " \t\n");
    while (words.next()) |word| {
        const at = words.index - word.len;
        w = @max(w, if (styled) text_mod.rich.layout(v.c.text, word, st, r.spans, at).width else v.c.text.width(word, st));
    }
    r.fit = @ceil(w);
    return r.fit;
}

const Table = struct {
    v: *view.V,
    aligns: []const @import("document.zig").Align,
    columns: usize,
    /// Each column's width, and whether its text wraps at it.
    widths: [64]f32 = @splat(0),
    wraps: [64]bool = @splat(false),
    pad_x: f32,
    pad_y: f32,

    /// Rows `[from, to)` (block indices), the first the table's `row_i`th.
    fn rows(t: *const Table, from: u32, to: u32, row_i0: usize) void {
        const v = t.v;
        const c = v.c;
        const d = v.d;
        var r = from;
        var row_i = row_i0;
        while (r < to) : ({
            r = d.block(r).next;
            row_i += 1;
        }) {
            const header = d.block(r).header;
            if (row_i > 0) _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1 }, .background = v.pal.border }, .none, null);
            c.next_key_int = d.block(r).start;
            const bg = if (header) v.pal.header_bg else if (row_i % 2 == 0) v.pal.stripe_bg else null;
            _ = c.open(.{ .direction = .row, .background = bg }, null);
            var cells = d.children(r);
            var k: usize = 0;
            while (cells.next()) |cell| : (k += 1) {
                if (k >= t.columns) break;
                const wrap = t.wraps[k];
                const w = t.widths[k] + 2 * t.pad_x;
                const al: types.Align = switch (t.aligns[k]) {
                    .none, .left => .start,
                    .center => .center,
                    .right => .end,
                };
                _ = c.open(.{ .width = .{ .px = w }, .padding = .xy(t.pad_x, t.pad_y), .align_items = al }, null);
                const st = cellStyle(v, header, wrap);
                const rd = v.rendered(cell);
                const idx = @import("view_find.zig").leaf(v, cell, 0, rd.text, rd.spans, st, v.fg).idx;
                v.mapLeaf(idx, .{ .d = v.d, .i = cell, .kind = .cell, .r = rd });
                if (rd.links.len > 0) v.links(idx, rd, st);
                c.end();
            }
            c.end();
        }
    }
};

const Group = struct {
    t: *const Table,
    from: u32,
    to: u32,
    row_i: usize,

    fn run(g: Group, _: *Context) void {
        const saved = g.t.v.in_memo;
        g.t.v.in_memo = true;
        g.t.rows(g.from, g.to, g.row_i);
        g.t.v.in_memo = saved;
    }
};

pub fn block(v: *view.V, i: u32) void {
    const c = v.c;
    const d = v.d;
    const aligns = d.alignments(i);
    var t: Table = .{ .v = v, .aligns = aligns, .columns = @min(aligns.len, 64), .pad_x = v.em * 0.6, .pad_y = v.em * 0.35 };
    // The rows shown: as many as `max_table_cells` holds, at least one.
    const max_rows = @max(1, v.opts.max_table_cells / @max(1, @as(u32, @intCast(t.columns))));
    var natural_w: [64]f32 = @splat(0);
    var fit_w: [64]f32 = @splat(0);
    var shown: u32 = 0;
    var end = i + 1;
    var more: usize = 0;
    var rows_it = d.children(i);
    while (rows_it.next()) |r| {
        if (shown == max_rows) {
            more += 1;
            continue;
        }
        shown += 1;
        end = d.block(r).next;
        var cells = d.children(r);
        var k: usize = 0;
        while (cells.next()) |cell| : (k += 1) if (k < t.columns) {
            const header = d.block(r).header;
            natural_w[k] = @max(natural_w[k], natural(v, cell, header));
            fit_w[k] = @max(fit_w[k], narrowest(v, cell, header));
        };
    }
    // Cut short, the rows not shown are summed up under it.
    if (more > 0) _ = c.open(.{ .width = .fill, .gap = v.em * 0.4 }, null);
    defer if (more > 0) moreRows(v, i, more);
    // Fitted to the width its box had (the page's, the first time).
    const box_id = c.peekId(null);
    const avail = if (c.rects.get(box_id)) |rc| rc.w else blk: {
        c.animationFrame();
        break :blk if (c.rects.get(v.box)) |rc| rc.w else c.size.w;
    };
    const cols = t.columns;
    var widest_w: [64]f32 = natural_w;
    for (widest_w[0..cols]) |*w| w.* = @min(w.*, v.opts.max_column_width);
    table_layout.widths(widest_w[0..cols], fit_w[0..cols], avail - 2 - @as(f32, @floatFromInt(cols)) * 2 * t.pad_x, t.widths[0..cols]);
    var total: f32 = 0;
    for (t.widths[0..cols], natural_w[0..cols], 0..) |w, nat, k| {
        t.widths[k] = @ceil(w);
        // Against its text's own width, not the most a column takes: text
        // past that wraps too, or it would run over the next column.
        t.wraps[k] = t.widths[k] < nat;
        total += t.widths[k] + 2 * t.pad_x;
    }
    _ = c.open(.{ .direction = .row, .width = .fill, .scroll = true, .wheel_with_shift = true }, null);
    defer c.end();
    // As wide as its columns, never squeezed to the page's width.
    _ = c.open(.{ .width = .{ .px = total }, .border = v.pal.border, .radius = 6, .clip = true }, null);
    defer c.end();
    // Settled rows in groups kept by memos, unless a memo keeps the table.
    const keep = v.state != null and !v.in_memo;
    const lk = if (keep) memo_mod.hashOf(.{ chunks.look(v), t.widths, t.wraps }) else 0;
    var r = i + 1;
    var row_i: usize = 0;
    while (r < end) {
        var to = r;
        var n: usize = 0;
        while (to < end and n < group_rows) : (n += 1) to = d.block(to).next;
        if (keep and n == group_rows and chunks.settled(d, r, to)) {
            c.keyed(.{ d.block(r).start, @as(u32, 0x726f) });
            memo_mod.memo(c, .{ .width = .fill }, .{ lk, r, to, d.block(r).start, row_i }, Group{ .t = &t, .from = r, .to = to, .row_i = row_i }, Group.run);
        } else t.rows(r, to, row_i);
        r = to;
        row_i += n;
    }
}

/// Under a table cut short: how many rows are not shown, and Copy, for
/// its whole Markdown. Ends the box holding the table.
fn moreRows(v: *view.V, i: u32, more: usize) void {
    const c = v.c;
    defer c.end();
    _ = c.open(.{ .direction = .row, .width = .fill, .gap = 8, .align_items = .center }, null);
    defer c.end();
    _ = c.leaf(.{}, .{ .text = .{ .str = c.print("… {d} more {s}", .{ more, if (more == 1) "row" else "rows" }), .style = cellStyle(v, false, false), .color = v.pal.muted } }, null);
    const b = v.d.block(i);
    if (!(b.open and v.opts.streaming) and widgets.button(c, "Copy", .{ .variant = .ghost, .size = v.em * 0.8 }).clicked) {
        const s = @import("std").mem.trimEnd(u8, v.d.source()[b.start..b.end], "\r\n");
        c.clipboard.write(c.clipboard.ctx, s);
        v.result.copied = s;
    }
}
