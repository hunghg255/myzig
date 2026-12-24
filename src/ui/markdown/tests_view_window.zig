//! Chunks well out of the window not built (`Options.virtualize`): a box
//! of their height stands in, the page is as tall as built whole, what
//! scrolls in shows, and a selection or a screen reader builds it all.
const std = @import("std");
const ui = @import("../ui.zig");
const md = @import("view.zig");
const testing = std.testing;

const Page = struct {
    src: []const u8,
    state: md.Markdown,
    opts: md.Options = .{},

    fn view(p: *Page, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        defer ui.end(c);
        var o = p.opts;
        o.state = &p.state;
        _ = md.markdown(c, p.src, o);
    }
};

/// 400 paragraphs, a heading every 20, and "The end." last.
fn longDoc(gpa: std.mem.Allocator) ![]u8 {
    return docOf(gpa, 400);
}

fn docOf(gpa: std.mem.Allocator, count: usize) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        if (i % 20 == 0) try w.print("## Part {d}\n\n", .{i / 20});
        try w.print("Paragraph {d} says a few words, enough to wrap once or twice in a narrow window like this one.\n\n", .{i});
    }
    try w.writeAll("The end.\n");
    return out.toOwnedSlice();
}

fn texts(t: *ui.Tester) usize {
    var n: usize = 0;
    for (t.ctx.nodes.items) |nd| switch (nd.content) {
        .text => n += 1,
        else => {},
    };
    return n;
}

/// The page's height: the tallest box built this frame, the view's own
/// (the islands' kept boxes, before `island.end`, are inside it).
fn pageHeight(t: *ui.Tester) f32 {
    var h: f32 = 0;
    for (t.ctx.nodes.items[t.ctx.island.end..]) |nd| h = @max(h, nd.rect.h);
    return h;
}

