<a id="markdown"></a>

# Markdown

`ui.markdown` hiển thị Markdown bằng font và màu của cửa sổ: CommonMark cùng bảng, task list, gạch ngang, autolink và alert của GitHub, và công thức toán.

- Chữ chọn được, và link báo về khi được bấm.
- Code block được tô màu cú pháp, dùng font monospace, có nút Copy.
- Nó được làm cho các câu trả lời stream về từ model. Một token thêm vào cuối một câu trả lời dài tốn đúng bằng khi thêm ở đầu.

<!-- demo: markdown height=520 -->

![Markdown đã render với danh sách, trích dẫn, bảng và code Zig được tô màu.](../../images/ui/markdown.png)

*Markdown đã render với danh sách, trích dẫn, bảng và code Zig được tô màu.*

```zig
const Message = struct {
    text: []const u8,
    md: ui.Markdown,
    done: bool,
};

fn bubble(m: *Message, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .max_width = 700 });
    defer ui.end(c);
    const res = ui.markdown(c, m.text, .{ .state = &m.md, .streaming = !m.done });
    if (res.link) |url| _ = myzig.shell.openUrl(url);
}
```

`zig build run-markdown-chat` cho xem các câu trả lời đang stream về (`examples/markdown-chat`). Chạy headless: `zig-out/bin/markdown-chat --myzig-snapshot=chat.png --myzig-script="wait:3"`.

<a id="keeping-a-state"></a>

## Giữ một state

Truyền cho `ui.markdown` một `ui.Markdown` giữ trong state của app, mỗi tài liệu hiển thị một cái, cùng với văn bản nguồn ở mọi frame. Tạo bằng `ui.Markdown.init(gpa)` và giải phóng bằng `deinit()`.

State giữ tài liệu đã parse và những gì đã dựng từ các block: box và id của chúng, các inline, chữ đã render và các dòng đã tô màu.

- Khi văn bản nguồn dài thêm, chỉ phần thêm vào được parse, cùng phần còn có thể đổi của block còn mở ngay trước nó:

  | Còn mở ở cuối | Được parse lại |
  |---|---|
  | một bảng | hàng cuối của nó |
  | một code block dạng fence | dòng cuối của nó |
  | một danh sách | mục cuối của nó |
  | block khác | cả block |

- Các block phía trước giữ nguyên, nên view giữ lại những gì đã dựng từ chúng.
- Mọi thay đổi khác của văn bản nguồn, như sửa ở giữa, sẽ parse lại toàn bộ. Đổi `extensions` cũng vậy.

View giữ box của các block sẽ không đổi nữa:

- Các block cấp ngoài cùng được gom thành từng nhóm 32 block. Một nhóm toàn block đã đóng được [`ui.memo`](memo.md) giữ lại, và code của nó không chạy.
- Các hàng đã đóng của bảng được giữ theo cách đó, mỗi lần 32 hàng.
- Độ rộng của một ô trong bảng chỉ được đo một lần.
- Link, hover, chọn chữ và Copy trong các nhóm được giữ vẫn hoạt động như ở chỗ khác.

<a id="streaming-key"></a>

## Key khi stream

```zig
const res = ui.markdown(c, m.text, .{ .state = &m.md, .streaming = !m.done, .stream = m.id });
```

Mỗi frame, `ui.markdown` so văn bản nguồn với của frame trước, để phân biệt chữ được thêm vào với chữ bị sửa. Việc đó đọc lại cả câu trả lời ở mọi frame.

- Có `stream`, một key của văn bản, nó chỉ so 32 byte đầu và 32 byte cuối của văn bản nguồn trước. Văn bản được tin là chỉ dài thêm.
- Đổi key mỗi khi văn bản bị thay hoặc bị sửa. Id của tin nhắn cùng số lần nó được sửa là một key tốt.
- Văn bản ngắn hơn, hoặc có hai đầu khác đi, vẫn được so toàn bộ.

<a id="cost"></a>

## Chi phí

`md-stream` của hillclimb stream một câu trả lời 47 KB thành 4.739 token, mỗi token 4 tới 16 byte: văn xuôi, một danh sách 60 mục, code, và một bảng 500 hàng. Tổng thời gian tính bằng mili giây trên Linux, Intel Xeon 2,10 GHz, ReleaseFast:

