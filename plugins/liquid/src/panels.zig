//! The kit's accordion, dialog, toast and text fields, on the plugin's
//! glass.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const Tokens = controls.Tokens;

const grow_spring = material.spring(15, 0.72);

pub const Tone = struct {
    tokens: Tokens = .light,
    dark: bool = false,
};

pub const AccordionItem = struct {
    title: []const u8,
    text: []const u8,
};

/// A list of glass pills that each open into a card with its text: the
/// pill grows into the card while the others make room. Returns the open
/// item, changed when a pill or the card's cross is pressed.
pub fn accordion(c: *ui.Context, items: []const AccordionItem, open: ?usize, look: Tone) ?usize {
    const t = look.tokens;
    var now = open;
    _ = c.open(.{ .gap = 10 }, "liquid.accordion");
    defer c.end();
    for (items, 0..) |x, k| {
        c.keyed(k);
        const id = c.peekId(null);
        c.next_key_int = null;
        const is_open = open == k;
        const o = std.math.clamp(ui.motion.animateTo(c, id, "liquid.open", if (is_open) 1 else 0, grow_spring), 0, 1.2);
        c.keyed(k);
        const box = c.open(.{ .padding = .xy(12, 14), .gap = 10, .radius = 26 + (28 - 26) * @min(o, 1), .clip = true, .control = true }, null);
        // Shut, as wide as its title; open, as wide as a card.
        if (o > 0.001) if (c.rects.get(c.node(box).id)) |r| {
            const pill_w = @min(r.w, 160);
            c.node(box).style.width = .{ .px = pill_w + (320 - pill_w) * o };
        };
        var m = pieces.pill(look.dark);
        m.tint.a += 0.2 * @min(o, 1);
        m.blur = 2 + 8 * @min(o, 1);
        material.apply(c, box, m, .{});
        const it = c.interact(box, .{ .focusable = true, .keys = true });
        if (it.hovered) c.cursor = .hand;
        if (it.clicked) {
            now = if (is_open) null else k;
            c.changed = true;
        }
        _ = c.open(.{ .direction = .row, .gap = 10, .align_items = .center, .padding = .{ .right = 8 } }, "head");
        _ = ui.svg(c, if (is_open) ui.lucide.svg("circle-x") else ui.lucide.svg("circle-plus"), .{ .width = 22, .height = 22, .crisp = true, .color = t.text });
        ui.text(c, x.title, .{ .size = 16, .weight = .medium, .color = t.text });
        c.end();
        if (o > 0.05) {
            // The text comes in as the card opens; its height grows with it.
            const body = c.open(.{ .width = .fill, .opacity = std.math.clamp((o - 0.3) / 0.6, 0, 1), .padding = .{ .left = 4, .right = 4, .bottom = 4 } }, "body");
            ui.text(c, x.text, .{ .size = 14, .color = t.muted, .wrap = true, .leading = 1.4 });
            c.end();
            if (c.rects.get(c.node(body).id)) |r| c.node(body).style.height = .{ .px = r.h * @min(o, 1) };
        }
        c.end();
    }
    return now;
}

pub const DialogOptions = struct {
    look: Tone = .{},
    width: f32 = 380,
    key: []const u8 = "liquid.dialog",
};

/// A pane of glass over the whole window while `open.*`: the window
/// dims, the pane comes up in the middle a little past its size, then
/// settles. Fill it and call `ui.Context.end` twice; null while shut. A
/// press on the dimmed window shuts it.
pub fn dialog(c: *ui.Context, open: *bool, opts: DialogOptions) ?f32 {
    const id = c.peekId(opts.key);
    const o = ui.motion.animateTo(c, id, "liquid.open", if (open.*) 1 else 0, if (open.*) material.spring(14, 0.55) else material.spring(22, 1));
    if (!open.* and o < 0.01) return null;
    const shown = std.math.clamp(o, 0, 1);
    const veil = c.openOverlay(.{ .absolute = true, .width = .{ .px = c.size.w }, .height = .{ .px = c.size.h }, .background = .{ .a = 0.22 * shown }, .align_items = .center, .justify = .center }, opts.key);
    const vit = c.interact(veil, .{});
    const s = 0.9 + 0.1 * o;
    const pane = c.open(.{ .width = .{ .px = opts.width }, .padding = .all(24), .gap = 10, .radius = 28, .transform = .scaling(s, s), .opacity = std.math.clamp(o * 2, 0, 1) }, "pane");
    const pit = c.interact(pane, .{});
    if (open.* and vit.clicked and !pit.hovered) {
        open.* = false;
        c.changed = true;
    }
    var m = pieces.pill(opts.look.dark);
    m.tint.a = if (opts.look.dark) 0.72 else 0.78;
    m.blur = 16;
    m.bend = 0.1;
    m.shadow = .{ .color = .{ .a = 0.25 * shown }, .blur = 40, .y = 16 };
    material.apply(c, pane, m, .{});
    return o;
}

