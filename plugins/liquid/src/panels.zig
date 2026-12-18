//! The kit's accordion, dialog, toast and text fields, on the plugin's
//! glass.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const gather_mod = @import("gather.zig");
const Tokens = controls.Tokens;

const grow_spring = material.spring(15, 0.72);
/// An open accordion card's width.
const card_w = 320;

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
            c.node(box).style.width = .{ .px = pill_w + (card_w - pill_w) * o };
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
            // The text comes in as the card opens, laid out at the open
            // card's width from the start (the card's clip hides the rest),
            // and the card grows by its height: the text's own, which no
            // frame squeezes, so the card opens to the whole of it.
            const body = c.open(.{ .width = .fill, .height = .{ .px = 0 }, .opacity = std.math.clamp((o - 0.3) / 0.6, 0, 1) }, "body");
            const words = c.open(.{ .absolute = true, .width = .{ .px = card_w - 24 - 8 }, .offset = .{ .x = 4, .y = 0 } }, "words");
            ui.text(c, x.text, .{ .size = 14, .color = t.muted, .wrap = true, .leading = 1.4 });
            c.end();
            c.end();
            if (c.rects.get(c.node(words).id)) |r| c.node(body).style.height = .{ .px = (r.h + 4) * @min(o, 1) };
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
    /// The page leaning in for it.
    gather: gather_mod.Gather = .{},
    /// The toast these are for (its `since`), whether the page leans in
    /// for it and has begun to.
    of: f64 = -1,
    met: bool = false,
    leaned: bool = false,
    /// When it began to go, once its action is pressed.
    leaving: ?f64 = null,
};

pub const ToastNews = struct {
    title: []const u8,
    description: []const u8,
    action: []const u8,
};

pub const ToastOptions = struct {
    look: Tone = .{},
    /// The page leans in towards the place the toast will stand, the
    /// toast comes up out of it, and a ripple runs out as the page lets
    /// go (`gather.zig`). False leaves the page still.
    gather: bool = true,
    /// How long it stands, in seconds.
    stays: f64 = 5,
};

/// The kit's toast (glass-toast.tsx): how long after it is shown the page
/// begins to lean in (LEAD), the share of the lean it waits for before it
/// comes up (ARRIVE.wait), the size it grows from on its spring (mass 1,
/// stiffness 256, damping 19.2), and how long it takes to go (LEAVE).
pub const toast_lead: f32 = 0.048;
const arrive_wait: f32 = 0.5;
/// The kit's toast leaves its starting style two frames after it is
/// shown (measured): its transitions begin then.
const arrive_frames: f32 = 0.032;
const arrive_from: f32 = 0.8;
const arrive_omega: f32 = 16;
const arrive_zeta: f32 = 0.6;
const leave_time: f32 = 0.15;
const leave_scale: f32 = 1.03;
/// Where it stands (`side="top"`, `align="end"`, 16 from the corner) and
/// its size.
const toast_w: f32 = 360;
const toast_h: f32 = 70.5;
const toast_offset: f32 = 16;
const ease_out: ui.motion.Easing = .cubicBezier(0, 0, 0.58, 1);

/// The spring a toast grows on, 0 to 1 `t` seconds in (the kit samples it
/// for CSS until it is within a five-hundredth of its rest).
fn arrive(t: f32) f32 {
    const time = @log(@as(f32, 500)) / (arrive_zeta * arrive_omega);
    if (t >= time) return 1;
    const wd = arrive_omega * @sqrt(1 - arrive_zeta * arrive_zeta);
    return 1 - @exp(-arrive_zeta * arrive_omega * t) * (@cos(wd * t) + arrive_zeta * arrive_omega / wd * @sin(wd * t));
}

/// The toast's place in the window.
pub fn toastRect(c: *const ui.Context) ui.Rect {
    return .{ .x = c.size.w - toast_offset - toast_w, .y = toast_offset, .w = toast_w, .h = toast_h };
}

