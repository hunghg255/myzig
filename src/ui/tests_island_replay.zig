//! A retained island's boxes painted again from what they painted last
//! frame (`island_replay.zig`) paint as the view built anew each frame:
//! moved sideways and down, rows coming into view and going, cells
//! leaving their clip, while bindings change a cell's background and its
//! line's color.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const red: ui.Color = .{ .r = 0.9, .g = 0.1, .b = 0.1 };

const Sheet = struct {
    isl: ui.Island,
    retain: bool,
    x: f32 = 0,
    y: f32 = 0,
    /// The pane's opacity.
    fade: f32 = 1,
    /// The cell marked, its background and line red.
    mark: signals.Signal(u32) = .init(0),

    fn view(s: *Sheet, c: *Context) void {
        _ = c.open(.{ .width = .fill, .height = .{ .px = 200 }, .clip = true, .opacity = s.fade }, null);
        defer c.end();
        const style: ui.Style = .{ .width = .{ .px = 900 }, .offset = .{ .x = -s.x, .y = -s.y } };
        if (s.retain) return ui.retained(c, &s.isl, style, s, island);
        _ = c.open(style, null);
        defer c.end();
        body(s, c, null);
    }

    fn island(s: *Sheet, c: *Context, isl: *ui.Island) void {
        body(s, c, isl);
    }

    const Cell = struct { s: *Sheet, which: u32 };

    fn body(s: *Sheet, c: *Context, isl: ?*ui.Island) void {
        for (0..40) |r| {
            _ = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 22 }, .align_items = .stretch }, null);
            for (0..8) |k| {
                const which: u32 = @intCast(r * 8 + k);
                const box = c.open(.{ .width = .{ .px = 110 }, .padding = .xy(6, 2), .background = .white, .border = .black, .border_width = 1, .clip = k % 2 == 0 }, null);
                c.node(box).interactive = k == 3;
                // A badge, in its cell's clip when the cell clips.
                _ = c.leaf(.{ .width = .{ .px = 8 }, .height = .{ .px = 4 }, .background = .black }, .none, null);
                const line: u32 = @intCast(c.nodes.items.len);
                ui.textf(c, .{ .size = 13 }, "r{d} c{d}", .{ r, k });
                c.end();
                if (isl) |i| {
                    i.bind(box, .paint, Cell{ .s = s, .which = which }, struct {
                        fn f(x: Cell, n: *Node) void {
                            n.style.background = if (x.s.mark.get() == x.which) red else .white;
                        }
                    }.f);
                    i.bind(line, .paint, Cell{ .s = s, .which = which }, struct {
                        fn f(x: Cell, n: *Node) void {
                            n.content.text.color = if (x.s.mark.get() == x.which) red else .black;
                        }
                    }.f);
                } else {
                    const on = s.mark.peek() == which;
                    c.node(box).style.background = if (on) red else .white;
                    c.node(line).content.text.color = if (on) red else .black;
                }
            }
            c.end();
        }
    }
};

const Pair = struct {
    kept: Sheet,
    built: Sheet,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,
    fade: f32 = 1,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.fade = 1;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Sheet.view), .{ .width = 300, .height = 240 });
        try p.b.init(gpa, .init(&p.built, Sheet.view), .{ .width = 300, .height = 240 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    /// Both sheets at (x, y), cell `mark` marked: they paint and answer
    /// the pointer alike.
    fn to(p: *Pair, x: f32, y: f32, mark: u32) !void {
        for ([_]*Sheet{ &p.kept, &p.built }) |s| {
            s.fade = p.fade;
            s.x = x;
            s.y = y;
            s.mark.set(mark);
        }
        p.a.frame();
        p.b.frame();
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        const h = p.a.ctx.hits.items;
        const k = p.b.ctx.hits.items;
        try std.testing.expectEqual(k.len, h.len);
        for (h, k) |m, n| try std.testing.expectEqual(n.rect, m.rect);
    }

    fn replayed(p: *const Pair) u64 {
        return p.kept.isl.paint.again.replayed;
    }
};

test "an island's boxes painted again from last frame paint as built anew, written or not" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.to(0, 0, 0);
    try p.to(0, 0, 0);
    // Sideways and back, by steps between pixels too. (Still, it is
    // painted from last frame's paint whole: `island_paint.zig`.)
    var x: f32 = 0;
    for (0..30) |_| {
        x += 12.5;
        try p.to(x, 0, 0);
    }
    while (x > 0) : (x = @max(0, x - 33)) try p.to(x, 0, 0);
    try std.testing.expect(p.replayed() > 30 * 50);
    // Marked cells, in view, while it moves: those written paint anew.
    var y: f32 = 0;
    for (0..40) |i| {
        y += 9;
        x += 4.5;
        try p.to(x, y, @intCast(i * 3 % 40 + 8 * (i / 4)));
    }
    // Marked as it stands, then unmarked as it moves on.
    try p.to(x, y, 50);
    try p.to(x, y, 51);
    try p.to(x + 10, y, 51);
    try p.to(x + 20, y + 3, 0);
    // Fading as it moves: at another opacity, painted anew.
    p.fade = 0.5;
    try p.to(x + 30, y + 3, 0);
    try p.to(x + 40, y + 3, 0);
    p.fade = 1;
    try p.to(x + 50, y + 3, 0);
}
