# Markdown

`ui.markdown` shows Markdown in the window's fonts and colors: CommonMark
with GitHub's tables, task lists, strikethrough, autolinks and alerts, and
math.

- Its text is selectable, and links report their clicks.
- Code blocks are highlighted, in the monospaced font, with a Copy button.
- It is made for replies streaming in from a model. A token appended at
  the end of a long reply costs what it costs at its start.

<!-- demo: markdown height=520 -->

![Rendered Markdown with lists, a quote, a table and highlighted Zig code.](../images/ui/markdown.png)

*Rendered Markdown with lists, a quote, a table and highlighted Zig code.*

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

`zig build run-markdown-chat` shows replies streaming in
(`examples/markdown-chat`). Headless:
`zig-out/bin/markdown-chat --myzig-snapshot=chat.png --myzig-script="wait:3"`.

## Keeping a state

Give `ui.markdown` a `ui.Markdown` kept in the app's state, one per
document shown, and the source on every frame. Make it with
`ui.Markdown.init(gpa)` and free it with `deinit()`.

The state keeps the parsed document and what was made of its blocks:
their boxes and ids, their inlines, rendered text and highlighted lines.

- When the source grows, only the text appended is parsed, with the part
  of the block still open before it that may change:

  | open at the end | parsed again |
  |---|---|
  | a table | its last row |
  | a fenced code block | its last line |
  | a list | its last item |
  | any other block | the whole block |

- The blocks before it are left as they were, so the view keeps what it
  made of them.
- Any other change of the source, such as an edit in the middle, parses
  it all again. So does a change of `extensions`.

The view keeps the boxes of blocks that will not change again:

- Top-level blocks go in chunks of 32. A chunk of closed blocks is kept
  by [`ui.memo`](memo.md), and its code does not run.
- A table's closed rows are kept the same way, 32 rows at a time.
- A table cell's width is measured once.
- Links, hover, selection and Copy work in kept chunks as elsewhere.

## Streaming key

```zig
const res = ui.markdown(c, m.text, .{ .state = &m.md, .streaming = !m.done, .stream = m.id });
```

Each frame, `ui.markdown` compares the source with the last frame's, to
tell text appended from text edited. That reads the whole reply every
frame.

- With `stream`, a key of the text, it compares only the first and last
  32 bytes of the last source. The text is trusted to have only grown.
- Change the key whenever the text is replaced or edited. A message's id
  and its edit count make a good key.
- A shorter text, or one whose ends differ, is compared whole anyway.

## Cost

hillclimb's `md-stream` streams a 47 KB reply in 4,739 tokens of 4 to 16
bytes: prose, a list of 60 items, code, and a table of 500 rows. Totals
in milliseconds on Linux, an Intel Xeon at 2.10 GHz, ReleaseFast:

| | before | now | |
|---|---:|---:|---:|
| parsing, the document alone | 121.5 | 3.4 | 36× less |
| bytes parsed per token | 4,040 | 111 | 36× fewer |
| building the view | 2,988 | 349 | 8.6× less |
| frames, with layout and paint | 4,923 | 2,092 | 2.4× less |

```sh
cd hillclimb && zig build md-stream    # --plain: without a stream key
```

Without a state (`.state = null`), the source is parsed whole on every
frame. That is fine for a short, fixed text.

## Streaming

While `streaming` is set, the end of the text shows what its half-written
syntax will most likely become:

- `**bol` shows bold.
- An open code fence shows as code.
- A link being written shows as its text.
- Lines that could still turn into something else wait for what follows
  them, as a `---` that may be a heading's underline.

Set `streaming` to false once the reply is done, and the end is read
exactly.

## Options

`ui.MarkdownOptions`:

