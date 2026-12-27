//! A single-line text field, edited through AppKit's text input: typing,
//! accents and input methods (composition shown underlined), the system's
//! key bindings, selection with the keyboard and the mouse, the clipboard,
//! and horizontal scrolling that keeps the caret in view.
const std = @import("std");
const types = @import("types.zig");
const utf8 = @import("utf8.zig");
const ctx_mod = @import("context.zig");
const access = @import("access.zig");
const access_text = @import("access_text.zig");
const Context = ctx_mod.Context;
const EditState = ctx_mod.EditState;
const Content = @import("node.zig").Content;

/// The text a field edits, kept by the app.
pub const TextBuffer = struct {
    buf: [1024]u8 = undefined,
    len: usize = 0,
    /// Where the caret goes in the next frame, after the app set the text,
    /// and where the selection starts (null: at the caret).
    want_caret: ?usize = null,
    want_anchor: ?usize = null,
    /// Counts its changes, for those that show it (`ui.island.textField`).
    gen: u32 = 0,

    pub fn text(b: *const TextBuffer) []const u8 {
        return b.buf[0..b.len];
    }

    /// Replaces the text; the caret goes to its end.
    pub fn set(b: *TextBuffer, s: []const u8) void {
        b.len = 0;
        _ = b.replace(0, 0, s);
        b.want_caret = b.len;
    }

    /// Selects bytes [anchor, caret) in the next frame, as a box that
    /// renames a file chooses its name without its extension.
    pub fn select(b: *TextBuffer, anchor: usize, caret: usize) void {
        b.want_anchor = @min(anchor, b.len);
        b.want_caret = @min(caret, b.len);
    }

    pub fn clear(b: *TextBuffer) void {
        b.gen +%= 1;
        b.len = 0;
        b.want_caret = 0;
    }

    /// Inserts `s` at byte `at`; returns how many bytes went in.
    pub fn insert(b: *TextBuffer, at: usize, s: []const u8) usize {
        return b.replace(at, at, s);
    }

    pub fn remove(b: *TextBuffer, from: usize, to: usize) void {
        _ = b.replace(from, to, "");
    }

    /// Replaces bytes [from, to) with `s`, as much of it as fits, never
    /// cutting a UTF-8 sequence; returns the bytes inserted.
    pub fn replace(b: *TextBuffer, from: usize, to: usize, s: []const u8) usize {
        b.gen +%= 1;
        const removed = to - from;
        var n = @min(s.len, b.buf.len - (b.len - removed));
        while (n > 0 and n < s.len and (s[n] & 0xc0) == 0x80) n -= 1;
        const tail = b.len - to;
        const dst = from + n;
        if (dst < to) std.mem.copyForwards(u8, b.buf[dst .. dst + tail], b.buf[to..b.len]) //
        else if (dst > to) std.mem.copyBackwards(u8, b.buf[dst .. dst + tail], b.buf[to..b.len]);
        @memcpy(b.buf[from .. from + n], s[0..n]);
        b.len = from + n + tail;
        return n;
    }
};

fn prevBoundary(s: []const u8, i: usize) usize {
    if (i == 0) return 0;
    var j = i - 1;
    while (j > 0 and (s[j] & 0xc0) == 0x80) j -= 1;
    return j;
}

fn nextBoundary(s: []const u8, i: usize) usize {
    if (i >= s.len) return s.len;
    return @min(s.len, i + utf8.seqLen(s[i]));
}

fn isWordByte(b: u8) bool {
    return std.ascii.isAlphanumeric(b) or b == '_' or b >= 0x80;
}

fn prevWord(s: []const u8, i: usize) usize {
    var j = i;
    while (j > 0 and !isWordByte(s[j - 1])) j -= 1;
    while (j > 0 and isWordByte(s[j - 1])) j -= 1;
    return j;
}

