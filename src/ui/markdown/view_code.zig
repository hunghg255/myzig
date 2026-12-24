//! Code blocks: the language and a Copy button above the code, in the
//! monospaced font, highlighted. Each line is a box of its own, keyed by
//! its number, highlighted from the state the line before left: a block
//! growing as a reply streams in highlights and lays out only its last
//! line again, the lines before keeping what was made of them (taken over
//! from the block before it was parsed again).
const std = @import("std");
const types = @import("../types.zig");
const widgets = @import("../widgets.zig");
const hl = @import("highlight.zig");
const view = @import("view.zig");
const Span = types.Span;

/// Lines longer than this (minified code, a data dump) show plain: as a
/// line streams in it is highlighted again whole each token, and a long
/// one would cost more each time. The state goes on as it was.
pub const max_highlight_line = 4096;

const Line = struct {
    a: u32,
    b: u32,
    /// Its spans in `CodeView.spans`, offsets from `a`.
    sa: u32,
    sb: u32,
    /// The highlighter's state before it.
    state: hl.State,
};

const CodeView = struct {
    lines: std.ArrayList(Line) = .empty,
    spans: std.ArrayList(Span) = .empty,
    key: u64,
    /// Lines [0, colored) are highlighted, their spans in order; the
    /// others show plain until they are.
    colored: usize = 0,
    /// The highlighter's state after line `colored - 1`.
    carry: hl.State = .none,

    fn deinit(cv: *CodeView, gpa: std.mem.Allocator) void {
        cv.lines.deinit(gpa);
        cv.spans.deinit(gpa);
    }
};

fn freeCode(gpa: std.mem.Allocator, p: *anyopaque) void {
    const cv: *CodeView = @ptrCast(@alignCast(p));
    cv.deinit(gpa);
    gpa.destroy(cv);
}

/// The lines of `content` from line `from` on, found; those highlighted
/// before `from` stay, the rest are highlighted by `color`.
fn build(v: *view.V, cv: *CodeView, content: []const u8, from: usize) void {
    const gpa = v.gpa();
    var at: usize = 0;
    if (from < cv.lines.items.len) {
        const ln = cv.lines.items[from];
        at = ln.a;
        if (from < cv.colored) {
            cv.colored = from;
            cv.carry = ln.state;
            cv.spans.shrinkRetainingCapacity(ln.sa);
        }
        cv.lines.shrinkRetainingCapacity(from);
    } else {
        cv.lines.clearRetainingCapacity();
        cv.spans.clearRetainingCapacity();
        cv.colored = 0;
        cv.carry = .none;
    }
    while (true) {
        const e = std.mem.indexOfScalarPos(u8, content, at, '\n') orelse content.len;
        cv.lines.append(gpa, .{ .a = @intCast(at), .b = @intCast(e), .sa = 0, .sb = 0, .state = .none }) catch @panic("OOM");
        if (e >= content.len) break;
        at = e + 1;
    }
}

/// Lines highlighted a frame, all the window's code blocks together: a
/// reply holding thousands of lines of code shows at once, plain, and its
/// colors come over the next frames, as an editor's do.
pub const lines_per_frame = 1000;

var budget: struct { ctx: ?*const anyopaque = null, frame: u64 = 0, left: usize = 0 } = .{};

/// Highlights the lines up to `upto`, as many as the frame has left
/// (all of them, `whole`: boxes a memo keeps are not built again).
fn color(v: *view.V, cv: *CodeView, content: []const u8, lang: []const u8, upto: usize, whole: bool) void {
    const c = v.c;
    const end = @min(upto, cv.lines.items.len);
    if (cv.colored >= end) return;
    if (budget.ctx != @as(*const anyopaque, c) or budget.frame != c.frame) budget = .{ .ctx = c, .frame = c.frame, .left = lines_per_frame };
    const gpa = v.gpa();
    const builtin = if (v.opts.syntax and v.opts.highlighter == null) hl.languageOrAuto(lang) else null;
    const colors = hl.Colors.of(v.pal.dark);
    while (cv.colored < end) {
        if (!whole) {
            if (budget.left == 0) return c.animationFrame();
            budget.left -= 1;
        }
        const ln = &cv.lines.items[cv.colored];
        const state = cv.carry;
        const sa: u32 = @intCast(cv.spans.items.len);
        const s = content[ln.a..@max(ln.a, ln.b)];
        var next = state;
        if (s.len > max_highlight_line) {} else if (builtin) |l| {
            next = hl.line(gpa, l, s, state, 0, colors, &cv.spans);
        } else if (v.opts.syntax) if (v.opts.highlighter) |h| {
            _ = h.func(h.ctx, gpa, lang, s, v.pal.dark, &cv.spans);
        };
        ln.* = .{ .a = ln.a, .b = ln.b, .sa = sa, .sb = @intCast(cv.spans.items.len), .state = state };
        cv.carry = next;
        cv.colored += 1;
    }
}

