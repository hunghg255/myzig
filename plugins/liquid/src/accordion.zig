//! The kit's accordion (glass-accordion.tsx, its pills): a column of
//! glass pills, each a plus and a title, that each open into a card. The
//! pill grows into its card in width and height together while the others
//! make room; its label leaves at once and the card's words arrive once it
//! has room for them, the title in them, bold. Beside the column, up and
//! down buttons step from card to card; at the accordion's top right a
//! close button, or Escape, hands the card back to its pill. They show only
//! while a card is open, and always take their room: the column never moves
//! sideways.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const pieces = @import("pieces.zig");
const panels = @import("panels.zig");
const Material = material.Material;

pub const Tone = panels.Tone;

pub const AccordionItem = struct {
    title: []const u8,
    text: []const u8,
};

pub const AccordionOptions = struct {
    look: Tone = .{},
    /// The accordion's width (the kit's at most 576 points); its column of
    /// pills stands in the middle of its height, its parent's (`.fill`)
    /// unless given.
    width: f32 = 576,
    height: ?f32 = null,
    key: []const u8 = "liquid.accordion",
};

/// A pill becomes a card over 450 ms on cubic-bezier(0.645, 0.045,
/// 0.355, 1), and back (MORPH).
const morph: ui.motion.Animation = .curve(0.45, .{ .cubic = .{ 0.645, 0.045, 0.355, 1 } });
/// CSS's `ease-out`.
const ease_out: ui.motion.Easing = .{ .cubic = .{ 0, 0, 0.58, 1 } };
const pill_h = 56;
/// An open card is as wide as this at most, and 80 less than the accordion.
const card_max = 400;
const card_pad = 28;

/// The pills' glass: the kit's surfaces' (Dialog's pane), a 60% tint over a
/// 10.25-point frost that bends only near the rim, no light of its own, a
/// hairline rim and a slight shadow.
pub fn surface(dark: bool) Material {
    var m: Material = .clear;
    m.tint = if (dark) .{ .r = 0, .g = 0, .b = 0, .a = 0.6 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.6 };
    m.blur = 10.25;
    m.saturation = 1.5;
    m.bend = 0.05;
    m.band = 0.12;
    m.dispersion = 0;
    m.sheen = 0;
    m.rim_light = 0;
    m.shade = 0;
    m.shadow = .{ .color = .{ .a = 0.05 }, .blur = 2, .y = 1 };
    return m;
}

/// `svg` with its strokes `width` wide (Lucide's are 2).
fn stroked(comptime svg: []const u8, comptime width: []const u8) []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        var out: []const u8 = "";
        var rest = svg;
        const from = "stroke-width=\"2\"";
        while (std.mem.indexOf(u8, rest, from)) |i| {
            out = out ++ rest[0..i] ++ "stroke-width=\"" ++ width ++ "\"";
            rest = rest[i + from.len ..];
        }
        return out ++ rest;
    }
}

const plus = stroked(ui.lucide.svg("circle-plus"), "1.5");
const up = stroked(ui.lucide.svg("chevron-up"), "2.5");
const down = stroked(ui.lucide.svg("chevron-down"), "2.5");
const cross = stroked(ui.lucide.svg("x"), "2.5");

/// The accordion: returns the open item, changed by a pill, a step, the
/// close button or Escape.
pub fn accordion(c: *ui.Context, items: []const AccordionItem, open: ?usize, opts: AccordionOptions) ?usize {
    const look = opts.look;
    var now = open;
    const card_w: f32 = @min(card_max, opts.width - 80);
    const root = c.open(.{
        .width = .{ .px = opts.width },
        .height = if (opts.height) |h| .{ .px = h } else .fill,
        .direction = .row,
        .align_items = .center,
        .gap = 24,
        .padding = .xy(16, 0),
    }, opts.key);
    defer c.end();
    const shown = open != null;
    _ = c.open(.{ .gap = 20 }, "steps");
    if (control(c, "up", up, shown, step(open, items.len, -1) != null, look)) now = step(open, items.len, -1);
    if (control(c, "down", down, shown, step(open, items.len, 1) != null, look)) now = step(open, items.len, 1);
    c.end();
    _ = c.open(.{ .gap = 12, .align_items = .start }, "list");
    for (items, 0..) |x, k| {
        if (pill(c, x, k, open == k, card_w, look) and open != k) now = k;
    }
    c.end();
    const r = c.rects.get(c.node(root).id);
    const w = if (r) |known| known.w else opts.width;
    _ = c.open(.{ .absolute = true, .offset = .{ .x = w - 16 - 36, .y = 16 } }, "close");
    if (control(c, "close", cross, shown, true, look)) now = null;
    c.end();
    if (open != null and c.input.key == .escape) now = null;
    if (now != open) c.changed = true;
    return now;
}

