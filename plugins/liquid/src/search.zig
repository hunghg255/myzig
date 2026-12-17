//! The kit's search field (`glass-search.tsx`): one body of frosted glass
//! that looks in several layers at once. Left empty under focus or the
//! pointer, its layers bud off its end as droplets, one after another
//! (the kit's `BUD`). Typed in, they melt back in and the field grows
//! down into its results on a heavy spring (`SEARCH.opening`).
const std = @import("std");
const ui = @import("myzig").ui;
const melt = @import("melt.zig");
const panels = @import("panels.zig");

const height: f32 = 48;
/// Between droplets, and between the field and the first one.
const gap: f32 = 8;
/// The field keeps at least this much of itself with its droplets out.
const body_min: f32 = 120;
/// At most three droplets (the shader's), as many as leave the field room.
const max_drops = 3;
/// Typed in with its droplets out, the field takes them in first.
const melt_time: f32 = 0.091;
/// The text's room follows the droplets: 0.5 s out, 0.248 s back.
const ease: ui.motion.Easing = .cubicBezier(0.2, 0.8, 0.2, 1);
/// A droplet's icon shows from 0.7 of its way out, all there at 0.99,
/// growing from 0.4 of its size.
const icon_from: f32 = 0.7;
const icon_to: f32 = 0.99;
const icon_scale: f32 = 0.4;
/// The kit's `BUD`: the body pulls back for `wait` before the first
/// droplet shows; the others follow `lead` later, `stagger` apart, from
/// halfway out of the first, small (`seed`), grown by `grown`.
const bud = struct {
    const wait: f32 = 0.117;
    const lead: f32 = 0.05;
    const stagger: f32 = 0.02;
    const from: f32 = 0.5;
    const seed: f32 = 0.35;
    const grown: f32 = 0.55;
    const grown_step: f32 = 0.05;
    const overshoot: f32 = 0.06;
    const softness: f32 = 0.26;
};
/// The kit's springs: the body pulling back (ω 9, ζ 0.6), a droplet out
/// (10.8, 0.75) and in (31.46, 1); the field's height opening (mass 7,
/// stiffness 586, damping 132) and shutting (4, 307, 132).
const body_out = [2]f32{ 9, 0.6 };
const drop_out = [2]f32{ 10.8, 0.75 };
const drop_in = [2]f32{ 31.46, 1 };
fn heavy(mass: f32, stiffness: f32, damping: f32) [2]f32 {
    return .{ @sqrt(stiffness / mass), damping / (2 * @sqrt(stiffness * mass)) };
}
/// A result row, and the list's padding.
const row_h: f32 = 44;
const list_pad: f32 = 6;
const max_rows = 6;

pub const SearchLayer = struct {
    label: []const u8,
    /// An SVG document: `ui.lucide.svg("folder")`.
    icon: []const u8,
    items: []const []const u8,
};

pub const SearchPick = struct {
    layer: usize,
    item: usize,
};

pub const SearchState = struct {
    /// The layer it looks in alone, after a droplet was pressed.
    layer: ?usize = null,
    /// When it began to be waited on: empty, under focus or the pointer.
    empty_at: ?f64 = null,
    /// When it was last typed in, for the melt before it opens.
    typed_at: f64 = -10,
    clock: f32 = 0,
    closing: f32 = 1,
    drop: melt.Spring = .{},
    buds: [max_drops]melt.Spring = @splat(.{}),
    tall: melt.Spring = .{ .x = height },
    /// Whether its text had the focus, as last drawn.
    focused: bool = false,
};

pub const SearchOptions = struct {
    look: panels.Tone = .{},
    width: f32 = 448,
    placeholder: []const u8 = "Search",
    /// Seconds left empty under focus or the pointer before the layers
    /// come out (the kit's `layersAfter`).
    layers_after: f32 = 2,
    /// At most this many results, up to six.
    limit: usize = max_rows,
    key: []const u8 = "liquid.search",
};