/// The view of code block `i`, made or brought up to date.
fn codeView(v: *view.V, i: u32, content: []const u8) *CodeView {
    const d = v.d;
    const cache = d.cacheOf(i);
    if (cache.view) |p| if (cache.view_free == freeCode) {
        const cv: *CodeView = @ptrCast(@alignCast(p));
        if (cv.key == v.key) return cv;
    };
    cache.dropView(v.gpa());
    var cv: *CodeView = undefined;
    var from: usize = 0;
    // The same block before more of it came: its complete lines stay.
    const old = d.oldCache(cache.at);
    if (old != null and old.?.view_free == freeCode and old.?.view != null and old.?.content.len <= content.len and
        std.mem.eql(u8, old.?.content, content[0..old.?.content.len]))
    {
        cv = @ptrCast(@alignCast(old.?.view.?));
        old.?.view = null;
        if (cv.key == v.key) from = cv.lines.items.len -| 1;
    } else {
        cv = v.gpa().create(CodeView) catch @panic("OOM");
        cv.* = .{ .key = v.key };
    }
    cv.key = v.key;
    cache.view = cv;
    cache.view_free = freeCode;
    build(v, cv, content, from);
    return cv;
}

pub fn block(v: *view.V, i: u32) void {
    const c = v.c;
    const d = v.d;
    const b = d.block(i).*;
    const content = d.cacheOf(i).content;
    const lang = d.language(i);
    const em = v.em;
    _ = c.open(.{ .width = .fill, .background = v.pal.block_bg, .border = v.pal.border, .radius = 8, .padding = .all(em * 0.75), .gap = em * 0.4, .clip = true }, null);
    defer c.end();
    // Its language, and Copy once it is complete.
    if (lang.len > 0 or !b.open) {
        _ = c.open(.{ .direction = .row, .width = .fill, .align_items = .center, .gap = 8 }, null);
        if (lang.len > 0) _ = c.leaf(.{}, .{ .text = .{ .str = lang, .style = .{ .size = em * 0.8, .weight = .medium }, .color = v.pal.muted } }, null);
        widgets.spacer(c);
        if (!b.open and widgets.button(c, "Copy", .{ .variant = .ghost, .size = em * 0.8 }).clicked) {
            c.clipboard.write(c.clipboard.ctx, content);
            v.result.copied = content;
        }
        c.end();
    }
    // A display equation: its TeX as text (`tex.zig`), centered; Copy
    // gives the TeX.
    if (std.ascii.eqlIgnoreCase(lang, "math")) {
        var out: std.ArrayList(u8) = .empty;
        @import("tex.zig").toUnicode(c.alloc(), content, &out);
        _ = c.open(.{ .width = .fill, .align_items = .center, .padding = .{ .top = em * 0.2, .bottom = em * 0.2 } }, null);
        var lines = std.mem.splitScalar(u8, out.items, '\n');
        while (lines.next()) |ln| {
            const t = std.mem.trim(u8, ln, " \t");
            if (t.len > 0) _ = v.textLeaf(t, &.{}, .{ .size = em * 1.1, .wrap = true, .leading = 1.4 }, v.fg);
        }
        c.end();
        return;
    }
    const cv = codeView(v, i, content);
    const style: types.TextStyle = .{ .size = em * 0.9, .mono = true, .wrap = v.opts.wrap_code, .leading = 1.35 };
    const box = c.open(.{ .width = .fill }, null);
    defer c.end();
    if (lazy(v, cv)) return runs(v, i, cv, content, lang, style, c.node(box).id);
    color(v, cv, content, lang, cv.lines.items.len, v.in_memo);
    var found: u32 = 0;
    for (0..cv.lines.items.len) |k| found += line(v, i, cv, content, style, k, found);
}