/// The item `by` away from the open one, if there is one.
fn step(open: ?usize, n: usize, by: i32) ?usize {
    const o = open orelse return null;
    const to = @as(i64, @intCast(o)) + by;
    if (to < 0 or to >= n) return null;
    return @intCast(to);
}

/// An up, down or close button: a 36-point disc of glass, grown and
/// faded in while `shown`, dimmed while it leads nowhere. Its room is
/// kept while it is hidden. True when pressed.
fn control(c: *ui.Context, key: []const u8, icon: []const u8, shown: bool, enabled: bool, look: Tone) bool {
    const id = c.peekId(key);
    const fade = ui.motion.animateTo(c, id, "liquid.shown", if (shown) 1 else 0, .curve(0.15, ease_out));
    const grow = ui.motion.animateTo(c, id, "liquid.grow", if (shown) 1 else 0, .curve(if (shown) 0.25 else 0.15, ease_out));
    const s = 0.9 + 0.1 * grow;
    _ = c.open(.{ .width = .{ .px = 36 }, .height = .{ .px = 36 }, .opacity = fade * @as(f32, if (enabled) 1 else 0.4), .transform = .scaling(s, s) }, key);
    defer c.end();
    if (fade < 0.01) return false;
    const b = @import("button.zig").button(c, "", .{
        .material = pieces.pill(look.dark),
        .color = look.tokens.text,
        .size = 20,
        .padding = .all(8),
        .icon = icon,
        .key = "button",
    });
    return b.clicked and shown and enabled;
}

