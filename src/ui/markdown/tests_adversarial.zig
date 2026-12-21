//! Markdown that would make a careless parser quadratic: unclosed
//! brackets, backticks, angle brackets, emphasis, links and nesting, at a
//! size and four times it. Parsing four times the text must cost about
//! four times as much, not sixteen.
const std = @import("std");
const doc = @import("document.zig");
const Document = doc.Document;

pub const Case = struct { name: []const u8, unit: []const u8, prefix: []const u8 = "", suffix: []const u8 = "" };

pub const cases = [_]Case{
    .{ .name = "open brackets", .unit = "[" },
    .{ .name = "open brackets, words", .unit = "[a " },
    .{ .name = "close brackets", .unit = "]" },
    .{ .name = "bracket paren", .unit = "](" },
    .{ .name = "link starts", .unit = "[a](" },
    .{ .name = "image starts", .unit = "![" },
    .{ .name = "backticks growing", .unit = "`a``b" },
    .{ .name = "backtick runs", .unit = "`" },
    .{ .name = "backtick then text", .unit = "` a " },
    .{ .name = "angle brackets", .unit = "<a " },
    .{ .name = "autolink starts", .unit = "<http://a " },
    .{ .name = "html comment starts", .unit = "<!-- " },
    .{ .name = "html pi starts", .unit = "<? " },
    .{ .name = "cdata starts", .unit = "<![CDATA[ " },
    .{ .name = "declaration starts", .unit = "<!A " },
    .{ .name = "stars", .unit = "*a " },
    .{ .name = "stars, both sides", .unit = "a*" },
    .{ .name = "underscores", .unit = "_a " },
    .{ .name = "mixed emphasis", .unit = "*_a " },
    .{ .name = "strikes", .unit = "~~a " },
    .{ .name = "link titles", .unit = "[a](b \"" },
    .{ .name = "link destination parens", .unit = "[a](" ++ "(" },
    .{ .name = "nested brackets", .unit = "[[" },
    .{ .name = "brackets then link", .unit = "[", .suffix = "](u)" },
    .{ .name = "reference-like", .unit = "[a][" },
    .{ .name = "entities", .unit = "&a" },
    .{ .name = "backslashes", .unit = "\\" },
    .{ .name = "bare urls", .unit = "www.a " },
    .{ .name = "emails", .unit = "a@" },
    .{ .name = "quotes nested", .unit = "> " },
    .{ .name = "lists nested", .unit = "- " },
    .{ .name = "table pipes", .unit = "|", .prefix = "| a | b |\n|---|---|\n" },
    .{ .name = "emphasis in links", .unit = "[*a", .suffix = "](u)" },
    .{ .name = "open attribute quotes", .unit = "<a b=\"" },
    .{ .name = "open single quotes", .unit = "<a b='" },
    .{ .name = "mixed html starts", .unit = "<!-- <? <![CDATA[ <!A " },
    .{ .name = "code then comment", .unit = "`<!--` " },
    .{ .name = "link label runs", .unit = "[a]: " },
    .{ .name = "dollars", .unit = "$a " },
    .{ .name = "dollar pairs, blocked", .unit = "$a$b " },
    .{ .name = "double dollars", .unit = "$$a " },
    .{ .name = "math parens", .unit = "\\(a " },
    .{ .name = "math brackets", .unit = "\\[a " },
    .{ .name = "math in emphasis", .unit = "*$a " },
    .{ .name = "alert markers", .unit = "> [!NOTE]\n" },
    // Lines.
    .{ .name = "reference definitions", .unit = "[a]: /u\n" },
    .{ .name = "fences opening", .unit = "```\na\n" },
    .{ .name = "html blocks", .unit = "<div>\n" },
    .{ .name = "setext underlines", .unit = "a\n===\n" },
    .{ .name = "quote lines", .unit = "> > > > a\n" },
    .{ .name = "list lines", .unit = "- a\n  - b\n" },
    .{ .name = "table rows", .unit = "| a | b |\n", .prefix = "| a | b |\n|---|---|\n" },
    .{ .name = "wide table rows", .unit = "|a|a|a|a|a|a|a|a|\n", .prefix = "|a|a|a|a|a|a|a|a|\n|-|-|-|-|-|-|-|-|\n" },
    .{ .name = "lazy paragraph", .unit = "a\n" },
    .{ .name = "hard breaks", .unit = "a  \n" },
    .{ .name = "display equations opening", .unit = "$$\na\n" },
};

