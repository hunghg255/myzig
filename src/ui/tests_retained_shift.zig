//! A retained island moved whole, as a page scrolled by an offset
//! (`layout_shift.zig`): its boxes, their places and what they paint are
//! the same view's built every frame, wherever it moves.
const std = @import("std");
const ui = @import("ui.zig");
const Context = ui.Context;

const Page = struct {
    isl: ui.Island,
    retain: bool,
    offset: f32 = 0,

    fn view(s: *Page, c: *Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
        defer c.end();
        const style: ui.Style = .{ .width = .fill, .offset = .{ .y = -s.offset } };
        if (s.retain) return ui.retained(c, &s.isl, style, s, island);
        _ = c.open(style, null);
        defer c.end();
        body(c);
    }

    fn island(_: *Page, c: *Context, _: *ui.Island) void {
        body(c);
    }

    fn body(c: *Context) void {
        for (0..300) |k| {
            // Rows of their own offset, one in four.
            const nudge: f32 = if (k % 4 == 0) 3 else 0;
            _ = c.open(.{ .width = .fill, .height = .{ .px = 28 }, .direction = .row, .gap = 6, .align_items = .center, .padding = .xy(8, 0), .offset = .{ .y = nudge } }, null);
            _ = c.leaf(.{ .width = .{ .px = 14 }, .height = .{ .px = 14 }, .background = .black }, .none, null);
            ui.textf(c, .{ .size = 13 }, "Row {d}", .{k});
            if (k % 10 == 0) {
                _ = c.open(.{ .padding = .xy(6, 1), .background = .hex(0xe0e0e5) }, null);
                ui.text(c, "Tag", .{ .size = 11 });
                c.end();
            }
            c.end();
        }
    }
};

const Pair = struct {
    kept: Page,
    built: Page,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Page.view), .{ .width = 240, .height = 200 });
        try p.b.init(gpa, .init(&p.built, Page.view), .{ .width = 240, .height = 200 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    /// Moves both pages to `offset`; whether the island's boxes moved
    /// with it rather than being arranged again.
    fn to(p: *Pair, offset: f32) !bool {
        p.kept.offset = offset;
        p.built.offset = offset;
        p.a.frame();
        p.b.frame();
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        const x = p.a.ctx.hits.items;
        const y = p.b.ctx.hits.items;
        try std.testing.expectEqual(y.len, x.len);
        for (x, y) |h, k| try std.testing.expectEqual(k.rect, h.rect);
        // The same places, both ways.
        const ra = &p.a.ctx.rects;
        const rb = &p.b.ctx.rects;
        var fa = ra.frame.keyIterator();
        while (fa.next()) |id| try std.testing.expectEqual(rb.get(id.*).?, ra.get(id.*).?);
        var ia = ra.island.keyIterator();
        while (ia.next()) |id| try std.testing.expectEqual(rb.get(id.*).?, ra.get(id.*).?);
        var it = rb.frame.keyIterator();
        while (it.next()) |id| try std.testing.expectEqual(rb.get(id.*).?, ra.get(id.*).?);
        return p.a.ctx.island.shifted;
    }
};

test "a retained island moved whole lays out, places and paints as one built anew" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    _ = try p.to(0);
    _ = try p.to(0);
    // Down a page at a time, by halves, back up, to the end and back.
    for ([_]f32{ 200, 400, 410.5, 1000, 1000.25, 3000, 8200, 600, 0, 5 }) |off| try std.testing.expect(try p.to(off));
    // Off the grid: arranged again, and moved again once on it.
    try std.testing.expect(!try p.to(5.1));
    try std.testing.expect(!try p.to(300));
    try std.testing.expect(try p.to(900));
}
