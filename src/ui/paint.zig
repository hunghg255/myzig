//! Turns the laid out tree into the renderer's instances, in paint order,
//! and records the visible rectangles of interactive boxes for hit testing.
//! Boxes transformed (`Style.transform`) draw their subtree in its own
//! space (`paint_xf.zig`); gradients, blurs and effects add rows of data
//! after the instances (`gpu.Frame`).
const std = @import("std");
const scrollbar = @import("scrollbar.zig");
const types = @import("types.zig");
const metal = @import("gpu.zig");
const text_mod = @import("text.zig");
const rich = text_mod.rich;
const ctx_mod = @import("context.zig");
const xf = @import("paint_xf.zig");
const fx = @import("effect.zig");
const pm = @import("paint_motion.zig");
const Context = ctx_mod.Context;
const none = ctx_mod.none;

/// A frame being painted: where its instances and rows go, and the space
/// the box being painted draws in.
pub const Painter = struct {
    c: *Context,
    out: *std.ArrayList(metal.Instance),
    rows: std.ArrayList([4]f32) = .empty,
    sp: xf.Space = .{},
    /// Boxes gone that go to their exit, and those drawn so far.
    going: @import("motion_transition.zig").Going = .{},
    going_drawn: u32 = 0,
    /// Each box's ink (`paint_ink.zig`), when painting skips what is out
    /// of view.
    ink: ?ink_mod.Inks = null,
    /// Told what each box of a retained island paints (`island_paint.zig`).
    rec: ?*const Recorder = null,
    /// Paints a box of a retained island again as it painted last frame,
    /// when it can (`island_replay.zig`).
    fast: ?*const Fast = null,
};

/// Paints box `index` as `paintNode` would, from what it kept: false,
/// having painted nothing, when it may not.
pub const Fast = struct {
    ctx: *anyopaque,
    node: *const fn (ctx: *anyopaque, p: *Painter, index: u32, clip: types.Rect, opacity: f32, selectable: bool) bool,
};

/// What box `index` painted of its own: from instance `first` on, in
/// `clip`, at `opacity`; `unusual` when it painted in a space of its own.
pub const Recorder = struct {
    ctx: *anyopaque,
    node: *const fn (ctx: *anyopaque, p: *Painter, index: u32, clip: types.Rect, opacity: f32, selectable: bool, first: usize, unusual: bool) void,
};

/// Whether painting skips the boxes whose ink is clipped out (tests turn
/// it off to compare), and how many it skipped.
pub var cull = true;
pub var skipped: usize = 0;

pub fn paint(c: *Context, out: *std.ArrayList(metal.Instance)) void {
    out.clearRetainingCapacity();
    kg.begin(&c.glyphs, c.gpa);
    var p: Painter = .{ .c = c, .out = out };
    if (cull) p.ink = ink_mod.begin(c);
    if (c.motion.boxes.count() > 0) p.going = @import("motion_transition.zig").going(c);
    paintNode(&p, 0, types.Rect.infinite, 1, false);
    pm.finish(&p);
    metal.appendRows(c.gpa, out, p.rows.items) catch {};
}

/// The width of the border a box paints (none under a gradient).
pub fn borderOf(st: *const types.Style) f32 {
    return if (st.border != null and st.gradient == null) st.border_width else 0;
}

/// Where a clipping box clips its children: inside its border, as CSS
/// clips to the padding box, so at the edges and round the corners they
/// no longer paint over it.
pub fn padBox(st: *const types.Style, r: types.Rect) types.Rect {
    const bw = borderOf(st);
    return if (bw > 0) r.inset(.all(bw)) else r;
}

fn snap(v: f32, scale: f32) f32 {
    return @round(v * scale) / scale;
}

/// A border's width in whole device pixels, one at least: at 1.25x or
/// 1.5x a 1-point border otherwise covers a pixel and a grey part of the
/// next. Its place is left alone (a retained island moves its boxes by
/// parts of a pixel, and must paint as they would built there).
fn snapWidth(w: f32, scale: f32) f32 {
    if (w <= 0 or scale <= 0) return w;
    return @max(1, @round(w * scale)) / scale;
}

