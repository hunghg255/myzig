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
    }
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
