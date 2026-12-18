//! The kit's date reel: wheels of values on a drum, turning through one
//! flat band across them. Each row lies on the drum (20° a row), narrowed
//! by perspective and faded as it turns away; what the band holds is
//! drawn again over it, sharp and dark. Drag a reel and it follows; flick
//! it and it glides on and lands on an entry; tap above or below the band
//! and that entry turns in; the wheel and the arrow keys turn it too.
//! A value set from outside turns the reels to it, one after another.
const std = @import("std");
const ui = @import("myzig").ui;
const controls = @import("controls.zig");
const rm = @import("reel_motion.zig");
const Tokens = controls.Tokens;

pub const motion = rm;

pub const ReelOptions = struct {
    tokens: Tokens = .light,
    dark: bool = false,
    size: f32 = 18,
    /// The reels turn in, one after another, the first time they are
    /// drawn.
    intro: bool = true,
    key: []const u8 = "liquid.reel",
};

pub const Wheel = struct {
    values: []const []const u8,
    /// The chosen value's index: set it and the reel turns to it; the
    /// reel sets it once it comes to rest where the user turned it.
    index: *usize,
    /// Goes round (a month, an hour), or ends (a year, AM/PM).
    cyclic: bool = true,
    /// As wide as its widest value, when null.
    width: ?f32 = null,
};

/// What the reels keep between frames.
pub const ReelState = struct {
    wheels: [8]rm.Wheel = @splat(.{}),
    /// The time of the last step, and when the way in began.
    last: f64 = -1,
    intro_at: ?f64 = null,
    /// Each reel's width, measured once.
    widths: [8]f32 = @splat(0),
};

/// The reels side by side through one band. Returns true when the user
/// turned one to a new value (its `index` is set).
pub fn reel(c: *ui.Context, s: *ReelState, wheels: []const Wheel, opts: ReelOptions) bool {
    const n = @min(wheels.len, s.wheels.len);
    const h = 2 * rm.radius * rm.row;
    const reduced = ui.motion.reduced(c);
    var turned = false;
    // One step of every reel for each new frame time (a frame built twice
    // steps once).
    const dt: f32 = if (s.last < 0) 0 else @floatCast(@min(0.05, @max(0, c.time - s.last)));
    s.last = c.time;
    if (s.intro_at == null) {
        s.intro_at = if (opts.intro and !reduced) c.time else c.time - 10;
        for (wheels[0..n], s.wheels[0..n], 0..) |w, *m, k| {
            const at: f32 = @floatFromInt(@min(w.index.*, w.values.len - 1));
            m.* = .{ .pos = at, .target = at, .value = w.index.*, .ready = true };
            if (!opts.intro or reduced) continue;
            // From intro_rows back (a reel that ends comes from its other end).
            const order: f32 = @floatFromInt(k);
            const cnt: f32 = @floatFromInt(w.values.len);
            var from = at - rm.intro_rows - order;
            if (!w.cyclic and from < 0) from = if (at + rm.intro_rows + order < cnt) at + rm.intro_rows + order else if (at == 0) @min(cnt - 1, 1) else 0;
            m.pos = from;
            m.motion = .glide;
            m.rate = rm.friction;
            m.wait = order * rm.stagger + rm.reveal_turn;
        }
    }
    // A value changed from outside turns its reel there, the shorter way
    // round, the reels one after another, on the softer spring.
    var order: f32 = 0;
    for (wheels[0..n], s.wheels[0..n]) |w, *m| {
        if (m.motion == .drag or w.index.* == m.value) continue;
        m.value = w.index.*;
        const cnt: f32 = @floatFromInt(w.values.len);
        const want: f32 = @floatFromInt(@min(w.index.*, w.values.len - 1));
        const current = if (w.cyclic) @mod(m.target, cnt) else m.target;
        if (want == current) continue;
        var to = want;
        if (w.cyclic) {
            var d = @mod(want - current, cnt);
            if (d > cnt / 2) d -= cnt;
            to = m.target + d;
        }
        m.settle(to, false, order * rm.stagger, rm.set_pace);
        order += 1;
    }

    var widths: [8]f32 = undefined;
    var total: f32 = 0;
    for (wheels[0..n], 0..) |w, k| {
        if (w.width == null and s.widths[k] > 0) {
            widths[k] = s.widths[k];
            total += widths[k];
            continue;
        }
        widths[k] = w.width orelse blk: {
            var widest: f32 = 0;
            for (w.values) |v| widest = @max(widest, c.text.width(v, .{ .size = opts.size, .weight = .medium }));
            break :blk @ceil(widest) + 16;
        };
        s.widths[k] = widths[k];
        total += widths[k];
    }
    _ = c.open(.{ .direction = .row, .width = .{ .px = total }, .height = .{ .px = h } }, opts.key);
    defer c.end();
    const ink_drum: ui.Color = if (opts.dark) .hex(0xa3a3a3) else .hex(0x737373);
    const ink_band: ui.Color = if (opts.dark) .white else .hex(0x171717);
    for (wheels[0..n], s.wheels[0..n], 0..) |w, *m, k| {
        c.keyed(k);
        const col = c.open(.{ .width = .{ .px = widths[k] }, .height = .fill, .control = true }, null);
        const it = c.interact(col, .{ .focusable = true, .keys = true });
        const cnt = w.values.len;
        if (it.hovered) {
            c.wants_wheel = true;
            c.cursor = .hand;
        }
        if (it.rect) |r| {
            const y = c.input.mouse.y;
            if (it.pressed and m.motion != .drag and c.input.pressed) {
                m.press(y, c.time);
            } else if (it.pressed and m.motion == .drag) {
                m.dragTo(y, c.time, cnt, w.cyclic);
            } else if (!it.pressed and m.motion == .drag) {
                // Where it was let go counts, as a last move does.
                if (y != m.samples[m.count_samples - 1].y) m.dragTo(y, c.time, cnt, w.cyclic);
                m.release(y - r.y - r.h / 2, c.time, cnt, w.cyclic);
            }
            if (it.hovered and c.input.scroll.y != 0) {
                m.scroll(-c.input.scroll.y, cnt, w.cyclic);
                c.input.scroll = .{};
            }
        }
        if (it.focused) if (c.input.key) |key| {
            const by: f32 = switch (key) {
                .up => -1,
                .down => 1,
                .page_up => -3,
                .page_down => 3,
                else => 0,
            };
            if (by != 0) {
                const to = if (w.cyclic) m.target + by else std.math.clamp(m.target + by, 0, @as(f32, @floatFromInt(cnt)) - 1);
                m.settle(to, true, 0, rm.settle_pace);
                c.input.key = null;
            }
        };
        if (m.step(dt, cnt, w.cyclic, reduced)) |chosen| if (chosen != w.index.*) {
            w.index.* = chosen;
            m.value = chosen;
            turned = true;
            c.changed = true;
        };
        if (m.moving() or m.motion == .drag) c.animationFrame();
        rows(c, w, m.pos, 0, widths[k], h, ink_drum, opts, s.intro_at.?, k, false);
        c.end();
    }
    // The band: a flat fill over the drum, under the sharp copy of what it
    // holds.
    _ = c.leaf(.{ .absolute = true, .offset = .{ .y = h / 2 - rm.row / 2 }, .width = .{ .px = total }, .height = .{ .px = rm.row }, .radius = 12, .background = if (opts.dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.1 } else .{ .a = 0.05 } }, .none, "band");
    var x: f32 = 0;
    for (wheels[0..n], s.wheels[0..n], 0..) |w, m, k| {
        c.keyed(k + 100);
        rows(c, w, m.pos, x, widths[k], h, ink_band, opts, s.intro_at.?, k, true);
        x += widths[k];
    }
    return turned;
}

