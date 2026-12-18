//! A page that turns behind a band of colour, as the liquid-glass kit's
//! theme switch turns its page (`sweepPage` in its glass-sweep.ts, MIT,
//! Bilal Abdullah Gürşen, after glimm's "Toggle the theme" demo): the page
//! leans in towards what was pressed for 620 ms, darkening a little away
//! from it; then a wide band of colour comes down the window with the new
//! page behind it, the old one running into it under the band, while the
//! lean lets go and a ripple runs out of the point, blurring the old page
//! as it passes.
//!
//!     const Look = enum { light, dark };
//!     sweep: liquid.Sweep(Look) = .{ .look = .light },
//!
//!     // the theme button:
//!     if (clicked) s.sweep.turn(c, .dark, center_of_button, .{ .old_bg = white, .new_bg = black });
//!     // the view:
//!     s.sweep.draw(c, s, page);   // fn page(s: *State, c: *ui.Context, look: Look) void
//!
//! myzig draws the whole window, so where the kit pictures the old page
//! and cuts the picture, this draws both pages, live: the old one under,
//! leaned by an effect (`sweep_lean.zsl`), the new one over it, clipped to
//! what the band has passed, and the band over both: pictures of it worked
//! out on a coarse grid (`sweep_field.zig`), as smooth as it is.
const std = @import("std");
const ui = @import("myzig").ui;
const time = @import("sweep_time.zig");

pub const Tune = time.Tune;
pub const Palette = time.Palette;
pub const Side = time.Side;
pub const Frame = time.Frame;

const field = @import("sweep_field.zig");
const gather = @import("gather.zig");
const wave = @import("wave.zig");
const sweep_wave = @import("sweep_wave.zig");

pub const Wave = wave.Wave;

/// The lean (`gather.zig`).
pub const lean_shader = gather.lean_shader;

/// What `turn` takes besides the new look.
pub const Options = struct {
    tune: Tune = .{},
    /// The two pages' backgrounds: under the band each page fades
    /// towards the other's.
    old_bg: ui.Color = .white,
    new_bg: ui.Color = .black,
    /// What is left as it is, live, while the old page leans in around
    /// it (the button that turns the page).
    keep: ?gather.Keep = null,
    /// What crosses the window: Distortion Waves' wave (`wave.zig`), the
    /// kit's own look, or with null the band, which the kit keeps for a
    /// page without WebGL2 and for glimm's theme switch (`tune` is the
    /// band's; the wave has its own timeline and leans nothing in).
    wave: ?Wave = .{},
    /// With the wave: what was pressed (the window's points), for a ring
    /// that opens from under it (the kit's `from: 'center'`); null, a
    /// front from the side `tune.from`.
    ring: ?ui.Rect = null,
};

