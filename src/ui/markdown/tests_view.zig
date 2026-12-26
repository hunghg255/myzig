//! The Markdown view through `ui.Tester`: text shown, links clicked, code
//! blocks, tables laid out, selection and copy.
const std = @import("std");
const ui = @import("../ui.zig");
const md = @import("view.zig");
const testing = std.testing;

const Page = struct {
    src: []const u8,
    state: md.Markdown,
    opts: md.Options = .{},
    last: md.Result = .{},
    clicked: ?[]const u8 = null,
    copied: ?[]const u8 = null,

    fn view(p: *Page, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        defer ui.end(c);
        var o = p.opts;
        o.state = &p.state;
        p.last = md.markdown(c, p.src, o);
        if (p.last.link) |l| p.clicked = l;
        if (p.last.copied) |s| p.copied = s;
    }
};

fn page(src: []const u8) Page {
    return .{ .src = src, .state = .init(testing.allocator) };
}

/// The rectangle of the text box containing `s`.
fn boxWith(t: *ui.Tester, s: []const u8) ?ui.Rect {
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (std.mem.indexOf(u8, tx.str, s) != null) return n.rect,
        else => {},
    };
    return null;
}

test "markdown shows headings, paragraphs, lists and quotes" {
    var p = page("# Title\n\nSome *emphasis* and **strong** text.\n\n- one\n- two\n  1. nested\n\n> quoted\n\n---\n\nend");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 480 });
    defer t.deinit();
    try testing.expect(t.hasText("Title"));
    try testing.expect(t.hasText("Some emphasis and strong text."));
    try testing.expect(t.hasText("one"));
    try testing.expect(t.hasText("nested"));
    try testing.expect(t.hasText("•"));
    try testing.expect(t.hasText("1."));
    try testing.expect(t.hasText("quoted"));
    // In reading order, top to bottom.
    const title = t.findText("Title").?;
    const para = t.findText("Some emphasis and strong text.").?;
    const end = t.findText("end").?;
    try testing.expect(title.y < para.y and para.y < end.y);
    // The heading is larger than body text.
    try testing.expect(title.h > para.h);
    // The nested item is indented further than its parent.
    try testing.expect(t.findText("nested").?.x > t.findText("one").?.x);
}

test "markdown reports link clicks, not other clicks" {
    var p = page("Read [the docs](https://ziglang.org/doc) first, or <https://example.com>.");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 600, .height = 200 });
    defer t.deinit();
    const r = boxWith(&t, "the docs").?;
    // "Read " is about five characters in: click the start of the text.
    t.click(r.x + 2, r.y + r.h / 2);
    try testing.expect(p.clicked == null);
    // The middle of "the docs".
    const lay = t.text.layout("Read the d", .{ .size = 14, .leading = 1.45, .wrap = true });
    t.click(r.x + lay.width, r.y + r.h / 2);
    try testing.expectEqualStrings("https://ziglang.org/doc", p.clicked.?);
    p.clicked = null;
    const before = t.text.layout("Read the docs first, or https://exa", .{ .size = 14, .leading = 1.45, .wrap = true });
    t.click(r.x + before.width, r.y + r.h / 2);
    try testing.expectEqualStrings("https://example.com", p.clicked.?);
    // Hovering a link reports it.
    t.moveTo(r.x + lay.width, r.y + r.h / 2);
    try testing.expectEqualStrings("https://ziglang.org/doc", p.last.hovered_link.?);
}

test "markdown code blocks: mono, highlighted, copied" {
    var p = page("Code:\n\n```zig\nconst x = 42;\n// done\n```\n");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    try testing.expect(t.hasText("zig"));
    var found = false;
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, "const x = 42;")) {
            found = true;
            try testing.expect(tx.style.mono);
            // const and 42 are colored.
            try testing.expect(tx.spans.len >= 2);
            try testing.expectEqual(@as(u32, 0), tx.spans[0].start);
            try testing.expectEqual(@as(u32, 5), tx.spans[0].end);
        },
        else => {},
    };
    try testing.expect(found);
    // A line of its own, indentation kept.
    try testing.expect(t.hasText("// done"));
    try t.clickText("Copy");
    try testing.expectEqualStrings("const x = 42;\n// done", p.copied.?);
    try testing.expectEqualStrings("const x = 42;\n// done", t.clipboard.items);
}

