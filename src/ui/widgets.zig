//! Layout and the basic widgets: boxes, text, buttons, checkboxes, toggles,
//! sliders, progress bars, segmented controls. Every widget is made of
//! boxes, styled from the theme and animated toward its state.
const std = @import("std");
const types = @import("types.zig");
const oklch = @import("oklch.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const Interaction = ctx_mod.Interaction;
const Color = types.Color;
const Style = types.Style;

/// Gives the next box a key, so its id (and its animations, scroll, caret)
/// follow it when boxes before it come and go: items of lists.
pub fn key(c: *Context, k: []const u8) void {
    c.next_key = k;
}

/// Keys the next box by any value Zig compares (`Context.keyed`): an
/// item's pointer, an id, a struct of ids, an enum.
pub fn keyed(c: *Context, k: anytype) void {
    c.keyed(k);
}

pub fn column(c: *Context, style: Style) void {
    var s = style;
    s.direction = .column;
    _ = c.open(s, null);
}

pub fn row(c: *Context, style: Style) void {
    var s = style;
    s.direction = .row;
    _ = c.open(s, null);
}

/// Closes the box `column`, `row`, `card`, `scroll` or `pressable` opened.
pub fn end(c: *Context) void {
    c.end();
}

/// A box that reports the pointer: open it, read the interaction, add
/// children, then `end`. `hover` replaces the background while hovered.
pub fn pressable(c: *Context, style: Style, hover: ?Color) Interaction {
    const i = c.open(style, null);
    const it = c.interact(i, .{ .focusable = style.control, .keys = style.control });
    focusRing(c, i, it);
    if (hover) |h| {
        const t = c.animate(it.id, 0, if (it.hovered) 1 else 0, 18);
        const base = style.background orelse h.alpha(0);
        c.node(i).style.background = base.mix(h, t);
    }
    return it;
}

/// The ring of a control that has the keyboard's focus (from Tab).
pub fn focusRing(c: *Context, index: u32, it: Interaction) void {
    if (!it.focused or !c.focus_visible) return;
    const n = c.node(index);
    n.style.border = c.theme.ring;
    n.style.border_width = 2;
    if (n.style.radius == 0) n.style.radius = 6;
}

/// A surface for grouping: background, rounded corners, a soft shadow.
pub fn card(c: *Context, style: Style) void {
    var s = style;
    if (s.background == null) s.background = c.theme.surface;
    if (s.radius == 0) s.radius = 12;
    if (s.shadow == null) s.shadow = .{ .color = c.theme.shadow, .blur = 16, .y = 4 };
    if (std.meta.eql(s.padding, types.Edges{})) s.padding = .all(16);
    _ = c.open(s, null);
}

/// A box whose children scroll vertically.
pub fn scroll(c: *Context, style: Style) void {
    var s = style;
    s.scroll = true;
    s.direction = .column;
    _ = c.open(s, null);
}

/// Takes the free room along its parent's main axis.
pub fn spacer(c: *Context) void {
    _ = c.leaf(.{ .grow = 1 }, .none, null);
}

pub fn divider(c: *Context) void {
    _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1 }, .background = c.theme.border }, .none, null);
}

pub fn text(c: *Context, str: []const u8, style: types.TextStyle) void {
    const color = style.color orelse c.theme.text;
    const width: types.Length = if (style.wrap) .fill else .auto;
    _ = c.textLeaf(width, str, &style, color, &.{}, false);
}

/// Text whose byte ranges `spans` have colors of their own (ANSI output,
/// syntax highlighting).
pub fn richText(c: *Context, str: []const u8, spans: []const types.Span, style: types.TextStyle) void {
    const color = style.color orelse c.theme.text;
    const width: types.Length = if (style.wrap) .fill else .auto;
    _ = c.textLeaf(width, str, &style, color, spans, false);
}

pub fn textf(c: *Context, style: types.TextStyle, comptime fmt: []const u8, args: anytype) void {
    // Printed into the frame's memory: the leaf keeps it as it is.
    const color = style.color orelse c.theme.text;
    const width: types.Length = if (style.wrap) .fill else .auto;
    _ = c.textLeaf(width, c.print(fmt, args), &style, color, &.{}, true);
}