fn nextWord(s: []const u8, i: usize) usize {
    var j = i;
    while (j < s.len and !isWordByte(s[j])) j += 1;
    while (j < s.len and isWordByte(s[j])) j += 1;
    return j;
}

pub const Options = struct {
    placeholder: []const u8 = "",
    width: types.Length = .{ .px = 240 },
    size: f32 = 14,
    /// Shows bullets instead of the text, and keeps it off the clipboard.
    password: bool = false,
    /// Text that would follow what is typed, drawn faintly after it, as a
    /// shell's autosuggestion: → (or End) at the end of the text takes it.
    suggestion: []const u8 = "",
    /// No box of its own (border, fill, focus ring): for a field inside a
    /// larger frame, as a chat composer.
    bare: bool = false,
    /// Names it for assistive technology (a form's field names its own).
    label: []const u8 = "",
    /// Dims the field and removes it from keyboard and pointer editing.
    disabled: bool = false,
    /// The caret's width in points, at least a device pixel; 0 hides it
    /// (the field stays editable, and input methods still find it).
    caret_width: f32 = 1.5,
};

pub const Result = struct {
    changed: bool = false,
    /// Return was pressed.
    submitted: bool = false,
    focused: bool = false,
    /// The suggestion was taken into the text.
    accepted: bool = false,
    /// The caret's byte offset after this frame's edits.
    caret: usize = 0,
};

/// Applies one text input operation to the buffer and its editing state.
fn apply(buffer: *TextBuffer, e: *EditState, op: ctx_mod.TextOp, opts: Options, clip: ctx_mod.Clipboard, result: *Result) void {
    const password = opts.password;
    const s = buffer.text();
    // → or End at the end of the text takes the suggestion.
    if (op == .command and (op.command == .move_right or op.command == .move_line_end) and opts.suggestion.len > 0 and
        e.caret == s.len and e.anchor == s.len and e.marked == null and !result.accepted)
    {
        const n = buffer.insert(s.len, opts.suggestion);
        e.caret = buffer.len;
        e.anchor = e.caret;
        result.changed = n > 0;
        result.accepted = n > 0;
        return;
    }
    const lo = @min(e.caret, e.anchor);
    const hi = @max(e.caret, e.anchor);
    switch (op) {
        .insert => |t| {
            const range = e.marked orelse .{ lo, hi };
            const n = buffer.replace(range[0], range[1], t);
            e.caret = range[0] + n;
            e.anchor = e.caret;
            e.marked = null;
            result.changed = true;
        },
        // An empty composition with nothing composed leaves the selection be.
        .set_marked => |m| if (m.text.len > 0 or e.marked != null) {
            const range = e.marked orelse .{ lo, hi };
            const n = buffer.replace(range[0], range[1], m.text);
            e.marked = if (n == 0) null else .{ range[0], range[0] + n };
            e.caret = range[0] + @min(m.sel_start + m.sel_len, n);
            e.anchor = range[0] + @min(m.sel_start, n);
            result.changed = true;
        },
        .unmark => e.marked = null,
        .command => |cmd| {
            const collapse = struct {
                fn to(st: *EditState, at: usize) void {
                    st.caret = at;
                    st.anchor = at;
                }
            }.to;
            switch (cmd) {
                .delete_backward, .delete_word_backward, .delete_to_line_start => {
                    if (hi > lo) {
                        buffer.remove(lo, hi);
                        collapse(e, lo);
                    } else if (e.caret > 0) {
                        const from = switch (cmd) {
                            .delete_word_backward => prevWord(s, e.caret),
                            .delete_to_line_start => 0,
                            else => prevBoundary(s, e.caret),
                        };
                        buffer.remove(from, e.caret);
                        collapse(e, from);
                    } else return;
                    result.changed = true;
                },
                .delete_word_forward => {
                    if (hi > lo) {
                        buffer.remove(lo, hi);
                        collapse(e, lo);
                    } else if (e.caret < s.len) {
                        buffer.remove(e.caret, nextWord(s, e.caret));
                    } else return;
                    result.changed = true;
                },
                .delete_forward => {
                    if (hi > lo) {
                        buffer.remove(lo, hi);
                        collapse(e, lo);
                    } else if (e.caret < s.len) {
                        buffer.remove(e.caret, nextBoundary(s, e.caret));
                    } else return;
                    result.changed = true;
                },
                .move_left => collapse(e, if (hi > lo) lo else prevBoundary(s, e.caret)),
                .move_right => collapse(e, if (hi > lo) hi else nextBoundary(s, e.caret)),
                .move_word_left => collapse(e, prevWord(s, e.caret)),
                .move_word_right => collapse(e, nextWord(s, e.caret)),
                .move_line_start, .move_up, .move_page_up, .move_doc_start => collapse(e, 0),
                .move_line_end, .move_down, .move_page_down, .move_doc_end => collapse(e, s.len),
                .select_left => e.caret = prevBoundary(s, e.caret),
                .select_right => e.caret = nextBoundary(s, e.caret),
                .select_word_left => e.caret = prevWord(s, e.caret),
                .select_word_right => e.caret = nextWord(s, e.caret),
                .select_line_start, .select_up, .select_page_up, .select_doc_start => e.caret = 0,
                .select_line_end, .select_down, .select_page_down, .select_doc_end => e.caret = s.len,
                .select_all => {
                    e.anchor = 0;
                    e.caret = s.len;
                },
                .insert_newline => result.submitted = true,
                .insert_tab, .insert_backtab, .cancel => {},
                .copy, .cut => {
                    if (hi == lo or password) return;
                    clip.write(clip.ctx, s[lo..hi]);
                    if (cmd == .cut) {
                        buffer.remove(lo, hi);
                        collapse(e, lo);
                        result.changed = true;
                    }
                },
            }
        },
    }
}

