//! Several retained islands in a window (`retained_prefix.zig`): each
//! shows what the same view built every frame shows, as they come and
//! go, as their bindings run and as their lists grow and shrink.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const count = 60;

const Pane = struct {
    isl: ui.Island,
    shade: [count]signals.Signal(bool) = @splat(.init(false)),
    /// How many rows its list shows.
    shown: signals.Signal(u32) = .init(10),
    buf: [count]u32 = undefined,
    tag: u32,
    runs: u32 = 0,

    fn island(p: *Pane, c: *Context, isl: *ui.Island) void {
        p.runs += 1;
        ui.textf(c, .{ .size = 12 }, "Pane {d}", .{p.tag});
        _ = isl.each(c, u32, .{ .width = .fill, .direction = .column }, p, items, key, row);
    }

    fn items(p: *Pane) []const u32 {
        const n = p.shown.get();
        for (0..n) |i| p.buf[i] = @intCast(i);
        return p.buf[0..n];
    }

    fn key(p: *Pane, i: u32) u64 {
        return @as(u64, p.tag) << 32 | i;
    }

    fn row(p: *Pane, c: *Context, isl: *ui.Island, i: u32) void {
        const box = c.open(.{ .width = .fill, .height = .{ .px = 16 }, .direction = .row, .background = color(p.shade[i].peek()) }, null);
        defer c.end();
        isl.bind(box, .paint, &p.shade[i], struct {
            fn f(h: *signals.Signal(bool), n: *Node) void {
                n.style.background = color(h.get());
            }
        }.f);
        ui.textf(c, .{ .size = 11 }, "Row {d}.{d}", .{ p.tag, i });
    }

    /// The same rows, built every frame.
    fn built(p: *Pane, c: *Context) void {
        _ = c.open(.{ .width = .fill, .direction = .column }, null);
        defer c.end();
        ui.textf(c, .{ .size = 12 }, "Pane {d}", .{p.tag});
        _ = c.open(.{ .width = .fill, .direction = .column }, null);
        defer c.end();
        for (0..p.shown.peek()) |i| {
            c.keyed(p.key(@intCast(i)));
            _ = c.open(.{ .width = .fill, .height = .{ .px = 16 }, .direction = .row, .background = color(p.shade[i].peek()) }, null);
            ui.textf(c, .{ .size = 11 }, "Row {d}.{d}", .{ p.tag, i });
            c.end();
        }
    }

    fn color(on: bool) ?ui.Color {
        return if (on) ui.Color.hex(0xe8f0fe) else null;
    }
};

const Page = struct {
    panes: [3]Pane,
    retain: bool,
    show: [3]bool = .{ true, true, true },

    fn init(p: *Page, retain: bool) void {
        p.* = .{ .retain = retain, .panes = undefined };
        for (&p.panes, 0..) |*pane, i| pane.* = .{ .isl = .init(std.testing.allocator), .tag = @intCast(i) };
    }

    fn deinit(p: *Page) void {
        for (&p.panes) |*pane| pane.isl.deinit();
    }

    fn view(p: *Page, c: *Context) void {
        ui.row(c, .{ .width = .fill, .height = .fill, .gap = 4 });
        defer ui.end(c);
        for (&p.panes, 0..) |*pane, i| {
            if (!p.show[i]) continue;
            _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
            defer c.end();
            if (p.retain) ui.retained(c, &pane.isl, .{ .width = .fill, .direction = .column }, pane, Pane.island) else pane.built(c);
        }
    }
};

const Pair = struct {
    kept: Page,
    built: Page,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        p.kept.init(true);
        p.built.init(false);
        try p.a.init(std.testing.allocator, .init(&p.kept, Page.view), .{ .width = 420, .height = 600 });
        try p.b.init(std.testing.allocator, .init(&p.built, Page.view), .{ .width = 420, .height = 600 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.deinit();
        p.built.deinit();
    }

    fn frame(p: *Pair) !void {
        p.a.frame();
        p.b.frame();
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
    }

    fn shade(p: *Pair, pane: usize, i: usize, on: bool) void {
        p.kept.panes[pane].shade[i].set(on);
        p.built.panes[pane].shade[i].set(on);
    }

    fn rows(p: *Pair, pane: usize, n: u32) void {
        p.kept.panes[pane].shown.set(n);
        p.built.panes[pane].shown.set(n);
    }

    fn show(p: *Pair, pane: usize, on: bool) void {
        p.kept.show[pane] = on;
        p.built.show[pane] = on;
    }
};

test "three islands in a window show what they would built every frame" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    for (0..3) |_| try p.frame();
    // A binding in each island.
    for (0..3) |k| p.shade(k, k + 1, true);
    try p.frame();
    try p.frame();
    // Their views ran once each.
    try std.testing.expect(p.a.ctx.island.more.items.len == 2);
    for (p.kept.panes) |pane| try std.testing.expectEqual(1, pane.runs);
}

test "islands' lists grow and shrink, first, last and between" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    for ([_][2]u32{ .{ 0, 30 }, .{ 1, 40 }, .{ 2, 5 }, .{ 0, 3 }, .{ 1, 60 }, .{ 2, 50 }, .{ 1, 2 } }) |g| {
        p.rows(g[0], g[1]);
        try p.frame();
        p.shade(g[0], 1, g[1] % 2 == 0);
        try p.frame();
    }
}

test "islands come and go, and are built again when shown" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    p.show(0, false);
    try p.frame();
    try p.frame();
    p.shade(1, 0, true);
    try p.frame();
    p.show(0, true);
    p.show(2, false);
    try p.frame();
    try p.frame();
    p.show(2, true);
    p.rows(2, 25);
    try p.frame();
    p.shade(2, 20, true);
    try p.frame();
}