/// A page drawn in looks of type `Look` (a theme), which turns from one to
/// another behind a band.
pub fn Sweep(comptime Look: type) type {
    return struct {
        const Self = @This();

        /// The look the page has, or turns to.
        look: Look,
        /// The look it turns from, while it turns.
        was: ?Look = null,
        /// When the turn began, on the context's clock.
        began: f64 = 0,
        /// The point the page leans in towards, in the window's points.
        point: ui.Point = .{},
        opts: Options = .{},
        /// The wave of this turn, when it is one.
        run: ?wave.Run = null,

        /// Turns the page to `to`, leaning in towards `point` (the middle of
        /// what was pressed, in the window's points). Under reduced motion,
        /// or with the turn on the screen already, the look changes at once.
        pub fn turn(s: *Self, c: *ui.Context, to: Look, point: ui.Point, opts: Options) void {
            c.changed = true;
            if (s.was != null or ui.motion.reduced(c)) {
                s.look = to;
                return;
            }
            s.was = s.look;
            s.look = to;
            s.began = c.time;
            s.point = point;
            s.opts = opts;
            s.run = if (opts.wave) |wv| wave.Run.of(wv, opts.tune.from, opts.ring, c.size.w, c.size.h, opts.old_bg) else null;
        }

        /// Whether a turn is on the screen.
        pub fn turning(s: *const Self) bool {
            return s.was != null;
        }

        /// Where the turn is now, if one is on the screen.
        pub fn frame(s: *const Self, c: *const ui.Context) ?Frame {
            if (s.was == null) return null;
            if (s.run) |*r| {
                const t: f32 = @floatCast(c.time - s.began);
                return if (t >= r.duration()) null else .{ .phase = .run, .since = t, .progress = t / r.duration() };
            }
            const f = time.at(s.opts.tune, @floatCast(c.time - s.began));
            return if (f.phase == .done) null else f;
        }

        /// Draws the page: `page(ctx, c, look)` draws it in a look. While
        /// it turns, the old look and the new one, and the band.
        pub fn draw(s: *Self, c: *ui.Context, ctx: anytype, comptime page: fn (@TypeOf(ctx), *ui.Context, Look) void) void {
            const f_ = s.frame(c);
            if (f_ == null) s.was = null;
            const root = c.open(.{ .width = .fill, .height = .fill }, "liquid.sweep");
            _ = root;
            defer c.end();
            const f = f_ orelse {
                s.run = null;
                whole(c, ctx, page, s.look, null);
                return;
            };
            c.animationFrame();
            if (s.run) |*r| return s.drawWave(c, ctx, page, r, f.since);
            const k = s.opts.tune;
            const w = c.size.w;
            const h = c.size.h;
            const sideways = k.from == .left or k.from == .right;
            const along = if (sideways) w else h;
            const old = s.was.?;
            if (f.phase == .lean) {
                // Only the old page, leaning in.
                whole(c, ctx, page, old, null);
                s.lean(c, f);
            } else {
                const showing_old = f.progress < time.gone(k, along);
                // The new page, cut on a line half the curve behind the crest.
                const tr = time.travel(k);
                const at = tr[0] + f.progress * (tr[1] - tr[0]);
                const cut = std.math.clamp((at - 0.5 * k.curve) * along, 0, along);
                if (showing_old) {
                    // The new page hides the old one behind the cut: of it,
                    // only what the lean reads there is drawn, and the lean
                    // only ahead of the cut.
                    c.keyed("old");
                    _ = c.open(ahead(k.from, w, h, cut - lean_reads), null);
                    _ = c.open(.{ .absolute = true, .offset = shift(k.from, w, h, cut - lean_reads), .width = .{ .px = w }, .height = .{ .px = h } }, null);
                    page(ctx, c, old);
                    c.end();
                    c.end();
                    _ = c.open(ahead(k.from, w, h, cut), "lean");
                    _ = c.open(.{ .absolute = true, .offset = shift(k.from, w, h, cut), .width = .{ .px = w }, .height = .{ .px = h } }, null);
                    s.lean(c, f);
                    c.end();
                    c.end();
                    // The old page takes no press: what is under the band
                    // and behind it is the new one's.
                    const block = c.leaf(.{ .absolute = true, .width = .{ .px = w }, .height = .{ .px = h } }, .none, "liquid.sweep.block");
                    _ = c.interact(block, .{});
                }
                whole(c, ctx, page, s.look, if (showing_old) .{ .from = k.from, .cut = cut } else null);
            }
            s.band(c, f, along);
        }

        const Cut = struct { from: Side, cut: f32 };

        /// The turn behind the wave, `t` seconds in (`sweep_wave.zig`).
        fn drawWave(s: *Self, c: *ui.Context, ctx: anytype, comptime page: anytype, r: *const wave.Run, t: f32) void {
            const f = r.front(t);
            const old = s.was.?;
            const two = !std.meta.eql(old, s.look);
            if (!two or f.hasCleared) {
                whole(c, ctx, page, s.look, null);
            } else if (!f.launched) {
                whole(c, ctx, page, old, null);
            } else {
                whole(c, ctx, page, old, null);
                var boxes: [sweep_wave.most_strips]sweep_wave.Box = undefined;
                const n = sweep_wave.strips(r, f, c.size.w, c.size.h, &boxes);
                for (boxes[0..n], 0..) |b, i| {
                    c.keyed(i);
                    _ = c.open(.{ .absolute = true, .clip = true, .offset = .{ .x = b.x, .y = b.y }, .width = .{ .px = b.w }, .height = .{ .px = b.h } }, "strip");
                    _ = c.open(.{ .absolute = true, .offset = .{ .x = -b.x, .y = -b.y }, .width = .{ .px = c.size.w }, .height = .{ .px = c.size.h } }, null);
                    page(ctx, c, s.look);
                    c.end();
                    c.end();
                }
                // Neither page takes a press while both are there.
                const block = c.leaf(.{ .absolute = true, .width = .{ .px = c.size.w }, .height = .{ .px = c.size.h } }, .none, "liquid.sweep.block");
                _ = c.interact(block, .{});
            }
            const wv = s.opts.wave.?;
            sweep_wave.over(c, r, f, wv, two, s.opts.old_bg, s.opts.new_bg);
        }

        /// How far from a point the lean reads the page, at most, in
        /// points: its pull and push, and its widest blur (the backdrop's
        /// coarsest copy, 32 pixels a texel), with room.
        const lean_reads = 128;

        /// A box clipped to the window's part ahead of the cut, `cut`
        /// points from side `from`, and the offset that keeps a box of the
        /// window's size in it where the window is.
        fn ahead(from: Side, w: f32, h: f32, cut_in: f32) ui.Style {
            const cut = std.math.clamp(cut_in, 0, if (from == .left or from == .right) w else h);
            var st: ui.Style = .{ .absolute = true, .clip = true, .width = .{ .px = w }, .height = .{ .px = h } };
            switch (from) {
                .top => {
                    st.offset = .{ .y = cut };
                    st.height = .{ .px = h - cut };
                },
                .left => {
                    st.offset = .{ .x = cut };
                    st.width = .{ .px = w - cut };
                },
                .bottom => st.height = .{ .px = h - cut },
                .right => st.width = .{ .px = w - cut },
            }
            return st;
        }

        fn shift(from: Side, w: f32, h: f32, cut_in: f32) ui.Point {
            const cut = std.math.clamp(cut_in, 0, if (from == .left or from == .right) w else h);
            return switch (from) {
                .top => .{ .y = -cut },
                .left => .{ .x = -cut },
                .bottom, .right => .{},
            };
        }

        /// The page in `look`, at the window's size, keyed alike whether a
        /// turn cuts it or not (its widgets keep their state); cut to what
        /// the band has passed when `cut` is given.
        fn whole(c: *ui.Context, ctx: anytype, comptime page: anytype, look: Look, cut: ?Cut) void {
            var outer: ui.Style = .{ .absolute = true, .width = .fill, .height = .fill };
            var inner: ui.Style = .{ .absolute = true, .width = .fill, .height = .fill };
            if (cut) |k| {
                const w = c.size.w;
                const h = c.size.h;
                outer.clip = true;
                inner.width = .{ .px = w };
                inner.height = .{ .px = h };
                switch (k.from) {
                    .top => outer.height = .{ .px = k.cut },
                    .left => outer.width = .{ .px = k.cut },
                    .bottom => {
                        outer.offset = .{ .y = h - k.cut };
                        outer.height = .{ .px = k.cut };
                        inner.offset = .{ .y = k.cut - h };
                    },
                    .right => {
                        outer.offset = .{ .x = w - k.cut };
                        outer.width = .{ .px = k.cut };
                        inner.offset = .{ .x = k.cut - w };
                    },
                }
            }
            _ = c.open(outer, "page");
            _ = c.open(inner, "inner");
            page(ctx, c, look);
            c.end();
            c.end();
        }

        /// The lean of the old page, over the field around the point.
        fn lean(s: *Self, c: *ui.Context, f: Frame) void {
            gather.lean(c, s.point, .{ .gather = f.gather, .haze = f.haze, .along = f.along, .ring = f.ring }, .{ .span = @min(c.size.w, c.size.h), .keep = s.opts.keep });
        }

        /// The band over the window: pictures of it (`sweep_field.zig`),
        /// over the old page and the new, each clipped to its side of the
        /// cut while the band runs.
        fn band(s: *Self, c: *ui.Context, f: Frame, along: f32) void {
            const k = s.opts.tune;
            const tr = time.travel(k);
            const sideways = k.from == .left or k.from == .right;
            const across = if (sideways) s.point.y / c.size.h else s.point.x / c.size.w;
            const ob = s.opts.old_bg;
            const nb = s.opts.new_bg;
            const clock: f32 = @floatCast(c.time - s.began);
            const at = tr[0] + f.progress * (tr[1] - tr[0]);
            const fld = c.alloc().create(field.Field) catch return;
            fld.* = .{
                .progress = f.progress,
                .alpha = std.math.clamp(f.strength * k.alpha, 0, 1.5),
                .clock = clock,
                .tint = k.hue + 0.04 * clock,
                .center = std.math.clamp(across, 0, 1),
                .curve = k.curve,
                .tight = k.tight,
                .at = at,
                .swell = k.swell,
                .dusk = f.dusk,
                .origin = .{ s.point.x, s.point.y },
                .from = k.from,
                .pal_a = times(k.palette.a, k.brightness),
                .pal_b = times(k.palette.b, k.brightness),
                .pal_d = k.palette.d,
                .zone = if (f.phase == .run) time.zone(k, along) else 0,
                .old_bg = .{ ob.r, ob.g, ob.b },
                .new_bg = .{ nb.r, nb.g, nb.b },
                .w = c.size.w,
                .h = c.size.h,
            };
            // Past 1.45 screens from the crest (and the curve behind it)
            // the band adds less than a thousandth: unless the page dims,
            // only the strip within that is worked out.
            var lo: f32 = 0;
            var hi: f32 = along;
            if (f.dusk <= 0) {
                var a0 = (at - k.curve - 1.45) * along;
                var a1 = (at + 1.45) * along;
                if (k.from == .bottom or k.from == .right) {
                    const t0 = a0;
                    a0 = along - a1;
                    a1 = along - t0;
                }
                lo = std.math.clamp(@floor(a0), 0, along);
                hi = std.math.clamp(@ceil(a1), lo, along);
                if (hi - lo < 1) return;
            }
            const clock_bits: u64 = @bitCast(c.time);
            if (fld.zone <= 0) {
                picture(c, fld, .all, .{ 0, 0, c.size.w, c.size.h }, lo, hi, clock_bits);
                return;
            }
            const cut = std.math.clamp((at - 0.5 * k.curve) * along, 0, along);
            const w = c.size.w;
            const h = c.size.h;
            const new_box: [4]f32, const old_box: [4]f32 = switch (k.from) {
                .top => .{ .{ 0, 0, w, cut }, .{ 0, cut, w, h - cut } },
                .bottom => .{ .{ 0, h - cut, w, cut }, .{ 0, 0, w, h - cut } },
                .left => .{ .{ 0, 0, cut, h }, .{ cut, 0, w - cut, h } },
                .right => .{ .{ w - cut, 0, cut, h }, .{ 0, 0, w - cut, h } },
            };
            picture(c, fld, .new, new_box, lo, hi, clock_bits);
            picture(c, fld, .old, old_box, lo, hi, clock_bits);
        }
    };
}

