//! The parser's trees, healing while streaming, and appending: the same
//! result as parsing whole, the blocks before the end kept as they were,
//! and work bounded by what the end holds.
const std = @import("std");
const doc = @import("document.zig");
const html = @import("html.zig");
const inl = @import("inlines.zig");
const testing = std.testing;
const Document = doc.Document;

/// The blocks as an indented outline: kind and what describes it.
fn tree(d: *Document, out: *std.ArrayList(u8)) void {
    const gpa = testing.allocator;
    for (1..d.len()) |k| {
        const i: u32 = @intCast(k);
        const b = d.block(i).*;
        var depth: usize = 0;
        var p = b.parent;
        while (p != 0 and p != doc.none) : (p = d.block(p).parent) depth += 1;
        out.appendNTimes(gpa, ' ', depth * 2) catch unreachable;
        out.appendSlice(gpa, @tagName(b.kind)) catch unreachable;
        var buf: [64]u8 = undefined;
        const extra: []const u8 = switch (b.kind) {
            .heading => std.fmt.bufPrint(&buf, " {d}", .{b.level}) catch "",
            .list => std.fmt.bufPrint(&buf, "{s}{s}", .{ if (b.ordered) " ordered" else "", if (b.tight) " tight" else " loose" }) catch "",
            .item => if (b.task == .none) "" else std.fmt.bufPrint(&buf, " {s}", .{@tagName(b.task)}) catch "",
            .code_block => std.fmt.bufPrint(&buf, "{s}{s}{s}", .{ if (d.language(i).len > 0) " " else "", d.language(i), if (b.open) " open" else "" }) catch "",
            .table => std.fmt.bufPrint(&buf, " {d}", .{b.columns}) catch "",
            .table_row => if (b.header) " header" else "",
            else => "",
        };
        out.appendSlice(gpa, extra) catch unreachable;
        out.append(gpa, '\n') catch unreachable;
    }
}

fn expectTree(src: []const u8, want: []const u8) !void {
    var d = Document.parse(testing.allocator, src, .{});
    defer d.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    tree(&d, &out);
    try testing.expectEqualStrings(want, out.items);
}

/// Inlines as s-expressions: (strong "b") (link "url" "text").
fn inlines(x: *const inl.Inlines, from: u32, to: u32, out: *std.ArrayList(u8)) void {
    const gpa = testing.allocator;
    var j = from;
    while (j < to) : (j = x.nodes[j].next) {
        const n = x.nodes[j];
        if (out.items.len > 0 and out.items[out.items.len - 1] != '(') out.append(gpa, ' ') catch unreachable;
        switch (n.kind) {
            .text => out.print(gpa, "\"{s}\"", .{x.text(j)}) catch unreachable,
            .softbreak, .hardbreak => out.appendSlice(gpa, @tagName(n.kind)) catch unreachable,
            .code, .html => out.print(gpa, "({s} \"{s}\")", .{ @tagName(n.kind), x.text(j) }) catch unreachable,
            else => {
                out.print(gpa, "({s}", .{@tagName(n.kind)}) catch unreachable;
                if (n.kind == .link or n.kind == .image) out.print(gpa, " <{s}>{s}", .{ x.text(j), if (n.pending) " pending" else "" }) catch unreachable;
                inlines(x, j + 1, n.next, out);
                out.append(gpa, ')') catch unreachable;
            },
        }
    }
}

fn expectInlines(d: *Document, block: u32, want: []const u8) !void {
    const x = d.inlines(block);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    inlines(x, 0, @intCast(x.nodes.len), &out);
    try testing.expectEqualStrings(want, out.items);
}