const bullets = "••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••";

/// A caret `w` points wide, at least a device pixel.
pub fn caretWidth(c: *const Context, w: f32) f32 {
    return @max(w, 1 / @max(c.scale, 1));
}

/// Whether carets blink. They show for a half period from each move (a
/// key, a click, an arrow), as the system's do, then blink until
/// `blink_stop`. Off: always shown.
pub var caret_blink: bool = !@import("builtin").is_test;
/// Half a blink, in seconds: Windows' default (530 ms).
pub const blink_half: f64 = 0.53;
/// Seconds after the caret last moved that it stops blinking and stays
/// shown: 10, as Winc and macOS do, so an idle window draws no frames.
pub const blink_stop: f64 = 10;

/// The caret's color in this frame: `ink`, or clear while it is blinked
/// off. The caret stays a box either way (the boxes after it keep their
/// ids). `id`, `at` and `len` say where it is: a change starts it over.
pub fn caretInk(c: *Context, id: u64, at: usize, len: usize, ink: types.Color) types.Color {
    if (!caret_blink) return ink;
    var h = std.hash.Wyhash.init(id);
    h.update(std.mem.asBytes(&[_]usize{ at, len }));
    const key = h.final();
    if (key != c.caret_key) {
        c.caret_key = key;
        c.caret_at = c.time;
    }
    if (c.time - c.caret_at >= blink_stop) return ink;
    const t = @mod(c.time - c.caret_at, 2 * blink_half);
    const on = t < blink_half;
    const next = if (on) blink_half - t else 2 * blink_half - t;
    c.frameIn(@floatCast(@min(next, blink_stop - (c.time - c.caret_at))));
    return if (on) ink else ink.alpha(0);
}

pub fn textField(c: *Context, buffer: *TextBuffer, opts: Options) Result {
    const i = c.open(boxStyle(opts), null);
    defer c.end();
    if (opts.disabled and c.focus == c.node(i).id) c.focus = 0;
    const it = c.interact(i, .{ .focusable = !opts.disabled });
    const f = frame(c, i, it, buffer, opts) orelse return .{ .focused = it.focused };
    const p = parts(c, it, buffer, f.edit, opts, f.result.focused);
    for (p.leaves) |leaf| if (leaf) |l| {
        _ = c.leaf(l.style, l.content, null);
    };
    tell(c, it, buffer, f.edit, opts, f.result.focused);
    return f.result;
}

