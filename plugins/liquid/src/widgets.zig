//! Cards, badges and groups of liquid glass.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const Material = material.Material;

pub const CardOptions = struct {
    material: Material = .frost,
    radius: f32 = 28,
    padding: f32 = 24,
    gap: f32 = 8,
    key: ?[]const u8 = null,
};

/// Opens a card of glass: `style` places and sizes it (its radius,
/// padding and gap come from `opts`); close it with `c.end()`.
pub fn card(c: *ui.Context, style: ui.Style, opts: CardOptions) u32 {
    var st = style;
    st.radius = opts.radius;
    st.padding = .all(opts.padding);
    st.gap = opts.gap;
    return material.pane(c, st, opts.material, opts.key);
}

pub const BadgeOptions = struct {
    material: Material = .{
        .tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.2 },
        .blur = 4,
        .bend = 0.3,
        .band = 0.22,
        .sheen = 0.14,
        .rim_light = 0.5,
        .shadow = .{ .color = .{ .a = 0.16 }, .blur = 12, .y = 4 },
    },
    size: f32 = 12,
    color: ui.Color = .white,
    key: ?[]const u8 = null,
};

/// A small pill of glass with a word on it.
pub fn badge(c: *ui.Context, label: []const u8, opts: BadgeOptions) void {
    _ = material.pane(c, .{ .padding = .xy(12, 5), .radius = opts.size + 5 }, opts.material, opts.key);
    ui.text(c, label, .{ .size = opts.size, .weight = .bold, .color = opts.color });
    c.end();
}

/// The lens's travel, after the kit's slide: ω14 ζ.75.
pub const slide_spring = material.spring(14, 0.75);

pub const GroupOptions = struct {
    material: Material = .frost,
    /// Each item's width and height.
    item_width: f32 = 104,
    item_height: f32 = 44,
    size: f32 = 15,
    color: ui.Color = .white,
    key: []const u8 = "liquid.group",
};

/// A row of choices on one pane; the chosen one under a lens that slides
/// to it on a spring, swelling and clearing as it goes, and bending the
/// labels it passes. Returns the choice, changed when one is clicked.
pub fn group(c: *ui.Context, labels: []const []const u8, chosen: usize, opts: GroupOptions) usize {
    const iw = opts.item_width;
    const ih = opts.item_height;
    const pad: f32 = 6;
    const n: f32 = @floatFromInt(labels.len);
    var pick = chosen;
    const outer = material.pane(c, .{
        .width = .{ .px = iw * n + 2 * pad },
        .height = .{ .px = ih + 2 * pad },
        .radius = (ih + 2 * pad) / 2,
        .padding = .all(pad),
        .direction = .row,
    }, opts.material, opts.key);
    defer c.end();
    for (labels, 0..) |l, k| {
        c.keyed(k);
        const b = c.open(.{ .width = .{ .px = iw }, .height = .{ .px = ih }, .align_items = .center, .justify = .center, .control = true }, null);
        const it = c.interact(b, .{ .focusable = true, .keys = true });
        if (it.hovered) c.cursor = .hand;
        if (it.clicked and k != chosen) {
            pick = k;
            c.changed = true;
        }
        ui.text(c, l, .{ .size = opts.size, .weight = if (k == chosen) .bold else .regular, .color = opts.color });
        c.end();
    }
    // The lens, after the labels so that it bends them.
    const id = c.node(outer).id;
    const goal = @as(f32, @floatFromInt(chosen)) * iw;
    const x = ui.motion.animateTo(c, id, "liquid.x", goal, slide_spring);
    const going = @abs(x - goal) > 0.06 * iw;
    const o = ui.motion.animateTo(c, id, "liquid.open", if (going) 1 else 0, material.spring(16, 0.6));
    const w = iw * (1 + 0.10 * o);
    const h = ih * (1 + 0.22 * o);
    var m = opts.material;
    m.tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.22 * (1 - std.math.clamp(o, 0, 1)) };
    m.blur = 0;
    m.bend = 0.06 + 0.3 * o;
    m.bend_max = 40;
    m.band = 0.2;
    m.dispersion = 0.14 * o;
    m.sheen = 0.08;
    m.shadow = null;
    const lens = c.open(.{
        .absolute = true,
        .offset = .{ .x = pad + x - (w - iw) / 2, .y = pad - (h - ih) / 2 },
        .width = .{ .px = w },
        .height = .{ .px = h },
        .radius = h / 2,
    }, "liquid.lens");
    material.apply(c, lens, m, .{ .swell = 1 });
    c.end();
    return pick;
}
