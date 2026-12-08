//! A retained island's lines painted from what they painted last frame
//! (`paint_keep.zig`): whatever changes a line, its color, its words, the
//! opacity of the box it is in, the scale, it paints as the same view
//! built every frame does.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const words = [_][]const u8{ "Amber", "Birch", "Cedar" };

const Lines = struct {
    isl: ui.Island,
    retain: bool,
    red: signals.Signal(bool) = .init(false),
    word: signals.Signal(usize) = .init(0),
    faint: signals.Signal(bool) = .init(false),
    /// A box with a background or none: more instances, or fewer.
    mark: signals.Signal(bool) = .init(false),
    /// A box seen or not (opacity 0): one not painted last frame.
    shown: signals.Signal(bool) = .init(false),
    /// A box with a gradient or none, painted with rows of data.
    ramp: signals.Signal(bool) = .init(false),
    /// A box the pointer can be over, or not.
    pointable: signals.Signal(bool) = .init(false),
    /// A row far out of view, in a list of 200.
    far: signals.Signal(bool) = .init(false),
    /// A box in a row far out of view.
    deep: signals.Signal(bool) = .init(false),
    /// A row far below the window, not clipped, seen or not.
    ghost: signals.Signal(bool) = .init(false),

    fn color(red: bool) ui.Color {
        return if (red) ui.Color.hex(0xd00000) else ui.Color.black;
    }

    fn view(s: *Lines, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(8) });
        defer ui.end(c);
        if (s.retain) return ui.retained(c, &s.isl, .{ .width = .fill }, s, island);
        _ = c.open(.{ .width = .fill }, null);
        defer c.end();
        body(s, c, null);
    }

    fn island(s: *Lines, c: *Context, isl: *ui.Island) void {
        body(s, c, isl);
    }

    fn body(s: *Lines, c: *Context, isl: ?*ui.Island) void {
        const box = c.open(.{ .width = .fill, .gap = 4, .opacity = if (s.faint.peek()) 0.5 else 1 }, null);
        if (isl) |i| i.bind(box, .paint, &s.faint, struct {
            fn f(x: *signals.Signal(bool), n: *Node) void {
                n.style.opacity = if (x.get()) 0.5 else 1;
            }
        }.f);
        for (0..12) |k| {
            const t = c.leaf(.{}, .{ .text = .{ .str = words[(k + s.word.peek()) % words.len], .style = .{ .size = 13 }, .color = color(s.red.peek() and k % 2 == 0) } }, null);
            if (isl) |i| {
                const L = struct {
                    s: *Lines,
                    k: usize,
                    fn f(l: *@This(), n: *Node) void {
                        n.content.text.color = color(l.s.red.get() and l.k % 2 == 0);
                        n.content.text.str = words[(l.k + l.s.word.get()) % words.len];
                    }
                };
                const l = c.alloc().create(L) catch @panic("OOM");
                l.* = .{ .s = s, .k = k };
                i.bind(t, .paint, l, L.f);
            }
        }
        c.end();
        const m = c.leaf(.{ .width = .{ .px = 40 }, .height = .{ .px = 10 }, .background = if (s.mark.peek()) ui.Color.hex(0x0a84ff) else null }, .none, null);
        if (isl) |i| i.bind(m, .paint, &s.mark, struct {
            fn f(x: *signals.Signal(bool), n: *Node) void {
                n.style.background = if (x.get()) ui.Color.hex(0x0a84ff) else null;
            }
        }.f);
        const h = c.open(.{ .opacity = if (s.shown.peek()) 1 else 0 }, null);
        _ = c.leaf(.{}, .{ .text = .{ .str = "Hidden", .style = .{ .size = 13 }, .color = .black } }, null);
        c.end();
        if (isl) |i| i.bind(h, .paint, &s.shown, struct {
            fn f(x: *signals.Signal(bool), n: *Node) void {
                n.style.opacity = if (x.get()) 1 else 0;
            }
        }.f);
        const g = c.leaf(.{ .width = .{ .px = 40 }, .height = .{ .px = 10 }, .gradient = if (s.ramp.peek()) &blend else null }, .none, null);
        if (isl) |i| i.bind(g, .paint, &s.ramp, struct {
            fn f(x: *signals.Signal(bool), n: *Node) void {
                n.style.gradient = if (x.get()) &blend else null;
            }
        }.f);
        const q = c.leaf(.{ .width = .{ .px = 40 }, .height = .{ .px = 10 }, .background = .black }, .none, null);
        c.node(q).interactive = s.pointable.peek();
        if (isl) |i| i.bind(q, .paint, &s.pointable, struct {
            fn f(x: *signals.Signal(bool), n: *Node) void {
                n.interactive = x.get();
            }
        }.f);
        _ = c.open(.{ .width = .fill, .height = .{ .px = 40 }, .clip = true }, null);
        _ = c.open(.{ .width = .fill }, null);
        for (0..200) |k| {
            const r = c.open(.{ .width = .fill, .height = .{ .px = 20 }, .background = farColor(k == 150 and s.far.peek()) }, null);
            if (k == 150) if (isl) |i| i.bind(r, .paint, &s.far, struct {
                fn f(x: *signals.Signal(bool), n: *Node) void {
                    n.style.background = farColor(x.get());
                }
            }.f);
            if (k == 160) {
                const d = c.leaf(.{ .width = .{ .px = 10 }, .height = .{ .px = 10 }, .background = farColor(s.deep.peek()) }, .none, null);
                if (isl) |i| i.bind(d, .paint, &s.deep, struct {
                    fn f(x: *signals.Signal(bool), n: *Node) void {
                        n.style.background = farColor(x.get());
                    }
                }.f);
            }
            c.end();
        }
        c.end();
        c.end();
        // Not clipped: rows far below the window are out of view.
        _ = c.open(.{ .width = .fill }, null);
        for (0..80) |k| {
            const r = c.leaf(.{ .width = .fill, .height = .{ .px = 20 }, .background = .black, .opacity = if (k == 75 and !s.ghost.peek()) 0 else 1 }, .none, null);
            if (k == 75) if (isl) |i| i.bind(r, .paint, &s.ghost, struct {
                fn f(x: *signals.Signal(bool), n: *Node) void {
                    n.style.opacity = if (x.get()) 1 else 0;
                }
            }.f);
        }
        c.end();
    }

    fn farColor(on: bool) ui.Color {
        return if (on) ui.Color.hex(0xd00000) else ui.Color.white;
    }

    const blend: @import("types.zig").Gradient = .{ .stops = &.{ .{ .color = .black, .at = 0 }, .{ .color = .white, .at = 1 } } };
};