/// The field's box, before its look.
pub fn boxStyle(opts: Options) types.Style {
    const pad_x: f32 = if (opts.bare) 0 else 10;
    return .{
        .direction = .row,
        .width = opts.width,
        .padding = .xy(pad_x, if (opts.bare) 2 else 7),
        .radius = 8,
        .background = null,
        .border = null,
        .align_items = .center,
        .clip = true,
        .opacity = if (opts.disabled) 0.45 else 1,
    };
}

pub const Frame = struct {
    result: Result,
    edit: *EditState,
    /// How far its focus ring has come, 0 to 1.
    focus: f32,
};

/// A frame of field `i`, answered with `it`: its look, and what the
/// pointer, the keys and the app did to its text. Null when its edit
/// state could not be kept.
pub fn frame(c: *Context, i: u32, it: ctx_mod.Interaction, buffer: *TextBuffer, opts: Options) ?Frame {
    const th = c.theme;
    const style: types.TextStyle = .{ .size = opts.size };
    const pad_x: f32 = if (opts.bare) 0 else 10;
    c.describe(it.id, .{ .disabled = opts.disabled });
    if (it.hovered and !opts.disabled) {
        c.cursor_hand = false;
        c.cursor_text = true;
    }
    const focus_t = c.animate(it.id, 0, if (it.focused) 1 else 0, 20);
    const n = c.node(i);
    if (!opts.bare) {
        n.style.background = th.surface;
        n.style.border = th.border.mix(th.ring, focus_t);
        n.style.border_width = 1 + focus_t;
        if (focus_t > 0.01) n.style.shadow = .{ .color = th.ring.alpha(0.25 * focus_t), .blur = 6, .y = 0 };
    }

    var result: Result = .{ .focused = it.focused };
    const entry = c.edits.getOrPut(c.gpa, it.id) catch return null;
    if (!entry.found_existing) entry.value_ptr.* = .{ .caret = buffer.len, .anchor = buffer.len };
    const e = entry.value_ptr;
    if (buffer.want_caret) |at| {
        e.caret = at;
        e.anchor = buffer.want_anchor orelse at;
        e.marked = null;
        buffer.want_caret = null;
        buffer.want_anchor = null;
    }
    // Assistive technology moved the caret or the selection.
    if (access.selectRequest(c, it.id)) |sel| {
        e.anchor = sel[0];
        e.caret = sel[1];
        e.marked = null;
    }
    e.caret = @min(e.caret, buffer.len);
    e.anchor = @min(e.anchor, buffer.len);

    if (it.focused) {
        if (it.rect) |r| {
            const local_x = c.input.mouse.x - r.x - pad_x + e.scroll_x;
            if (c.input.pressed and it.hovered) {
                const idx = c.text.indexAt(shownOf(buffer.text(), opts.password, bullets), style, local_x);
                const at = if (opts.password) byteOfCodepoint(buffer.text(), idx / 3) else idx;
                e.caret = at;
                if (!c.input.shift) e.anchor = at;
                if (c.input.click_count >= 2) {
                    e.anchor = prevWord(buffer.text(), at);
                    e.caret = nextWord(buffer.text(), at);
                }
                e.marked = null;
                c.selection.blocked = true;
                e.selecting = true;
            } else if (e.selecting and c.input.down) {
                const idx = c.text.indexAt(shownOf(buffer.text(), opts.password, bullets), style, local_x);
                e.caret = if (opts.password) byteOfCodepoint(buffer.text(), idx / 3) else idx;
            }
            if (!c.input.down) e.selecting = false;
        }
        for (c.input.ops) |op| {
            if (op == .command and op.command == .cancel) c.focus = 0;
            // Copy with a selection here is the field's; else the page's.
            if (op == .command and (op.command == .copy or op.command == .cut) and e.caret != e.anchor) c.copy_done = true;
            apply(buffer, e, op, opts, c.clipboard, &result);
        }
        // Without an input method (tests, synthetic input): keys and chars.
        if (c.input.chars.len > 0) apply(buffer, e, .{ .insert = c.input.chars }, opts, c.clipboard, &result);
        if (c.input.key) |k| switch (k) {
            .backspace => apply(buffer, e, .{ .command = .delete_backward }, opts, c.clipboard, &result),
            .delete => apply(buffer, e, .{ .command = .delete_forward }, opts, c.clipboard, &result),
            .left => apply(buffer, e, .{ .command = if (c.input.shift) .select_left else .move_left }, opts, c.clipboard, &result),
            .right => apply(buffer, e, .{ .command = if (c.input.shift) .select_right else .move_right }, opts, c.clipboard, &result),
            .home, .up => apply(buffer, e, .{ .command = .move_line_start }, opts, c.clipboard, &result),
            .end, .down => apply(buffer, e, .{ .command = .move_line_end }, opts, c.clipboard, &result),
            .enter => result.submitted = true,
            .escape => c.focus = 0,
            else => {},
        };
        // An edit ends the drag of a press: the pointer still down would
        // take the caret back to it, and the next key would land there.
        if (result.changed) e.selecting = false;
        if (result.changed or result.submitted) c.changed = true;
        // Escape gave the focus up during this build.
        if (c.focus != it.id) {
            c.changed = true;
            e.marked = null;
        }
    } else {
        e.marked = null;
        e.selecting = false;
    }

    result.focused = it.focused and c.focus == it.id;
    result.caret = e.caret;
    return .{ .result = result, .edit = e, .focus = focus_t };
}