test "block trees" {
    try expectTree("# Title\n\nText\nmore\n\n- a\n- [x] b\n\n  c\n\n1. one\n\n> quote\n> > deeper\n\n```zig\ncode\n```\n\n    indented\n\n***\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n<div>\nhi\n</div>\n",
        \\heading 1
        \\paragraph
        \\list loose
        \\  item
        \\    paragraph
        \\  item checked
        \\    paragraph
        \\    paragraph
        \\list ordered tight
        \\  item
        \\    paragraph
        \\quote
        \\  paragraph
        \\  quote
        \\    paragraph
        \\code_block zig
        \\code_block
        \\thematic_break
        \\table 2
        \\  table_row header
        \\    table_cell
        \\    table_cell
        \\  table_row
        \\    table_cell
        \\    table_cell
        \\html_block
        \\
    );
    // A setext heading, a paragraph of only a definition, lazy continuation.
    try expectTree("Title\n===\n\n[x]: /u\n\n> a\nb\n",
        \\heading 1
        \\quote
        \\  paragraph
        \\
    );
}

test "inline trees" {
    var d = Document.parse(testing.allocator, "a *b **c** d* `e` [f](/g \"t\") ![h](i) ~~j~~ <k@l.m>\\\nwww.n.org end\n\n[ref]: /r\n\n[ref] _x_", .{});
    defer d.deinit();
    try expectInlines(&d, 1, "\"a \" (emph \"b \" (strong \"c\") \" d\") \" \" (code \"e\") \" \" (link </g> \"f\") \" \" (image <i> \"h\") \" \" (strike \"j\") \" \" (link <mailto:k@l.m> \"k@l.m\") hardbreak (link <http://www.n.org> \"www.n.org\") \" end\"");
    try expectInlines(&d, 2, "(link </r> \"ref\") \" \" (emph \"x\")");
}

test "emphasis opens and closes next to CJK text, as Chinese writes it without spaces" {
    const cases = [_][2][]const u8{
        .{ "**五种方式都能承载。**下面是判断", "<p><strong>五种方式都能承载。</strong>下面是判断</p>\n" },
        .{ "**已有可靠内网：直接 HTTP。**接入成本最低。", "<p><strong>已有可靠内网：直接 HTTP。</strong>接入成本最低。</p>\n" },
        .{ "针对你强调的**“简单”**，我会这样选", "<p>针对你强调的<strong>“简单”</strong>，我会这样选</p>\n" },
        .{ "~~删除。~~保留", "<p><del>删除。</del>保留</p>\n" },
        .{ "snake_case_name", "<p>snake_case_name</p>\n" },
        .{ "a **b** c", "<p>a <strong>b</strong> c</p>\n" },
        // _ and a single ~ keep CommonMark's rule next to CJK text.
        .{ "中文__粗体。__后文", "<p>中文__粗体。__后文</p>\n" },
        .{ "第1章~“附录”和“序”~第3章", "<p>第1章~“附录”和“序”~第3章</p>\n" },
        // Latin text with curly quotes reads as before.
        .{ "He said “*hello*” to me.", "<p>He said “<em>hello</em>” to me.</p>\n" },
        .{ "**Alice**’s and **Bob**’s toys", "<p><strong>Alice</strong>’s and <strong>Bob</strong>’s toys</p>\n" },
    };
    for (cases) |cs| {
        var d = doc.Document.parse(testing.allocator, cs[0], .gfm);
        defer d.deinit();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(testing.allocator);
        html.render(&d, testing.allocator, &out);
        try testing.expectEqualStrings(cs[1], out.items);
    }
}

test "a definition after its use resolves it" {
    var d = Document.init(testing.allocator, .{});
    defer d.deinit();
    d.set("see [docs]\n\n");
    try expectInlines(&d, 1, "\"see \" \"[\" \"docs\" \"]\"");
    d.append("[docs]: https://ziglang.org\n");
    try expectInlines(&d, 1, "\"see \" (link <https://ziglang.org> \"docs\")");
}