pub const IconOptions = struct {
    size: f32 = 16,
    /// A square box the symbol is centered in, so symbols of different
    /// widths line up; the symbol's own size when null.
    frame: ?f32 = null,
    weight: types.Weight = .regular,
    color: ?Color = null,
};

/// An icon by name: the app's (`ui.app_icons`), Lucide's for an SF
/// Symbol's name (`ui.lucide_symbols`), or the SF Symbol (macOS) or
/// myzig's line icon (`atlas_svg.zig` says which).
/// `ui.icon(c, "star.fill", .{ .color = c.theme.accent })`.
pub fn icon(c: *Context, name: []const u8, opts: IconOptions) void {
    const style: Style = if (opts.frame) |f| .{ .width = .{ .px = f }, .height = .{ .px = f } } else .{};
    _ = c.leaf(style, .{ .icon = .{ .name = name, .size = opts.size, .weight = opts.weight, .color = opts.color orelse c.theme.text } }, null);
}

pub const ImageOptions = struct {
    /// Names the picture: the same key is decoded once.
    key: []const u8,
    /// The encoded picture (PNG; on macOS anything ImageIO reads), kept by
    /// the caller while it is shown.
    bytes: []const u8,
    /// The most room it takes, in points; it keeps its proportions and is
    /// never drawn larger than its pixels at 2×.
    max_width: f32 = 480,
    max_height: f32 = 360,
    radius: f32 = 8,
    /// How its corners curve (`Style.corners`).
    corners: types.Corners = .circular,
    opacity: f32 = 1,
    /// What it shows, for assistive technology; unnamed pictures are decoration.
    label: []const u8 = "",
    /// The part of the picture shown, in its own pixels (a sprite of a
    /// sheet): it is sized from this part. All of it when null.
    source: ?types.Rect = null,
    /// Draws its pixels as squares (nearest texel, as CSS's
    /// `image-rendering: pixelated`), for pixel art scaled up.
    pixelated: bool = false,
    /// Its size in points; from its pixels (at 2×) when null, within the
    /// maxima.
    size: ?types.Size = null,
};

/// A picture; false (and nothing drawn) if it can't be decoded. Sized
/// from its header where it has one; a large one decodes on a thread and
/// shows a faint box until it is in, and one shown small keeps only the
/// pixels it shows.
pub fn image(c: *Context, opts: ImageOptions) bool {
    const images = @import("images.zig");
    const base = images.Images.key(opts.key);
    // Its size in pixels: from its header, else decoded now.
    const dims: images.Dims = images.headerDims(opts.bytes) orelse d: {
        const e = c.text.images.info(base, opts.bytes) orelse return false;
        break :d .{ .w = e.width, .h = e.height };
    };
    const src: ?[4]f32 = if (opts.source) |r| .{ r.x, r.y, r.w, r.h } else null;
    const w: f32 = (if (opts.source) |r| r.w else @as(f32, @floatFromInt(dims.w))) / 2;
    const h: f32 = (if (opts.source) |r| r.h else @as(f32, @floatFromInt(dims.h))) / 2;
    const s = @min(1, @min(opts.max_width / @max(w, 1), opts.max_height / @max(h, 1)));
    const size = opts.size orelse types.Size{ .w = @round(w * s), .h = @round(h * s) };
    // A sprite's source is in the sheet's own pixels, and pixel art keeps
    // its pixels: those are kept whole.
    const side = if (opts.source != null or opts.pixelated) images.max_side else images.fitSide(@max(size.w, size.h), c.scale);
    const k = images.sideKey(base, side);
    var pending = false;
    switch (c.text.images.lookup(k, opts.bytes, side)) {
        .failed => return false,
        .pending => {
            pending = true;
            // Drawn once the thread is done.
            c.frameIn(1.0 / 60.0);
        },
        .ready => {},
    }
    const i = c.leaf(.{ .width = .{ .px = size.w }, .height = .{ .px = size.h }, .radius = opts.radius, .corners = opts.corners, .background = if (pending) c.theme.text.alpha(0.06) else null }, .{ .image = .{ .key = k, .bytes = opts.bytes, .opacity = opts.opacity, .source = src, .pixelated = opts.pixelated, .side = side } }, null);
    if (opts.label.len > 0) c.describe(c.node(i).id, .{ .role = .image, .label = opts.label });
    return true;
}

