//! Wrapping text and grids in a retained island (`retained.zig`): what
//! it shows is what the same view built every frame shows, as its
//! bindings change text and the window's width changes.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const words = [_][]const u8{
    "short",
    "a longer line of text that wraps over more than one line in a narrow box",
    "one more paragraph, long enough to wrap twice or three times at the width this test gives it",
};

const Page = struct {
    isl: ui.Island,
    retain: bool,
    which: signals.Signal(usize) = .init(1),
    shade: signals.Signal(bool) = .init(false),
    with_grid: bool = true,
    with_text: bool = true,

    fn view(s: *Page, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        ui.text(c, "Before", .{ .size = 13 });
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .width = .fill, .direction = .column, .gap = 4 }, s, island);
        } else {
            _ = c.open(.{ .width = .fill, .direction = .column, .gap = 4 }, null);
            defer c.end();
            body(s, c, null);
        }
        ui.text(c, "After", .{ .size = 13 });
    }

    fn island(s: *Page, c: *Context, isl: *ui.Island) void {
        body(s, c, isl);
    }

    fn body(s: *Page, c: *Context, isl: ?*ui.Island) void {
        // A paragraph whose text a binding changes.
        if (s.with_text) {
            const t = c.textLeaf(.fill, words[s.which.peek()], &.{ .size = 12, .wrap = true }, .black, &.{}, false);
            if (isl) |i| i.bindText(t, s, struct {
                fn f(x: *Page) []const u8 {
                    return words[x.which.get()];
                }
            }.f);
        }
        if (!s.with_grid) return;
        // A grid of labels and wrapping values.
        var g = ui.grid(c, .{ .columns = &.{ .fit, .{ .fr = 1 } }, .gap_x = 8, .gap_y = 4 });
        for (0..4) |k| {
            ui.textf(c, .{ .size = 12 }, "Label {d}", .{k});
            const cell = c.open(.{ .width = .fill, .background = if (s.shade.peek() and k == 1) ui.Color.hex(0xe8f0fe) else null }, null);
            if (isl) |i| if (k == 1) i.bind(cell, .paint, &s.shade, struct {
                fn f(h: *signals.Signal(bool), n: *Node) void {
                    n.style.background = if (h.get()) ui.Color.hex(0xe8f0fe) else null;
                }
            }.f);
            ui.text(c, words[k % words.len], .{ .size = 12, .wrap = true });
            c.end();
        }
        g.end();
    }
};

const Pair = struct {
    kept: Page,
    built: Page,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair, w: f32, text: bool, grid: bool) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true, .with_text = text, .with_grid = grid };
        p.built = .{ .isl = .init(gpa), .retain = false, .with_text = text, .with_grid = grid };
        try p.a.init(gpa, .init(&p.kept, Page.view), .{ .width = w, .height = 400 });
        try p.b.init(gpa, .init(&p.built, Page.view), .{ .width = w, .height = 400 });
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

    fn resize(p: *Pair, w: f32, h: f32) void {
        p.a.resize(w, h);
        p.b.resize(w, h);
    }
};

test "wrapping text in an island wraps as it would built every frame" {
    var p: Pair = undefined;
    try p.init(220, true, false);
    defer p.deinit();
    for (0..3) |_| try p.frame();
    p.kept.which.set(2);
    p.built.which.set(2);
    try p.frame();
    try p.frame();
    p.kept.which.set(0);
    p.built.which.set(0);
    try p.frame();
}

test "an island's grid keeps its columns, and a binding in a cell paints" {
    var p: Pair = undefined;
    try p.init(260, false, true);
    defer p.deinit();
    for (0..3) |_| try p.frame();
    p.kept.shade.set(true);
    p.built.shade.set(true);
    try p.frame();
    try p.frame();
}

test "an island's wrapping text and grid follow the window's width" {
    var p: Pair = undefined;
    try p.init(300, true, true);
    defer p.deinit();
    try p.frame();
    for ([_]f32{ 180, 420, 240, 240 }) |w| {
        p.resize(w, 400);
        try p.frame();
    }
}
