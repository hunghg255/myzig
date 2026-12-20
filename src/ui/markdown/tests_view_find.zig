//! Finding in the view (`view_find.zig`): matches counted in every kind
//! of text, marked, the current one brighter and reported, and built
//! even in a chunk out of the window.
const std = @import("std");
const ui = @import("../ui.zig");
const md = @import("view.zig");
const testing = std.testing;

const Page = struct {
    src: []const u8,
    state: md.Markdown,
    find: []const u8 = "",
    current: usize = 0,
    last: md.Result = .{},

    fn view(p: *Page, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        defer ui.end(c);
        p.last = md.markdown(c, p.src, .{ .state = &p.state, .find = p.find, .find_current = p.current });
    }
};

/// The backgrounds of the spans of the text box containing `s`.
fn marks(t: *ui.Tester, s: []const u8) usize {
    for (t.ctx.nodes.items[t.ctx.island.end..]) |n| switch (n.content) {
        .text => |tx| if (std.mem.indexOf(u8, tx.str, s) != null) {
            var k: usize = 0;
            for (tx.spans) |sp| if (sp.background != null and !sp.mono) {
                k += 1;
            };
            return k;
        },
        else => {},
    };
    return 0;
}

test "matches in every kind of text, counted and marked" {
    const src = "# Alpha heading\n\nSome *alpha* and ALPHA text.\n\n| a | b |\n|---|---|\n| alpha | x |\n\n```\nlet alpha = 1;\n```\n";
    var p: Page = .{ .src = src, .state = .init(testing.allocator), .find = "alpha" };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.frame();
    try testing.expectEqual(@as(u32, 5), p.last.matches);
    try testing.expectEqual(@as(usize, 2), marks(&t, "Some alpha and ALPHA text."));
    try testing.expectEqual(@as(usize, 1), marks(&t, "Alpha heading"));
    // The first is current, brighter than the rest: the heading's.
    try testing.expect(p.last.found != null);
    const heading = t.findText("Alpha heading").?;
    try testing.expectEqual(heading.y, p.last.found.?.y);
    // The next one current: the paragraph's.
    p.current = 1;
    t.frame();
    t.frame();
    try testing.expectEqual(t.findText("Some alpha and ALPHA text.").?.y, p.last.found.?.y);
    // No query, no marks.
    p.find = "";
    t.frame();
    try testing.expectEqual(@as(u32, 0), p.last.matches);
    try testing.expectEqual(@as(usize, 0), marks(&t, "Some alpha"));
}

test "the current match is built in a chunk out of the window" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(testing.allocator);
    for (0..400) |k| try buf.print(testing.allocator, "Paragraph {d} of many.\n\n", .{k});
    try buf.appendSlice(testing.allocator, "Needle here.\n\nThe end.\n");
    // A second needle far up, in a chunk out of the window at the end.
    const at = std.mem.indexOf(u8, buf.items, "Paragraph 5 of").?;
    try buf.insertSlice(testing.allocator, at, "Needle first.\n\n");
    var p: Page = .{ .src = buf.items, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.settle(0.5);
    try testing.expect(!t.containsText("Paragraph 200 of"));
    p.find = "needle";
    p.current = 1;
    t.frame();
    t.frame();
    try testing.expectEqual(@as(u32, 2), p.last.matches);
    // Far below the window, yet built and reported.
    try testing.expect(t.hasText("Needle here."));
    const found = p.last.found.?;
    try testing.expect(found.y > 600);
    try testing.expect(!t.containsText("Paragraph 200 of"));
}