test "streaming heals the end, and reads it exactly once done" {
    var d = Document.init(testing.allocator, .{});
    defer d.deinit();
    d.setStreaming(true);
    d.set("Some **bol");
    try expectInlines(&d, 1, "\"Some \" (strong \"bol\")");
    d.set("Some **bold** and `co");
    try expectInlines(&d, 1, "\"Some \" (strong \"bold\") \" and \" (code \"co\")");
    d.set("Read [the docs](https://ex");
    try expectInlines(&d, 1, "\"Read \" (link <https://ex> pending \"the docs\")");
    d.set("Read [the do");
    try expectInlines(&d, 1, "\"Read \" \"the do\"");
    d.set("Not 2*3 or ~20 and *");
    try expectInlines(&d, 1, "\"Not 2\" \"*\" \"3 or \" \"~\" \"20 and\"");
    d.setStreaming(false);
    try expectInlines(&d, 1, "\"Not 2\" \"*\" \"3 or \" \"~\" \"20 and \" \"*\"");
}

test "streaming holds back lines that could still change what they follow" {
    var d = Document.init(testing.allocator, .{});
    defer d.deinit();
    d.setStreaming(true);
    // A line of a few markers might make the paragraph a heading.
    d.set("Title\n-");
    try testing.expectEqual(@as(u32, 2), d.len());
    try testing.expectEqual(doc.Kind.paragraph, d.block(1).kind);
    try expectInlines(&d, 1, "\"Title\"");
    d.append("--\n");
    try testing.expectEqual(doc.Kind.heading, d.block(1).kind);
    // A table's header waits for its delimiter row.
    d.set("Intro\n\n| a | b |\n");
    try testing.expectEqual(@as(u32, 2), d.len());
    d.append("|---|---|\n| 1 | 2 |");
    try testing.expectEqual(doc.Kind.table, d.block(2).kind);
    // An open fence is code, open.
    d.set("```zig\nconst x");
    try testing.expectEqual(doc.Kind.code_block, d.block(1).kind);
    try testing.expect(d.block(1).open);
}