fn push(c: *Context, out: *std.ArrayList(metal.Instance), inst: metal.Instance) void {
    out.append(c.gpa, inst) catch {};
}

/// Places the instances from `first` on in the painter's space.
fn placeFrom(p: *Painter, first: usize) void {
    if (p.sp.mode == .plain) return;
    for (p.out.items[first..]) |*i| i.* = xf.place(&p.sp, i.*);
}

pub fn paintNode(p: *Painter, index: u32, clip_in: types.Rect, opacity_in: f32, selectable_in: bool) void {
    const c = p.c;
    const out = p.out;
    // Nothing changes the tree while it is painted: read it in place.
    const n = c.node(index);
    const st = &n.style;
    const selectable = (selectable_in or st.selectable) and !st.control;
    const opacity = opacity_in * st.opacity;
    const r = n.rect;
    if (opacity <= 0.001) return;
    var clip = clip_in;
    const saved = p.sp;
    defer p.sp = saved;
    // Its transform about its origin, then the move a transition makes.
    var local: ?types.Affine = null;
    if (st.transform) |t| if (!t.isIdentity()) {
        local = t.about(.{ .x = r.x + st.transform_origin.x * r.w, .y = r.y + st.transform_origin.y * r.h });
    };
    if (pm.offset(p, index)) |m| local = if (local) |l| m.mul(l) else m;
    if (local) |l| {
        const entered = xf.enter(&p.rows, c.alloc(), p.sp, l, clip) orelse return;
        p.sp = entered[0];
        clip = entered[1];
    }
    const visible = r.intersect(clip);
    if (n.input_handler) |h| h.inverse = p.sp.m.inverse() orelse .{};
    if (c.canvas_record) |record| record(c, n.id, r, p.sp.m, p.sp.mode == .general, p.sp.outer, clip);
    const clip4 = metal.clip4(clip);
    const rect4: [4]f32 = .{ r.x, r.y, r.w, r.h };
    const first_own = out.items.len;
    const layer = st.blur > 0 and visible.w > 0 and visible.h > 0;
    if (layer) fx.beginLayer(p, st.blur, rect4, clip4);

    paintOwn(p, index, n, clip, opacity, selectable);
    if (p.rec) |rec| if (c.island.inKept(index)) rec.node(rec.ctx, p, index, clip, opacity, selectable, first_own, layer or local != null);
    if (n.interactive and visible.w > 0 and visible.h > 0) c.next_hits.append(c.gpa, xf.hit(&p.sp, n.id, index, visible, false)) catch {};

    var child_clip = clip;
    const bw = borderOf(st);
    const inner = padBox(st, r);
    const inner_visible = if (bw > 0) inner.intersect(clip) else visible;
    if (st.clip) child_clip = inner_visible;
    if (st.scroll) {
        child_clip = inner_visible;
        var h = xf.hit(&p.sp, n.id, index, visible, true);
        h.with_shift = st.wheel_with_shift;
        c.next_hits.append(c.gpa, h) catch {};
    }
    const first = out.items.len;
    // What paints from here on is over a web view's page (`webview.zig`).
    if (c.web) |l| l.mark(l, index, first);
    placeFrom(p, first_own);
    if (p.going.n > 0) pm.drawGoing(p, n.id);
    // A retained island's boxes: what changed in what they painted last
    // frame (`island_paint.zig`).
    const kept = if (index == c.island.box) if (c.island.island) |isl| isl.painter else null else null;
    if (kept) |fns| fns.children(p, index, child_clip, opacity, selectable) else paintChildren(p, n, child_clip, opacity, selectable);
    if ((st.clip or st.scroll) and st.radius > 0) {
        const s = if (p.sp.mode == .similar) p.sp.m.a else 1;
        if (st.radius > bw) roundClip(out.items[first..], xf.toInstance(&p.sp, inner), xf.toInstance(&p.sp, inner_visible), (st.radius - bw) * s, st.corners == .continuous);
    }

    if (st.scroll and st.scrollbar) {
        const before = out.items.len;
        paintScrollbar(p, c, out, n, visible, opacity);
        placeFrom(p, before);
    }
    if (layer) {
        const before = out.items.len;
        fx.endLayer(p, st.blur, rect4, clip4);
        placeFrom(p, before);
    }
    pm.keep(p, index, first_own);
}

