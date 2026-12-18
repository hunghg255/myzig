//! The page leans in towards a point, lets go, and a ripple runs out of
//! it, as the liquid-glass kit's `gatherPage` (glass-gather.ts, MIT, Bilal
//! Abdullah Gürşen, after glimm's GlimmScope, glimm.dev, MIT, Noman Ijaz):
//! for a third of a second the page around the point is drawn in towards
//! it, softening in a ring around it; then it lets go, and one crest runs
//! outwards and leaves the page flat again. What arrives on a page nobody
//! pressed (a toast) is met by it.
//!
//!     gather: liquid.Gather = .{},
//!
//!     if (arrived) s.gather.start(c, point, .{});
//!     // after the page, before what arrives over it:
//!     s.gather.draw(c, null);
//!
//! The lean is an effect over the page (`sweep_lean.zsl`, which the page
//! turn (`sweep.zig`) leans its old page with too): it reads what is drawn
//! under it, so the page is live under it, and it is drawn only as far
//! out as it moves the page by a fifth of a point. Nothing happens under
//! reduced motion.
const std = @import("std");
const ui = @import("myzig").ui;
const cpu = @import("sweep_cpu.zig");
const radial = @import("sweep_radial.zig");

const lean_zsl = ui.shader.compile("liquid.lean", @embedFile("sweep_lean.zsl"));
/// The lean: compiled for the GPUs, written out for the CPU.
pub const lean_shader = cpu.with(&lean_zsl, cpu.Lean(&lean_zsl).color);

/// GATHER of the kit, times in seconds: `span` is the length the field
/// is measured by (the page leans most 0.45 of it from the point and is
/// left alone past 1.15 of it), `in` how long the page leans in,
/// `release` how long it takes to let go, `run` how long the crest takes
/// to reach the end of the field, `ramp` and `ring_in` how long it takes
/// to come up to strength, `peek` where it starts (a share of the
/// field), `haze` the blur of the ring around the point, in points (a
/// toast asks for a wider one: `toast_haze`).
pub const Tune = struct {
    span: f32 = 420,
    in: f32 = 0.36,
    release: f32 = 0.22,
    run: f32 = 1.1,
    ramp: f32 = 0.14,
    ring_in: f32 = 0.12,
    peek: f32 = 0.08,
    haze: f32 = 16,
};

/// The ring of blur a toast asks for (ARRIVE.haze in glass-toast.tsx).
pub const toast_haze: f32 = 40;

/// What is left as it is, live, with the page leaning in around it (what
/// was pressed): a box in the window's points, and its corner radius.
pub const Keep = struct {
    rect: ui.Rect,
    radius: f32 = 0,
};

/// Where the page is, one frame of it: how far in (0 to 2), how soft the
/// ring around the point is, how far out the crest is (a share of the
/// field) and how strong.
pub const Lean = struct {
    gather: f32 = 0,
    haze: f32 = 0,
    along: f32 = 0,
    ring: f32 = 0,
};

fn clamp01(v: f32) f32 {
    return std.math.clamp(v, 0, 1);
}

fn ease(t: f32) f32 {
    return t * t * (3 - 2 * t);
}

/// `gatherPage`'s frame `t` seconds in, taking over at `from` (how far in
/// the page was when it began); null once it has finished.
pub fn at(k: Tune, t: f32, from: f32) ?Lean {
    if (t < k.in) {
        const pull = clamp01(t / k.in);
        const g = from + (1 - from) * ease(pull) * pull;
        return .{ .gather = g, .haze = g };
    }
    const since = t - k.in;
    const r = clamp01(since / k.run);
    if (r >= 1) return null;
    const go = @max(0, 1 - since / k.release);
    const g = go * go;
    return .{
        .gather = g,
        .haze = g,
        .along = k.peek + (1 - k.peek) * (1 - std.math.pow(f32, 1 - r, 2.4)),
        .ring = std.math.pow(f32, 1 - r, 1.2) * ease(clamp01(since / k.ramp)) * ease(clamp01(since / k.ring_in)),
    };
}