/// A toast at the top right of the window for five seconds: the page
/// leans in towards where it will stand, it comes up out of the page,
/// growing on a spring, and a ripple runs out as the page lets go; it
/// goes where it stands, fading as it grows a little. Returns true when
/// its action was pressed.
pub fn toast(c: *ui.Context, s: *ToastState, news: ToastNews, opts: ToastOptions) bool {
    const b = s.since orelse {
        s.gather.draw(c, null);
        return false;
    };
    const since: f32 = @floatCast(c.time - b);
    const calm = ui.motion.reduced(c);
    const place = toastRect(c);
    // Met by the page: it leans in LEAD after the toast is shown, and the
    // toast waits for half the lean.
    if (s.of != b) {
        s.of = b;
        s.met = opts.gather and !calm;
        s.leaned = false;
        s.leaving = null;
    }
    if (s.met and !s.leaned and since >= toast_lead) {
        s.leaned = true;
        s.gather.start(c, .{ .x = place.x + place.w / 2, .y = place.y + place.h / 2 }, .{ .haze = gather_mod.toast_haze });
        // On the toast's clock, not the frame's.
        s.gather.began = b + toast_lead;
    }
    s.gather.draw(c, null);
    const wait: f32 = arrive_frames + if (s.met) toast_lead + s.gather.tune.in * arrive_wait else 0;
    if (s.leaving == null and since >= opts.stays) s.leaving = b + opts.stays;
    var shown: f32 = 1;
    var scale: f32 = 1;
    if (s.leaving) |l| {
        const out: f32 = @floatCast(c.time - l);
        if (out >= leave_time) {
            s.since = null;
            s.leaving = null;
            return false;
        }
        const e = ease_out.at(std.math.clamp(out / leave_time, 0, 1));
        shown = 1 - e;
        if (!calm) scale = 1 + (leave_scale - 1) * e;
    } else {
        const in = since - wait;
        shown = if (in <= 0) 0 else ease_out.at(std.math.clamp(in / 0.2, 0, 1));
        if (!calm) scale = arrive_from + (1 - arrive_from) * (if (in <= 0) 0 else arrive(in));
    }
    c.animationFrame();
    const t = opts.look.tokens;
    // Grown from its foot, as the kit's (`origin-bottom`).
    const box = c.openOverlay(.{
        .absolute = true,
        .offset = .{ .x = place.x, .y = place.y },
        .width = .{ .px = place.w },
        .height = .{ .px = place.h },
        .radius = 22,
        .direction = .row,
        .padding = .{ .left = 17, .right = 12 },
        .gap = 12,
        .align_items = .center,
        .opacity = shown,
        .transform = .scaling(scale, scale),
        .transform_origin = .{ .x = 0.5, .y = 1 },
    }, "liquid.toast");
    var m = pieces.pill(opts.look.dark);
    // The kit's clear glass (TINT 0.6, BLUR 10.25), which reads as a
    // white pane over a light page: bent and lit only at its very edge.
    m.tint.a = 0.86;
    m.blur = 10.25;
    m.bend = 0.08;
    m.band = 0.12;
    m.rim_light = if (opts.look.dark) 0.3 else 0.5;
    m.shade = 0.02;
    m.dispersion = 0.04;
    m.shadow = .{ .color = .{ .a = if (opts.look.dark) 0.3 else 0.1 }, .blur = 30, .y = 10 };
    material.apply(c, box, m, .{});
    _ = c.open(.{ .grow = 1, .gap = 2 }, "words");
    ui.text(c, news.title, .{ .size = 14, .weight = .semibold, .color = t.text });
    ui.text(c, news.description, .{ .size = 14, .color = t.muted });
    c.end();
    const a = c.open(.{ .height = .{ .px = 32 }, .padding = .xy(14, 0), .justify = .center, .radius = 16, .background = if (opts.look.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.12 } else .{ .a = 0.1 }, .control = true }, "action");
    const it = c.interact(a, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    ui.text(c, news.action, .{ .size = 13, .weight = .semibold, .color = t.text });
    c.end();
    c.end();
    if (it.clicked and s.leaving == null) {
        s.leaving = c.time;
        c.changed = true;
    }
    return it.clicked;
}