/// A box in a field: its style and what it shows.
pub const Leaf = struct { style: types.Style, content: Content = .none };

/// What a field holds, in order: the selection, the text (or the
/// placeholder), the suggestion, what an input method composes, the caret.
pub const Parts = struct { leaves: [5]?Leaf = @splat(null) };

/// The boxes in a field this frame; keeps its caret in view.
pub fn parts(c: *Context, it: ctx_mod.Interaction, buffer: *const TextBuffer, e: *EditState, opts: Options, focused: bool) Parts {
    const th = c.theme;
    const style: types.TextStyle = .{ .size = opts.size };
    const pad_x: f32 = if (opts.bare) 0 else 10;
    var p: Parts = .{};
    const s = buffer.text();
    const shown = shownOf(s, opts.password, bullets);
    const lh = c.text.font(style).lineHeight();
    const caret_x = c.text.caretX(shown, style, shownIndex(s, opts.password, e.caret));
    // Keep the caret in view.
    const view_w = if (it.rect) |r| @max(0, r.w - 2 * pad_x) else 0;
    if (focused and view_w > 0) {
        if (caret_x - e.scroll_x > view_w - 2) e.scroll_x = caret_x - view_w + 2;
        if (caret_x - e.scroll_x < 0) e.scroll_x = caret_x;
    }
    e.scroll_x = @max(0, @min(e.scroll_x, @max(0, c.text.width(shown, style) - view_w + 2)));

    const lo = @min(e.caret, e.anchor);
    const hi = @max(e.caret, e.anchor);
    if (focused and hi > lo) {
        const x0 = c.text.caretX(shown, style, shownIndex(s, opts.password, lo));
        const x1 = c.text.caretX(shown, style, shownIndex(s, opts.password, hi));
        p.leaves[0] = .{ .style = .{ .absolute = true, .width = .{ .px = x1 - x0 }, .height = .{ .px = lh }, .radius = 2, .background = th.accent.alpha(0.3), .offset = .{ .x = x0 - e.scroll_x } } };
    }
    if (s.len == 0) {
        p.leaves[1] = .{ .style = .{ .offset = .{ .x = -e.scroll_x } }, .content = .{ .text = .{ .str = opts.placeholder, .style = style, .color = th.muted } } };
    } else {
        p.leaves[1] = .{ .style = .{ .offset = .{ .x = -e.scroll_x } }, .content = .{ .text = .{ .str = shown, .style = style, .color = th.text } } };
        if (opts.suggestion.len > 0 and !opts.password and focused and e.caret == s.len)
            p.leaves[2] = .{ .style = .{ .offset = .{ .x = -e.scroll_x } }, .content = .{ .text = .{ .str = opts.suggestion, .style = style, .color = th.muted.alpha(0.8) } } };
    }
    if (focused) if (e.marked) |m| {
        const x0 = c.text.caretX(shown, style, shownIndex(s, opts.password, m[0]));
        const x1 = c.text.caretX(shown, style, shownIndex(s, opts.password, m[1]));
        p.leaves[3] = .{ .style = .{ .absolute = true, .width = .{ .px = x1 - x0 }, .height = .{ .px = 1.5 }, .background = th.text, .offset = .{ .x = x0 - e.scroll_x, .y = lh - 1 } } };
    };
    if (focused and hi == lo and opts.caret_width > 0) {
        p.leaves[4] = .{ .style = .{ .absolute = true, .width = .{ .px = caretWidth(c, opts.caret_width) }, .height = .{ .px = lh }, .background = caretInk(c, it.id, e.caret, s.len, th.accentInk()), .offset = .{ .x = caret_x - e.scroll_x } } };
    }
    return p;
}