/// A reel's rows on the drum, or (`band`) its sharp copy, clipped to the
/// band.
fn rows(c: *ui.Context, w: Wheel, pos: f32, x: f32, width: f32, h: f32, ink: ui.Color, opts: ReelOptions, intro_at: f64, k: usize, band: bool) void {
    // The way in: each reel fades in after the one before it.
    const since: f32 = @floatCast(c.time - intro_at);
    const t = std.math.clamp((since - @as(f32, @floatFromInt(k)) * rm.stagger) / rm.reveal_seconds, 0, 1);
    const reveal = comptime ui.motion.Easing.cubicBezier(0.22, 1, 0.36, 1);
    const shown = reveal.at(t);
    if (t < 1) c.animationFrame();
    if (shown <= 0) return;
    const top: f32 = if (band) h / 2 - rm.row / 2 else 0;
    _ = c.open(.{ .absolute = true, .offset = .{ .x = x + 8, .y = top }, .width = .{ .px = width - 16 }, .height = .{ .px = if (band) rm.row else h }, .clip = band, .opacity = shown }, if (band) "lens" else "drum");
    defer c.end();
    const mid = if (band) rm.row / 2 else h / 2;
    const cnt: isize = @intCast(w.values.len);
    const base: isize = @intFromFloat(@round(pos));
    var off: isize = -5;
    while (off <= 5) : (off += 1) {
        const i = base + off;
        if (!w.cyclic and (i < 0 or i >= cnt)) continue;
        const p = rm.place(@as(f32, @floatFromInt(i)) - pos) orelse continue;
        if (band and @abs(p.y) > rm.row) continue;
        const label = w.values[@intCast(@mod(i, cnt))];
        c.keyed(@as(usize, @intCast(off + 5)));
        _ = c.open(.{ .absolute = true, .offset = .{ .y = mid + p.y - rm.row / 2 }, .width = .fill, .height = .{ .px = rm.row }, .align_items = .center, .justify = .center, .transform = .scaling(p.sx, p.sy), .opacity = if (band) 1 else p.alpha }, null);
        ui.text(c, label, .{ .size = opts.size, .weight = if (band) .medium else .regular, .color = ink });
        c.end();
    }
}
