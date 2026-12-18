//! The kit's dropdown menu, menu and popover: each a button of glass that
//! becomes its panel. By default the button's own glass grows into the
//! panel wherever it lies (`grow.zig`, the kit's Menu); with `over` the
//! button unfolds into a panel over itself (`morph.zig`, its Dropdown
//! Menu and Popover). Opened or shut by a key, the panel is there or gone
//! at once, as the kit's: a key is pressed many times a day.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const morph = @import("morph.zig");
const grow = @import("grow.zig");
const glow = @import("glow.zig");
const Tokens = controls.Tokens;

pub const PopupState = struct {
    open: bool = false,
    /// The panel's content box, whose size the glass grows to.
    inner: u64 = 0,
    /// The trigger's id (its box: `c.rects.get(s.trigger)`).
    trigger: u64 = 0,
    /// The springs of a popup that opens `over` its trigger.
    morph: morph.Springs = .{},
    /// The springs of one that grows out of it.
    grow: grow.Springs = .{},
    /// The light of a press on the trigger.
    light: glow.Light = .{},
    held: bool = false,
    /// The trigger's label coming back letter by letter since this time
    /// (a morphing trigger's, once its panel is back in).
    spelled: ?f64 = null,
    /// The submenu open, its row, and how far in it is.
    sub: ?usize = null,
    sub_row: u64 = 0,
    sub_box: u64 = 0,
    /// The frame its springs last stepped (a frame built again steps them once).
    stepped: f64 = -1,
    /// Where the pointer was when it opened: a row lights under the
    /// pointer once it has moved (the kit's highlight follows a move).
    opened_at: ui.Point = .{},

    /// The time to step its springs by this pass of the view.
    pub fn dt(s: *PopupState, c: *ui.Context) f32 {
        if (s.stepped == c.time) return 0;
        s.stepped = c.time;
        return @min(c.dt, 0.05);
    }

    /// A press outside the panel `panel` and the submenu.
    pub fn pressedOutside(s: *const PopupState, c: *ui.Context, panel: u64) bool {
        return c.pressedOutside(panel) and (s.sub == null or c.pressedOutside(s.sub_box));
    }
};

pub const Trigger = struct {
    label: []const u8 = "",
    /// An SVG document before the label.
    icon: ?[]const u8 = null,
    /// A chevron after it, as a select's and a dropdown's.
    chevron: bool = false,
    /// The label is a placeholder: drawn faint.
    placeholder: bool = false,
    width: ui.Length = .auto,
    height: f32 = 40,
    /// A round button (an icon alone).
    round: bool = false,
    weight: ui.Weight = .medium,
    size: f32 = 15,
    /// Its room at each side.
    padding: f32 = 20,
};

pub const PopupOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    /// The panel's width (0: the trigger's).
    width: f32 = 176,
    /// The panel's side of the trigger, and its alignment on it.
    above: bool = false,
    center: bool = false,
    gap: f32 = 8,
    /// The panel's room inside, and between what is in it.
    padding: f32 = 6,
    spacing: f32 = 0,
    /// The panel's height, if known before it is laid out (`menu` knows
    /// it): else the glass waits a frame for it.
    height: f32 = 0,
    /// The trigger itself becomes the panel, centred on it (the kit's
    /// `over="center"`, MORPH): see `morph.zig`.
    over: bool = false,
    key: []const u8 = "liquid.popup",
};

/// An open panel: fill it, then `end`.
pub const Panel = struct {
    c: *ui.Context,
    /// How far open, 0 to 1 (more while it overshoots).
    open: f32,
    /// Boxes to close.
    ends: u8 = 2,

    pub fn end(p: Panel) void {
        for (0..p.ends) |_| p.c.end();
    }
};

/// The trigger and the panel it becomes while open (null while it is
/// shut). Pressing the trigger opens and shuts it; a press outside or
/// Escape shuts it.
pub fn popup(c: *ui.Context, s: *PopupState, trigger: Trigger, opts: PopupOptions) ?Panel {
    if (opts.over) return morph.popup(c, s, trigger, opts);
    return grow.popup(c, s, trigger, opts);
}

/// What the trigger's box did this frame.
pub const Pressed = struct {
    box: u32,
    it: ui.Interaction,
    /// Opened or shut by a key: no motion.
    by_key: bool,
};