/// The boxes inside box `n`, in its clip, at its opacity.
pub fn paintChildren(p: *Painter, n: *const ctx_mod.Node, child_clip: types.Rect, opacity: f32, selectable: bool) void {
    const c = p.c;
    // Out of view, what is inside it was not laid out (`layout_cull.zig`).
    var child = if (n.culled) none else n.first_child;
    while (child != none) : (child = c.node(child).next) {
        if (p.ink) |*inks| if (p.sp.mode == .plain) {
            if (!inks.shows(child, selectable, child_clip)) {
                skipped +%= 1;
                continue;
            }
        };
        if (p.fast) |f| if (f.node(f.ctx, p, child, child_clip, opacity, selectable)) continue;
        paintNode(p, child, child_clip, opacity, selectable);
    }
}

/// What box `index` paints of its own, not the boxes inside it: its
/// shadow, background, border and content, in `clip`, at `opacity`.
pub fn paintOwn(p: *Painter, index: u32, n: *const ctx_mod.Node, clip: types.Rect, opacity: f32, selectable: bool) void {
    const c = p.c;
    const out = p.out;
    const st = &n.style;
    const r = n.rect;
    const visible = r.intersect(clip);
    const clip4 = metal.clip4(clip);
    const rect4: [4]f32 = .{ r.x, r.y, r.w, r.h };
    if (visible.w > 0 and visible.h > 0) {
        if (st.shadow) |sh| push(c, out, .{
            .rect = .{ r.x, r.y + sh.y, r.w, r.h },
            .color = metal.color4(sh.color.alpha(opacity)),
            .radius = st.corners.signed(st.radius),
            // CSS's blur radius is twice the Gaussian's standard deviation.
            .border_width = sh.blur / 2,
            .kind = metal.Kind.shadow,
            .clip = clip4,
        });
        if (st.effect) |e| fx.paint(p, e, st, rect4, clip4);
        if (st.background != null or (st.border != null and st.gradient == null)) push(c, out, .{
            .rect = rect4,
            .color = metal.color4((st.background orelse types.Color.transparent).alpha(opacity)),
            .border_color = metal.color4((st.border orelse types.Color.transparent).alpha(opacity)),
            .border_width = if (st.border != null and st.gradient == null) (if (p.sp.mode == .plain) snapWidth(st.border_width, c.scale) else st.border_width) else 0,
            .radius = st.corners.signed(st.radius),
            .clip = clip4,
        });
        if (st.gradient) |g| @import("gradient.zig").paint(p, g.*, st, rect4, clip4, opacity);
        switch (n.content) {
            .text => |*t| paintText(p, index, n, t, clip4, opacity, selectable),
            .icon => |ic| if (c.text.atlas.symbol(ic.name, ic.size, @backingInt(ic.weight))) |sp| {
                // Centered in its box, which may be larger (a fixed frame).
                const inner = r.inset(st.padding);
                const x = inner.x + (inner.w - (sp.w + 2 * sp.x)) / 2;
                const y = inner.y + (inner.h - (sp.h + 2 * sp.y)) / 2;
                push(c, out, .{
                    .rect = .{ snap(x, c.scale) + sp.x, snap(y, c.scale) + sp.y, sp.w, sp.h },
                    .color = metal.color4(ic.color.alpha(opacity)),
                    .uv = sp.uv,
                    .kind = metal.Kind.text,
                    .clip = clip4,
                });
            },
            .image => |im| if (if (im.side == 0) c.text.images.get(im.key, im.bytes) else c.text.images.getFit(im.key, im.bytes, im.side)) |e| push(c, out, .{
                // A picture (an SVG, a canvas) is drawn at the window's
                // pixels: on the pixel grid, at its pixel size, or it blurs
                // (at 125%, between pixels).
                .rect = if (im.bytes.len == 0) .{ snap(r.x, c.scale), snap(r.y, c.scale), snap(r.w, c.scale), snap(r.h, c.scale) } else rect4,
                .color = .{ 1, 1, 1, im.opacity * opacity },
                .uv = sourceUv(e, im.source),
                .radius = st.corners.signed(st.radius),
                // Unused by pictures: positive samples the nearest texel.
                .border_width = if (im.pixelated) 1 else 0,
                .kind = metal.Kind.image,
                .clip = clip4,
            }),
            .none => {},
        }
    }
}

