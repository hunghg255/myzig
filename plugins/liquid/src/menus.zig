//! The kit's select, dropdown menu, menu and popover: each a button of
//! glass whose glass grows out of it into the panel, as one body, on a
//! spring, and shrinks back into it to close.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const Tokens = controls.Tokens;

/// The grow, after the kit's: ω15 ζ.72 open, a little stiffer closing.
const open_spring = material.spring(15, 0.72);
const close_spring = material.spring(20, 1);

pub const PopupState = struct {
    open: bool = false,
    /// The panel's content box, whose size the glass grows to.
    inner: u64 = 0,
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
    weight: ui.Weight = .bold,
};

pub const PopupOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    /// The panel's width (0: the trigger's).
    width: f32 = 220,
    /// The panel's side of the trigger, and its alignment on it.
    above: bool = false,
    center: bool = false,
    gap: f32 = 8,
    key: []const u8 = "liquid.popup",
};

/// An open panel: fill it, then `end`.
pub const Panel = struct {
    c: *ui.Context,
    /// How far open, 0 to 1 (more while it overshoots).
    open: f32,

    pub fn end(p: Panel) void {
        p.c.end();
        p.c.end();
    }
};

/// The trigger, and the panel its glass grows into while open (null
/// while it is shut). Pressing the trigger opens and shuts it; a press
/// outside shuts it.
pub fn popup(c: *ui.Context, s: *PopupState, trigger: Trigger, opts: PopupOptions) ?Panel {
    const t = opts.tokens;
    const h = trigger.height;
    const b = c.open(.{
        .direction = .row,
        .width = if (trigger.round) .{ .px = h } else trigger.width,
        .height = .{ .px = h },
        .gap = 8,
        .padding = if (trigger.round) .{} else .xy(16, 0),
        .radius = h / 2,
        .align_items = .center,
        .justify = if (trigger.round) .center else .start,
        .control = true,
    }, opts.key);
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    if (it.clicked) {
        s.open = !s.open;
        c.changed = true;
    }
    const o = ui.motion.animateTo(c, it.id, "liquid.open", if (s.open) 1 else 0, if (s.open) open_spring else close_spring);
    const swell = ui.motion.animateTo(c, it.id, "liquid.swell", if (it.pressed) 1.06 else if (it.hovered) 1.03 else 1, material.spring(16, 0.6));
    const shown = std.math.clamp(o, 0, 1);
    // The trigger's own glass, which leaves it as the panel grows.
    var m = pieces.pill(opts.dark);
    m.tint.a *= 1 - 0.5 * shown;
    c.node(b).style.transform = .scaling(swell, swell);
    material.apply(c, b, m, .{ .swell = 1 + (swell - 1) * 6 });
    if (trigger.icon) |svg| _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = t.text.alpha(1 - 0.6 * shown) });
    if (trigger.label.len > 0) ui.text(c, trigger.label, .{ .size = 14, .weight = trigger.weight, .color = if (trigger.placeholder) t.muted else t.text });
    if (trigger.chevron) {
        _ = c.leaf(.{ .grow = 1 }, .none, "gap");
        _ = ui.svg(c, ui.lucide.svg("chevron-down"), .{ .width = 14, .height = 14, .crisp = true, .color = t.muted });
    }
    c.end();
    const r = it.rect orelse {
        if (s.open) c.animationFrame();
        return null;
    };
    if (o < 0.01 and !s.open) return null;
    // The panel's size, as laid out last frame; a guess at first.
    const pw = if (opts.width > 0) opts.width else r.w;
    const was = c.rects.get(s.inner);
    const ph = if (was) |w| w.h else 4 * h;
    // From the trigger's box to the panel's, on the spring.
    const px = if (opts.center) r.x + r.w / 2 - pw / 2 else r.x;
    const py = if (opts.above) r.y - opts.gap - ph else r.y + r.h + opts.gap;
    const x = r.x + (px - r.x) * o;
    const y = r.y + (py - r.y) * o;
    const w = @max(8, r.w + (pw - r.w) * o);
    const gh = @max(8, r.h + (ph - r.h) * o);
    const radius = h / 2 + (18 - h / 2) * shown;
    const panel = c.openOverlay(.{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = w }, .height = .{ .px = gh }, .radius = radius, .clip = true }, "liquid.popup.panel");
    const pit = c.interact(panel, .{});
    if (s.open and c.pressedOutside(pit.id) and !it.hovered) {
        s.open = false;
        c.changed = true;
    }
    var pm = pieces.pill(opts.dark);
    pm.tint.a = if (opts.dark) 0.7 else 0.72;
    pm.blur = 10;
    pm.bend = 0.12;
    pm.shadow = .{ .color = .{ .a = (if (opts.dark) @as(f32, 0.5) else 0.16) * shown }, .blur = 30, .y = 12 };
    material.apply(c, panel, pm, .{});
    c.node(panel).style.opacity = std.math.clamp(o * 3, 0, 1);
    // The content, at the panel's own size, coming in as it opens.
    const inner = c.open(.{ .absolute = true, .width = .{ .px = pw }, .padding = .all(6), .gap = 2, .opacity = std.math.clamp((o - 0.35) / 0.5, 0, 1) }, "liquid.popup.inner");
    s.inner = c.node(inner).id;
    if (o < 0.999 or s.open != (o > 0.5)) c.animationFrame();
    return .{ .c = c, .open = o };
}