/// Opens the trigger's box (close it with `c.end()`) and takes its
/// presses: a click toggles the popup, Escape shuts it. A press lights it.
pub fn press(c: *ui.Context, s: *PopupState, trigger: Trigger, opts: PopupOptions, morphs: bool) Pressed {
    const h = trigger.height;
    const b = c.open(.{
        .direction = .row,
        .width = if (trigger.round) .{ .px = h } else trigger.width,
        .height = .{ .px = h },
        .gap = 8,
        .padding = if (trigger.round) .{} else .xy(trigger.padding, 0),
        .radius = h / 2,
        .align_items = .center,
        .justify = .center,
        .control = true,
    }, opts.key);
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    var by_key = false;
    if (it.clicked) {
        s.open = !s.open;
        s.opened_at = c.input.mouse;
        by_key = !c.input.released;
        c.changed = true;
    }
    if (s.open and c.input.key == .escape) {
        s.open = false;
        by_key = true;
        c.changed = true;
    }
    if (it.pressed and !s.held) if (it.rect) |r| {
        // The light lands where pressed, kept in the trigger's box.
        const at = [2]f32{ std.math.clamp(c.input.mouse.x - r.x - r.w / 2, -r.w / 2, r.w / 2), std.math.clamp(c.input.mouse.y - r.y - r.h / 2, -r.h / 2, r.h / 2) };
        s.light.press(at, morphs and !s.open, glow.tuneFor(morphs, r.w, r.h));
    };
    s.held = it.pressed;
    s.trigger = it.id;
    return .{ .box = b, .it = it, .by_key = by_key };
}

/// How a trigger's label shows: its opacity (`icons`: its icons'), its
/// blur, and how long ago it started to come back letter by letter.
pub const Label = struct {
    alpha: f32 = 1,
    icons: f32 = 1,
    blur: f32 = 0,
    spell: ?f32 = null,
};

/// The trigger's icon, label and chevron in `color`'s tone at `alpha`,
/// softened by `blur`. `spell`: the label comes back letter by letter,
/// this many seconds in (the kit's GlassPopupText: each letter 0.4 s,
/// 0.01 s after the one before, out of a 10 point blur and the dark).
pub fn label(c: *ui.Context, trigger: Trigger, t: Tokens, look: Label) void {
    const alpha = look.alpha;
    const blur = look.blur;
    const spell = look.spell;
    const text_color = if (trigger.placeholder) t.muted else t.text;
    if (trigger.icon) |svg| icon(c, svg, shade(t.text, letter(spell, 0)[1]).alpha(look.icons * letter(spell, 0)[0]), blur + letter(spell, 0)[2]);
    if (trigger.label.len > 0) {
        if (spell != null and spell.? < 0.4 + 0.01 * @as(f32, @floatFromInt(trigger.label.len))) {
            _ = c.open(.{ .direction = .row }, "liquid.spell");
            var view = std.unicode.Utf8View.initUnchecked(trigger.label);
            var chars = view.iterator();
            var n: usize = 0;
            // Letters whose blurs are within a step of each other share
            // one blurred box: a blur is drawn once for the box (the CPU
            // renderer blurs each box apart), and so near a blur shows no
            // step. A letter not yet to be seen takes none.
            var group: ?f32 = null;
            while (chars.nextCodepointSlice()) |ch| : (n += 1) {
                const k = letter(spell, n);
                const a = if (alpha * k[0] < 0.03) 0 else alpha * k[0];
                const b = blur + k[2];
                const q: ?f32 = if (a == 0 or b * c.scale < 1) null else @max(@round(b / blur_step), 1) * blur_step;
                if (group != q) {
                    if (group != null) c.end();
                    if (q) |v| {
                        c.keyed(n);
                        _ = c.open(.{ .direction = .row, .blur = v }, null);
                    }
                    group = q;
                }
                c.keyed(n);
                ui.text(c, ch, .{ .size = trigger.size, .weight = trigger.weight, .color = shade(text_color, k[1]).alpha(a) });
            }
            if (group != null) c.end();
            c.end();
        } else {
            if (blur > 0) _ = c.open(.{ .blur = blur }, "liquid.label");
            ui.text(c, trigger.label, .{ .size = trigger.size, .weight = trigger.weight, .color = text_color.alpha(alpha) });
            if (blur > 0) c.end();
        }
    }
    if (trigger.chevron) icon(c, ui.lucide.svg("chevron-down"), shade(t.text, letter(spell, 0)[1]).alpha(0.6 * look.icons * letter(spell, 0)[0]), blur + letter(spell, 0)[2]);
}

/// How far apart (points) blurs of letters spelled together are drawn.
const blur_step = 1;

/// A 16 point icon in `color`, softened by `blur`.
fn icon(c: *ui.Context, svg: []const u8, color: ui.Color, blur_in: f32) void {
    const blur = if (color.a < 0.03 or blur_in * c.scale < 0.5) 0 else blur_in;
    if (blur > 0) _ = c.open(.{ .blur = blur }, null);
    _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = color });
    if (blur > 0) c.end();
}

