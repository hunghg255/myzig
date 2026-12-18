//! A button of liquid glass: it swells ×1.04 under the pointer and ×1.08
//! held, on the kit's springs, its width and height wobbling out of step
//! as a drop does, and its rim bends more as it swells. A press flashes
//! light where it was pressed; the rim's light leans toward the pointer.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const Material = material.Material;

/// The swell, after the kit: ω16 ζ.6.
pub const press_spring = material.spring(16, 0.6);
/// The wobble of the width, ω17 ζ.42, and of the height, ω12 ζ.34.
pub const wobble_x = material.spring(17, 0.42);
pub const wobble_y = material.spring(12, 0.34);

pub const hover_scale: f32 = 1.04;
pub const press_scale: f32 = 1.08;

/// The glass of a button: a little frosted, its rim bending far.
pub const glass: Material = .{
    .tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.16 },
    .blur = 3,
    .bend = 0.3,
    .band = 0.15,
    .dispersion = 0.1,
    .sheen = 0.12,
    .shadow = .{ .color = .{ .a = 0.2 }, .blur = 22, .y = 8 },
};

pub const Options = struct {
    material: Material = glass,
    width: ui.Length = .auto,
    /// The label's size and colour.
    size: f32 = 16,
    color: ui.Color = .white,
    /// Room around the label.
    padding: ui.Edges = .xy(26, 13),
    /// An SVG document drawn before the label (`ui.lucide.svg("play")`).
    icon: ?[]const u8 = null,
    /// Tells buttons of the same label apart.
    key: ?[]const u8 = null,
};

pub const Button = struct {
    clicked: bool,
    hovered: bool,
    pressed: bool,
    /// The swell this frame (1 at rest), before the wobble.
    scale: f32,
};

/// A glass button with a label.
pub fn button(c: *ui.Context, label: []const u8, opts: Options) Button {
    const i = c.open(.{ .width = opts.width, .control = true }, opts.key orelse label);
    defer c.end();
    const it = c.interact(i, .{ .focusable = true, .keys = true });
    if (it.hovered) {
        c.cursor = .hand;
        // The rim's light follows the pointer across it.
        c.wants_moves = true;
    }
    const target: f32 = if (it.pressed) press_scale else if (it.hovered) hover_scale else 1;
    const s = ui.motion.animateTo(c, it.id, "liquid.scale", target, press_spring);
    // The wobble: on together, and a step back on release, which the
    // softer springs overshoot out of step.
    const grow: f32 = if (it.pressed) 1 else if (it.hovered) 0.5 else 0;
    const gx = ui.motion.animateTo(c, it.id, "liquid.gx", grow, wobble_x);
    const gy = ui.motion.animateTo(c, it.id, "liquid.gy", grow, wobble_y);
    const press = ui.motion.animateTo(c, it.id, "liquid.press", if (it.pressed) 1 else 0, if (it.pressed) material.spring(60, 1) else material.spring(5.5, 1));
    const glow = ui.motion.animateTo(c, it.id, "liquid.glow", if (it.hovered) 1 else 0, .curve(0.25, .ease_out));
    // Swollen alike both ways: renderers draw effects scaled so, not
    // stretched. The wobble stretches the glass's own box instead.
    c.node(i).style.transform = .scaling(s, s);

    // The glass, under the label: the button's box, a few points wider
    // and taller as it wobbles, as a drop does.
    var g: ui.Style = .{ .absolute = true, .width = .fill, .height = .fill, .radius = 999 };
    var r = ui.Rect{ .w = 120, .h = 44 };
    if (it.rect) |known| {
        r = known;
        const extra = @min(0.04 * r.h, 3);
        g.offset = .{ .x = -extra * gx, .y = -extra * gy };
        g.width = .{ .px = r.w + 2 * extra * gx };
        g.height = .{ .px = r.h + 2 * extra * gy };
        g.radius = r.h / 2 + extra * gy;
    }
    // The shadow deepens and spreads as it swells.
    const k = std.math.clamp((s - 1) / (press_scale - 1), 0, 1.5);
    if (opts.material.shadow) |sh| g.shadow = .{
        .color = sh.color.alpha(0.55 + 0.45 * k),
        .blur = sh.blur * (0.6 + 0.4 * k),
        .y = sh.y * (0.5 + 0.5 * k),
    };
    const pane = c.open(g, "liquid.glass");
    material.apply(c, pane, opts.material, .{
        .glow = glow,
        .press = press,
        .press_at = pressPoint(c, it, r),
        .swell = 1 + (s - 1) * 6,
        .light = if (it.hovered) lean(opts.material.light, c.input.mouse, r) else null,
    });
    c.end();
    _ = c.open(.{ .direction = .row, .gap = opts.size * 0.45, .width = if (opts.width == .auto) .auto else .fill, .padding = opts.padding, .align_items = .center, .justify = .center }, null);
    if (opts.icon) |svg| _ = ui.svg(c, svg, .{ .width = opts.size, .height = opts.size, .crisp = true, .color = opts.color });
    // The kit's GlassButton: semibold.
    if (label.len > 0) ui.text(c, label, .{ .size = opts.size, .weight = .semibold, .color = opts.color });
    c.end();
    return .{ .clicked = it.clicked, .hovered = it.hovered, .pressed = it.pressed, .scale = s };
}

/// Where the button was last pressed, in its points: followed while held,
/// kept as the flash fades.
fn pressPoint(c: *ui.Context, it: ui.Interaction, r: ui.Rect) [2]f32 {
    // One channel at a time: making the second may move the first.
    const px = ui.motion.channel(c, it.id, "liquid.px", r.w / 2) orelse return .{ r.w / 2, r.h / 2 };
    if (it.pressed) px[0].value = std.math.clamp(c.input.mouse.x - r.x, 0, r.w);
    const x: f32 = @floatCast(px[0].value);
    const py = ui.motion.channel(c, it.id, "liquid.py", r.h / 2) orelse return .{ x, r.h / 2 };
    if (it.pressed) py[0].value = std.math.clamp(c.input.mouse.y - r.y, 0, r.h);
    return .{ x, @floatCast(py[0].value) };
}

/// The light leaning 40% toward the pointer, from the middle of `r`.
fn lean(base: [2]f32, mouse: ui.Point, r: ui.Rect) [2]f32 {
    const dx = mouse.x - (r.x + r.w / 2);
    const dy = mouse.y - (r.y + r.h / 2);
    const len = @sqrt(dx * dx + dy * dy);
    if (len < 1) return base;
    const bl = @sqrt(base[0] * base[0] + base[1] * base[1]);
    return .{ 0.6 * base[0] / bl + 0.4 * dx / len, 0.6 * base[1] / bl + 0.4 * dy / len };
}