const Pair = struct {
    kept: Lines,
    built: Lines,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Lines.view), .{ .width = 240, .height = 260 });
        try p.b.init(gpa, .init(&p.built, Lines.view), .{ .width = 240, .height = 260 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        // What the pointer can be over, by name and place.
        const x = p.a.ctx.hits.items;
        const y = p.b.ctx.hits.items;
        try std.testing.expectEqual(y.len, x.len);
        for (x, y) |h, k| {
            try std.testing.expectEqual(k.id, h.id);
            try std.testing.expectEqual(k.rect, h.rect);
        }
    }

    fn set(p: *Pair, comptime field: []const u8, v: anytype) !void {
        @field(p.kept, field).set(v);
        @field(p.built, field).set(v);
        try p.frame();
    }
};

test "a retained island's lines paint what changed in them, and as they did when nothing did" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    const kept = p.kept.isl.texts.entries.count();
    try std.testing.expectEqual(@as(usize, 12), kept);
    // Their color; words as long, in their place; the box's opacity.
    try p.set("red", true);
    try p.set("word", 1);
    try p.set("faint", true);
    try p.set("red", false);
    try p.set("word", 2);
    try p.set("faint", false);
    // At another scale, glyphs are drawn again.
    p.a.scale = 1;
    p.b.scale = 1;
    p.a.text.setScale(1);
    p.b.text.setScale(1);
    try p.frame();
    try p.frame();
    try std.testing.expectEqual(kept, p.kept.isl.texts.entries.count());
}

test "a retained island paints anew only what its bindings changed, else it is painted whole" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    const s = &p.kept.isl.paint;
    // Colors and words: the lines are painted where they were.
    const whole = s.recorded;
    try p.set("red", true);
    try p.set("word", 1);
    try p.set("red", false);
    try std.testing.expectEqual(whole, s.recorded);
    try std.testing.expect(s.patched >= 3);
    // A background more, or one less; a box seen that was not; the
    // opacity of a box the lines are in: painted whole.
    for ([_][]const u8{ "mark", "shown", "faint" }) |f| {
        for ([_]bool{ true, false }) |v| {
            const before = s.recorded;
            if (std.mem.eql(u8, f, "mark")) try p.set("mark", v) else if (std.mem.eql(u8, f, "shown")) try p.set("shown", v) else try p.set("faint", v);
            try std.testing.expectEqual(before + 1, s.recorded);
        }
    }
    // A gradient paints rows of data: painted whole, and not kept while
    // it shows.
    try p.set("ramp", true);
    try std.testing.expect(!s.ok);
    var before = s.recorded;
    try p.set("ramp", false);
    try std.testing.expectEqual(before + 1, s.recorded);
    // The pointer over a box, or not: whole.
    for ([_]bool{ true, false }) |v| {
        before = s.recorded;
        try p.set("pointable", v);
        try std.testing.expectEqual(before + 1, s.recorded);
    }
    // A row far out of view, not laid out: what is painted stays.
    const kept = s.recorded;
    try p.set("far", true);
    try p.set("far", false);
    try p.set("deep", true);
    try p.set("deep", false);
    try std.testing.expectEqual(kept, s.recorded);
    // One out of view but in no clip, seen now: painted whole.
    try p.set("ghost", true);
    try std.testing.expectEqual(kept + 1, s.recorded);
    try p.set("ghost", false);
    // Nothing changed: last frame's paint, as it was.
    const patched = s.patched;
    try p.frame();
    try std.testing.expectEqual(patched + 1, s.patched);
}