const ink_mod = @import("paint_ink.zig");
pub const Ink = ink_mod.Ink;

fn paintText(p: *Painter, index: u32, n: *const ctx_mod.Node, t: *const ctx_mod.Content.Text, clip4: [4]f32, opacity: f32, selectable: bool) void {
    const c = p.c;
    const out = p.out;
    const sel: ?Sel = if (selectable) .{ .id = n.id, .index = index, .x0 = n.rect.x, .x1 = n.rect.x + n.rect.w } else null;
    const inner = n.rect.inset(n.style.padding);
    if (t.style.wrap) {
        const f = c.text.font(t.style);
        const lh = lineHeight(f, t.style);
        for (t.lines, 0..) |l, i| {
            const y = inner.y + lh * @as(f32, @floatFromInt(i));
            textRun(c, out, t, l.start, l.end, inner.x, y, f, lh, clip4, opacity, sel, n.id +% i);
        }
    } else {
        // A retained island's line, as it was: what it painted then
        // (while its boxes stay where they were, or moved with its box).
        if ((c.island.placed or c.island.shifted) and c.island.inKept(index) and keep_mod.keeps(t, sel != null)) if (c.island.island) |isl| if (isl.lines) |fns| {
            const D = struct {
                c: *Context,
                out: *std.ArrayList(metal.Instance),
                t: *const ctx_mod.Content.Text,
                x: f32,
                y: f32,
                clip4: [4]f32,
                opacity: f32,
                fn run(q: *const anyopaque) void {
                    const d: *const @This() = @ptrCast(@alignCast(q));
                    const f = d.c.text.font(d.t.style);
                    textRun(d.c, d.out, d.t, 0, d.t.str.len, d.x, d.y, f, lineHeight(f, d.t.style), d.clip4, d.opacity, null, 0);
                }
            };
            const d: D = .{ .c = c, .out = out, .t = t, .x = inner.x, .y = inner.y, .clip4 = clip4, .opacity = opacity };
            return fns.paint(c, isl.events.gpa, &isl.texts, index, t, inner.x, inner.y, clip4, opacity, out, .{ .ctx = &d, .run = D.run });
        };
        const f = c.text.font(t.style);
        textRun(c, out, t, 0, t.str.len, inner.x, inner.y, f, lineHeight(f, t.style), clip4, opacity, sel, n.id);
    }
}

const keep_mod = @import("paint_keep.zig");
const kg = @import("paint_glyphs.zig");

fn lineHeight(f: text_mod.Font, style: types.TextStyle) f32 {
    return if (style.leading == 1) f.lineHeight() else @ceil(f.lineHeight() * style.leading);
}

/// A selectable text: its id, its place in the tree, and the box's
/// horizontal extent.
const Sel = struct { id: u64, index: u32, x0: f32, x1: f32 };