/// The picture of the band for `part`, clipped to `box` (x, y, w, h in
/// the window's points), worked out where the strip from `lo` to `hi`
/// along the travel crosses it.
fn picture(c: *ui.Context, fld: *const field.Field, part: field.Part, box: [4]f32, lo: f32, hi: f32, clock: u64) void {
    if (box[2] <= 0 or box[3] <= 0) return;
    const sideways = fld.from == .left or fld.from == .right;
    const cx = if (sideways) field.along_cell else field.across_cell;
    const cy = if (sideways) field.across_cell else field.along_cell;
    // A texel past each side of the window: bilinear sampling at its
    // edges reads the picture's own.
    const tw = @ceil(fld.w / cx) + 2;
    const th = @ceil(fld.h / cy) + 2;
    var x_lo = box[0];
    var x_hi = box[0] + box[2];
    var y_lo = box[1];
    var y_hi = box[1] + box[3];
    if (sideways) {
        x_lo = @max(x_lo, lo);
        x_hi = @min(x_hi, hi);
    } else {
        y_lo = @max(y_lo, lo);
        y_hi = @min(y_hi, hi);
    }
    const key = switch (part) {
        .all => "liquid.band",
        .new => "liquid.band.new",
        .old => "liquid.band.old",
    };
    _ = c.open(.{ .absolute = true, .offset = .{ .x = box[0], .y = box[1] }, .width = .{ .px = box[2] }, .height = .{ .px = box[3] }, .clip = true }, key);
    defer c.end();
    _ = c.open(.{ .absolute = true, .offset = .{ .x = -cx - box[0], .y = -cy - box[1] }, .width = .{ .px = tw * cx }, .height = .{ .px = th * cy } }, null);
    defer c.end();
    const src: field.Picture = .{
        .field = fld,
        .part = part,
        .x0 = -cx,
        .y0 = -cy,
        .bw = tw * cx,
        .bh = th * cy,
        .x_lo = x_lo,
        .x_hi = x_hi,
        .y_lo = y_lo,
        .y_hi = y_hi,
    };
    const size: ui.Size = .{ .w = tw * cx, .h = th * cy };
    const real: ui.Size = .{ .w = tw / c.scale, .h = th / c.scale };
    const id = c.peekId("liquid.band.picture");
    _ = ui.picture(c, id, size, real, .{ .key = "liquid.band.picture" }, clock ^ @backingInt(part), src);
}

fn times(v: [3]f32, by: f32) [3]f32 {
    return .{ v[0] * by, v[1] * by, v[2] * by };
}

test {
    _ = time;
    _ = @import("sweep_math.zig");
    _ = @import("sweep_radial.zig");
    _ = field;
    _ = gather;
    _ = wave;
}