/// A search field over `layers`: returns the result picked.
pub fn search(c: *ui.Context, s: *SearchState, buffer: *ui.TextBuffer, layers: []const SearchLayer, opts: SearchOptions) ?SearchPick {
    const t = opts.look.tokens;
    const w = opts.width;
    const calm = ui.motion.reduced(c);
    const dt = @min(c.dt, 1.0 / 30.0);
    const empty = buffer.len == 0;
    // The results: what matches, in the layer chosen or in all of them.
    var found: [max_rows]SearchPick = undefined;
    const n_found = if (empty) 0 else match(buffer.text(), layers, s.layer, found[0..@min(opts.limit, max_rows)]);
    const melting = c.time - s.typed_at < melt_time;
    const open = !empty and !melting;
    const goal = height + if (open and n_found > 0) 2 * list_pad + row_h * @as(f32, @floatFromInt(n_found)) + 1 else 0;

    const outer = c.open(.{ .width = .{ .px = w }, .height = .{ .px = height } }, opts.key);
    const it = c.interact(outer, .{});
    const id = it.id;
    // How many droplets fit, leaving the field `body_min`.
    var n: usize = @min(layers.len, max_drops);
    while (n > 0 and w - @as(f32, @floatFromInt(n)) * (height + gap) < body_min) n -= 1;
    // Waited on: empty, under focus or the pointer, from when it began.
    if (!(empty and (it.hovered or s.focused))) s.empty_at = null else if (s.empty_at == null) s.empty_at = c.time;
    const rested = if (s.empty_at) |e| c.time - e >= opts.layers_after else false;
    const apart = empty and n > 0 and rested and (it.hovered or s.focused);
    if (s.empty_at != null and !rested and n > 0) c.animationFrame();
    step(c, s, apart, n, goal, open, calm, dt);

    // The glass: the field, as tall as it has opened, and its droplets.
    const room = @as(f32, @floatFromInt(n)) * (height + gap);
    const h = @max(height * 0.85, s.tall.x);
    const lit = melt.pressLight(c, id, it.pressed, height);
    var drops: [max_drops]melt.Drop = @splat(.{});
    var place: [max_drops]f32 = undefined;
    const first = w - height / 2 - @as(f32, @floatFromInt(n -| 1)) * (height + gap);
    for (0..n) |k| place[k] = first + @as(f32, @floatFromInt(k)) * (height + gap);
    // The body pulls back to the first droplet's gap, `t` of the way.
    const pull = if (n > 0) (w - (place[0] - height / 2 - gap)) * std.math.clamp(s.drop.x, 0, 1 + bud.overshoot) else 0;
    for (0..n) |k| {
        const d = @min(s.buds[k].x, 1 + bud.overshoot);
        if (d <= 0.001) continue;
        const size = melt.lerp(bud.seed, 1, melt.smooth(0, @min(1, bud.grown + @as(f32, @floatFromInt(k)) * bud.grown_step), d));
        const soft = height * bud.softness * melt.smooth(0, 0.15, d) * (1 - melt.smooth(0.8, 1, d));
        drops[k] = .{ .x = melt.lerp(melt.lerp(place[0], place[k], bud.from), place[k], d), .y = height / 2, .r = height / 2 * size, .k = soft * (1 - 0.6 * s.closing) };
    }
    const p = melt.pressPoint(c, it, it.rect orelse ui.Rect{ .x = 0, .y = 0, .w = w, .h = height });
    const host = c.open(.{ .absolute = true, .width = .{ .px = w }, .height = .{ .px = h } }, "host");
    melt.drops(c, .{ .x = (w - pull) / 2, .y = h / 2, .hx = (w - pull) / 2, .hy = h / 2, .radius = height / 2 }, drops[0..n], .{
        .tint = if (opts.look.dark) .{ .r = 0.09, .g = 0.09, .b = 0.1, .a = 0.74 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.74 },
        .blur = 3.5,
        .bend = 6,
        .band = 8,
        .sheen = if (opts.look.dark) 0.05 else 0.1,
        .shadow = 0.2,
        .flash = lit[0],
        .reach = lit[1],
        .flash_at = p,
    });
    _ = host;
    var picked: ?SearchPick = null;
    // The field's row: the lens, the layer chosen, the text.
    const right = ui.motion.animateTo(c, id, "liquid.room", if (apart) room + 8 else 14, .curve(if (apart) 0.5 else 0.248, ease));
    _ = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = height }, .padding = .{ .left = 16, .right = right }, .gap = 10, .align_items = .center }, "row");
    _ = ui.svg(c, ui.lucide.svg("search"), .{ .width = 18, .height = 18, .crisp = true, .color = t.text.alpha(0.6) });
    if (s.layer) |l| if (l < layers.len) {
        const chip = c.open(.{ .direction = .row, .height = .{ .px = 28 }, .padding = .{ .left = 8, .right = 10 }, .gap = 6, .radius = 14, .align_items = .center, .background = t.text.alpha(0.1), .control = true }, "chip");
        if (c.interact(chip, .{ .focusable = true, .keys = true }).clicked) {
            s.layer = null;
            c.changed = true;
        }
        _ = ui.svg(c, layers[l].icon, .{ .width = 14, .height = 14, .crisp = true, .color = t.text });
        ui.text(c, layers[l].label, .{ .size = 13, .weight = .medium, .color = t.text });
        c.end();
    };
    _ = c.open(.{ .grow = 1 }, "text");
    const r = ui.textField(c, buffer, .{ .placeholder = opts.placeholder, .bare = true, .width = .fill, .size = 16, .label = opts.placeholder });
    if (r.focused != s.focused) {
        s.focused = r.focused;
        c.changed = true;
    }
    c.end();
    c.end();
    if (r.changed) {
        if (s.drop.x > 0.05) s.typed_at = c.time;
        c.changed = true;
    }
    if (r.submitted and n_found > 0) picked = found[0];

    // The results, as far as the glass has opened.
    if (h > height + 1) {
        _ = c.open(.{ .width = .fill, .height = .{ .px = h - height }, .clip = true, .padding = .all(list_pad) }, "results");
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1 }, .background = t.text.alpha(if (open) 0.1 else 0) }, .none, "line");
        for (found[0..n_found], 0..) |f, k| {
            c.keyed(k);
            const row = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = row_h }, .padding = .xy(10, 0), .gap = 12, .radius = 16, .align_items = .center, .control = true }, null);
            const ri = c.interact(row, .{ .focusable = true, .keys = true });
            if (ri.hovered or k == 0) c.node(row).style.background = t.text.alpha(if (ri.hovered) 0.1 else 0.06);
            if (ri.hovered) c.cursor = .hand;
            if (ri.clicked) picked = f;
            _ = ui.svg(c, layers[f.layer].icon, .{ .width = 18, .height = 18, .crisp = true, .color = t.text.alpha(0.7) });
            ui.text(c, layers[f.layer].items[f.item], .{ .size = 15, .weight = .medium, .color = t.text });
            _ = c.leaf(.{ .grow = 1 }, .none, "fill");
            ui.text(c, layers[f.layer].label, .{ .size = 13, .color = t.muted });
            c.end();
        }
        c.end();
    }

    // The droplets: a press looks in that layer alone. Each icon rides
    // with its droplet and comes in as it lands.
    for (0..n) |k| {
        const d = drops[k];
        const show = std.math.clamp((s.buds[k].x - icon_from) / (icon_to - icon_from), 0, 1);
        c.keyed(k);
        const b = c.open(.{ .absolute = true, .offset = .{ .x = (if (d.r > 0) d.x else place[k]) - height / 2, .y = 0 }, .width = .{ .px = height }, .height = .{ .px = height }, .align_items = .center, .justify = .center, .control = apart, .opacity = show, .transform = .scaling(icon_scale + (1 - icon_scale) * show, icon_scale + (1 - icon_scale) * show) }, null);
        const bi = c.interact(b, .{ .focusable = apart, .keys = true });
        if (apart and bi.hovered) c.cursor = .hand;
        if (apart and bi.clicked) {
            s.layer = k;
            s.empty_at = c.time;
            c.changed = true;
        }
        _ = ui.svg(c, layers[k].icon, .{ .width = 20, .height = 20, .crisp = true, .color = t.text });
        c.end();
    }
    c.end();
    c.end();
    if (picked != null) {
        buffer.clear();
        s.layer = null;
        c.changed = true;
    }
    return picked;
}