/// Draws bytes [start, end) of `t`, each glyph in its span's color; a
/// line of plain text is kept for the next frame, by its `slot` (its box's
/// id and row), and drawn from what the last one kept when it can
/// (`paint_glyphs.zig`).
fn textRun(c: *Context, out: *std.ArrayList(metal.Instance), t: *const ctx_mod.Content.Text, start: usize, end: usize, x: f32, y: f32, f: text_mod.Font, lh: f32, clip4: [4]f32, opacity: f32, sel: ?Sel, slot: u64) void {
    const style = t.style;
    // Cull lines wholly above or below the clip before shaping them; a
    // selectable one still counts for where the pointer is.
    if (y > clip4[3] or y + lh < clip4[1] or x > clip4[2]) {
        if (sel) |s| if (y + lh <= c.input.mouse.y) {
            c.selection.below = .{ .id = s.id, .at = end };
            if (!c.selection.next_order.contains(s.id)) c.selection.next_order.put(c.gpa, s.id, @intCast(c.selection.next_order.count())) catch {};
        };
        return;
    }
    const styled = t.spans.len > 0 and rich.styled(t.spans);
    const key = if (styled) 0 else @TypeOf(c.text.*).key(t.str[start..end], style, 1);
    const lay = if (styled) rich.layout(c.text, t.str[start..end], style, t.spans, start) else c.text.layoutKeyed(key, t.str[start..end], style);
    if (lay.glyphs.len == 0 or x + lay.width < clip4[0]) return;
    const scale = c.scale;
    // The line's extra height (its leading) goes half above, half below.
    const parts: [3]f32 = .{ (lh - f.lineHeight()) / 2, f.leading / 2, f.ascent };
    const baseline = snap(y + parts[0] + parts[1] + parts[2], scale);
    const kept = keep_mod.rec;
    if (kept) |r| r.line(parts, lh, lay);
    const base = metal.color4(t.color.alpha(opacity));
    if (sel) |s| @import("selection.zig").line(c, out, s.id, s.index, t.str, start, end, lay, x, y, lh, s.x0, s.x1, clip4);
    if (t.spans.len > 0) decorations(c, out, t, lay, start, end, x, baseline, f, clip4, opacity);
    // A plain line is kept for the next frame, or drawn from the last.
    const plain = t.spans.len == 0 and kept == null;
    var head: kg.Head = .{ .slot = slot, .key = key, .x = x, .color = base, .right = -std.math.inf(f32), .scale = scale, .atlas = @as(u64, c.text.atlas.size) << 32 | c.text.atlas.resets, .drops = c.text.drops };
    if (plain) if (c.glyphs) |k| if (k.replay(&head, baseline, clip4, out)) return;
    // Room for every glyph, so that a line kept has all it drew.
    const room = if (out.ensureUnusedCapacity(c.gpa, lay.glyphs.len)) true else |_| false;
    const first = out.items.len;
    var span_i: usize = 0;
    for (lay.glyphs) |g| {
        const pen = (x + g.x) * scale;
        if (pen / scale > clip4[2]) {
            if (kept) |r| r.cut();
            // Never replayed: the rest of it was not drawn.
            head.right = std.math.inf(f32);
            break;
        }
        if (g.x > head.right) head.right = g.x;
        const px = @floor(pen);
        const bin: u8 = @intFromFloat(@min(text_mod.subpixel_bins - 1, @floor((pen - px) * text_mod.subpixel_bins)));
        const sp = c.text.glyph(g, bin) orelse continue;
        var color = base;
        if (t.spans.len > 0) {
            const at = start + g.index;
            while (span_i < t.spans.len and t.spans[span_i].end <= at) span_i += 1;
            // Glyphs of a run are mostly in order; a ligature or bidi may step back.
            if (span_i < t.spans.len and t.spans[span_i].start > at) {
                span_i = 0;
                while (span_i < t.spans.len and t.spans[span_i].end <= at) span_i += 1;
            }
            if (span_i < t.spans.len and t.spans[span_i].start <= at) if (t.spans[span_i].color) |sc| {
                color = metal.color4(sc.alpha(opacity));
            };
        }
        if (kept) |r| r.glyph(g, sp, bin);
        // The glyph's and its sprite's offsets from the baseline, for
        // `paint_glyphs.zig`, until the line is drawn.
        push(c, out, .{
            .rect = .{ px / scale + sp.x, baseline - g.y + sp.y, sp.w, sp.h },
            .color = color,
            .border_color = .{ g.y, sp.y, 0, 0 },
            .uv = sp.uv,
            .kind = metal.Kind.text,
            .clip = clip4,
        });
    }
    const drawn = out.items[first..];
    if (plain and room) if (c.glyphs) |k| k.keep(&head, drawn);
    for (drawn) |*i| i.border_color = @splat(0);
}

