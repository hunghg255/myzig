//! A retained island moved by its offset paints from what it kept: its
//! boxes' inks (`paint_ink.Held`) and its lines' glyphs, placed anew
//! (`paint_keep.zig`). It paints as the same view built anew each frame,
//! while it moves both ways, its clip grows and shrinks, rows come into
//! view and go, lines leave their clip, and a binding grows a shadow.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const Page = struct {
    isl: ui.Island,
    retain: bool,
    x: f32 = 0,
    y: f32 = 0,
    pane: f32 = 180,
    shadow: signals.Signal(bool) = .init(false),

    fn view(s: *Page, c: *Context) void {
        _ = c.open(.{ .width = .fill, .height = .{ .px = s.pane }, .clip = true }, null);
        defer c.end();
        const style: ui.Style = .{ .width = .fill, .offset = .{ .x = -s.x, .y = -s.y } };
        if (s.retain) return ui.retained(c, &s.isl, style, s, island);
        _ = c.open(style, null);
        defer c.end();
        body(s, c, null);
    }

    fn island(s: *Page, c: *Context, isl: *ui.Island) void {
        body(s, c, isl);
    }

    fn body(s: *Page, c: *Context, isl: ?*ui.Island) void {
        for (0..120) |k| {
            if (k % 5 == 2) {
                // A tall row, its text at its foot: the row meets the clip
                // while its line is out of it.
                _ = c.open(.{ .width = .fill, .height = .{ .px = 64 }, .justify = .end, .padding = .xy(8, 2) }, null);
                ui.textf(c, .{ .size = 13 }, "Tall {d}", .{k});
                c.end();
                continue;
            }
            const shadowed = k == 9;
            const st: ui.Style = .{ .width = .fill, .height = .{ .px = 24 }, .direction = .row, .gap = 6, .align_items = .center, .padding = .xy(8, 0), .background = .white };
            const box = c.open(st, null);
            if (shadowed) {
                if (isl) |i| i.bind(box, .paint, &s.shadow, struct {
                    fn f(h: *signals.Signal(bool), n: *Node) void {
                        n.style.shadow = if (h.get()) .{ .blur = 40, .y = -30 } else null;
                    }
                }.f) else if (s.shadow.peek()) {
                    c.node(box).style.shadow = .{ .blur = 40, .y = -30 };
                }
            }
            _ = c.leaf(.{ .width = .{ .px = 12 }, .height = .{ .px = 12 }, .background = .black }, .none, null);
            ui.textf(c, .{ .size = 13 }, "Row {d}", .{k});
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
        try p.a.init(gpa, .init(&p.kept, Page.view), .{ .width = 240, .height = 240 });
        try p.b.init(gpa, .init(&p.built, Page.view), .{ .width = 240, .height = 240 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    /// Both pages at (x, y) in a pane `pane` tall, the shadow on or off;
    /// whether the island moved with its box.
    fn to(p: *Pair, x: f32, y: f32, pane: f32, shadow: bool) !bool {
        for ([_]*Page{ &p.kept, &p.built }) |s| {
            s.x = x;
            s.y = y;
            s.pane = pane;
            s.shadow.set(shadow);
        }
        p.a.frame();
        p.b.frame();
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        return p.a.ctx.island.shifted;
    }
};

test "a retained island moved paints its kept inks and lines as one built anew" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    _ = try p.to(0, 0, 180, false);
    _ = try p.to(0, 0, 180, false);
    var moved: usize = 0;
    // Down by steps, lines crossing the clip's foot, rows coming and going.
    var y: f32 = 0;
    while (y < 900) : (y += 7.5) moved += @intFromBool(try p.to(0, y, 180, false));
    // Sideways, and the pane growing and shrinking as it moves.
    for ([_][3]f32{ .{ 3, 900, 180 }, .{ 9.5, 880, 150 }, .{ 9.5, 860, 200 }, .{ 0, 850, 120 }, .{ 0, 843, 210 } }) |m| {
        moved += @intFromBool(try p.to(m[0], m[1], m[2], false));
    }
    // Back up slowly: kept lines move down past the clip's foot.
    y = 700;
    while (y > 500) : (y -= 3) moved += @intFromBool(try p.to(0, y, 180, false));
    // Out sideways and back: the inks kept out of the clip come back in.
    for ([_]f32{ 250, 400, 120, 0 }) |x| moved += @intFromBool(try p.to(x, 500, 180, false));
    // Back up near a row whose shadow a binding grows, just out of view.
    // (Row 9 lies at 296 to 320; its shadow reaches 94 above it.)
    for ([_]f32{ 600, 400, 200, 100, 90 }) |to| moved += @intFromBool(try p.to(0, to, 180, false));
    for ([_]f32{ 85, 80, 77.5, 70 }) |to| moved += @intFromBool(try p.to(0, to, 180, true));
    for ([_]f32{ 65, 60 }) |to| moved += @intFromBool(try p.to(0, to, 180, false));
    try std.testing.expect(moved > 100);
}