/// A picture's size in pixels: from its header, else decoded (and kept)
/// by its key; null when it doesn't decode.
pub fn imageSize(c: *Context, name: []const u8, bytes: []const u8) ?types.Size {
    if (@import("images.zig").headerDims(bytes)) |d| return .{ .w = @floatFromInt(d.w), .h = @floatFromInt(d.h) };
    const e = c.text.images.info(@import("images.zig").Images.key(name), bytes) orelse return null;
    return .{ .w = @floatFromInt(e.width), .h = @floatFromInt(e.height) };
}

pub fn heading(c: *Context, str: []const u8) void {
    if (c.access.enabled) c.describe(c.peekId(null), .{ .role = .heading, .level = 1 });
    text(c, str, .{ .size = 22, .weight = .bold });
}

pub fn label(c: *Context, str: []const u8) void {
    text(c, str, .{ .size = 13, .color = c.theme.muted });
}

pub const ButtonVariant = enum { primary, secondary, ghost, danger };

pub const ButtonOptions = struct {
    variant: ButtonVariant = .secondary,
    width: types.Length = .auto,
    size: f32 = 14,
    disabled: bool = false,
    /// An SF Symbol shown before the title (alone if the title is empty).
    icon: []const u8 = "",
};

/// A button's box, before how the pointer relates to it.
pub fn buttonStyle(opts: ButtonOptions) Style {
    return .{
        .direction = .row,
        .width = opts.width,
        .padding = .xy(opts.size, opts.size * 0.5),
        .radius = 8,
        .align_items = .center,
        .justify = .center,
        .opacity = if (opts.disabled) 0.45 else 1,
        .control = true,
    };
}

/// A button's look, `hover` and `press` of the way there (0 to 1): its
/// box's style, and the color of its title. `button` and a retained
/// island's (`retained_widgets.zig`) share it.
pub fn buttonLook(c: *Context, i: u32, it: Interaction, opts: ButtonOptions, hover: f32, press: f32) Color {
    c.node(i).style.background = ButtonHover.of(c.theme, opts.variant, press).at(hover);
    return buttonRest(c, i, it, opts, press);
}

/// A button's look but its background (its hover track's): its border,
/// shadow, focus ring, place when pressed, and its title's color.
fn buttonRest(c: *Context, i: u32, it: Interaction, opts: ButtonOptions, press: f32) Color {
    const th = c.theme;
    const n = c.node(i);
    const fg = switch (opts.variant) {
        .primary => th.accent_text,
        .danger => Color.white,
        .secondary => blk: {
            n.style.border = th.border;
            n.style.shadow = .{ .color = th.shadow.alpha(0.5), .blur = 2, .y = 1 };
            break :blk th.text;
        },
        .ghost => th.text,
    };
    focusRing(c, i, it);
    n.style.offset.y = press * 0.5;
    n.style.gap = opts.size * 0.4;
    return fg;
}

/// A button's background as hovered `t` (0 to 1) and pressed `press`: a
/// track's look (`motion.trackWith`), so a hover fades without the view.
pub const ButtonHover = struct {
    x: Color,
    y: Color = .{},
    z: Color = .{},
    press: f32,
    variant: ButtonVariant,

    pub fn of(th: @import("theme.zig").Theme, v: ButtonVariant, press: f32) ButtonHover {
        return switch (v) {
            .primary => .{ .x = th.accent, .y = th.accent_hover, .press = press, .variant = v },
            // Darker on the dark, as shadcn's: white text reads on it.
            .danger => .{ .x = if (th.dark) th.danger.mix(th.background, 0.4) else th.danger, .press = press, .variant = v },
            .secondary => .{ .x = th.surface, .y = th.surface_hover, .z = th.border, .press = press, .variant = v },
            .ghost => .{ .x = th.surface_hover, .y = th.border, .press = press, .variant = v },
        };
    }

    pub fn at(h: ButtonHover, t: f32) Color {
        return switch (h.variant) {
            .primary => h.x.mix(h.y, t * 0.6).mix(Color.black, h.press * 0.15),
            .danger => h.x.mix(Color.black, t * 0.12 + h.press * 0.15),
            .secondary => h.x.mix(h.y, t).mix(h.z, h.press * 0.5),
            .ghost => h.x.alpha(t).mix(h.y, h.press * 0.5),
        };
    }

    pub fn apply(h: ButtonHover, t: f32, n: *@import("node.zig").Node) void {
        n.style.background = h.at(t);
    }
};