/// The x of the first glyph at or after byte `at` of the line, else its end.
fn xAt(lay: text_mod.Layout, at: usize) f32 {
    for (lay.glyphs) |g| if (g.index >= at) return g.x;
    return lay.width;
}

/// What spans draw besides their glyphs: backgrounds (inline code, marks)
/// behind the text, underlines (links) and lines through.
fn decorations(c: *Context, out: *std.ArrayList(metal.Instance), t: *const ctx_mod.Content.Text, lay: text_mod.Layout, start: usize, end: usize, x: f32, baseline: f32, f: text_mod.Font, clip4: [4]f32, opacity: f32) void {
    for (t.spans) |sp| {
        if (sp.end <= start or sp.start >= end) continue;
        if (sp.background == null and !sp.underline and !sp.strike) continue;
        const a = @max(sp.start, start) - start;
        const b = @min(sp.end, end) - start;
        const x0 = x + xAt(lay, a);
        const x1 = x + xAt(lay, b);
        if (x1 <= x0) continue;
        const color = sp.color orelse t.color;
        if (sp.background) |bg| push(c, out, .{
            .rect = .{ x0 - 3, baseline - f.ascent * 0.92 - 2, x1 - x0 + 6, (f.ascent + f.descent) * 0.92 + 4 },
            .color = metal.color4(bg.alpha(opacity)),
            .radius = 4,
            .clip = clip4,
        });
        if (sp.underline) push(c, out, .{
            .rect = .{ x0, baseline + 2, x1 - x0, 1 },
            .color = metal.color4(color.alpha(0.6 * opacity)),
            .clip = clip4,
        });
        if (sp.strike) push(c, out, .{
            .rect = .{ x0, baseline - f.ascent * 0.32, x1 - x0, 1 },
            .color = metal.color4(color.alpha(opacity)),
            .clip = clip4,
        });
    }
}

/// What a box with rounded corners clips is cut by its corners too: each
/// instance it clipped whose clip shares one of the box's corners (one the
/// box's own clip didn't cut off) has that corner rounded. A clip within
/// keeps its own rounding. Continuous corners cut as the box's do.
fn roundClip(items: []metal.Instance, box: types.Rect, visible: types.Rect, radius: f32, continuous: bool) void {
    const round = if (continuous) &metal.clipContinuous else &metal.clipRound;
    const near = struct {
        fn f(a: f32, b: f32) bool {
            return @abs(a - b) < 0.01;
        }
    }.f;
    const v = metal.clip4(visible);
    const b = metal.clip4(box);
    // The box's corners left whole by its own clip: 1 top left, 2 top
    // right, 4 bottom right, 8 bottom left.
    var whole: u4 = 0;
    if (near(v[0], b[0]) and near(v[1], b[1])) whole |= 1;
    if (near(v[2], b[2]) and near(v[1], b[1])) whole |= 2;
    if (near(v[2], b[2]) and near(v[3], b[3])) whole |= 4;
    if (near(v[0], b[0]) and near(v[3], b[3])) whole |= 8;
    if (whole == 0) return;
    for (items) |*i| {
        const k = i.clip;
        var corners: u4 = 0;
        if (near(k[0], v[0]) and near(k[1], v[1])) corners |= 1;
        if (near(k[2], v[2]) and near(k[1], v[1])) corners |= 2;
        if (near(k[2], v[2]) and near(k[3], v[3])) corners |= 4;
        if (near(k[0], v[0]) and near(k[3], v[3])) corners |= 8;
        corners &= whole;
        if (corners == 0) continue;
        const had = metal.clipCorners(i.clip_round);
        if (had.corners == 0) {
            i.clip_round = round(radius, corners);
        } else if (near(had.radius, radius) and had.continuous == continuous) i.clip_round = round(radius, had.corners | corners);
    }
}

