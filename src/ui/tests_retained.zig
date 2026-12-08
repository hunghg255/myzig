//! A retained island (`retained.zig`): its view runs once, its bindings
//! change its boxes, and what it shows is what the same view built every
//! frame shows.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Node = @import("node.zig").Node;

const names = [_][]const u8{ "zero", "one hundred and one", "two" };

const Rows = struct {
    isl: ui.Island,
    hovered: [400]signals.Signal(bool) = @splat(.init(false)),
    label: signals.Signal(usize) = .init(0),
    offset: signals.Signal(f32) = .init(0),
    retain: bool,
    show: bool = true,
    /// Moves the island's box, from the frame.
    shift: f32 = 0,
    runs: usize = 0,

    fn view(s: *Rows, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        ui.text(c, "Before", .{ .size = 13 });
        _ = c.open(.{ .width = .fill, .height = .fill, .clip = true }, null);
        defer c.end();
        if (!s.show) return;
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .width = .fill, .offset = .{ .y = -s.shift } }, s, island);
        } else {
            // The same boxes, built every frame from the signals' values.
            _ = c.open(.{ .width = .fill, .offset = .{ .y = -s.shift } }, null);
            defer c.end();
            body(s, c, null);
        }
        ui.text(c, "After", .{ .size = 13 });
    }

    fn island(s: *Rows, c: *Context, isl: *ui.Island) void {
        s.runs += 1;
        body(s, c, isl);
    }

    fn body(s: *Rows, c: *Context, isl: ?*ui.Island) void {
        const list = c.open(.{ .width = .fill, .offset = .{ .y = -s.offset.peek() } }, null);
        if (isl) |i| i.bind(list, .layout, s, struct {
            fn f(x: *Rows, n: *Node) void {
                n.style.offset.y = -x.offset.get();
            }
        }.f);
        for (0..400) |k| {
            const row = c.open(.{ .width = .fill, .height = .{ .px = 20 }, .direction = .row, .gap = 6, .background = rowColor(s.hovered[k].peek()) }, null);
            if (isl) |i| i.bind(row, .paint, &s.hovered[k], struct {
                fn f(h: *signals.Signal(bool), n: *Node) void {
                    n.style.background = rowColor(h.get());
                }
            }.f);
            _ = c.leaf(.{ .width = .{ .px = 10 }, .height = .{ .px = 10 }, .background = .black }, .none, null);
            if (k == 2) {
                const t = c.leaf(.{}, .{ .text = .{ .str = names[s.label.peek()], .style = .{ .size = 12 }, .color = .black } }, null);
                if (isl) |i| i.bindText(t, s, struct {
                    fn f(x: *Rows) []const u8 {
                        return names[x.label.get()];
                    }
                }.f);
            } else ui.textf(c, .{ .size = 12 }, "Row {d}", .{k});
            ui.text(c, "end", .{ .size = 12 });
            c.end();
        }
        c.end();
    }

    fn rowColor(on: bool) ui.Color {
        return if (on) .hex(0xe8f0fe) else .white;
    }
};

fn sameFrames(a: *ui.Tester, b: *ui.Tester) !void {
    try std.testing.expectEqual(a.instances.items.len, b.instances.items.len);
    try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(a.instances.items), std.mem.sliceAsBytes(b.instances.items)));
}

/// Whether the text `s` was laid out in the last frame.
fn placed(t: *ui.Tester, s: []const u8) bool {
    for (t.ctx.nodes.items) |n| if (n.content == .text and std.mem.eql(u8, n.content.text.str, s)) {
        if (t.ctx.rects.contains(n.id)) return true;
    };
    return false;
}

const Pair = struct {
    kept: Rows,
    built: Rows,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Rows.view), .{ .width = 300, .height = 200 });
        try p.b.init(gpa, .init(&p.built, Rows.view), .{ .width = 300, .height = 200 });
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
        try sameFrames(&p.a, &p.b);
    }
};