/// Parses `unit` repeated `n` times, every block's inlines too; the work
/// in nanoseconds.
pub fn cost(c: Case, n: usize) u64 {
    const gpa = std.testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    src.appendSlice(gpa, c.prefix) catch unreachable;
    for (0..n) |_| src.appendSlice(gpa, c.unit) catch unreachable;
    src.appendSlice(gpa, c.suffix) catch unreachable;
    const t0 = std.Io.Clock.awake.now(std.testing.io);
    var d = Document.parse(gpa, src.items, .{});
    defer d.deinit();
    for (1..d.len()) |k| _ = d.inlines(@intCast(k));
    return @intCast(t0.durationTo(std.Io.Clock.awake.now(std.testing.io)).nanoseconds);
}

test "adversarial markdown parses in time linear in its length" {
    var bad: usize = 0;
    for (cases) |c| {
        // The best of three: a busy machine slows one run, not all.
        var small: u64 = std.math.maxInt(u64);
        var large: u64 = std.math.maxInt(u64);
        for (0..3) |_| {
            small = @min(small, cost(c, 2000));
            large = @min(large, cost(c, 8000));
        }
        const ratio = @as(f64, @floatFromInt(large)) / @as(f64, @floatFromInt(@max(small, 1)));
        if (ratio > 8 and large > 5 * std.time.ns_per_ms) {
            std.debug.print("{s}: 2k {d:.2} ms, 8k {d:.2} ms (x{d:.1})\n", .{ c.name, @as(f64, @floatFromInt(small)) / 1e6, @as(f64, @floatFromInt(large)) / 1e6, ratio });
            bad += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 0), bad);
}

/// Streams `unit` repeated `n` times in pieces of 64 bytes, as a reply
/// comes, every block's inlines asked for after each (as a view asks for
/// what it shows); the work in nanoseconds.
fn streamCost(unit: []const u8, n: usize) u64 {
    const gpa = std.testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    for (0..n) |_| src.appendSlice(gpa, unit) catch unreachable;
    var d = Document.init(gpa, .{});
    defer d.deinit();
    d.setStreaming(true);
    const t0 = std.Io.Clock.awake.now(std.testing.io);
    var at: usize = 0;
    while (at < src.items.len) {
        at = @min(at + 64, src.items.len);
        d.setStream(src.items[0..at], 1);
        // The last block's inlines, as a view rebuilding only it would.
        if (d.len() > 1) _ = d.inlines(d.len() - 1);
    }
    d.setStreaming(false);
    return @intCast(t0.durationTo(std.Io.Clock.awake.now(std.testing.io)).nanoseconds);
}

test "a reply streaming in costs about the same per piece at its end as at its start" {
    // Replies of many blocks: only the last block is parsed again.
    const many = [_][]const u8{
        "A paragraph of **bold** and `code` with a [link](u).\n\n",
        "```zig\nconst a = 1;\n```\n\n",
        "# A heading\n\nText under it.\n\n",
        "- an item with *emphasis*\n",
    };
    var bad: usize = 0;
    for (many) |u| {
        const r = streamRatio(u);
        if (r.ratio > 8 and r.large > 5 * std.time.ns_per_ms) bad += 1;
    }
    try std.testing.expectEqual(@as(usize, 0), bad);
    // One block thousands of lines long (a quote, a paragraph, indented
    // code) is parsed again whole as each piece comes, as Rune's is: the
    // cost per piece grows with it (a 2,000-line quote: 72 ms in all,
    // ReleaseFast), so it is not held to this bound.
}

fn streamRatio(u: []const u8) struct { ratio: f64, large: u64 } {
    var small: u64 = std.math.maxInt(u64);
    var large: u64 = std.math.maxInt(u64);
    for (0..3) |_| {
        small = @min(small, streamCost(u, 500));
        large = @min(large, streamCost(u, 2000));
    }
    const ratio = @as(f64, @floatFromInt(large)) / @as(f64, @floatFromInt(@max(small, 1)));
    if (ratio > 8 and large > 5 * std.time.ns_per_ms) std.debug.print("stream {s}: 500 {d:.2} ms, 2000 {d:.2} ms (x{d:.1})\n", .{ std.mem.trimEnd(u8, u[0..@min(u.len, 24)], "\n"), @as(f64, @floatFromInt(small)) / 1e6, @as(f64, @floatFromInt(large)) / 1e6, ratio });
    return .{ .ratio = ratio, .large = large };
}