/// Letter `n` of a label spelled `spell` seconds ago: its opacity,
/// brightness and blur (CSS's ease-out over 0.4 s).
fn letter(spell: ?f32, n: usize) [3]f32 {
    const since = spell orelse return .{ 1, 1, 0 };
    const u = std.math.clamp((since - 0.01 * @as(f32, @floatFromInt(n))) / 0.4, 0, 1);
    const e = easeOut(u);
    return .{ e, e, 10 * (1 - e) };
}

/// CSS's `ease-out`, cubic-bezier(0, 0, 0.58, 1), at time `x`.
pub fn easeOut(x: f32) f32 {
    return ui.motion.Easing.cubicBezier(0, 0, 0.58, 1).at(x);
}

/// `color` at brightness `k` (CSS's brightness(): toward black).
fn shade(color: ui.Color, k: f32) ui.Color {
    return .{ .r = color.r * k, .g = color.g * k, .b = color.b * k, .a = color.a };
}

/// The trigger's glass at rest, swelling under the pointer: its scale.
pub fn swell(c: *ui.Context, it: ui.Interaction, still: bool) f32 {
    return ui.motion.animateTo(c, it.id, "liquid.swell", if (still) 1 else if (it.pressed) 1.06 else if (it.hovered) 1.03 else 1, material.spring(16, 0.6));
}

/// The trigger's glass: GlassButton's, a 60% tint of the page's own
/// colour (near black on a dark page).
pub fn glass(dark: bool) material.Material {
    var m = pieces.pill(dark);
    if (dark) m.tint = .{ .r = 0.02, .g = 0.02, .b = 0.025, .a = 0.6 };
    return m;
}

/// The kit's surface glass (CARD): a 60% tint that its frost carries most
/// of the way, bent only close to its edge, with no light of its own but
/// a hairline at its edge (white on dark glass).
pub fn card(dark: bool) material.Material {
    var m = glass(dark);
    m.tint = if (dark) .{ .a = 0.5 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.84 };
    m.blur = 10;
    m.bend = 0.12;
    m.bend_max = 5;
    m.band_max = 5;
    m.dispersion = 0;
    m.sheen = 0;
    m.shade = 0;
    m.rim = 0.3;
    m.rim_light = if (dark) 0.8 else 0;
    m.saturation = 1.5;
    m.shadow = null;
    return m;
}

/// The card's own shadow, as strong as `k`.
pub fn cardShadow(dark: bool, k: f32) ui.Shadow {
    return if (dark) .{ .color = .{ .a = 0.34 * k }, .blur = 55, .y = 22 } else .{ .color = .{ .a = 0.105 * k }, .blur = 48, .y = 20 };
}

pub const Item = struct {
    label: []const u8 = "",
    icon: ?[]const u8 = null,
    /// A check after it: the chosen option of a select.
    checked: bool = false,
    /// Painted red: an action that destroys.
    destructive: bool = false,
    /// A hairline between items, not an item.
    separator: bool = false,
    /// A submenu, opened from this row.
    items: []const Item = &.{},
};

/// The kit's red for an item that destroys: red-600, red-400 on dark glass.
pub fn red(dark: bool) ui.Color {
    return if (dark) .hex(0xf87171) else .hex(0xdc2626);
}

/// A hairline between items (the kit's `mx-3.5 my-1 h-px bg-current/15`).
pub fn separator(c: *ui.Context, tokens: Tokens) void {
    _ = c.open(.{ .width = .fill, .padding = .xy(14, 4) }, "liquid.separator");
    _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1 }, .background = tokens.text.alpha(0.15) }, .none, null);
    c.end();
}

/// An item of a panel; true when it was clicked.
pub fn item(c: *ui.Context, it_: Item, tokens: Tokens, dark: bool) bool {
    return row(c, it_, tokens, dark, false, false, false).clicked;
}

/// A soft round button in the panel's tone (the kit's GlassPopoverClose,
/// `quiet`): true when it was clicked.
pub fn quiet(c: *ui.Context, it_: Item, tokens: Tokens) bool {
    const r = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 40 }, .padding = .xy(16, 0), .gap = 8, .radius = 20, .align_items = .center, .control = true }, it_.label);
    const it = c.interact(r, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    c.node(r).style.background = tokens.text.alpha(if (it.hovered) 0.15 else 0.1);
    const k = ui.motion.animateTo(c, it.id, "liquid.quiet", if (it.pressed) 0.97 else 1, .curve(0.15, .ease_in_out));
    if (k != 1) c.node(r).style.transform = .scaling(k, k);
    if (it_.icon) |svg| _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = tokens.text });
    ui.text(c, it_.label, .{ .size = 14, .weight = .semibold, .color = tokens.text });
    c.end();
    return it.clicked;
}

