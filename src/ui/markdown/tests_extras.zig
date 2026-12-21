//! GitHub's and models' extras beyond the specs: alerts, a task under
//! way, every named entity, math, and appending them giving what parsing
//! whole does.
const std = @import("std");
const doc = @import("document.zig");
const html = @import("html.zig");
const testing = std.testing;

fn expectHtml(src: []const u8, want: []const u8) !void {
    const got = html.toHtml(testing.allocator, src, .{});
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

/// Appended a byte at a time, `src` renders as it does whole each time.
fn expectAppends(src: []const u8) !void {
    const gpa = testing.allocator;
    var d = doc.Document.init(gpa, .{});
    defer d.deinit();
    for (0..src.len) |i| {
        d.append(src[i .. i + 1]);
        const want = html.toHtml(gpa, src[0 .. i + 1], .{});
        defer gpa.free(want);
        var got: std.ArrayList(u8) = .empty;
        defer got.deinit(gpa);
        html.render(&d, gpa, &got);
        try testing.expectEqualStrings(want, got.items);
    }
}

test "alerts" {
    try expectHtml("> [!NOTE]\n> Read this.\n",
        \\<div class="markdown-alert markdown-alert-note">
        \\<p class="markdown-alert-title">Note</p>
        \\<p>Read this.</p>
        \\</div>
        \\
    );
    try expectHtml("> [!warning]\n> Back up *first*.\n>\n> Then go.\n",
        \\<div class="markdown-alert markdown-alert-warning">
        \\<p class="markdown-alert-title">Warning</p>
        \\<p>Back up <em>first</em>.</p>
        \\<p>Then go.</p>
        \\</div>
        \\
    );
    // The marker alone, and a list after it.
    try expectHtml("> [!TIP]\n",
        \\<div class="markdown-alert markdown-alert-tip">
        \\<p class="markdown-alert-title">Tip</p>
        \\</div>
        \\
    );
    try expectHtml("> [!CAUTION]\n>\n> - one\n",
        \\<div class="markdown-alert markdown-alert-caution">
        \\<p class="markdown-alert-title">Caution</p>
        \\<ul>
        \\<li>one</li>
        \\</ul>
        \\</div>
        \\
    );
    // Not alerts: text after the marker, an unknown kind, not first.
    try expectHtml("> [!NOTE] Read this.\n", "<blockquote>\n<p>[!NOTE] Read this.</p>\n</blockquote>\n");
    try expectHtml("> [!DANGER]\n> x\n", "<blockquote>\n<p>[!DANGER]\nx</p>\n</blockquote>\n");
    try expectHtml("> x\n>\n> [!NOTE]\n", "<blockquote>\n<p>x</p>\n<p>[!NOTE]</p>\n</blockquote>\n");
    try expectHtml("[!NOTE]\ntext\n", "<p>[!NOTE]\ntext</p>\n");
    // CommonMark alone has none.
    const cm = html.toHtml(testing.allocator, "> [!NOTE]\n> x\n", .commonmark);
    defer testing.allocator.free(cm);
    try testing.expectEqualStrings("<blockquote>\n<p>[!NOTE]\nx</p>\n</blockquote>\n", cm);
}

test "alerts appended a byte at a time" {
    try expectAppends("Intro.\n\n> [!IMPORTANT]\n> Keys go in the vault.\n> Never in code.\n\nAfter.\n");
}

test "an alert shows its title, not its marker" {
    const ui = @import("../ui.zig");
    const md = @import("view.zig");
    const Page = struct {
        src: []const u8,
        fn view(p: *@This(), c: *ui.Context) void {
            ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(12) });
            defer ui.end(c);
            _ = md.markdown(c, p.src, .{});
        }
    };
    var p: Page = .{ .src = "> [!WARNING]\n> Back up first.\n\n> [!NOTE]\n" };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{});
    defer t.deinit();
    try testing.expect(t.hasText("Warning"));
    try testing.expect(t.hasText("Back up first."));
    try testing.expect(t.hasText("Note"));
    try testing.expect(!t.containsText("[!"));
}