/// The springs a frame: the body pulls back, then the droplets come out
/// one after another; the height follows the results.
fn step(c: *ui.Context, s: *SearchState, apart: bool, n: usize, goal: f32, open: bool, calm: bool, dt: f32) void {
    if (calm) {
        s.drop = .{ .x = if (apart) 1 else 0 };
        for (&s.buds, 0..) |*b, k| b.* = .{ .x = if (apart and k < n) 1 else 0 };
        s.tall = .{ .x = goal };
        s.closing = if (apart) 0 else 1;
        return;
    }
    var moving = s.drop.step(if (apart) 1 else 0, if (apart) body_out[0] else drop_in[0], if (apart) body_out[1] else drop_in[1], dt);
    s.clock = if (apart) s.clock + dt else 0;
    for (s.buds[0..n], 0..) |*b, k| {
        const kf: f32 = @floatFromInt(k);
        const out = apart and s.clock >= bud.wait + (if (k > 0) bud.lead + (kf - 1) * bud.stagger else 0);
        const sp = if (out) drop_out else drop_in;
        if (b.step(if (out) 1 else 0, sp[0], sp[1], dt) or (apart and !out)) moving = true;
    }
    const was = s.closing;
    s.closing = std.math.clamp(s.closing + (if (apart) -dt else dt) * 12, 0, 1);
    const sp = if (open) heavy(7, 586, 132) else heavy(4, 307, 132);
    // Open and at rest, a new count of results takes its height at once.
    if (open and s.tall.x > height + 0.5 and @abs(s.tall.v) <= 0.5) s.tall = .{ .x = goal } else if (s.tall.step(goal, sp[0], sp[1], dt)) moving = true;
    if (moving or was != s.closing or c.time - s.typed_at < melt_time) c.animationFrame();
}

/// The items whose label holds `q`, ignoring case, in `only` or every
/// layer, in order, at most `out.len`.
fn match(q: []const u8, layers: []const SearchLayer, only: ?usize, out: []SearchPick) usize {
    var n: usize = 0;
    for (layers, 0..) |l, li| {
        if (only) |o| if (o != li) continue;
        for (l.items, 0..) |item, ii| {
            if (n == out.len) return n;
            if (std.ascii.findIgnoreCase(item, q) != null) {
                out[n] = .{ .layer = li, .item = ii };
                n += 1;
            }
        }
    }
    return n;
}

test "results match in every layer, or in the one chosen" {
    const layers = [_]SearchLayer{
        .{ .label = "Apps", .icon = "", .items = &.{ "Notes", "Mail" } },
        .{ .label = "Files", .icon = "", .items = &.{ "notes.txt", "budget.xlsx" } },
    };
    var out: [max_rows]SearchPick = undefined;
    try std.testing.expectEqual(@as(usize, 2), match("note", &layers, null, &out));
    try std.testing.expectEqual(@as(usize, 1), match("note", &layers, 1, &out));
    try std.testing.expectEqual(@as(usize, 1), out[0].layer);
}
