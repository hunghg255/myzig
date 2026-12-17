//! The kit's date reel: wheels of values that turn like a drum, under a
//! band of glass across the chosen row. A wheel turns on a spring to a
//! row that is clicked, or a step for each notch of the scroll wheel.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const Tokens = controls.Tokens;

/// The drum's turn, after the kit's: ω14 ζ.8.
const turn_spring = material.spring(14, 0.8);

pub const ReelOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    /// A row's height, and how many show either side of the chosen one.
    row: f32 = 34,
    around: usize = 3,
    size: f32 = 17,
    key: []const u8 = "liquid.reel",
};

pub const Wheel = struct {
    values: []const []const u8,
    /// The chosen value's index, changed by the wheel.
    index: *usize,
    width: f32 = 56,
};

/// The wheels side by side under one band of glass. Returns true when
/// one of them turned.
pub fn reel(c: *ui.Context, wheels: []const Wheel, opts: ReelOptions) bool {
    const rows: f32 = @floatFromInt(2 * opts.around + 1);
    const h = rows * opts.row;
    const t = opts.tokens;
    var turned = false;
    var total: f32 = 0;
    for (wheels) |w| total += w.width;
    _ = c.open(.{ .direction = .row, .height = .{ .px = h }, .gap = 0 }, opts.key);
    defer c.end();
    // The band, under the values: they show through it.
    var m = pieces.pill(opts.dark);
    m.tint = if (opts.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.1 } else .{ .r = 0.55, .g = 0.55, .b = 0.58, .a = 0.16 };
    m.shadow = null;
    const band = c.open(.{ .absolute = true, .offset = .{ .x = -8, .y = h / 2 - opts.row / 2 - 3 }, .width = .{ .px = total + 16 }, .height = .{ .px = opts.row + 6 }, .radius = (opts.row + 6) / 2 }, "band");
    material.apply(c, band, m, .{});
    c.end();
    for (wheels, 0..) |w, k| {
        c.keyed(k);
        const col = c.open(.{ .width = .{ .px = w.width }, .height = .fill, .clip = true, .control = true }, null);
        const it = c.interact(col, .{ .focusable = true, .keys = true });
        const n = w.values.len;
        if (it.hovered) c.wants_wheel = true;
        if (it.hovered and c.input.scroll.y != 0) {
            const step: isize = if (c.input.scroll.y > 0) -1 else 1;
            const next = @as(isize, @intCast(w.index.*)) + step;
            if (next >= 0 and next < n) {
                w.index.* = @intCast(next);
                turned = true;
                c.changed = true;
            }
        }
        if (it.clicked) if (it.rect) |r| {
            const rel = (c.input.mouse.y - r.y - h / 2) / opts.row;
            const next = @as(isize, @intCast(w.index.*)) + @as(isize, @intFromFloat(@round(rel)));
            if (next >= 0 and next < n and next != w.index.*) {
                w.index.* = @intCast(next);
                turned = true;
                c.changed = true;
            }
        };
        const at = ui.motion.animateTo(c, it.id, "liquid.at", @floatFromInt(w.index.*), turn_spring);
        const lo: usize = @intFromFloat(@max(0, @floor(at) - @as(f32, @floatFromInt(opts.around)) - 1));
        const hi: usize = @min(n, @as(usize, @intFromFloat(@max(0, @ceil(at) + @as(f32, @floatFromInt(opts.around)) + 2))));
        for (lo..hi) |i| {
            c.keyed(i);
            const d = @as(f32, @floatFromInt(i)) - at;
            // On a drum: rows away from the middle bunch up and fade.
            const a = std.math.clamp(d / (@as(f32, @floatFromInt(opts.around)) + 1), -1, 1) * std.math.pi / 2;
            const y = h / 2 + @sin(a) * (h / 2) - opts.row / 2;
            const sy = @max(0.05, @cos(a));
            const near = 1 - std.math.clamp(@abs(d), 0, 1);
            _ = c.open(.{ .absolute = true, .offset = .{ .y = y }, .width = .fill, .height = .{ .px = opts.row }, .align_items = .center, .justify = .center, .transform = .scaling(1, sy), .opacity = 0.25 + 0.75 * sy * sy }, null);
            ui.text(c, w.values[i], .{ .size = opts.size, .weight = if (near > 0.5) .bold else .medium, .color = if (near > 0.5) t.text else t.muted });
            c.end();
        }
        c.end();
    }
    return turned;
}