const reply =
    \\## Comparing the options
    \\
    \\Here is a minimal **LRU cache**, with [the docs](https://ziglang.org/documentation/master/) for reference.
    \\
    \\```zig
    \\const Lru = struct {
    \\    cap: usize,
    \\    items: std.StringHashMap(*Node),
    \\};
    \\```
    \\
    \\| Strategy | Latency | Staleness |
    \\|---|--:|:-:|
    \\| No cache | ~41 ms | none |
    \\| Cache-aside | ~0.2 ms | medium |
    \\
    \\> **Tip:** start with *cache-aside*.
    \\
    \\1. `container/list` keeps the order of use.
    \\2. The mutex makes `get` a writer too.
    \\   - nested, with ~~strikes~~
    \\
    \\- [x] Measure
    \\- [ ] Multiply
    \\
    \\That's all.
    \\
;

test "appended in chunks, a reply parses as it does whole, after every chunk" {
    const gpa = testing.allocator;
    for ([_]usize{ 1, 2, 7, 16 }) |step| {
        var d = Document.init(gpa, .{});
        defer d.deinit();
        var i: usize = 0;
        while (i < reply.len) {
            const e = @min(reply.len, i + step);
            d.append(reply[i..e]);
            i = e;
            const want = html.toHtml(gpa, reply[0..e], .{});
            defer gpa.free(want);
            var got: std.ArrayList(u8) = .empty;
            defer got.deinit(gpa);
            html.render(&d, gpa, &got);
            try testing.expectEqualStrings(want, got.items);
        }
    }
}

test "appending keeps the blocks before the end, and parses only the end" {
    const gpa = testing.allocator;
    var d = Document.init(gpa, .{});
    defer d.deinit();
    d.setStreaming(true);
    // The reply, then a last line continuing its last paragraph, token by
    // token. (A list stays open, and is parsed again, until a complete
    // line after it closes it.)
    const text = reply ++ "And a last line, streamed a byte at a time, to its very end.";
    const cut = reply.len;
    d.set(text[0..cut]);
    const n = d.len();
    var kept: std.ArrayList(doc.Block) = .empty;
    defer kept.deinit(gpa);
    var caches: std.ArrayList(?*doc.Cache) = .empty;
    defer caches.deinit(gpa);
    for (1..n - 1) |k| {
        const b = d.block(@intCast(k));
        if (b.kind == .paragraph or b.kind == .heading or b.kind == .table_cell) _ = d.inlines(@intCast(k));
        kept.append(gpa, b.*) catch unreachable;
        caches.append(gpa, b.cache) catch unreachable;
    }
    const parses = d.stats.inline_parses;
    const bytes = d.stats.parsed_bytes;
    var i = cut;
    while (i < text.len) : (i += 1) {
        d.append(text[i .. i + 1]);
        // The blocks before it: the same, with the same inlines.
        for (kept.items, caches.items, 1..) |b, cache, k| {
            const now = d.block(@intCast(k));
            try testing.expectEqual(b.kind, now.kind);
            try testing.expectEqual(b.start, now.start);
            try testing.expectEqual(b.next, now.next);
            try testing.expectEqual(cache, now.cache);
        }
        try testing.expectEqual(n, d.len());
        _ = d.inlines(d.len() - 1);
    }
    // Each token parsed the last paragraph alone, and only its inlines.
    const appended = text.len - cut;
    const paragraph = text.len - std.mem.lastIndexOf(u8, text, "That's").?;
    try testing.expect(d.stats.parsed_bytes - bytes <= appended * paragraph);
    try testing.expect(d.stats.inline_parses - parses <= appended);
    // Parsed whole, the same blocks.
    var whole = Document.parse(gpa, text, .{});
    defer whole.deinit();
    try testing.expectEqual(whole.len(), d.len());
}

test "GFM's tagfilter escapes the tags a browser reads to their end" {
    const gpa = std.testing.allocator;
    // The GFM spec's example.
    const md = "<strong> <title> <style> <em>\n\n<blockquote>\n  <xmp> is disallowed.  <XMP> is also disallowed.\n</blockquote>\n";
    const got = html.toHtml(gpa, md, .gfm);
    defer gpa.free(got);
    try std.testing.expectEqualStrings("<p><strong> &lt;title> &lt;style> <em></p>\n<blockquote>\n  &lt;xmp> is disallowed.  &lt;XMP> is also disallowed.\n</blockquote>\n", got);
    // Closing and self-closing tags too; not tags that only start alike.
    const more = html.toHtml(gpa, "a </script> <script/> <scripts> <iframe\tsrc=x>\n", .gfm);
    defer gpa.free(more);
    try std.testing.expectEqualStrings("<p>a &lt;/script> &lt;script/> <scripts> &lt;iframe\tsrc=x></p>\n", more);
    // CommonMark keeps raw HTML whole.
    const cm = html.toHtml(gpa, "<script>x</script>\n", .commonmark);
    defer gpa.free(cm);
    try std.testing.expectEqualStrings("<script>x</script>\n", cm);
}

test "block quotes and lists nest at most so deep: deeper markers are text" {
    const gpa = testing.allocator;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(gpa);
    for (0..5000) |_| try src.append(gpa, '>');
    try src.appendSlice(gpa, " deep\n");
    var d = Document.parse(gpa, src.items, .{});
    defer d.deinit();
    var quotes: usize = 0;
    var paragraphs: usize = 0;
    for (d.blocks.items) |b| switch (b.kind) {
        .quote => quotes += 1,
        .paragraph => paragraphs += 1,
        else => {},
    };
    try testing.expectEqual(@as(usize, @import("blocks.zig").max_nesting), quotes);
    try testing.expectEqual(@as(usize, 1), paragraphs);

    src.clearRetainingCapacity();
    for (0..3000) |i| {
        for (0..i * 2) |_| try src.append(gpa, ' ');
        try src.appendSlice(gpa, "- item\n");
    }
    var l = Document.parse(gpa, src.items, .{});
    defer l.deinit();
    var items: usize = 0;
    for (l.blocks.items) |b| if (b.kind == .item) {
        items += 1;
    };
    try testing.expect(items <= @import("blocks.zig").max_nesting);
}

/// Whether `s` at `i` opens or closes one of the tags GFM's tagfilter
/// escapes: the spec's rule, written apart from html.zig's.
fn rawFiltered(s: []const u8, i: usize) bool {
    const tags = [_][]const u8{ "title", "textarea", "style", "xmp", "iframe", "noembed", "noframes", "script", "plaintext" };
    if (s[i] != '<') return false;
    var j = i + 1;
    if (j < s.len and s[j] == '/') j += 1;
    for (tags) |t| {
        if (j + t.len >= s.len or !std.ascii.eqlIgnoreCase(s[j .. j + t.len], t)) continue;
        const c = s[j + t.len];
        if (c == '>' or c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c) return true;
        if (c == '/' and j + t.len + 1 < s.len and s[j + t.len + 1] == '>') return true;
    }
    return false;
}

/// `html` with each `&lt;` that opens a filtered tag written `<` again.
fn unfiltered(gpa: std.mem.Allocator, html_text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < html_text.len) {
        if (std.mem.startsWith(u8, html_text[i..], "&lt;")) {
            const rest = try std.mem.concat(gpa, u8, &.{ "<", html_text[i + 4 ..] });
            defer gpa.free(rest);
            if (rawFiltered(rest, 0)) {
                try out.append(gpa, '<');
                i += 4;
                continue;
            }
        }
        try out.append(gpa, html_text[i]);
        i += 1;
    }
    return out.toOwnedSlice(gpa);
}