/// What assistive technology and input methods learn of the field.
pub fn tell(c: *Context, it: ctx_mod.Interaction, buffer: *const TextBuffer, e: *const EditState, opts: Options, focused: bool) void {
    const style: types.TextStyle = .{ .size = opts.size };
    const pad_x: f32 = if (opts.bare) 0 else 10;
    const s = buffer.text();
    const shown = shownOf(s, opts.password, bullets);
    const lh = c.text.font(style).lineHeight();
    const caret_x = c.text.caretX(shown, style, shownIndex(s, opts.password, e.caret));
    // Its value, but a password's; never its children's texts as its name.
    if (c.access.enabled) {
        // Where its characters are, for assistive technology's ranges.
        var rows: []access.TextRow = &.{};
        if (!opts.password) if (c.alloc().alloc(access.TextRow, 1)) |one| {
            const h = if (it.rect) |r| r.h else lh;
            const xs = access_text.rowXs(c.alloc(), c.text.layout(s, style), 0, s.len, 0);
            one[0] = .{ .start = 0, .end = @intCast(s.len), .rect = .{ .x = pad_x - e.scroll_x, .y = (h - lh) / 2, .w = if (xs.len > 0) xs[xs.len - 1] else 0, .h = lh }, .xs = xs };
            rows = one;
        } else |_| {};
        c.describe(it.id, .{ .role = .text_field, .label = opts.label, .value = if (opts.password) "" else s, .placeholder = opts.placeholder, .password = opts.password, .selection = .{ @intCast(e.anchor), @intCast(e.caret) }, .rows = rows });
    }
    if (focused) {
        const r = it.rect orelse types.Rect{};
        @import("ime.zig").use();
        c.focused_text = .{
            .id = it.id,
            .text = s,
            .caret = e.caret,
            .anchor = e.anchor,
            .marked = e.marked,
            .caret_rect = .{ .x = r.x + pad_x + caret_x - e.scroll_x, .y = r.y + (r.h - lh) / 2, .w = 1.5, .h = lh },
        };
    }
}

/// What is drawn: bullets for passwords, one per character.
fn shownOf(s: []const u8, password: bool, buf: []const u8) []const u8 {
    if (!password) return s;
    const count = std.unicode.utf8CountCodepoints(s) catch s.len;
    return buf[0..@min(count * 3, buf.len)];
}