test "markdown tables lay out in columns" {
    var p = page("| Name | Size |\n|:-----|-----:|\n| a | 1 |\n| longer name | 22 |\n");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    const name = t.findText("Name").?;
    const size = t.findText("Size").?;
    const a = t.findText("a").?;
    const longer = t.findText("longer name").?;
    const one = t.findText("1").?;
    const two = t.findText("22").?;
    // Columns: cells of a column share their x, rows their y.
    try testing.expectEqual(name.x, a.x);
    try testing.expectEqual(a.x, longer.x);
    try testing.expectEqual(name.y, size.y);
    try testing.expectEqual(a.y, one.y);
    try testing.expect(longer.y > a.y);
    try testing.expect(size.x > longer.x + longer.w);
    // The second column is aligned right: its cells end together.
    try testing.expectApproxEqAbs(size.x + size.w, two.x + two.w, 0.5);
    try testing.expectApproxEqAbs(one.x + one.w, two.x + two.w, 0.5);
}

test "markdown text selects and copies across blocks" {
    var p = page("First paragraph.\n\nSecond paragraph.");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    const a = t.findText("First paragraph.").?;
    const b = t.findText("Second paragraph.").?;
    t.drag(a.x + 1, a.y + a.h / 2, b.x + b.w - 1, b.y + b.h / 2);
    try testing.expect(std.mem.indexOf(u8, t.ctx.selection.text.items, "First paragraph.") != null);
    try testing.expect(std.mem.indexOf(u8, t.ctx.selection.text.items, "Second") != null);
}

test "markdown task lists and images" {
    var p = page("- [x] done\n- [ ] todo\n\n![a cat](cat.png)");
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    try testing.expect(t.hasText("done"));
    try testing.expect(t.hasText("todo"));
    try testing.expect(t.hasText("✓"));
    try testing.expect(!t.hasText("[x] done"));
    // Images show their description.
    try testing.expect(t.hasText("a cat"));
}

test "markdown without a state parses each frame" {
    const S = struct {
        fn view(_: *u8, c: *ui.Context) void {
            _ = md.markdown(c, "Hello **world**", .{});
        }
    };
    var x: u8 = 0;
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&x, S.view), .{});
    defer t.deinit();
    try testing.expect(t.hasText("Hello world"));
}

// At every width, the paragraph after the list starts below the list's
// last line. A row measured its wrapping children at the whole row's
// width (fewer lines than they got), and wrapped lines were kept by the
// whole point (629.2's lines given at 629.9).
test "a nested list's last wrapped line is not overlapped by what follows" {
    const src = "- **Cách kiểm chứng:**\n  1. Chạy lại đúng phép đo heap ban đầu nhưng tắt lớp bọc, bản build, 2 vòng × 20 lần:\n     - **Modal:** DOM node 2.930 → 2.930 → 2.930, listener 711 → 711 → 711. Heap tăng 1,2 MB ở vòng đầu (bộ nhớ đệm, JIT) rồi chỉ thêm khoảng 0,2 MB.\n     - **Drawer:** node và listener cũng giữ nguyên; heap tăng 0,8 MB ở vòng đầu rồi chỉ thêm khoảng 0,2 MB.\n\nKết luận: bm-ui hiện không có lỗi rò bộ nhớ khi mở/đóng Modal.";
    var p = page(src);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 760, .height = 900 });
    defer t.deinit();
    var w: f32 = 500;
    while (w < 900) : (w += 0.25) {
        t.resize(w, 900);
        t.frame();
        const d = boxWith(&t, "Drawer").?;
        const k = boxWith(&t, "Kết luận").?;
        try testing.expect(k.y >= d.y + d.h - 0.5);
    }
}

test "a table wider than the page scrolls sideways, and the wheel scrolls the page over it" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(testing.allocator);
    try buf.appendSlice(testing.allocator, "| Scenario | bm-ui | antd | ratio |\n|---|---|---|---|\n");
    // Words too long to wrap the table to the page.
    for (0..30) |_| try buf.appendSlice(testing.allocator, "| Mount-200-Input/Button/Tag | 13,9/10,8/3,7 | 85,2/30,3/12,3 | 0,2-0,4x(faster) |\n");
    var p = page(buf.items);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 360, .height = 400 });
    defer t.deinit();
    // The last column is past the page's right edge: the table is not squeezed.
    const ratio = t.findText("ratio").?;
    try testing.expect(ratio.x > 360);
    const page_id = t.ctx.nodes.items[1].id;
    // The wheel over the table scrolls the page down, not the table.
    t.scroll(100, 200, -120);
    try testing.expect((t.ctx.scroll.get(page_id) orelse 0) > 0);
    try testing.expectEqual(ratio.x, t.findText("ratio").?.x);
    // With Shift, it scrolls the table sideways.
    t.ctx.input.shift = true;
    t.scroll(100, 200, -120);
    t.ctx.input.shift = false;
    try testing.expect(t.findText("ratio").?.x < ratio.x - 1);
}