| field | default | meaning |
|---|---|---|
| `state` | null | the `ui.Markdown` kept across frames |
| `streaming` | false | the text is still being written |
| `stream` | null | a key of the text while it only grows ([above](#streaming-key)) |
| `extensions` | all on | `ui.MarkdownExtensions` (below) |
| `size` | 14 | the size of body text; headings, code and spacing scale with it |
| `leading` | 1.45 | line height, in sizes |
| `selectable` | true | text can be selected and copied |
| `copy_markdown` | false | Copy takes a selection as the Markdown it was written in ([below](#copying-as-markdown)) |
| `wrap_code` | true | code blocks wrap long lines rather than clipping them |
| `syntax` | true | color code blocks in the languages the highlighter knows |
| `highlighter` | null | a `ui.MarkdownHighlighter` of your own |
| `max_column_width` | 320 | a table's columns are at most this wide; their text wraps |
| `max_table_cells` | 4096 | a table shows about this many cells; a last row counts the rest |
| `find` | "" | text to find, its case ignored: matches marked ([below](#finding)) |
| `find_current` | 0 | the current match, from 0; past the last it wraps |
| `virtualize` | true | with a `state`, settled blocks well out of the window are not built ([below](#what-is-shown)) |
| `key` | null | the key of the view's box |
| `images` | null | a `ui.MarkdownImageReader` that shows images ([below](#what-is-shown)) |

`ui.MarkdownExtensions` has `tables`, `task_lists`, `strikethrough`,
`autolinks`, `tagfilter`, `alerts` and `math`, all on by default
(`.gfm`). `.commonmark` turns them all off, for strict CommonMark.

`any_number_interrupts`, off by default, lets an ordered list at any
number interrupt a paragraph. Models write steps that way: `Then:` and
`2. Run it` on the next line. CommonMark lets only `1.` do it. `tagfilter` is GitHub's: as
HTML, the document escapes the raw tags a browser reads to their end
(`<script>`, `<style>`, `<textarea>`, `<iframe>`, ...).

## Copying as Markdown

Each text the view draws knows where it came from in the source. With
`copy_markdown`, Copy (⌘C) puts the Markdown between the selection's
ends on the clipboard instead of the text shown, as a chat app's reply
pasted into an editor wants:

- Inside a paragraph an end maps through the inline it falls in: text
  byte for byte, code spans and math inside their markers, escapes and
  entities as written (`\*`, `&amp;`).
- Emphasis, a link, an image, a code span or math wholly selected brings
  its markers: `**bold**`, `[docs](https://…)`. Part of one is its text.
- An end at the start of a block takes its line from the start: a
  heading's `#`, an item's `-` or `1.`, a quote's `>`. One at its end
  takes the rest of the block, a fenced block's closing fence too.
- A list's bullet or number as an end is the item's line.

`ui.selectionSource(c)` gives the same, with or without the option, for a
"Copy as Markdown" command; null when an end is outside the view (or out
of view in a long, [virtualized](#what-is-shown) document) — Copy then
takes the text shown.

```zig
// ⇧⌘C: Copy as Markdown, whatever `copy_markdown` says.
if (c.shortcut(.{ .key = 'c', .cmd = true, .shift = true })) if (ui.selectionSource(c)) |s| c.clipboard.write(c.clipboard.ctx, s);
```

## What it returns

A `ui.MarkdownResult`:

- `link`: the destination of a link clicked this frame.
- `hovered_link`: the link under the pointer, as a status bar shows it.
- `copied`: the code a code block's Copy button put on the clipboard (for a
  toast saying so), or a cut-short table's Markdown.
- `matches`: how many times `find` matches in the whole document.
- `found`: with a state, where the box holding the current match was last
  frame, in window coordinates, for the app to scroll it into view.

Links are not opened for you. Open them with `myzig.shell.openUrl`, or
route them within the app.

### Finding

The app keeps the find bar (a `ui.textField`, its count from `matches`)
and gives the view `find` and `find_current`; Enter and Shift+Enter step
`find_current`. Paragraphs, headings and table cells are searched in the
text they show, code and HTML blocks in their lines. Every match is
marked, the current one brighter. Matches are counted over the whole
document, in chunks out of the window too, and the chunk holding the
current one is built wherever it is, so `found` has its place once it
was laid out: scroll by `found.y` less the viewport's top.

## Code blocks

The fence's info string (` ```zig `) chooses the language. The built-in
highlighter colors keywords, strings, numbers, comments, functions and
types of:

- Zig, JavaScript and TypeScript, Go, Python, JSON and shell;
- C-like languages: C, C++, C#, Java, Kotlin, Swift, Rust;
- scripting languages: Ruby, PHP, Lua, Perl, R, Julia, PowerShell, SQL;
- functional ones: Haskell, Elm, OCaml, F#, Elixir, Erlang, Lisps, Nix;
- config formats: YAML, TOML, HCL, CMake, INI;
- and more.

Some languages color other things:

- Markup (HTML, XML, SVG, Vue, Svelte): tags, attributes and their
  values. The code of `<script>` is colored as JavaScript, the rules of
  `<style>` as CSS.
- Markdown: its headings, quotes, lists, emphasis, code and links.
- A diff: its added, removed and hunk lines.

Within code it colors the finer parts too:

- escapes in strings (`\n`, `\u{1F600}`), and interpolations: the marks
  of JavaScript's `${…}`, shell's and Kotlin's `$x`, Ruby's `#{…}` and
  Python's f-strings, with the code between colored in its language;
- decorators and annotations (`@app.route`, `@Override`), directives
  (`#include`, Rust's `#[derive(…)]`), members after a dot;
- numbers with hex, binary, separators, exponents and suffixes
  (`0xFF_u8`, `1.5e-3`), but not `0..10`;
- Rust's lifetimes (`'a`), raw strings (`r#"…"#`) and macros (`println!`).

A fence named for a language the highlighter has no lexer for (`mojo`,
`odin`, `prisma`) gets the fallback's colors, after the fallback lexer of
Pierre's Highlights: `//`, `#` and `--` comments where only a comment can
start, block comments, every kind of string, numbers, the keywords most
languages share, calls and types. A fence with no name, or named for text
that isn't code (`text`, `log`, `csv`, `output`), shows plain.

A theme sets the finer colors in `ui.SyntaxColors` (`escape`,
`attribute`, `property`); one that leaves them null falls back to
`string`, `type` and `key`, as an editor's theme falls back from
`string.escape` to `string`.

It works a line at a time, from the state the line before left (inside a
block comment, a multiline string). So a block streaming in highlights
only its new lines. A line longer than 4096 bytes, such as minified code,
shows plain.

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

A highlighter of your own is a function that appends `ui.Span`s for a
line in a language. Spans are offsets into the line, with a `color`,
`weight`, `italic`, ... It returns false for a language it doesn't know,
which falls back to plain text. `Highlighter.ctx` is passed back to the
function, for a highlighter with state of its own.

## What is shown

- Headings (ATX and setext), paragraphs, hard and soft breaks.
- Emphasis, strong emphasis, strikethrough, code spans.
- Links and images by destination or reference, and autolinks. With
  `autolinks`, also GitHub's `www.` and bare URLs.
- Block quotes, ordered and bullet lists, nested, tight and loose, and task
  lists with their checkboxes.
- Fenced and indented code blocks.
- Tables, with their columns' alignment, laid out as a browser does:
  too wide for the page, the widest columns wrap first, down to their
  longest words. Wider than that, a table scrolls sideways with Shift
  and the wheel, or its bar. The wheel alone scrolls the page.
- A table past `max_table_cells` shows its first rows, then `… N more
  rows` and a Copy button. Copy puts the whole table's Markdown on the
  clipboard.
- Thematic breaks. HTML blocks and inline HTML are shown as their text,
  so nothing hides in them.
- Task items `[ ]`, `[x]`, and `[~]` for one under way, as models write
  to-do lists (a box with a bar; as HTML, `aria-checked="mixed"`).
- GitHub's alerts: a quote whose first line is `[!NOTE]`, `[!TIP]`,
  `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` alone shows that title
  and GitHub's color.
- Math, by OpenCode's rules, so prices and shell variables stay text
  (`$0.60 to $12.50`, `$HOME/$USER`): `$…$`, `$$…$$`, `\(…\)` and
  `\[…\]` in a line, and an equation between `$$` (or `\[` and `\]`)
  alone on their lines, whose lines are not Markdown. With no TeX
  typesetter, math shows as its Unicode likeness: `x^2 \geq 0` as
  `x² ≥ 0`, `\frac{a}{b}` as `a/b`, `\mathbb{R}` as `ℝ`. As HTML it is
  comrak's `<span data-math-style="…">` with its TeX, and an equation a
  `language-math` code block, for a script to set.
- All 2,125 named character references HTML knows.
- A long document (more than 96 top-level blocks, with a `state`) builds
  only the settled blocks near the window: the window, and a window's
  height above and below. Each group of 32 blocks further away is a box
  as tall as it last showed at this width, or as reckoned from its text.
  A selection or a screen reader builds every block. At 4,000 paragraphs
  the first frame and a change of width take a tenth of the time.

**Images** show their description (their alternative text), in italics.
When the options' `images` (a `ui.MarkdownImageReader`) reads them:

- each shows under its paragraph, as a `ui.MarkdownImage`: bytes under a
  key, or an SVG;
- a paragraph of images alone leaves its descriptions out;
- the app resolves destinations itself, local files only, say.

The parser passes the examples of the CommonMark 0.31.2 specification and
GitHub's extensions. Each is parsed whole, appended a byte at a time and
in chunks (`src/ui/markdown/tests_spec_*.zig`).

<details>
<summary>Emphasis in Chinese, Japanese and Korean</summary>

These languages put no space around emphasis, so one rule is relaxed.
Next to a CJK character, full-width punctuation or a curly quote, `*` and
`~~` open and close even where punctuation would stop them in CommonMark.
So `**结论。**后文` is bold.

`_` and a single `~` keep CommonMark's rule. No example of the spec has
CJK text there, so all of them still pass.

</details>

## The document

`ui.MarkdownDocument` is the parsed document, for apps that want the
structure rather than the view. Free it with `deinit()`.

- `MarkdownDocument.parse(gpa, source, extensions)` parses a text whole.
- A document made with `init(gpa, extensions)` takes text with
  `set(source)` and `append(more)`.
- `setStream(source, key)` is `set` trusting a key, as the view's
  `stream` option does.

Blocks are a flat array in document order, each followed by its children:

| Method | |
|---|---|
| `len()` | the number of blocks |
| `block(i)` | its `kind`, `level`, `parent`, `start` and `end` in the source, ... |
| `children(i)` | to iterate |
| `language(i)` | of a code block |
| `alignments(table)` | of a table's columns |
| `inlines(i)` | parsed the first time they are asked for |

## Testing

Markdown is text and boxes, so the Tester finds it as it finds any text:

```zig
// Chat's view calls ui.markdown and keeps a clicked link in s.clicked.
var s: Chat = .{ .md = .init(gpa) };
defer s.md.deinit();
var t: ui.Tester = undefined;
try t.init(gpa, .init(&s, Chat.view), .{});
defer t.deinit();
try std.testing.expect(t.hasText("LRU cache"));
try t.clickText("the docs"); // a link
try std.testing.expectEqualStrings("https://ziglang.org", s.clicked.?);
```

See [Testing](testing.md), and [Rich text](rich-text.md) for an editor that
reads and writes Markdown.