/// What a button tells assistive technology.
pub fn describeButton(c: *Context, id: u64, title: []const u8, opts: ButtonOptions) void {
    // An icon alone is named by its symbol, unless the app names it.
    c.describe(id, .{ .role = .button, .disabled = opts.disabled, .label = if (title.len == 0) opts.icon else null });
}

pub fn button(c: *Context, title: []const u8, opts: ButtonOptions) Interaction {
    const i = c.open(buttonStyle(opts), null);
    defer c.end();
    var it = c.interact(i, .{ .focusable = !opts.disabled, .keys = !opts.disabled });
    describeButton(c, it.id, title, opts);
    if (opts.disabled) {
        it.clicked = false;
        it.hovered = false;
        it.pressed = false;
    }
    const press = c.animate(it.id, 1, if (it.pressed) 1 else 0, 30);
    const fg = buttonRest(c, i, it, opts, press);
    // The hover fades below the view (`motion_track.zig`).
    @import("motion_track.zig").trackWith(c, i, "hover", if (it.hovered) 1 else 0, .approach(20), ButtonHover.of(c.theme, opts.variant, press), ButtonHover.apply);
    if (it.clicked) c.changed = true;
    buttonContent(c, title, opts, fg);
    return it;
}

/// A button's icon and title.
pub fn buttonContent(c: *Context, title: []const u8, opts: ButtonOptions, fg: Color) void {
    if (opts.icon.len > 0) icon(c, opts.icon, .{ .size = opts.size, .weight = .medium, .color = fg });
    if (title.len > 0) text(c, title, .{ .size = opts.size, .weight = .medium, .color = fg });
}

/// A checkbox and its label; returns true when toggled.
pub fn checkbox(c: *Context, title: []const u8, value: *bool) bool {
    const it = pressable(c, .{ .direction = .row, .gap = 8, .align_items = .center, .control = true }, null);
    defer c.end();
    if (it.clicked) {
        value.* = !value.*;
        c.changed = true;
    }
    c.describe(it.id, .{ .role = .checkbox, .label = title, .checked = if (value.*) .on else .off });
    const t = c.animate(it.id, 0, if (value.*) 1 else 0, 22);
    const hover = c.animate(it.id, 1, if (it.hovered) 1 else 0, 20);
    const look = checkLook(c, t, hover, 5);
    _ = c.open(look.box, null);
    if (look.mark) |m| _ = c.leaf(m.style, m.content, null);
    c.end();
    text(c, title, .{});
    return it.clicked;
}

/// A box in a control, as made: its style and what it shows.
pub const Leaf = @import("textfield.zig").Leaf;

/// A checkbox's box (a radio's, with `radius` 9) and its mark, `t` of the
/// way to checked, `hover` of the way to hovered.
pub fn checkLook(c: *const Context, t: f32, hover: f32, radius: f32) struct { box: Style, mark: ?Leaf } {
    const th = c.theme;
    const box: Style = .{
        .width = .{ .px = 18 },
        .height = .{ .px = 18 },
        .radius = radius,
        .background = th.surface.mix(th.surface_hover, hover * (1 - t)).mix(th.accent, t),
        .border = th.border.mix(th.accent, t),
        .align_items = .center,
        .justify = .center,
    };
    if (t <= 0.01) return .{ .box = box, .mark = null };
    // A radio's dot grows in; a checkbox's tick fades in.
    if (radius > 5) return .{ .box = box, .mark = .{ .style = .{ .width = .{ .px = 7 * t }, .height = .{ .px = 7 * t }, .radius = 3.5 * t, .background = th.accent_text } } };
    return .{ .box = box, .mark = .{ .style = .{ .opacity = t, .offset = .{ .y = -0.5 } }, .content = .{ .text = .{
        .str = "✓",
        .style = .{ .size = 12, .weight = .bold },
        .color = th.accent_text,
    } } } };
}