test "a table too wide for the page wraps its widest columns first" {
    const src = "| # | Name | What it does |\n|---|---|---|\n| 1 | parser | Reads the reply as it streams in and keeps the blocks before its end as they were |\n| 2 | view | Shows the blocks |\n";
    var p = page(src);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 420, .height = 400 });
    defer t.deinit();
    t.frame();
    // Every column on the page; the long one wraps, the short ones do not.
    const what = t.findText("What it does").?;
    try testing.expect(what.x + what.w <= 420);
    try testing.expect(t.findText("parser").?.h < 30);
    const long = boxWith(&t, "Reads the reply").?;
    try testing.expect(long.x + long.w <= 420);
    try testing.expect(long.h >= 2 * t.findText("parser").?.h - 0.5);
}

test "a code line longer than max_highlight_line shows plain" {
    const code_view = @import("view_code.zig");
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(testing.allocator);
    try buf.appendSlice(testing.allocator, "```zig\nconst a = 1;\n");
    for (0..code_view.max_highlight_line / 10 + 1) |_| try buf.appendSlice(testing.allocator, "const b=2;");
    try buf.appendSlice(testing.allocator, "\nconst c = 3;\n```\n");
    var p = page(buf.items);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    var colored: usize = 0;
    var plain_long = false;
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (tx.style.mono) {
            if (tx.str.len > code_view.max_highlight_line) plain_long = tx.spans.len == 0 else if (tx.spans.len > 0) colored += 1;
        },
        else => {},
    };
    try testing.expect(plain_long);
    // The lines around it are highlighted.
    try testing.expectEqual(2, colored);
}

// A column is never narrower than its longest word as it is drawn: in
// code (mono, wider) or bold, not as plain text, else the word runs over
// the next column.
test "a table's columns hold their longest words in code and bold" {
    const src =
        \\| | Desktop | Web before |
        \\|---|---|---|
        \\| Tab "bought outside", a pharmacy chosen | Compared with the stock of the **pharmacy** chosen (`frmAssignPrescription_cboPharmacy`) | Always compared with the **issuing store** |
        \\| Store tab | Compared with the **filtered** issuing store | **Unfiltered** issuing store, may warn of a shortage |
        \\
    ;
    var p = page(src);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 760, .height = 500 });
    defer t.deinit();
    t.frame();
    const code = boxWith(&t, "frmAssignPrescription").?;
    const right = boxWith(&t, "Always compared").?;
    // The code word as it is drawn: in its spans' fonts.
    var word: f32 = 0;
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (std.mem.indexOf(u8, tx.str, "(frmAssign")) |at| {
            const end = std.mem.indexOfScalarPos(u8, tx.str, at, ')').? + 1;
            word = @import("../text.zig").rich.layout(&t.text, tx.str[at..end], tx.style, tx.spans, at).width;
        },
        else => {},
    };
    try testing.expect(word > 0);
    // Its column holds it, and the next column starts past it.
    try testing.expect(code.w >= word - 0.5);
    try testing.expect(code.x + word <= right.x + 0.5);
}

// The app's zoom (a text size setting) changes every text's width: a
// table measured before lays out as one measured after, its words in
// their columns.
test "a table zoomed after it showed lays out as one shown zoomed" {
    // On one line each at first; zoomed, wider than the page.
    const src = "| | Desktop | Web before |\n|---|---|---|\n| Store tab | The **filtered** store: drugs blocked | **Unfiltered**, may warn |\n";
    var p = page(src);
    defer p.state.deinit();
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 560, .height = 500 });
    defer t.deinit();
    t.frame();
    t.ctx.setZoom(1.5);
    t.frame();
    t.frame();
    // Zoomed before the table first showed.
    var q = page("");
    defer q.state.deinit();
    var w: ui.Tester = undefined;
    try w.init(testing.allocator, .init(&q, Page.view), .{ .width = 560, .height = 500 });
    defer w.deinit();
    w.ctx.setZoom(1.5);
    w.frame();
    q.src = src;
    w.frame();
    w.frame();
    try testing.expect(boxWith(&w, "drugs blocked").?.h > 1.5 * boxWith(&w, "Store tab").?.h);
    for ([_][]const u8{ "Web before", "drugs blocked", "may warn" }) |needle| {
        const a = boxWith(&t, needle).?;
        const b = boxWith(&w, needle).?;
        if (@abs(a.x - b.x) > 0.5 or @abs(a.w - b.w) > 0.5) {
            std.debug.print("{s}: zoomed later {any}, zoomed first {any}\n", .{ needle, a, b });
            return error.TestUnexpectedResult;
        }
    }
}