fn paintScrollbar(p: anytype, c: *Context, out: *std.ArrayList(metal.Instance), n: *const ctx_mod.Node, visible: types.Rect, opacity: f32) void {
    const offset = c.scroll.get(n.id) orelse 0;
    // The content's size: from the first child's start to the last child's end.
    if (n.first_child == none) return;
    const first = c.node(n.first_child).rect;
    const last = c.node(n.last_child).rect;
    const horizontal = n.style.direction == .row;
    // At the edge that can be seen: a box wider than the window around it
    // keeps its bar in view.
    // What layout found it can scroll says how much there is: its children
    // can be absolute (a text editor's rows), and say nothing of it.
    const limit = c.scroll_limit.get(n.id);
    const g = (if (horizontal)
        scrollbar.geometry(true, n.rect.x, n.rect.w, if (limit) |l| n.rect.w + l else last.x + last.w - first.x + n.style.padding.horizontal(), offset, @min(n.rect.y + n.rect.h, visible.y + visible.h))
    else
        scrollbar.geometry(false, n.rect.y, n.rect.h, if (limit) |l| n.rect.h + l else last.y + last.h - first.y + n.style.padding.vertical(), offset, @min(n.rect.x + n.rect.w, visible.x + visible.w))) orelse return;
    const dragged = if (c.bar_drag) |d| d.id == n.id else false;
    push(c, out, .{
        .rect = .{ g.thumb.x, g.thumb.y, g.thumb.w, g.thumb.h },
        .color = metal.color4(c.theme.muted.alpha((if (dragged) @as(f32, 0.85) else 0.55) * opacity)),
        .radius = scrollbar.thickness / 2,
        .clip = metal.clip4(visible),
    });
    // A press finds it only where it can be seen, and drawn as laid out.
    if (p.sp.mode != .plain) return;
    const x0 = @max(g.grip.x, visible.x);
    const y0 = @max(g.grip.y, visible.y);
    const x1 = @min(g.grip.x + g.grip.w, visible.x + visible.w);
    const y1 = @min(g.grip.y + g.grip.h, visible.y + visible.h);
    if (x1 <= x0 or y1 <= y0) return;
    const tx0 = @max(g.track.x, visible.x);
    const ty0 = @max(g.track.y, visible.y);
    const tx1 = @min(g.track.x + g.track.w, visible.x + visible.w);
    const ty1 = @min(g.track.y + g.track.h, visible.y + visible.h);
    c.next_bars.append(c.gpa, .{
        .id = n.id,
        .horizontal = horizontal,
        .grip = .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 },
        .track = .{ .x = tx0, .y = ty0, .w = @max(0, tx1 - tx0), .h = @max(0, ty1 - ty0) },
        .thumb_len = if (horizontal) g.grip.w else g.grip.h,
        .thumb_start = g.thumb_start,
        .track_start = g.track_start,
        .span = g.span,
        .max = g.max,
        .hits_below = c.next_hits.items.len,
    }) catch {};
}

/// The atlas coordinates of the part `source` (x, y, w, h in the picture's
/// own pixels) of picture `e`; all of it when null.
pub fn sourceUv(e: @import("images.zig").Entry, source: ?[4]f32) [4]f32 {
    const r = source orelse return e.uv;
    const w: f32 = @floatFromInt(@max(e.width, 1));
    const h: f32 = @floatFromInt(@max(e.height, 1));
    const du = e.uv[2] - e.uv[0];
    const dv = e.uv[3] - e.uv[1];
    return .{ e.uv[0] + du * r[0] / w, e.uv[1] + dv * r[1] / h, e.uv[0] + du * (r[0] + r[2]) / w, e.uv[1] + dv * (r[1] + r[3]) / h };
}