pub const ToastState = struct {
    /// When the toast came, while it stands.
    since: ?f64 = null,
    shown: usize = 0,
};

pub const ToastNews = struct {
    title: []const u8,
    description: []const u8,
    action: []const u8,
};

/// A toast standing at the foot of the window for four seconds: it comes
/// up out of the page on a spring and goes back down. Returns true when
/// its action was pressed.
pub fn toast(c: *ui.Context, s: *ToastState, news: ToastNews, look: Tone) bool {
    const since = if (s.since) |b| c.time - b else return false;
    const stay = since < 4;
    const id = c.peekId("liquid.toast");
    const o = ui.motion.animateTo(c, id, "liquid.up", if (stay) 1 else 0, if (stay) material.spring(16, 0.62) else material.spring(20, 1));
    if (!stay and o < 0.01) {
        s.since = null;
        return false;
    }
    c.animationFrame();
    const t = look.tokens;
    const w: f32 = 340;
    const h: f32 = 64;
    const y = c.size.h - 24 - h * o + (1 - o) * 24;
    const box = c.openOverlay(.{ .absolute = true, .offset = .{ .x = c.size.w / 2 - w / 2, .y = y }, .width = .{ .px = w }, .height = .{ .px = h }, .radius = h / 2, .direction = .row, .padding = .xy(20, 0), .gap = 12, .align_items = .center, .opacity = std.math.clamp(o * 2, 0, 1) }, "liquid.toast");
    var m = pieces.pill(look.dark);
    m.tint.a = 0.72;
    m.blur = 12;
    material.apply(c, box, m, .{});
    _ = c.open(.{ .grow = 1, .gap = 2 }, "words");
    ui.text(c, news.title, .{ .size = 14, .weight = .bold, .color = t.text });
    ui.text(c, news.description, .{ .size = 12, .color = t.muted });
    c.end();
    const a = c.open(.{ .padding = .xy(12, 6), .radius = 14, .background = if (look.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.12 } else .{ .a = 0.06 }, .control = true }, "action");
    const it = c.interact(a, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    ui.text(c, news.action, .{ .size = 13, .weight = .bold, .color = t.text });
    c.end();
    c.end();
    if (it.clicked) {
        s.since = c.time - 4;
        c.changed = true;
    }
    return it.clicked;
}

pub const FieldOptions = struct {
    look: Tone = .{},
    width: f32 = 320,
    height: f32 = 46,
    placeholder: []const u8 = "",
    /// An SVG document at its start: `ui.lucide.svg("search")`.
    icon: ?[]const u8 = null,
    key: []const u8 = "liquid.field",
};

/// A text field of frosted glass: an icon, the text, and a clear button
/// once something is typed.
pub fn field(c: *ui.Context, buffer: *ui.TextBuffer, opts: FieldOptions) ui.TextFieldResult {
    const t = opts.look.tokens;
    const h = opts.height;
    const box = c.open(.{ .direction = .row, .width = .{ .px = opts.width }, .height = .{ .px = h }, .radius = h / 2, .padding = .{ .left = 14, .right = 6 }, .gap = 8, .align_items = .center }, opts.key);
    var m = pieces.pill(opts.look.dark);
    m.tint.a = if (opts.look.dark) 0.5 else 0.82;
    m.blur = 8;
    m.bend = 0.18;
    m.shadow = .{ .color = .{ .a = if (opts.look.dark) 0.45 else 0.16 }, .blur = 30, .y = 14 };
    material.apply(c, box, m, .{});
    if (opts.icon) |svg| _ = ui.svg(c, svg, .{ .width = 15, .height = 15, .crisp = true, .color = t.muted });
    _ = c.open(.{ .grow = 1 }, "text");
    const r = ui.textField(c, buffer, .{ .placeholder = opts.placeholder, .bare = true, .width = .fill, .size = 14, .label = opts.placeholder });
    c.end();
    if (buffer.len > 0) {
        const x = c.open(.{ .width = .{ .px = h - 12 }, .height = .{ .px = h - 12 }, .radius = (h - 12) / 2, .align_items = .center, .justify = .center, .control = true }, "clear");
        var dm = pieces.pill(opts.look.dark);
        dm.shadow = null;
        material.apply(c, x, dm, .{});
        const it = c.interact(x, .{ .focusable = true, .keys = true });
        if (it.hovered) c.cursor = .hand;
        if (it.clicked) {
            buffer.clear();
            c.changed = true;
        }
        _ = ui.svg(c, ui.lucide.svg("x"), .{ .width = 12, .height = 12, .crisp = true, .color = t.muted });
        c.end();
    }
    c.end();
    return r;
}
