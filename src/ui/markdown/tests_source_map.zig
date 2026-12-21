//! Copying a selection as the Markdown it shows (`source_map.zig`):
//! emphasis, links and code spans with their markers when wholly taken,
//! blocks with their lines' markers, fenced code with its fences.
const std = @import("std");
const ui = @import("../ui.zig");
const md = @import("view.zig");
const testing = std.testing;

const Page = struct {
    src: []const u8,
    state: md.Markdown,
    copy: bool = false,
    streaming: bool = false,

    fn view(p: *Page, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        defer ui.end(c);
        _ = md.markdown(c, p.src, .{ .state = &p.state, .copy_markdown = p.copy, .streaming = p.streaming });
        // As the docs show: ⇧⌘C, Copy as Markdown.
        if (c.shortcut(.{ .key = 'c', .cmd = true, .shift = true })) if (ui.selectionSource(c)) |m| c.clipboard.write(c.clipboard.ctx, m);
    }
};

const Run = struct {
    p: Page,
    t: ui.Tester = undefined,

    fn start(r: *Run, src: []const u8) !void {
        r.p = .{ .src = src, .state = .init(testing.allocator) };
        try r.t.init(testing.allocator, .init(&r.p, Page.view), .{ .width = 600, .height = 600 });
    }

    fn deinit(r: *Run) void {
        r.t.deinit();
        r.p.state.deinit();
    }

    /// The point `skip` bytes after the start (or the end, `after`) of
    /// `needle` in the text drawn that holds it.
    fn at(r: *Run, needle: []const u8, after: bool) @import("../selection.zig").Point {
        for (r.t.ctx.nodes.items) |n| switch (n.content) {
            .text => |tx| if (std.mem.indexOf(u8, tx.str, needle)) |k| return .{ .id = n.id, .at = if (after) k + needle.len else k },
            else => {},
        };
        @panic("no such text");
    }

    /// The selection from `a` to `b`, as Markdown.
    fn copy(r: *Run, a: []const u8, b: []const u8) ?[]const u8 {
        const s = &r.t.ctx.selection;
        s.anchor = r.at(a, false);
        s.focus = r.at(b, true);
        r.t.frame();
        r.t.frame();
        return ui.selectionSource(&r.t.ctx);
    }
};

fn expectCopy(src: []const u8, a: []const u8, b: []const u8, want: []const u8) !void {
    var r: Run = undefined;
    try r.start(src);
    defer r.deinit();
    const got = r.copy(a, b) orelse return error.NoSource;
    try testing.expectEqualStrings(want, got);
}

test "source map: inlines wholly selected keep their markers" {
    const src = "Some **bold** and `a code` with [the docs](https://x.y \"t\") and *it*.";
    try expectCopy(src, "bold", "bold", "**bold**");
    try expectCopy(src, "a code", "a code", "`a code`");
    try expectCopy(src, "the docs", "the docs", "[the docs](https://x.y \"t\")");
    try expectCopy(src, "bold", "a code", "**bold** and `a code`");
    // Part of one: its text alone.
    try expectCopy(src, "ol", "ol", "ol");
    try expectCopy(src, "code", "code", "code");
    try expectCopy(src, "docs", "docs", "docs");
}

test "source map: escapes and entities map to what was written" {
    try expectCopy("a \\*not\\* b &amp; c", "*not*", "& c", "\\*not\\* b &amp; c");
}

test "source map: blocks bring their lines' markers" {
    try expectCopy("# Title\n\nSome text here.", "Title", "Some", "# Title\n\nSome");
    try expectCopy("- one\n- two\n\nafter", "one", "two", "- one\n- two");
    try expectCopy("> quoted **line**\n\nnext", "quoted", "line", "> quoted **line**");
    try expectCopy("intro\n\n1. first\n2. second", "intro", "first", "intro\n\n1. first");
}

test "source map: fenced code comes with its fences" {
    const src = "Before\n\n```zig\nconst a = 1;\nconst b = 2;\n```\n\nAfter";
    try expectCopy(src, "const a", "= 2;", "```zig\nconst a = 1;\nconst b = 2;\n```");
    try expectCopy(src, "a = 1", "b = 2", "a = 1;\nconst b = 2");
    try expectCopy(src, "Before", "After", src);
}

test "source map: table cells" {
    const src = "| a | b |\n|---|---|\n| **x** | y |";
    try expectCopy(src, "x", "y", "**x** | y");
}

test "source map: list markers as an end" {
    var r: Run = undefined;
    try r.start("- one\n- two");
    defer r.deinit();
    const s = &r.t.ctx.selection;
    s.anchor = r.at("•", false);
    s.focus = r.at("two", true);
    r.t.frame();
    r.t.frame();
    try testing.expectEqualStrings("- one\n- two", ui.selectionSource(&r.t.ctx).?);
}

test "source map: Copy takes the Markdown with copy_markdown" {
    var r: Run = undefined;
    try r.start("Some **bold** text.");
    defer r.deinit();
    // Without: the text shown.
    _ = r.copy("Some", "text");
    r.t.textOps(&.{.{ .command = .copy }});
    try testing.expectEqualStrings("Some bold text", r.t.clipboard.items);
    r.p.copy = true;
    _ = r.copy("Some", "text");
    r.t.textOps(&.{.{ .command = .copy }});
    try testing.expectEqualStrings("Some **bold** text", r.t.clipboard.items);
}

test "source map: math and unclosed markers" {
    try expectCopy("Then $x^2$ grows.", "Then", "grows", "Then $x^2$ grows");
    try expectCopy("a **b c", "a", "c", "a **b c");
}

test "source map: any two ends give bytes of the source, streaming too" {
    const src = "# H *i*\n\n- [x] a `b` [c](d)\n  more\n\n> q &amp; \\*\n\n| t | u |\n|---|---|\n| **v** | w |\n\n```\ncode\n\n```\n\nend **half";
    for ([_]bool{ false, true }) |streaming| {
        var r: Run = undefined;
        try r.start(src);
        defer r.deinit();
        r.p.streaming = streaming;
        r.t.frame();
        // Every pair of texts, at their starts, middles and ends.
        var points: std.ArrayList(@import("../selection.zig").Point) = .empty;
        defer points.deinit(testing.allocator);
        for (r.t.ctx.nodes.items) |n| switch (n.content) {
            .text => |tx| for ([_]usize{ 0, tx.str.len / 2, tx.str.len }) |k| try points.append(testing.allocator, .{ .id = n.id, .at = k }),
            else => {},
        };
        const s = &r.t.ctx.selection;
        for (points.items, 0..) |a, ia| for (points.items[ia..]) |b| {
            s.anchor = a;
            s.focus = b;
            r.t.frame();
            if (ui.selectionSource(&r.t.ctx)) |got| {
                const base = @intFromPtr(r.p.state.doc.source().ptr);
                try testing.expect(@intFromPtr(got.ptr) >= base and @intFromPtr(got.ptr) + got.len <= base + r.p.state.doc.source().len);
            }
        };
    }
}

test "source map: a Copy as Markdown shortcut" {
    var r: Run = undefined;
    try r.start("Some *it* here.");
    defer r.deinit();
    _ = r.copy("Some", "here");
    try testing.expect(r.t.shortcut(.{ .key = 'c', .cmd = true, .shift = true }));
    try testing.expectEqualStrings("Some *it* here", r.t.clipboard.items);
}