/// A switch and its label; returns true when toggled.
pub fn toggle(c: *Context, title: []const u8, value: *bool) bool {
    const it = pressable(c, .{ .direction = .row, .gap = 10, .align_items = .center, .control = true }, null);
    defer c.end();
    if (it.clicked) {
        value.* = !value.*;
        c.changed = true;
    }
    c.describe(it.id, .{ .role = .switch_, .label = title, .checked = if (value.*) .on else .off });
    const t = c.animate(it.id, 0, if (value.*) 1 else 0, 16);
    const look = switchLook(c, t);
    _ = c.open(look.track, null);
    _ = c.leaf(look.knob, .none, null);
    c.end();
    text(c, title, .{});
    return it.clicked;
}

/// A switch's track and knob, `t` of the way to on.
pub fn switchLook(c: *const Context, t: f32) struct { track: Style, knob: Style } {
    const th = c.theme;
    return .{
        .track = .{
            .direction = .row,
            .width = .{ .px = 40 },
            .height = .{ .px = 24 },
            .radius = 12,
            .padding = .{ .left = 2 + t * 16, .top = 2 },
            .background = th.track.mix(th.accent, t),
        },
        .knob = .{
            .width = .{ .px = 20 },
            .height = .{ .px = 20 },
            .radius = 10,
            // On the accent it stands out as text does: a near white accent
            // would hide a near white knob.
            .background = th.knob.mix(th.accent_text, t),
            .shadow = .{ .color = .{ .a = 0.25 }, .blur = 3, .y = 1 },
        },
    };
}

pub const SliderOptions = struct {
    min: f32 = 0,
    max: f32 = 1,
    width: types.Length = .{ .px = 200 },
    /// Names it for assistive technology.
    label: []const u8 = "",
    /// Set each frame to whether the pointer holds it (a drag is under
    /// way): an app commits an expensive change, or an undo step, when it
    /// is let go.
    held: ?*bool = null,
};

/// A slider over `value`; returns true while it changes it.
pub fn slider(c: *Context, value: *f32, opts: SliderOptions) bool {
    const i = c.open(.{ .direction = .row, .width = opts.width, .height = .{ .px = 22 }, .align_items = .center, .control = true }, null);
    defer c.end();
    const it = c.interact(i, .{ .focusable = true });
    focusRing(c, i, it);
    const changed = if (sliderInput(c, it, value.*, opts)) |v| blk: {
        value.* = v;
        break :blk true;
    } else false;
    if (opts.held) |h| h.* = it.pressed;
    c.describe(it.id, .{ .role = .slider, .label = opts.label, .range = .{ .min = opts.min, .max = opts.max, .now = value.*, .step = (opts.max - opts.min) / 20 } });
    const hover = c.animate(it.id, 0, if (it.hovered or it.pressed) 1 else 0, 20);
    for (sliderLook(c, value.*, opts, hover)) |l| _ = c.leaf(l, .none, null);
    return changed;
}

const knob_size: f32 = 18;

/// The value the arrows or the pointer give a slider this frame, if it
/// changed.
pub fn sliderInput(c: *Context, it: Interaction, value: f32, opts: SliderOptions) ?f32 {
    var v = value;
    // Focused, the arrows move it by a twentieth of its range.
    if (it.focused) if (c.input.key) |k| if (k == .left or k == .right) {
        const step = (opts.max - opts.min) / 20;
        v = std.math.clamp(v + if (k == .right) step else -step, @min(opts.min, opts.max), @max(opts.min, opts.max));
    };
    if (it.pressed) if (it.rect) |r| {
        const t = std.math.clamp((c.input.mouse.x - r.x - knob_size / 2) / @max(1, r.w - knob_size), 0, 1);
        v = opts.min + t * (opts.max - opts.min);
    };
    if (v == value) return null;
    c.changed = true;
    return v;
}