/// An item's row (the kit's ROW: 40 high, 14 in, its corners 16), lit
/// while the pointer is on it or `lit`.
fn row(c: *ui.Context, it_: Item, tokens: Tokens, dark: bool, lit: bool, still: bool, shut: bool) ui.Interaction {
    const r = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 40 }, .padding = .xy(14, 0), .gap = 10, .radius = 16, .align_items = .center, .control = true }, it_.label);
    const it = c.interact(r, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    const color = if (it_.destructive) red(dark) else tokens.text;
    if ((it.hovered and !still and !shut) or lit) c.node(r).style.background = tokens.text.alpha(0.1);
    if (it_.icon) |svg| _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = color });
    ui.text(c, it_.label, .{ .size = 15, .weight = .medium, .color = color });
    if (it_.checked or it_.items.len > 0) {
        _ = c.leaf(.{ .grow = 1, .min_width = 16 }, .none, "gap");
        if (it_.checked) _ = ui.svg(c, ui.lucide.svg("check"), .{ .width = 16, .height = 16, .crisp = true, .color = color });
        if (it_.items.len > 0) _ = ui.svg(c, ui.lucide.svg("chevron-right"), .{ .width = 16, .height = 16, .crisp = true, .color = color.alpha(0.5) });
    }
    c.end();
    return it;
}

/// What was picked in a menu: an item, or an item of its submenu.
pub const Pick = struct { item: usize, sub: ?usize = null };

/// A menu of actions under a trigger: returns what was picked, if anything.
/// Separators and submenus are items too (`Item.separator`, `Item.items`).
pub fn menu(c: *ui.Context, s: *PopupState, trigger: Trigger, items: []const Item, opts: PopupOptions) ?Pick {
    var hit: ?Pick = null;
    var o = opts;
    o.height = 2 * opts.padding;
    for (items) |x| o.height += if (x.separator) 9 else 40;
    if (popup(c, s, trigger, o)) |p| {
        const still = c.input.mouse.x == s.opened_at.x and c.input.mouse.y == s.opened_at.y;
        for (items, 0..) |x, k| {
            c.keyed(k);
            if (x.separator) {
                separator(c, opts.tokens);
                continue;
            }
            const it = row(c, x, opts.tokens, opts.dark, s.sub == k, still, !s.open);
            const want: ?usize = if (x.items.len > 0) k else null;
            if (it.hovered and !still and s.open and s.sub != want) {
                // A row with a submenu opens it; any other shuts the one open.
                s.sub = want;
                s.sub_row = it.id;
                c.changed = true;
            }
            if (it.clicked and s.open) {
                if (x.items.len > 0) {
                    s.sub = k;
                    s.sub_row = it.id;
                } else {
                    hit = .{ .item = k };
                    s.open = false;
                }
                c.changed = true;
            }
        }
        p.end();
    }
    if (submenu(c, s, items, opts)) |k| {
        hit = .{ .item = s.sub.?, .sub = k };
        s.open = false;
        c.changed = true;
    }
    if (!s.open) s.sub = null;
    return hit;
}

/// The open submenu: a card of the same glass beside its row, 8 points
/// clear of the menu's edge and its first row level with the row. It
/// fades and scales in from 0.97 over 0.15 s (cubic-bezier(.23, 1, .32,
/// 1)), and out over 0.1 s.
fn submenu(c: *ui.Context, s: *PopupState, items: []const Item, opts: PopupOptions) ?usize {
    const id = s.sub_row;
    const k = s.sub;
    const shown = k != null and s.open;
    const t = ui.motion.animateTo(c, id, "liquid.sub", if (shown) 1 else 0, .curve(if (shown) 0.15 else 0.1, .cubicBezier(0.23, 1, 0.32, 1)));
    if (t <= 0.001 and !shown) return null;
    const r = c.rects.get(id) orelse return null;
    const list = items[k orelse return null].items;
    const scale = 0.97 + 0.03 * t;
    const box = c.openOverlay(.{ .absolute = true, .offset = .{ .x = r.x + r.w + 14, .y = r.y - 6 }, .width = .{ .px = opts.width }, .padding = .all(6), .radius = 24, .opacity = t, .transform = .scaling(scale, scale), .transform_origin = .{ .x = 0, .y = 0 } }, "liquid.submenu");
    var m = card(opts.dark);
    m.shadow = cardShadow(opts.dark, 1);
    material.apply(c, box, m, .{});
    s.sub_box = c.interact(box, .{}).id;
    var hit: ?usize = null;
    for (list, 0..) |x, n| {
        c.keyed(n);
        if (x.separator) {
            separator(c, opts.tokens);
            continue;
        }
        if (row(c, x, opts.tokens, opts.dark, false, false, !shown).clicked and shown) hit = n;
    }
    c.end();
    return hit;
}