test "a task under way" {
    try expectHtml("- [x] done\n- [~] doing\n- [ ] to do\n",
        \\<ul>
        \\<li><input checked="" disabled="" type="checkbox"> done</li>
        \\<li><input aria-checked="mixed" disabled="" type="checkbox"> doing</li>
        \\<li><input disabled="" type="checkbox"> to do</li>
        \\</ul>
        \\
    );
    // Other marks are text; and without task lists, so is this one.
    try expectHtml("- [-] no\n", "<ul>\n<li>[-] no</li>\n</ul>\n");
    const cm = html.toHtml(testing.allocator, "- [~] x\n", .commonmark);
    defer testing.allocator.free(cm);
    try testing.expectEqualStrings("<ul>\n<li>[~] x</li>\n</ul>\n", cm);
    try expectAppends("Plan:\n\n- [x] read\n- [~] write\n- [ ] ship\n");
}

test "every named entity HTML knows" {
    try expectHtml("&alpha; &rarrhk; &Aopf; &frac78; &NotNestedGreaterGreater;\n", "<p>α ↪ 𝔸 ⅞ ⪢̸</p>\n");
    try expectHtml("&madeup; &alpha\n", "<p>&amp;madeup; &amp;alpha</p>\n");
}

test "math in a line, by OpenCode's rules" {
    try expectHtml("Euler: $e^{i\\pi} + 1 = 0$, and \\(x\\).\n", "<p>Euler: <span data-math-style=\"inline\">e^{i\\pi} + 1 = 0</span>, and <span data-math-style=\"inline\">x</span>.</p>\n");
    try expectHtml("$$\\int f$$ and \\[y\\]\n", "<p><span data-math-style=\"display\">\\int f</span> and <span data-math-style=\"display\">y</span></p>\n");
    // Prices and shell variables stay text.
    try expectHtml("From $0.60 to $12.50, $5.00/$6.00, $HOME/$USER.\n", "<p>From $0.60 to $12.50, $5.00/$6.00, $HOME/$USER.</p>\n");
    // Emphasis does not reach into math; code spans hold theirs.
    try expectHtml("*a $x*y$ b*\n", "<p><em>a <span data-math-style=\"inline\">x*y</span> b</em></p>\n");
    try expectHtml("`$x$` and \\$x$\n", "<p><code>$x$</code> and $x$</p>\n");
    const cm = html.toHtml(testing.allocator, "$x$ \\(y\\)\n", .commonmark);
    defer testing.allocator.free(cm);
    try testing.expectEqualStrings("<p>$x$ (y)</p>\n", cm);
}

test "display equations alone on their lines" {
    // Its lines stay in it: no heading, list or quote.
    try expectHtml("Then:\n$$\na = b\n---\n- c\n> 0\n$$\nAfter.\n", "<p>Then:</p>\n<pre><code class=\"language-math\">a = b\n---\n- c\n&gt; 0\n</code></pre>\n<p>After.</p>\n");
    try expectHtml("\\[\nx^2\n\\]\n", "<pre><code class=\"language-math\">x^2\n</code></pre>\n");
    try expectHtml("> $$\n> x\n> $$\n", "<blockquote>\n<pre><code class=\"language-math\">x\n</code></pre>\n</blockquote>\n");
    // Never closed, a blank line ends it.
    try expectHtml("$$\nx\n\ny\n", "<pre><code class=\"language-math\">x\n</code></pre>\n<p>y</p>\n");
    try expectAppends("Area:\n\n$$\nA = \\pi r^2\n$$\n\nand $x_1$ too, at $0.60 to $12.50.\n");
}

test "math shows as text" {
    const ui = @import("../ui.zig");
    const md = @import("view.zig");
    const Page = struct {
        src: []const u8,
        fn view(p: *@This(), c: *ui.Context) void {
            ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(12) });
            defer ui.end(c);
            _ = md.markdown(c, p.src, .{});
        }
    };
    var p: Page = .{ .src = "So $x^2 \\geq 0$ here.\n\n$$\n\\sum_{k=1}^{n} k = \\frac{n(n+1)}{2}\n$$\n" };
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{});
    defer t.deinit();
    try testing.expect(t.hasText("So x² ≥ 0 here."));
    try testing.expect(t.hasText("∑ₖ₌₁ⁿ k = (n(n+1))/2"));
}