pub const Item = struct {
    label: []const u8,
    icon: ?[]const u8 = null,
    /// A check after it: the chosen option of a select.
    checked: bool = false,
};

/// An item of a panel; true when it was clicked.
pub fn item(c: *ui.Context, it_: Item, tokens: Tokens, dark: bool) bool {
    const row = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 36 }, .padding = .xy(12, 0), .gap = 10, .radius = 12, .align_items = .center, .control = true }, it_.label);
    const it = c.interact(row, .{ .focusable = true, .keys = true });
    if (it.hovered) {
        c.cursor = .hand;
        c.node(row).style.background = if (dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.1 } else .{ .a = 0.06 };
    }
    if (it_.icon) |svg| _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = tokens.text });
    ui.text(c, it_.label, .{ .size = 14, .weight = .medium, .color = tokens.text });
    if (it_.checked) {
        _ = c.leaf(.{ .grow = 1 }, .none, "gap");
        _ = ui.svg(c, ui.lucide.svg("check"), .{ .width = 15, .height = 15, .crisp = true, .color = tokens.accent });
    }
    c.end();
    return it.clicked;
}

/// A select: a field of glass with its choice (or `placeholder`) and a
/// chevron, whose list grows out of it. Returns the choice, changed when
/// one is picked.
pub fn select(c: *ui.Context, s: *PopupState, options: []const []const u8, chosen: ?usize, placeholder: []const u8, opts: PopupOptions) ?usize {
    var o = opts;
    o.width = 0;
    const label = if (chosen) |k| options[k] else placeholder;
    var pick = chosen;
    if (popup(c, s, .{ .label = label, .chevron = true, .width = .{ .px = 252 }, .height = 44, .weight = .medium }, o)) |p| {
        for (options, 0..) |l, k| {
            c.keyed(k);
            if (item(c, .{ .label = l, .checked = chosen == k }, opts.tokens, opts.dark)) {
                pick = k;
                s.open = false;
                c.changed = true;
            }
        }
        p.end();
    }
    return pick;
}

/// A menu of actions under a trigger: returns the item picked, if one was.
pub fn menu(c: *ui.Context, s: *PopupState, trigger: Trigger, items: []const Item, opts: PopupOptions) ?usize {
    var hit: ?usize = null;
    if (popup(c, s, trigger, opts)) |p| {
        for (items, 0..) |x, k| {
            c.keyed(k);
            if (item(c, x, opts.tokens, opts.dark)) {
                hit = k;
                s.open = false;
                c.changed = true;
            }
        }
        p.end();
    }
    return hit;
}