| | Trước | Bây giờ | |
|---|---:|---:|---:|
| parse, riêng tài liệu | 121,5 | 3,4 | ít hơn 36 lần |
| byte được parse mỗi token | 4.040 | 111 | ít hơn 36 lần |
| dựng view | 2.988 | 349 | ít hơn 8,6 lần |
| các frame, cả layout và vẽ | 4.923 | 2.092 | ít hơn 2,4 lần |

```sh
cd hillclimb && zig build md-stream    # --plain: without a stream key
```

Không có state (`.state = null`) thì văn bản nguồn được parse toàn bộ ở mọi frame. Như vậy vẫn ổn với một đoạn chữ ngắn, cố định.

<a id="streaming"></a>

## Streaming

Khi bật `streaming`, phần cuối văn bản hiển thị thứ mà cú pháp viết dở nhiều khả năng sẽ thành:

- `**bol` hiện in đậm.
- Một code fence đang mở hiện như code.
- Một link đang viết hiện bằng chữ của nó.
- Những dòng còn có thể thành thứ khác thì chờ phần tiếp theo, như một dòng `---` có thể là gạch chân của heading.

Đặt `streaming` về false khi câu trả lời xong, và phần cuối được đọc chính xác.

<a id="options"></a>

## Tùy chọn

`ui.MarkdownOptions`:

| Trường | Mặc định | Ý nghĩa |
|---|---|---|
| `state` | null | `ui.Markdown` giữ qua các frame |
| `streaming` | false | văn bản vẫn đang được viết |
| `stream` | null | key của văn bản khi nó chỉ dài thêm ([bên trên](#streaming-key)) |
| `extensions` | bật hết | `ui.MarkdownExtensions` (bên dưới) |
| `size` | 14 | cỡ chữ thân bài; heading, code và khoảng cách co giãn theo nó |
| `leading` | 1.45 | chiều cao dòng, tính theo cỡ chữ |
| `selectable` | true | chữ chọn và copy được |
| `copy_markdown` | false | Copy lấy vùng chọn dưới dạng Markdown gốc ([bên dưới](#copying-as-markdown)) |
| `wrap_code` | true | code block xuống dòng với dòng dài thay vì cắt bớt |
| `syntax` | true | tô màu code block với các ngôn ngữ mà bộ tô màu biết |
| `highlighter` | null | một `ui.MarkdownHighlighter` của riêng bạn |
| `max_column_width` | 320 | cột của bảng rộng tối đa chừng này; chữ trong đó xuống dòng |
| `max_table_cells` | 4096 | bảng hiện khoảng chừng này ô; một hàng cuối đếm phần còn lại |
| `find` | "" | chữ cần tìm, không phân biệt hoa thường: các chỗ khớp được tô ([bên dưới](#finding)) |
| `find_current` | 0 | chỗ khớp hiện tại, đếm từ 0; quá chỗ cuối thì quay vòng |
| `virtualize` | true | khi có `state`, các block đã ổn định nằm xa cửa sổ thì không dựng ([bên dưới](#what-is-shown)) |
| `key` | null | key của box chứa view |
| `images` | null | một `ui.MarkdownImageReader` để hiện ảnh ([bên dưới](#what-is-shown)) |

`ui.MarkdownExtensions` có `tables`, `task_lists`, `strikethrough`, `autolinks`, `tagfilter`, `alerts` và `math`, mặc định bật hết (`.gfm`). `.commonmark` tắt hết, cho CommonMark chuẩn. `tagfilter` là của GitHub: khi xuất ra HTML, tài liệu escape các thẻ thô mà trình duyệt đọc tới tận thẻ đóng (`<script>`, `<style>`, `<textarea>`, `<iframe>`, ...).

`any_number_interrupts`, mặc định tắt, cho một danh sách có số bắt đầu từ số bất kỳ ngắt một đoạn văn. Model hay viết các bước như vậy: `Then:` rồi `2. Run it` ở dòng kế. CommonMark chỉ cho `1.` làm vậy.

<a id="what-it-returns"></a>

<a id="copying-as-markdown"></a>

## Copy dưới dạng Markdown

Mỗi đoạn chữ view vẽ ra đều biết nó đến từ đâu trong source. Với `copy_markdown`, Copy (⌘C) đưa vào clipboard phần Markdown nằm giữa hai đầu vùng chọn thay cho chữ đang hiện, như khi dán câu trả lời của một app chat vào editor:

- Trong một đoạn văn, mỗi đầu được ánh xạ qua inline chứa nó: chữ thường khớp từng byte, code span và math tính bên trong dấu của chúng, escape và entity giữ như khi viết (`\*`, `&amp;`).
- Emphasis, link, ảnh, code span hay math được chọn trọn vẹn thì kèm dấu của nó: `**bold**`, `[docs](https://…)`. Chọn một phần thì chỉ lấy chữ.
- Một đầu nằm ở đầu block thì lấy cả dòng từ đầu: dấu `#` của heading, `-` hay `1.` của item, `>` của trích dẫn. Một đầu ở cuối block thì lấy phần còn lại của block, kể cả fence đóng của code block.
- Bullet hay số thứ tự của danh sách làm một đầu thì là dòng của item đó.

`ui.selectionSource(c)` trả về cùng kết quả, có hay không có tùy chọn, cho một lệnh "Copy as Markdown"; trả về null khi một đầu nằm ngoài view (hoặc ngoài cửa sổ trong một tài liệu dài được [ảo hoá](#what-is-shown)) — khi đó Copy lấy chữ đang hiện.

```zig
// ⇧⌘C: Copy dưới dạng Markdown, bất kể `copy_markdown`.
if (c.shortcut(.{ .key = 'c', .cmd = true, .shift = true })) if (ui.selectionSource(c)) |s| c.clipboard.write(c.clipboard.ctx, s);
```

## Giá trị trả về

Một `ui.MarkdownResult`:

- `link`: đích của link được bấm trong frame này.
- `hovered_link`: link dưới con trỏ, như thanh trạng thái hiển thị.
- `copied`: đoạn code mà nút Copy của code block vừa đưa vào clipboard (để hiện một toast báo việc đó), hoặc Markdown của một bảng bị cắt bớt.

- `matches`: số chỗ `find` khớp trong cả tài liệu.
- `found`: khi có state, vị trí ở frame trước của box chứa chỗ khớp hiện tại, theo tọa độ cửa sổ, để app scroll tới.

Link không được tự mở. Mở bằng `myzig.shell.openUrl`, hoặc điều hướng trong app.

<a id="finding"></a>
### Tìm trong trang

App giữ thanh tìm kiếm (một `ui.textField`, số đếm lấy từ `matches`) và đưa cho view `find` cùng `find_current`; Enter và Shift+Enter tăng giảm `find_current`. Đoạn văn, heading và ô bảng được tìm trên chữ đang hiển thị, code block và HTML block trên từng dòng của chúng. Mọi chỗ khớp đều được tô, chỗ hiện tại sáng hơn. Số chỗ khớp tính trên cả tài liệu, kể cả các chunk ngoài cửa sổ, và chunk chứa chỗ hiện tại luôn được dựng dù nó ở đâu, nên `found` có vị trí ngay khi nó đã được dàn trang một lần: scroll một khoảng bằng `found.y` trừ cạnh trên của viewport.

<a id="code-blocks"></a>

## Code block

Info string của fence (` ```zig `) chọn ngôn ngữ. Bộ tô màu có sẵn tô từ khóa, chuỗi, số, comment, hàm và kiểu của:

- Zig, JavaScript và TypeScript, Go, Python, JSON và shell;
- các ngôn ngữ họ C: C, C++, C#, Java, Kotlin, Swift, Rust;
- các ngôn ngữ script: Ruby, PHP, Lua, Perl, R, Julia, PowerShell, SQL;
- các ngôn ngữ hàm: Haskell, Elm, OCaml, F#, Elixir, Erlang, các Lisp, Nix;
- các định dạng cấu hình: YAML, TOML, HCL, CMake, INI;
- và nhiều nữa.

Một số ngôn ngữ được tô những thứ khác:

- Markup (HTML, XML, SVG, Vue, Svelte): tag, thuộc tính và giá trị của chúng. Code trong `<script>` được tô như JavaScript, các rule trong `<style>` như CSS.
- Markdown: heading, trích dẫn, danh sách, nhấn mạnh, code và link.
- Diff: các dòng thêm, dòng xóa và dòng hunk.

Trong code nó tô cả những phần nhỏ hơn:

- escape trong chuỗi (`\n`, `\u{1F600}`), và nội suy: dấu mở/đóng của `${…}` trong JavaScript, `$x` của shell và Kotlin, `#{…}` của Ruby và f-string của Python, phần code ở giữa được tô theo ngôn ngữ của nó;
- decorator và annotation (`@app.route`, `@Override`), chỉ thị (`#include`, `#[derive(…)]` của Rust), thành viên sau dấu chấm;
- số hex, nhị phân, có dấu phân cách, số mũ và hậu tố (`0xFF_u8`, `1.5e-3`), nhưng không tô `0..10` thành một số;
- lifetime của Rust (`'a`), raw string (`r#"…"#`) và macro (`println!`).

Fence mang tên một ngôn ngữ chưa có lexer (`mojo`, `odin`, `prisma`) được tô bằng lexer dự phòng, theo lexer dự phòng của Pierre's Highlights: comment `//`, `#` và `--` ở những chỗ chỉ có thể là comment, block comment, mọi kiểu chuỗi, số, các từ khóa chung của đa số ngôn ngữ, lời gọi hàm và kiểu. Fence không có tên, hoặc mang tên của văn bản không phải code (`text`, `log`, `csv`, `output`), hiện không tô màu.

Theme đặt các màu chi tiết trong `ui.SyntaxColors` (`escape`, `attribute`, `property`); để null thì chúng lấy lại màu `string`, `type` và `key`, như theme của editor lấy `string` khi thiếu `string.escape`.

Nó tô từng dòng một, từ trạng thái mà dòng trước để lại (đang trong block comment, chuỗi nhiều dòng). Nhờ vậy một block đang stream về chỉ tô các dòng mới. Dòng dài hơn 4096 byte, như code đã minify, hiện không tô màu.

```zig
fn highlight(_: ?*anyopaque, gpa: std.mem.Allocator, language: []const u8, code: []const u8, dark: bool, out: *std.ArrayList(ui.Span)) bool {
    if (!std.mem.eql(u8, language, "ini")) return false;
    if (std.mem.indexOfScalar(u8, code, '=')) |eq| {
        out.append(gpa, .{ .start = 0, .end = @intCast(eq), .color = if (dark) .hex(0x9cdcfe) else .hex(0x0451a5) }) catch {};
    }
    return true;
}

_ = ui.markdown(c, src, .{ .state = &s.md, .highlighter = .{ .func = highlight } });
```

Bộ tô màu của riêng bạn là một hàm thêm các `ui.Span` cho một dòng thuộc một ngôn ngữ. Span là các offset trong dòng, kèm `color`, `weight`, `italic`, ... Hàm trả về false với ngôn ngữ nó không biết, khi đó dòng hiện như chữ thường. `Highlighter.ctx` được truyền lại cho hàm, dành cho bộ tô màu có state riêng.

<a id="what-is-shown"></a>

## Những gì được hiển thị

- Heading (ATX và setext), đoạn văn, ngắt dòng cứng và mềm.
- Nhấn mạnh, nhấn mạnh mạnh, gạch ngang, code span.
- Link và ảnh theo đích hoặc theo tham chiếu, và autolink. Với `autolinks`, có thêm `www.` và URL trần như GitHub.
- Trích dẫn, danh sách có thứ tự và gạch đầu dòng, lồng nhau, sát và thưa, và task list với checkbox.
- Code block dạng fence và dạng thụt lề.
- Bảng, với cách căn của các cột, dàn như trình duyệt: rộng hơn trang thì các cột rộng nhất xuống dòng trước, hẹp tới từ dài nhất của chúng. Vẫn rộng hơn nữa thì bảng scroll ngang bằng Shift và con lăn, hoặc bằng thanh scroll của nó. Chỉ dùng con lăn thì trang được scroll.
- Bảng vượt `max_table_cells` hiện các hàng đầu, rồi `… N more rows` và một nút Copy. Copy đưa Markdown của cả bảng vào clipboard.
- Đường kẻ ngang. HTML block và HTML inline hiện như chữ, nên không có gì bị giấu trong đó.
- Task `[ ]`, `[x]`, và `[~]` cho việc đang làm, như cách model viết to-do (một ô có vạch ngang; xuất HTML là `aria-checked="mixed"`).
- Alert của GitHub: trích dẫn có dòng đầu chỉ gồm `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` hoặc `[!CAUTION]` hiện tiêu đề đó với màu của GitHub.
- Công thức toán, theo luật của OpenCode để giá tiền và biến shell vẫn là chữ (`$0.60 to $12.50`, `$HOME/$USER`): `$…$`, `$$…$$`, `\(…\)` và `\[…\]` trong một dòng, và công thức nằm giữa hai dòng chỉ có `$$` (hoặc `\[` và `\]`), các dòng bên trong không bị hiểu là Markdown. Vì không có bộ dàn trang TeX, công thức hiện dưới dạng Unicode gần giống: `x^2 \geq 0` thành `x² ≥ 0`, `\frac{a}{b}` thành `a/b`, `\mathbb{R}` thành `ℝ`. Xuất HTML thì theo dạng `<span data-math-style="…">` của comrak, giữ nguyên TeX; công thức riêng dòng là code block `language-math`, để script dàn trang.
- Đủ 2.125 tên entity của HTML.
- Tài liệu dài (hơn 96 block cấp đầu, có `state`) chỉ dựng các block đã ổn định gần cửa sổ: cửa sổ, cộng một chiều cao cửa sổ phía trên và phía dưới. Mỗi nhóm 32 block xa hơn là một box cao bằng lần cuối nó hiện ở độ rộng này, hoặc bằng chiều cao ước từ chữ của nó. Khi đang chọn chữ hoặc có trình đọc màn hình, mọi block đều được dựng. Với 4.000 đoạn, frame đầu và lần đổi độ rộng chỉ mất một phần mười thời gian.

**Ảnh** hiện phần mô tả (chữ thay thế), in nghiêng. Khi `images` của tùy chọn (một `ui.MarkdownImageReader`) đọc được ảnh:

- mỗi ảnh hiện dưới đoạn văn của nó, dạng `ui.MarkdownImage`: dữ liệu byte theo một key, hoặc một SVG;
- một đoạn văn chỉ có ảnh thì bỏ phần mô tả;
- app tự phân giải đích của ảnh, chẳng hạn chỉ cho file cục bộ.

Bộ parse vượt qua các ví dụ của đặc tả CommonMark 0.31.2 và các phần mở rộng của GitHub. Mỗi ví dụ được parse nguyên khối, thêm vào từng byte một và theo từng đoạn (`src/ui/markdown/tests_spec_*.zig`).

<details>
<summary>Nhấn mạnh trong tiếng Trung, Nhật và Hàn</summary>

Các ngôn ngữ này không đặt khoảng trắng quanh phần nhấn mạnh, nên một quy tắc được nới lỏng. Cạnh một ký tự CJK, dấu câu toàn độ rộng hoặc dấu ngoặc kép cong, `*` và `~~` vẫn mở và đóng ở cả những chỗ mà CommonMark sẽ chặn vì dấu câu. Vì vậy `**结论。**后文` được in đậm.

`_` và một dấu `~` đơn giữ quy tắc của CommonMark. Không ví dụ nào của đặc tả có chữ CJK ở đó, nên tất cả vẫn qua.

</details>

<a id="the-document"></a>

## Tài liệu

`ui.MarkdownDocument` là tài liệu đã parse, dành cho app cần cấu trúc chứ không cần view. Giải phóng bằng `deinit()`.

- `MarkdownDocument.parse(gpa, source, extensions)` parse toàn bộ một văn bản.
- Tài liệu tạo bằng `init(gpa, extensions)` nhận văn bản qua `set(source)` và `append(more)`.
- `setStream(source, key)` là `set` có tin vào một key, như tùy chọn `stream` của view.

Các block là một mảng phẳng theo thứ tự trong tài liệu, mỗi block theo sau là các phần tử con của nó:

| Phương thức | |
|---|---|
| `len()` | số block |
| `block(i)` | `kind`, `level`, `parent`, `start` và `end` trong văn bản nguồn, ... |
| `children(i)` | để duyệt |
| `language(i)` | của một code block |
| `alignments(table)` | của các cột trong bảng |
| `inlines(i)` | được parse ở lần đầu được hỏi tới |

<a id="testing"></a>

## Test

Markdown là chữ và box, nên `ui.Tester` tìm thấy nó như mọi chữ khác:

```zig
// View của Chat gọi ui.markdown và giữ link được bấm trong s.clicked.
var s: Chat = .{ .md = .init(gpa) };
defer s.md.deinit();
var t: ui.Tester = undefined;
try t.init(gpa, .init(&s, Chat.view), .{});
defer t.deinit();
try std.testing.expect(t.hasText("LRU cache"));
try t.clickText("the docs"); // một link
try std.testing.expectEqualStrings("https://ziglang.org", s.clicked.?);
```

Xem [Testing](testing.md), và [Rich text](rich-text.md) cho một trình soạn thảo đọc và ghi Markdown.