/// Every text of the page as it is drawn stays in the box around it: a
/// cell's words do not run over the next column, nor under the next row.
fn expectTextsHeld(t: *ui.Tester, what: []const u8, width: f32) !void {
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| {
            if (n.parent == std.math.maxInt(u32)) continue;
            const box = t.ctx.nodes.items[n.parent].rect;
            var w: f32 = 0;
            var h: f32 = 0;
            if (tx.style.wrap) {
                for (t.text.wrapAttributed(tx.str, tx.style, tx.spans, n.rect.w)) |l|
                    w = @max(w, @import("../text.zig").rich.layout(&t.text, tx.str[l.start..l.end], tx.style, tx.spans, l.start).width);
                h = n.rect.h;
            } else w = @import("../text.zig").rich.layout(&t.text, tx.str, tx.style, tx.spans, 0).width;
            if (n.rect.x + w > box.x + box.w + 1 or n.rect.y + h > box.y + box.h + 1) {
                std.debug.print("{s} at {d}: \"{s}\" is {d:.1} wide, its box {d:.1} (wraps: {})\n", .{ what, width, tx.str[0..@min(tx.str.len, 50)], w, box.w, tx.style.wrap });
                return error.TextOverflows;
            }
        },
        else => {},
    };
}

// The widest text a column takes (`max_column_width`) is where it starts
// to wrap: with room for every column at that width the text used to stay
// on one line, over the next column.
test "a table's text stays in its column, whatever its length and the page's width" {
    const tables = [_][2][]const u8{
        .{ "long cells", "| Before | After |\n|---|---|\n| The stock was compared with the pharmacy chosen on the prescription form | The stock is compared with the issuing store, which may be another one |\n| a | b |\n" },
        .{ "three", "| # | What changed in this release and why it did | Note |\n|---|---|---|\n| 1 | A message sent while the agent is still running goes into the queue and is sent after it | ok |\n" },
        .{ "vietnamese", "| Mục | Lợi ích | Công sức |\n|---|---|---|\n| **1. Phân loại phiên Later / Settled** | Phiên xong thì đẩy xuống cuối, phiên chưa cần thì ẩn đến giờ hẹn rồi tự hiện lại. Sidebar gọn khi có nhiều phiên | Vừa |\n| **4. Chọn cho tin vào hàng đợi hay chen vào lượt** | Hiện đã có Enter và Ctrl+Enter | Nhỏ |\n" },
        .{ "code", "| File | Role |\n|---|---|\n| `src/views/settings/running_agents_page_with_a_long_name.zig` and `other.zig` | **Draws** the page, `poll` measures the processes every two seconds |\n" },
        .{ "a long word", "| Link | State |\n|---|---|\n| https://example.com/a/very/long/path/that/never/breaks/because/it/has/no/space/in/it/at/all.html | done |\n" },
        .{ "a long code word", "| Name | State |\n|---|---|\n| `aVeryLongIdentifierThatGoesOnAndOnWithoutAnySpaceInItAtAllUntilItEnds` | done |\n" },
        .{ "right aligned", "| A | B |\n|---:|:---:|\n| Compared with the stock of the pharmacy chosen on the prescription form | Always compared with the issuing store, so it may warn of a shortage |\n" },
        .{ "breaks", "| A | B |\n|---|---|\n| one<br>two and the rest of a line that is long enough to need more room | x |\n" },
    };
    var failed = false;
    for (tables) |tb| for ([_]f32{ 1200, 900, 760, 700, 620, 480, 320 }) |width| for ([_]f32{ 1, 1.25 }) |zoom| {
        var p = page(tb[1]);
        defer p.state.deinit();
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&p, Page.view), .{ .width = width, .height = 700 });
        defer t.deinit();
        t.ctx.setZoom(zoom);
        for (0..3) |_| t.frame();
        expectTextsHeld(&t, tb[0], width) catch {
            failed = true;
        };
    };
    try testing.expect(!failed);
}