test "chunks out of the window are not built, and scroll into view" {
    const src = try longDoc(testing.allocator);
    defer testing.allocator.free(src);
    var p: Page = .{ .src = src, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(t.hasText("Paragraph 0 says a few words, enough to wrap once or twice in a narrow window like this one."));
    try testing.expect(!t.containsText("Paragraph 200 says"));
    const few = texts(&t);

    var w: Page = .{ .src = src, .state = .init(testing.allocator), .opts = .{ .virtualize = false } };
    defer w.state.deinit();
    var tw: ui.Tester = undefined;
    try tw.init(testing.allocator, .init(&w, Page.view), .{ .width = 480, .height = 600 });
    defer tw.deinit();
    tw.settle(1);
    const all = texts(&tw);
    try testing.expect(all > 400);
    try testing.expect(few * 3 < all);

    // Scrolled to the end, a window at a time: the end shows.
    var k: usize = 0;
    var met = false;
    while (k < 200) : (k += 1) {
        t.scroll(240, 300, -600);
        t.settle(0.2);
        met = met or t.containsText("Paragraph 200 says");
        if (t.findText("The end.")) |r| if (r.y < 600) break;
    }
    try testing.expect(met);
    try testing.expect(t.containsText("The end."));
    try testing.expect(texts(&t) * 3 < all);
    // And back to the top.
    k = 0;
    while (k < 200 and !t.hasText("Part 0")) : (k += 1) {
        t.scroll(240, 300, 600);
        t.settle(0.2);
    }
    try testing.expect(t.hasText("Part 0"));
}

test "a page virtualized is as tall as one built whole, once seen" {
    const src = try longDoc(testing.allocator);
    defer testing.allocator.free(src);
    var p: Page = .{ .src = src, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    var w: Page = .{ .src = src, .state = .init(testing.allocator), .opts = .{ .virtualize = false } };
    defer w.state.deinit();
    var tw: ui.Tester = undefined;
    try tw.init(testing.allocator, .init(&w, Page.view), .{ .width = 480, .height = 600 });
    defer tw.deinit();
    tw.settle(1);
    const whole = pageHeight(&tw);
    // Every chunk shown once: then each stand-in has its real height.
    var k: usize = 0;
    while (k < 200) : (k += 1) {
        t.scroll(240, 300, -600);
        t.settle(0.2);
        if (t.findText("The end.")) |r| if (r.y < 600) break;
    }
    k = 0;
    while (k < 200 and !t.hasText("Part 0")) : (k += 1) {
        t.scroll(240, 300, 600);
        t.settle(0.2);
    }
    t.settle(0.5);
    try testing.expectApproxEqAbs(whole, pageHeight(&t), 1);
}

test "a selection or a screen reader builds every chunk" {
    const src = try longDoc(testing.allocator);
    defer testing.allocator.free(src);
    var p: Page = .{ .src = src, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(!t.containsText("Paragraph 200 says"));
    t.drag(40, 40, 200, 120);
    t.settle(0.2);
    try testing.expect(t.containsText("Paragraph 200 says"));
}

/// One code block of `n` numbered lines, and "The end." after it.
fn codeDoc(gpa: std.mem.Allocator, n: usize, wide: bool) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("Here:\n\n```zig\n");
    for (0..n) |i| {
        try w.print("const line_{d} = {d};", .{ i, i });
        if (wide and i % 3 == 0) try w.writeAll(" // a comment long enough that a narrow window wraps it onto a line or two more");
        try w.writeAll("\n");
    }
    try w.writeAll("```\n\nThe end.\n");
    return out.toOwnedSlice();
}

test "a long code block builds only its lines near the window, and scrolls through whole" {
    const src = try codeDoc(testing.allocator, 3000, false);
    defer testing.allocator.free(src);
    var p: Page = .{ .src = src, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(t.hasText("const line_0 = 0;"));
    try testing.expect(!t.containsText("line_2000 "));
    try testing.expect(texts(&t) < 400);
    var k: usize = 0;
    var seen_mid = false;
    while (k < 400) : (k += 1) {
        t.scroll(240, 300, -500);
        t.settle(0.05);
        if (t.containsText("line_1500 ")) seen_mid = true;
        // Each line scrolled to shows: no blank stand-in in the window.
        if (k % 25 == 0) try testing.expect(t.containsText("const line_"));
        if (t.findText("The end.")) |r| if (r.y < 600) break;
    }
    try testing.expect(seen_mid);
    try testing.expect(t.findText("The end.") != null);
}

test "a long code block virtualized is as tall as one built whole, wrapped or not" {
    for ([_]bool{ false, true }) |wide| {
        const src = try codeDoc(testing.allocator, 900, wide);
        defer testing.allocator.free(src);
        var p: Page = .{ .src = src, .state = .init(testing.allocator) };
        defer p.state.deinit();
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
        defer t.deinit();
        var w: Page = .{ .src = src, .state = .init(testing.allocator), .opts = .{ .virtualize = false } };
        defer w.state.deinit();
        var tw: ui.Tester = undefined;
        try tw.init(testing.allocator, .init(&w, Page.view), .{ .width = 480, .height = 600 });
        defer tw.deinit();
        tw.settle(1);
        const whole = pageHeight(&tw);
        t.settle(1);
        // Unwrapped, reckoned right before any run is seen.
        if (!wide) try testing.expectApproxEqAbs(whole, pageHeight(&t), 1);
        var k: usize = 0;
        while (k < 400) : (k += 1) {
            t.scroll(240, 300, -500);
            t.settle(0.05);
            if (t.findText("The end.")) |r| if (r.y < 600) break;
        }
        t.settle(0.5);
        try testing.expectApproxEqAbs(whole, pageHeight(&t), 1);
    }
}

test "a selection in a long code block builds every line" {
    const src = try codeDoc(testing.allocator, 3000, false);
    defer testing.allocator.free(src);
    var p: Page = .{ .src = src, .state = .init(testing.allocator) };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(!t.containsText("line_2000 "));
    t.drag(40, 80, 200, 160);
    t.settle(0.2);
    try testing.expect(t.containsText("line_2000 "));
}

/// The colored runs of the line showing `str`; null when it is not built.
fn spansOf(t: *ui.Tester, str: []const u8) ?usize {
    for (t.ctx.nodes.items) |nd| switch (nd.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, str)) return tx.spans.len,
        else => {},
    };
    return null;
}

test "a long code block shows at once, its colors coming over the next frames" {
    const src = try codeDoc(testing.allocator, 3000, false);
    defer testing.allocator.free(src);
    // Every line built: those past a frame's share show plain at first.
    var p: Page = .{ .src = src, .state = .init(testing.allocator), .opts = .{ .virtualize = false } };
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 600 });
    defer t.deinit();
    t.frame();
    try testing.expect(spansOf(&t, "const line_0 = 0;").? > 0);
    try testing.expectEqual(@as(usize, 0), spansOf(&t, "const line_2500 = 2500;").?);
    t.settle(0.5);
    try testing.expect(spansOf(&t, "const line_2500 = 2500;").? > 0);
}