test "tagfilter: no filtered tag is left raw, and nothing else changes" {
    const gpa = std.testing.allocator;
    const parts = [_][]const u8{ "<script>", "</SCRIPT>", "<Style ", "<xmp/>", "<iframe\t", "<scripts>", "<b>", "</b>", "text ", "\n", "\n\n", "<div>\n", "`<style>`", "    <title>\n", "a < style", "<!-- x -->", "<textarea>", "<plaintext>" };
    var prng = std.Random.DefaultPrng.init(23);
    const rand = prng.random();
    var md: std.ArrayList(u8) = .empty;
    defer md.deinit(gpa);
    for (0..1500) |_| {
        md.clearRetainingCapacity();
        for (0..rand.uintAtMost(usize, 8)) |_| try md.appendSlice(gpa, parts[rand.uintLessThan(usize, parts.len)]);
        const on = html.toHtml(gpa, md.items, .gfm);
        defer gpa.free(on);
        var no_filter: doc.Extensions = .gfm;
        no_filter.tagfilter = false;
        const off = html.toHtml(gpa, md.items, no_filter);
        defer gpa.free(off);
        // Raw: none of them, however written.
        for (0..on.len) |i| if (rawFiltered(on, i)) {
            std.debug.print("raw tag left in {s}\n", .{on});
            return error.RawTag;
        };
        // Escaping their '<' is all it does.
        const a = try unfiltered(gpa, on);
        defer gpa.free(a);
        const b = try unfiltered(gpa, off);
        defer gpa.free(b);
        try std.testing.expectEqualStrings(b, a);
    }
}

test "any_number_interrupts: an ordered list at any number interrupts a paragraph" {
    const src = "Then:\n2. Run it\n3. Check it\n";
    try expectTree(src, "paragraph\n");
    var ext: doc.Extensions = .gfm;
    ext.any_number_interrupts = true;
    var d = Document.parse(testing.allocator, src, ext);
    defer d.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    tree(&d, &out);
    try testing.expectEqualStrings("paragraph\nlist ordered tight\n  item\n    paragraph\n  item\n    paragraph\n", out.items);
    try testing.expectEqual(@as(u32, 2), d.block(2).number);
}