/// A gather of the page: started at a point, it draws itself until its
/// ripple has run out. A second start takes over from where the first
/// had the page.
pub const Gather = struct {
    /// When it began, on the context's clock, while it runs.
    began: ?f64 = null,
    point: ui.Point = .{},
    tune: Tune = .{},
    /// How far in the page was when it began, and on the last frame.
    from: f32 = 0,
    last: f32 = 0,

    /// Leans the page in towards `point` (the window's points). Under
    /// reduced motion nothing happens.
    pub fn start(g: *Gather, c: *ui.Context, point: ui.Point, tune: Tune) void {
        if (ui.motion.reduced(c)) return;
        g.from = if (g.began != null) g.last else 0;
        g.began = c.time;
        g.point = point;
        g.tune = tune;
        c.changed = true;
    }

    /// Whether it is on the page.
    pub fn running(g: *const Gather) bool {
        return g.began != null;
    }

    /// Where the page is now, if it runs.
    pub fn frame(g: *const Gather, c: *const ui.Context) ?Lean {
        const b = g.began orelse return null;
        return at(g.tune, @floatCast(c.time - b), g.from);
    }

    /// Draws the lean over the window as it is drawn so far, as an
    /// overlay: what opens over the page after it is not leaned. `keep`
    /// is left as it is.
    pub fn draw(g: *Gather, c: *ui.Context, keep: ?Keep) void {
        const f = g.frame(c) orelse {
            g.began = null;
            g.last = 0;
            return;
        };
        c.animationFrame();
        g.last = f.gather;
        _ = c.openOverlay(.{ .absolute = true, .width = .{ .px = c.size.w }, .height = .{ .px = c.size.h } }, "liquid.gather");
        defer c.end();
        lean(c, g.point, f, .{ .span = g.tune.span, .haze = g.tune.haze, .keep = keep });
    }
};

/// How the lean is drawn: its span, its ring of blur (points) and what
/// it leaves as it is.
pub const Field = struct {
    span: f32,
    haze: f32 = 16,
    keep: ?Keep = null,
};

/// The lean of the page around `point`, as a box placed from the
/// current box's corner, which lies at the window's (both in points).
pub fn lean(c: *ui.Context, point: ui.Point, f: Lean, opts: Field) void {
    if (f.gather <= 0 and f.haze <= 0 and f.ring <= 0) return;
    const span = @max(120, opts.span);
    const fld: radial.Field = .of(span, f.gather, f.haze, 0, f.ring, opts.haze);
    const front = f.along * fld.reach;
    // Past `out` the page moves by less than a fifth of a point, where
    // the shader leaves it as it is: the box ends there.
    const out = moves(.of(span, f.gather, f.haze, front, f.ring, opts.haze)) + 16;
    const x0 = @max(0, @floor(point.x - out));
    const y0 = @max(0, @floor(point.y - out));
    const x1 = @min(c.size.w, @ceil(point.x + out));
    const y1 = @min(c.size.h, @ceil(point.y + out));
    if (x1 - x0 < 8 or y1 - y0 < 8) return;
    var keep: [4]f32 = .{ 0, 0, 0, 0 };
    var keep_r: f32 = 0;
    if (opts.keep) |k| if (k.rect.w > 0 and k.rect.h > 0) {
        keep = .{ k.rect.x + k.rect.w / 2 - x0, k.rect.y + k.rect.h / 2 - y0, k.rect.w / 2, k.rect.h / 2 };
        keep_r = @min(@min(k.rect.w, k.rect.h) / 2, k.radius);
    };
    const fx = ui.shaderEffect(c, &lean_shader, .{
        .o = [2]f32{ point.x - x0, point.y - y0 },
        .span = span,
        .gather = f.gather,
        .haze = f.haze,
        .front = front,
        .ring = f.ring,
        .haze_px = opts.haze,
        .keep = keep,
        .keep_r = keep_r,
    }, null, .{});
    _ = c.leaf(.{ .absolute = true, .offset = .{ .x = x0, .y = y0 }, .width = .{ .px = x1 - x0 }, .height = .{ .px = y1 - y0 }, .effect = fx }, .none, "liquid.lean");
}

/// How far from the point the lean moves or blurs the page by a fifth
/// of a point or more: its field, outside in.
fn moves(f: radial.Field) f32 {
    var d = f.reach;
    while (d > 0) : (d -= 2) {
        const v = f.at(d);
        // (`at` gives what shows; the box needs where it moves at all.)
        if (@abs(v[0]) + v[1] >= 0.15) return d;
    }
    return 0;
}

test "a gather leans in for 360 ms, lets go over 220 and its crest runs 1.1 s" {
    const k: Tune = .{};
    const mid = at(k, 0.18, 0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), mid.gather, 1e-6);
    try std.testing.expectEqual(@as(f32, 0), mid.ring);
    const top = at(k, 0.36, 0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), top.gather, 1e-6);
    try std.testing.expectApproxEqAbs(k.peek, top.along, 1e-6);
    const let_go = at(k, 0.36 + 0.11, 0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), let_go.gather, 1e-6);
    try std.testing.expect(let_go.ring > 0.75 and let_go.ring < 0.77 and let_go.along > 0.28 and let_go.along < 0.29);
    try std.testing.expectEqual(@as(f32, 0), at(k, 0.36 + 0.23, 0).?.gather);
    try std.testing.expect(at(k, 0.36 + 1.1, 0) == null);
    // A gather that takes over starts from where the page was.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), at(k, 0, 0.5).?.gather, 1e-6);
}