/// One pill and the card it opens into. True when its label was pressed.
fn pill(c: *ui.Context, x: AccordionItem, k: usize, is_open: bool, card_w: f32, look: Tone) bool {
    const t = look.tokens;
    c.keyed(k);
    const id = c.peekId(null);
    c.next_key_int = null;
    const o = ui.motion.animateTo(c, id, "liquid.open", if (is_open) 1 else 0, morph);
    // The label leaves in 150 ms, a tenth smaller, and comes back over
    // 300 ms once the card has mostly shrunk (200 ms in). The words come
    // over 400 ms, rising 16 points, 150 ms after the card began to grow,
    // and leave in 150 ms.
    var label_in: ui.motion.Animation = .curve(0.3, ease_out);
    label_in.delay = 0.2;
    const label = ui.motion.animateTo(c, id, "liquid.label", if (is_open) 0 else 1, if (is_open) .curve(0.15, ease_out) else label_in);
    var words_in: ui.motion.Animation = .curve(0.4, ease_out);
    words_in.delay = 0.15;
    const words = ui.motion.animateTo(c, id, "liquid.words", if (is_open) 1 else 0, if (is_open) words_in else .curve(0.15, ease_out));
    c.keyed(k);
    var style: ui.Style = .{ .radius = pill_h / 2, .clip = true, .control = true };
    style.border = if (look.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.25 } else .{ .a = 0.03 };
    const box = c.open(style, null);
    defer c.end();
    const moving = o > 0.0005;
    // From its label's size to its card's, as they were last laid out.
    // (The label's width is kept: it is not laid out while it is gone.)
    const kept = ui.motion.channel(c, id, "liquid.label_w", 160) orelse return false;
    if (c.rects.get(c.peekId("label"))) |r| kept[0].value = r.w;
    const lw: f32 = @floatCast(kept[0].value);
    if (moving) {
        const cr = c.rects.get(c.peekId("card"));
        const ch = if (cr) |r| r.h else pill_h;
        const e = @min(o, 1);
        c.node(box).style.width = .{ .px = lw + (card_w - lw) * e };
        c.node(box).style.height = .{ .px = pill_h + (ch - pill_h) * e };
    }
    material.apply(c, box, surface(look.dark), opened(c, id, is_open, lw, card_w, o));
    const it = c.interact(box, .{ .focusable = !is_open, .keys = true });
    if (it.hovered and !is_open) c.cursor = .hand;
    const ls = 0.9 + 0.1 * label;
    if (label > 0.001) {
        _ = c.open(.{
            .absolute = moving,
            .direction = .row,
            .height = .{ .px = pill_h },
            .gap = 12,
            .align_items = .center,
            .padding = .{ .left = 14, .right = 32 },
            .opacity = label,
            .transform = if (label < 1) .scaling(ls, ls) else null,
            .transform_origin = .{ .x = 0, .y = 0.5 },
        }, "label");
        _ = ui.svg(c, plus, .{ .width = 28, .height = 28, .crisp = true, .color = t.text });
        ui.text(c, x.title, .{ .size = 16, .weight = .medium, .color = t.text });
        c.end();
    }
    if (moving) {
        // The card's words, laid out at the card's width from the start
        // (the pill's clip hides the rest): the card grows to their height.
        _ = c.open(.{ .absolute = true, .width = .{ .px = card_w }, .padding = .all(card_pad), .opacity = words, .offset = .{ .y = 16 * (1 - words) } }, "card");
        const str = c.print("{s}. {s}", .{ x.title, x.text });
        const bold = [_]ui.Span{.{ .start = 0, .end = @intCast(x.title.len + 1), .weight = .medium }};
        ui.richText(c, str, &bold, .{ .size = 16, .color = t.text, .wrap = true, .leading = 1.2 });
        c.end();
    }
    return it.clicked and !is_open;
}

/// The soft light of a pill that opens (the kit's `lightGlass`: GLOW, at
/// its middle, as it grows): it comes up on a spring of ω 60, holds
/// 0.2 s, then fades on one of ω 5.5 while it spreads from 1.65 to 4.65
/// times the pill's height on one of ω 5, lifting the lightness by up
/// to 3.55 presses' worth.
fn opened(c: *ui.Context, id: u64, is_open: bool, lw: f32, card_w: f32, o: f32) material.State {
    const got = ui.motion.channel(c, id, "liquid.opened_at", -1) orelse return .{};
    const at = got[0];
    if (!is_open) {
        at.value = -1;
        return .{};
    }
    // Opened just now (not a pill met open).
    if (at.value < 0) at.value = if (got[1]) -1e9 else c.time;
    if (ui.motion.reduced(c)) return .{};
    const since: f32 = @floatCast(c.time - at.value);
    const glow = flash(since);
    if (glow <= 0.004) return .{};
    c.animationFrame();
    const spread = 1 - (1 + 5 * since) * @exp(-5 * since);
    const cr = c.rects.get(c.peekId("card"));
    const ch = if (cr) |r| r.h else pill_h;
    const e = @min(o, 1);
    const w = lw + (card_w - lw) * e;
    const h = pill_h + (ch - pill_h) * e;
    return .{ .press = 3.55 * glow, .press_at = .{ w / 2, h / 2 }, .press_reach = pill_h * (1.65 + 3 * spread) };
}

/// GLOW's level `t` seconds after one press: critically damped springs,
/// up at ω 60 for its 0.2 s hold, then down at ω 5.5.
fn flash(t: f32) f32 {
    const rise = struct {
        fn at(s: f32) [2]f32 {
            const e = @exp(-60 * s);
            return .{ 1 - (1 + 60 * s) * e, 3600 * s * e };
        }
    }.at;
    if (t < 0.2) return rise(t)[0];
    const x = rise(0.2);
    const s = t - 0.2;
    return (x[0] + (x[1] + 5.5 * x[0]) * s) * @exp(-5.5 * s);
}