/// Line `k` of block `i`, keyed by its number; the matches it holds.
fn line(v: *view.V, i: u32, cv: *const CodeView, content: []const u8, style: types.TextStyle, k: usize, found: u32) u32 {
    const ln = cv.lines.items[k];
    v.c.next_key_int = k;
    const s = if (ln.b > ln.a) content[ln.a..ln.b] else " ";
    const lf = @import("view_find.zig").leaf(v, i, found, s, cv.spans.items[ln.sa..ln.sb], style, v.fg);
    v.mapLeaf(lf.idx, .{ .d = v.d, .i = i, .kind = .code, .base = ln.a, .len = ln.b -| ln.a });
    return lf.n;
}

/// Lines a run of a long code block holds: a run well out of the window
/// is not built, a box of its height there instead, so a code block of
/// thousands of lines costs what its lines in view cost.
pub const run_lines = 64;

/// Whether the block's lines go in runs, some not built: a long block,
/// virtualizing, and nothing that needs every line (a selection that may
/// run through any of them, finding, a screen reader, a memo keeping the
/// boxes as they were).
fn lazy(v: *const view.V, cv: *const CodeView) bool {
    const c = v.c;
    if (cv.lines.items.len <= 2 * run_lines) return false;
    if (!v.opts.virtualize or v.in_memo or v.find != null or c.access.enabled) return false;
    return c.selection.anchor == null or c.selection.focus == null;
}

/// The lines in runs of `run_lines`: those in the window, and a window's
/// height above and below it, built; the others a box of the height the
/// run last had at this width (or one reckoned from its lines). A run is
/// placed where it was last frame, or after the one before.
fn runs(v: *view.V, i: u32, cv: *CodeView, content: []const u8, lang: []const u8, style: types.TextStyle, box: u64) void {
    const c = v.c;
    const lines = cv.lines.items;
    const shown = c.rects.get(box);
    const width = if (shown) |r| r.w else c.size.w;
    const h = c.size.h;
    const lh = c.text.lineHeight(style);
    // A mono character's width, about: for reckoning wrapped lines.
    const per: f32 = @max(1, @floor(width / (style.size * 0.6)));
    var y = if (shown) |r| r.y else 0;
    var from: usize = 0;
    var n: u64 = 0;
    while (from < lines.len) : (n += 1) {
        const to = @min(lines.len, from + run_lines);
        defer from = to;
        c.next_key_int = n;
        const prev = c.rects.get(c.peekId(null));
        const tall = if (prev) |r| (if (r.w == width) r.h else null) else null;
        const run_h = tall orelse reckon(content, lines[from..to], lh, if (style.wrap) per else null);
        const top = if (prev) |r| r.y else y;
        y = top + run_h;
        if (top + run_h >= -h and top <= 2 * h) {
            color(v, cv, content, lang, to, false);
            _ = c.open(.{ .width = .fill }, null);
            defer c.end();
            for (from..to) |k| _ = line(v, i, cv, content, style, k, 0);
        } else {
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = run_h } }, .none, null);
        }
    }
    // Not laid out yet: placed by the next frame.
    if (shown == null) c.animationFrame();
}

/// The height of `lines` reckoned without shaping them: a line each, or
/// as many as `per` characters to a line make of it.
fn reckon(content: []const u8, lines: []const Line, lh: f32, per: ?f32) f32 {
    const p = per orelse return lh * @as(f32, @floatFromInt(lines.len));
    var n: f32 = 0;
    for (lines) |ln| {
        const s = content[ln.a..@max(ln.a, ln.b)];
        const chars: f32 = @floatFromInt(std.unicode.utf8CountCodepoints(s) catch s.len);
        n += @max(1, @ceil(chars / p));
    }
    return n * lh;
}