fn shownIndex(s: []const u8, password: bool, i_: usize) usize {
    if (!password) return i_;
    return (std.unicode.utf8CountCodepoints(s[0..i_]) catch i_) * 3;
}

fn byteOfCodepoint(s: []const u8, n: usize) usize {
    var i: usize = 0;
    var k: usize = 0;
    while (i < s.len and k < n) : (k += 1) i += utf8.seqLen(s[i]);
    return @min(i, s.len);
}

test "buffer edits" {
    var b: TextBuffer = .{};
    b.set("hllo");
    _ = b.insert(1, "e");
    try std.testing.expectEqualStrings("hello", b.text());
    b.remove(0, 1);
    try std.testing.expectEqualStrings("ello", b.text());
    _ = b.replace(1, 3, "XYZ");
    try std.testing.expectEqualStrings("eXYZo", b.text());
    b.set("añb");
    try std.testing.expectEqual(@as(usize, 1), prevBoundary(b.text(), 3));
    try std.testing.expectEqual(@as(usize, 3), nextBoundary(b.text(), 1));
    try std.testing.expectEqual(@as(usize, 0), prevWord("foo bar", 3));
    try std.testing.expectEqual(@as(usize, 7), nextWord("foo bar", 3));
}

fn noClip(_: ?*anyopaque, _: []const u8) void {}

test "composition, selection, commands" {
    var b: TextBuffer = .{};
    var e: EditState = .{};
    var r: Result = .{};
    apply(&b, &e, .{ .insert = "hello world" }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .command = .select_word_left }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqual(@as(usize, 6), @min(e.caret, e.anchor));
    apply(&b, &e, .{ .insert = "Zig" }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("hello Zig", b.text());
    // An input method composes "日本", then commits it.
    apply(&b, &e, .{ .set_marked = .{ .text = "に", .sel_start = 3, .sel_len = 0 } }, .{}, .{ .write = noClip }, &r);
    try std.testing.expect(e.marked != null);
    apply(&b, &e, .{ .set_marked = .{ .text = "日本", .sel_start = 6, .sel_len = 0 } }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .insert = "日本" }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("hello Zig日本", b.text());
    try std.testing.expect(e.marked == null);
    // An empty composition with nothing composed keeps the selection;
    // one that ends a composition takes it out.
    apply(&b, &e, .{ .command = .select_word_left }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("hello Zig日本", b.text());
    try std.testing.expect(e.caret != e.anchor);
    apply(&b, &e, .{ .command = .move_line_end }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .set_marked = .{ .text = "x", .sel_start = 1, .sel_len = 0 } }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("hello Zig日本", b.text());
    try std.testing.expect(e.marked == null);
    apply(&b, &e, .{ .command = .delete_word_backward }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("hello ", b.text());
    apply(&b, &e, .{ .command = .select_all }, .{}, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .command = .delete_backward }, .{}, .{ .write = noClip }, &r);
    try std.testing.expectEqualStrings("", b.text());
}

test "a suggestion is taken with → at the end" {
    var b: TextBuffer = .{};
    var e: EditState = .{};
    var r: Result = .{};
    const opts: Options = .{ .suggestion = "status" };
    apply(&b, &e, .{ .insert = "git " }, opts, .{ .write = noClip }, &r);
    apply(&b, &e, .{ .command = .move_left }, opts, .{ .write = noClip }, &r);
    // Not at the end: → only moves.
    apply(&b, &e, .{ .command = .move_right }, opts, .{ .write = noClip }, &r);
    try std.testing.expect(!r.accepted);
    try std.testing.expectEqualStrings("git ", b.text());
    apply(&b, &e, .{ .command = .move_right }, opts, .{ .write = noClip }, &r);
    try std.testing.expect(r.accepted);
    try std.testing.expectEqualStrings("git status", b.text());
    try std.testing.expectEqual(@as(usize, 10), e.caret);
}