/// A slider's filled track, knob and empty track at `value`, `hover` of
/// the way to hovered.
pub fn sliderLook(c: *const Context, value: f32, opts: SliderOptions, hover: f32) [3]Style {
    const th = c.theme;
    const t = std.math.clamp((value - opts.min) / (opts.max - opts.min), 0, 1);
    return .{ .{ .grow = t, .height = .{ .px = 4 }, .radius = 2, .background = th.accent }, .{
        .width = .{ .px = knob_size },
        .height = .{ .px = knob_size },
        .radius = knob_size / 2,
        .background = th.knob,
        .border = th.border.mix(th.accent, hover),
        .shadow = .{ .color = .{ .a = 0.2 + 0.1 * hover }, .blur = 3 + 2 * hover, .y = 1 },
    }, .{ .grow = 1 - t, .height = .{ .px = 4 }, .radius = 2, .background = th.track } };
}

/// A bar filled to `value`, between 0 and 1, easing toward it.
pub fn progress(c: *Context, value: f32, width: types.Length) void {
    const th = c.theme;
    const id = c.peekId(null);
    const t = c.animate(id, 0, std.math.clamp(value, 0, 1), 10);
    _ = c.open(.{ .direction = .row, .width = width, .height = .{ .px = 6 }, .radius = 3, .background = th.track }, null);
    defer c.end();
    c.describeOpen(.{ .role = .progress, .range = .{ .min = 0, .max = 1, .now = std.math.clamp(value, 0, 1) } });
    _ = c.leaf(.{ .grow = t, .radius = 3, .height = .fill, .background = th.accent }, .none, null);
    _ = c.leaf(.{ .grow = 1 - t }, .none, null);
}

/// One choice out of `options`; returns true when the choice changes.
pub fn segmented(c: *Context, options: []const []const u8, selected: *usize) bool {
    const th = c.theme;
    _ = c.open(.{ .direction = .row, .padding = .all(2), .radius = 9, .background = th.track, .gap = 2 }, null);
    defer c.end();
    c.describeOpen(.{ .role = .radio_group });
    var changed = false;
    for (options, 0..) |opt, idx| {
        const it = pressable(c, .{ .padding = .xy(14, 5), .radius = 7, .align_items = .center, .control = true }, null);
        defer c.end();
        if (it.clicked and selected.* != idx) {
            selected.* = idx;
            changed = true;
            c.changed = true;
        }
        c.describe(it.id, .{ .role = .radio, .checked = if (selected.* == idx) .on else .off, .selected = selected.* == idx, .pos_in_set = @intCast(idx + 1), .set_size = @intCast(options.len) });
        const t = c.animate(it.id, 0, if (selected.* == idx) 1 else 0, 20);
        const hover = c.animate(it.id, 1, if (it.hovered) 1 else 0, 20);
        const n = c.node(c.stack.items[c.stack.items.len - 1]);
        n.style.background = th.surface.alpha(t + hover * 0.35 * (1 - t));
        if (t > 0.01) n.style.shadow = .{ .color = th.shadow.alpha(t), .blur = 3, .y = 1 };
        text(c, opt, .{ .size = 13, .weight = if (selected.* == idx) .semibold else .regular });
    }
    return changed;
}

/// A key combination drawn as a key cap: `ui.kbd(c, ui.keys.label("⌘P"))`.
pub fn kbd(c: *Context, str: []const u8) void {
    const th = c.theme;
    _ = c.open(.{ .padding = .xy(5, 1), .radius = 4, .background = th.text.alpha(0.06), .border = th.text.alpha(0.12), .min_width = 18, .align_items = .center }, null);
    defer c.end();
    // The cap's shade under the muted gray, on a card or the page.
    const caps = [_]Color{ th.surface.mix(th.text, 0.06), th.background.mix(th.text, 0.06) };
    text(c, str, .{ .size = 10.5, .weight = .medium, .color = oklch.legible(th.muted, &caps, 4.6) });
}

/// A small rounded label.
pub fn badge(c: *Context, str: []const u8, color: Color) void {
    _ = c.open(.{ .padding = .xy(8, 2), .radius = 10, .background = color.alpha(0.15) }, null);
    defer c.end();
    // Its tint on a card or the page, under the color as text.
    const th = c.theme;
    const tints = [_]Color{ th.surface.mix(color, 0.15), th.background.mix(color, 0.15) };
    text(c, str, .{ .size = 11, .weight = .semibold, .color = oklch.legible(color, &tints, 4.6) });
}