test "a retained island's view runs once, and it shows what the view built each frame shows" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    try std.testing.expect(p.a.hasText("Row 1") and p.a.hasText("After"));
    // A look: one binding runs.
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.hovered[3].set(true);
    try p.frame();
    for (&[_]*Rows{ &p.kept, &p.built }) |s| {
        s.hovered[3].set(false);
        s.hovered[4].set(true);
    }
    try p.frame();
    // A text, wider: the island is measured again.
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.label.set(1);
    try p.frame();
    try std.testing.expect(p.a.hasText("one hundred and one"));
    try std.testing.expectEqual(@as(usize, 1), p.kept.runs);
}

test "a retained island's rows out of view are laid out once they come into it" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try std.testing.expect(!placed(&p.a, "Row 300"));
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.offset.set(300 * 20);
    try p.frame();
    try std.testing.expect(placed(&p.a, "Row 300"));
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.offset.set(0);
    try p.frame();
    try std.testing.expect(!placed(&p.a, "Row 300") and placed(&p.a, "Row 1"));
    try std.testing.expectEqual(@as(usize, 1), p.kept.runs);
}

test "a retained island not shown for a frame is let go of, and built again when shown" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    p.kept.show = false;
    p.built.show = false;
    try p.frame();
    try std.testing.expect(!placed(&p.a, "Row 1"));
    try p.frame();
    try std.testing.expect(!p.kept.isl.built);
    // Its bindings went with it.
    p.kept.hovered[3].set(true);
    p.built.hovered[3].set(true);
    p.kept.show = true;
    p.built.show = true;
    try p.frame();
    try p.frame();
    try std.testing.expectEqual(@as(usize, 2), p.kept.runs);
}

/// The node of the text `s`.
fn textNode(t: *ui.Tester, s: []const u8) *Node {
    for (t.ctx.nodes.items) |*n| if (n.content == .text and std.mem.eql(u8, n.content.text.str, s)) return n;
    unreachable;
}

test "a retained island measures again only the boxes a binding resized, and those they are in" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.label.set(1);
    try p.frame();
    const pass = p.a.ctx.layout_seq;
    // The text that changed was measured in this frame's pass; another
    // row's text was kept as it was.
    try std.testing.expectEqual(pass, textNode(&p.a, "one hundred and one").pass);
    try std.testing.expect(textNode(&p.a, "Row 100").pass != pass);
    // Narrower and wider (`resize` runs a frame), every box is measured
    // again.
    for (&[_]*ui.Tester{ &p.a, &p.b }) |t| t.resize(260, 200);
    try sameFrames(&p.a, &p.b);
    try std.testing.expectEqual(p.a.ctx.layout_seq, textNode(&p.a, "Row 100").pass);
    for (&[_]*ui.Tester{ &p.a, &p.b }) |t| t.resize(320, 240);
    try sameFrames(&p.a, &p.b);
    try p.frame();
}

test "a retained island nothing moved keeps its places; moved, it is arranged again" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    try p.frame();
    try p.frame();
    // A look changes: the boxes are not arranged again.
    const row = textNode(&p.a, "Row 1");
    const was = row.rect;
    row.rect.x += 1000;
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.hovered[1].set(true);
    p.a.frame();
    try std.testing.expectEqual(was.x + 1000, textNode(&p.a, "Row 1").rect.x);
    textNode(&p.a, "Row 1").rect = was;
    try p.frame();
    // The island's box moves: its boxes go with it.
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.shift = 37;
    try p.frame();
    try std.testing.expectEqual(was.y - 37, textNode(&p.a, "Row 1").rect.y);
    for (&[_]*Rows{ &p.kept, &p.built }) |s| s.shift = 4000;
    try p.frame();
    try std.testing.expect(placed(&p.a, "Row 210"));
    try std.testing.expectEqual(@as(usize, 1), p.kept.runs);
}
