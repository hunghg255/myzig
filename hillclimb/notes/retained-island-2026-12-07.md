# A retained island: 3,000 rows made once (2026-12-07)

RFC phase 3 (`rfc/retained-ui.md`): `ui.retained` keeps a box's children
across frames; signals change them through bindings (`src/ui/retained.zig`).
`kept_hover` and `kept_page` (`src/rows_kept.zig`) are rows_hover and
rows_page with the 3,000 rows in an island: a `Signal(bool)` a row for the
pointer (as mygo 1.0's selector), the page as the island box's offset.

The pixels are the same as the immediate scenes', frame for frame
(`--hash`, 300 frames).

## Instructions (callgrind, `Tester.frame` only)

Per frame, the difference of 40 and 10 frames over 30, x86_64_v2,
ReleaseFast, Linux, CPU renderer:

| scene | immediate (rows_*) | island (kept_*) | |
|---|---:|---:|---:|
| hover | 34.0 M | 3.63 M | 9.4× |
| page | 34.1 M | 3.75 M | 9.1× |

## Time (median frame CPU, 300 frames, best of 3)

| scene | build | layout | paint | frame |
|---|---:|---:|---:|---:|
| rows_hover | 1.27 | 2.72 | 0.58 | 4.55 |
| kept_hover | 0.13 | 0.33 | 0.56 | 1.00 |
| rows_page | 1.68 | 3.70 | 0.75 | 6.15 |
| kept_page | 0.17 | 0.46 | 1.08 | 1.72 |

Timings vary by ±40% between runs on this machine; the instructions do not.

## What remains

Per box, all 33,000: paint's inks (`inks`, `gather`), arranging the 3,000
rows (out of view, culled), and `Context.rects`. Phase 4 keeps them.

## Found on the way

- `arrange` set `culled` and never cleared it: built each frame, a node
  started clear. Kept nodes need it cleared (test: rows out of view laid
  out once they come into it).
- Paint's inks summed children into parents last first, which misses
  children kept before their parent; and `keep`ing such boxes painted all
  3,000 rows. The island's range is summed first now.
- Text lines (`layout_keep.zig`) are kept by use; an island's are not
  measured each frame, so a frame used ~175 lines and the cache swept the
  rest. `Keep.held` adds the island's boxes to the budget.

## Phase 4: stale bits, kept places, lazy inks

- A `.layout` binding marks its box and the boxes it is in (`Node.stale`,
  stopping at one already marked); measuring keeps every other kept box
  at the width it was measured at.
- The island's box arranged in the same place and view, with nothing
  resized: its boxes keep their places (`retained.keptPlaces`).
- Painting finds a box's ink when it first asks for it (`paint_ink.zig`):
  the boxes of rows out of view are never asked about. Immediate views
  gain too.

Instructions a frame (`Tester.frame`, 70 frames less 10, over 60):

| scene | phase 3 | phase 4 |
|---|---:|---:|
| rows_hover | 34.0 M | 32.9 M |
| kept_hover | 3.51 M | 1.64 M |
| rows_page | 34.1 M | 33.0 M |
| kept_page | 3.64 M | 2.35 M |

Every scene's pixels are those of phase 3's build, with and without
`--whole` (60 frames). Left: `Inks.of` over the 3,000 rows (0.4 M),
`Context.rects` (0.3 M), and, when the page moves, arranging (0.6 M).

## Phase 5: keyed lists

`kept_filter`, `kept_sort` and `kept_search` put rows.zig's rows in an
`Island.each` keyed by id, its items read from three signals the view
sets. Their pixels are rows_filter's, rows_sort's and rows_search's,
with and without `--whole` (60 frames); every other scene's are
unchanged.

Instructions a frame (`Tester.frame`, 70 frames less 10, over 60):

| scene | immediate | keyed list |
|---|---:|---:|
| filter | 24.5 M | 16.7 M |
| sort | 40.0 M | 2.75 M |
| search | 19.9 M | 19.0 M |
| kept_hover | | 1.65 M (1.64) |
| kept_page | | 2.37 M (2.35) |

- A sort moves rows: nothing is made, and the island's size is kept.
- A filter makes or lets go of 2,000 rows every other frame; a search
  makes about 3,000 again every fourth. Making is what the immediate
  view does each frame (measure 3.1 M, `Context.add` 1.0 M).
- Letting a row go wrote a whole `Node` (456 bytes) per box: 17.7 M.
  Writing only what scans of every box read: 16.7 M.
- The view sets the signals while it builds, so the list changes after
  the frame's start: the frame is built again (`c.changed`), as after
  a click.
- `restart` reaches lists through `Island.lists`: counter and hello grow
  304 and 336 bytes, not 3.5 KB.

## Phase 5: spare rows

The benchmark against mygo (300 frames, 3 runs) showed the instruction
counts above hid a cost: `kept_filter` took 16.5 ms a frame and
`kept_search` 14.1 ms, slower than rows_filter (4.4 ms) and
rows_search (3.9 ms). `strace -c` counted about 3,000 `mmap` and
`munmap` a frame. Each row had its own arena on the island's allocator,
here `std.heap.page_allocator`: a row made or let go of mapped or
unmapped a page.

A list now keeps the rows it lets go of (`Each.spare`): their effect
scope is disposed, their lists cleared, their arena reset with up to
16 KiB kept. A new row takes one of them first. Pixels are unchanged
for every `kept_*` scene, with and without `--whole` (60 frames).

| scene (ms a frame, median) | before | spare rows |
|---|---:|---:|
| kept_filter | 14.6 | 4.6 |
| kept_search | 14.8 | 2.4 |

`mmap` calls over a 100-frame run fell from 393,000 to 9,400. A test
checks that rows made again from spares bind their own items; with the
spare row's scope not disposed, it fails.

## Retained paint: inks, places, lines

Three changes, each with pixels unchanged for all 18 scenes, with and
without `--whole` (60 frames).

1. **Ink on demand** (`paint_ink.zig`). A box whose own ink meets the
   clip is painted without asking the boxes inside it. Before, the
   island's column asked all 3,000 rows (and the rows laid out, their
   boxes). This applies to immediate views too.
2. **Kept places** (`rects.zig`). `Context.rects` holds the frame's
   boxes and, apart, the island's. While the island's boxes stay where
   the last frame arranged them (`keptPlaces`), the island's map is
   kept; else it is written again. A box `retained_controls.put` names
   again is placed again.
3. **Kept lines** (`paint_keep.zig`). While the island's boxes stay
   where they were, a one-line text paints the instances it made last
   frame, if what decides them is the same: its bytes, style, color,
   x and y, clip, opacity, scale, atlas resets and text-cache drops.
   They are compared, not trusted. A line is kept once it paints in
   the same place two frames running, so a moving page copies nothing.

Instructions a frame (`Tester.frame`, 70 frames less 10, over 60):

| scene | before | inks | + places | + lines |
|---|---:|---:|---:|---:|
| kept_hover | 1.65 M | 1.60 M | 1.25 M | 0.85 M |
| kept_page | 2.37 M | 2.34 M | 2.34 M | 2.34 M |

- What is left in kept_hover: the paint walk over 3,000 rows (0.31 M)
  and their own inks (0.32 M). Rows out of view keep a place and are
  walked; skipping them by their distance would change the instance
  lists, not the pixels.
- Found on the way: a focused box of an island, far out of view, is
  not pinned (the immediate view lays it out). It has no place in
  `Context.rects`. The keyed-list tests compare the island's places
  against the built view's, in that direction.

Against mygo (300 frames, 3 runs, ms a frame, median):

| scene | mygo | myzig before | myzig now | mygo / myzig |
|---|---:|---:|---:|---:|
| kept_filter | 205.5 | 16.48 | 5.27 | 39× |
| kept_sort | 2.88 | 0.83 | 0.70 | 4.1× |
| kept_search | 6.49 | 14.11 | 2.49 | 2.6× |
| kept_page | 1.12 | 0.75 | 0.70 | 1.6× |
| kept_hover | 0.069 | 0.35 | 0.25 | 0.27× |

mygo's hover is a binding patching a retained paint list; myzig's still
walks the 3,000 rows' places and inks each frame.

The island's lines are reached through `Island.lines`, so apps without
an island do not carry them: counter and hello grow 1,424 and 1,168
bytes for the three changes (ink on demand and two maps of places are
in every app).

## Retained paint: patching what changed

`island_paint.zig` keeps what the island's boxes painted: the
instances and hits of its box's children, and for each box painted
where its own instances lie, its clip and opacity, its name, and the
style that reaches the boxes inside it. Bindings (`Island.node`) and
handlers (each answered box with the boxes inside it) touch what they
may change. While the island is placed as last frame, in the same
clip, opacity, scale, atlas and fonts, with nothing moving, a frame
copies last frame's paint and paints only the touched boxes' own
instances again, in place. It paints the island whole when a touched
box makes more or fewer instances, changes its name or the style its
children inherit, has rows of data (gradients, effects, blurs), or was
not painted and may be now. A touched box out of view in a box out of
view, or out of the clip of the nearest box painted around it, stays
unpainted.

Instructions a frame:

| scene | inks, places, lines | + patching |
|---|---:|---:|
| kept_hover | 0.85 M | 0.20 M |
| kept_page | 2.34 M | 2.35 M |

Pixels are unchanged in all 18 scenes, with and without `--whole`.
Mutations caught by tests: no touch from handlers or `Island.node`,
no check of the inherited style, of the count, of the name, of rows of
data, of the clip of unpainted boxes, of the boxes out of view, and
of the island's surroundings.

## Retained links: rows stay linked to their box

The 0.20 M of kept_hover above was measured from frame 10 to 70. It
took in frame 60, when the layout cache lets go of the 21,000 texts of
an island no longer laid out: about 350 frees a frame on average, once.
From frame 80 to 140 a frame is 0.09 M.

Of that, `retained()` linked each of the island's 3,000 rows to its
box every frame. It cost only 18 K instructions, but it walked 3,000
boxes and missed the cache on each. The rows are now linked only when
the first or the last row is not linked to the box: `relocate` and
`rects` unlink them all together.

| scene | before | after |
|---|---:|---:|
| kept_hover | 0.108 ms | 0.011 ms |
| kept_page | 0.627 ms | 0.527 ms |

Pixels are unchanged in all 18 scenes, with and without `--whole`. A
mutation that never links the rows again fails the retained tests.

## Retained shift: an island moved whole

From here mygo is v1.0.0-beta.4 (`hillclimb/.mygo` checked out at the
tag).

kept_page moves the island's box by an offset every frame. Nothing in
it changes size, yet every frame arranged its 3,000 rows again (643 K)
and put their places in `Context.rects` anew (about 410 K).

`layout_shift.zig` now moves the boxes by the box's step. Boxes coming
into view are arranged; boxes going out of view are left out, as
arranging would leave them. The island's places in `Context.rects`
carry a shift; only boxes coming into or going out of view are put or
taken out.

The move is exact only on a grid. A step and all places that are
multiples of 1/16 point and under 2^18 add without rounding. Any other
step arranges the island again. Without the grid, steps would round
and drift frame by frame.

| | before | after |
|---|---:|---:|
| kept_page instructions a frame | 2.21 M | 1.63 M |
| kept_page ms (median) | 0.61 | 0.48 |
| counter, ReleaseSmall | 704,352 B | 704,784 B |

The rest of kept_page is painting about 230 boxes new to the view
each frame: a page jumps by a screen.

Pixels are unchanged in all 18 scenes, with and without `--whole`.
Mutations caught: no shift of `Context.rects`, no places for boxes
coming into view, none taken out for boxes going out, no arranging of
boxes coming into view, no check of the grid. Two mutations were not
caught because they do nothing: a box with an offset is pinned and
never left out. That code was removed.

## Immediate mode: nodes made in place, texts found in order

rows_hover and scroll rebuild their whole tree every frame. A `Node`
is 456 bytes: its `Style` is 224 bytes and its `Content` 144 bytes.

Made in place (`context_add.zig`):

- `ui.text`, `textf` and `richText` built a `Style` and a `Content` on
  the stack, and `add` copied both into the node. Now they write the
  node where it lies.
- A box with no content no longer copies 144 bytes of `Content`.
- rows_hover: 32.8 M instructions a frame before, 27.0 M after. memcpy
  went from 6.4 M to 1.7 M.

Found in order (`layout_cache.zig`, `layout_keep.zig`):

- Measuring a text looked up what layout kept of it by its box's id,
  all over a map. Kept texts now lie in one array. Each is looked for
  first where the last frame's order says, and its id is checked.
- Telling the text system a line is still used looked the line up
  again. Each text now keeps where its line lay (`Keep.Mark`), valid
  while no line came or went.
- rows_hover: 27.0 M to 25.5 M instructions; L1 read misses 460 K to
  370 K a frame.

Making a `Node` twice as large, as a test, slowed scroll by 8 to 15%
and rows_hover by 15 to 30%. Most of what measuring still costs is
reading the nodes. Shrinking them means changing `Style` or `Node`,
which apps write to.

Pixels are unchanged in all 18 scenes, with and without `--whole`.

## Rows measured once arranged

scroll and rows_* build hundreds of rows a frame and arrange a
screenful, yet measuring asked every row's texts for their widths.

- A row of a fixed height that fills its parent's width is as tall and
  as wide whatever its boxes measure. Its measured width only reaches
  the parent's measured width, and nothing reads that below a box that
  fills the window (`free`). Such a row is measured without its boxes;
  they are measured when it is arranged (`layout_lazy.zig`).
- Left whole: wrapping text, pinned boxes, scroll views, grids, retained
  islands, baselines, and with assistive technology on.
- scroll: 3.68 M to 2.72 M instructions a frame; `measure` went from
  951 K to under 40 K.
- CPU time a frame: scroll 0.406 to 0.322 ms, rows_hover 3.77 to 2.40,
  rows_page 3.81 to 2.83, rows_sort 5.37 to 2.50. layout rose 2%
  (2.00 M to 2.04 M instructions).
- `tests_layout_lazy.zig` compares a long list with one where every row
  is measured (assistive technology on): instances, hits and rects.

Pixels are unchanged in all 18 scenes, with and without `--whole`.

## Building the tree: bytes, nodes and styles

With rows measured once arranged, rows_hover spends about 80% of a frame
building its 33,000 nodes. Instructions over the same 90-frame run:

| change | rows_hover | scroll (50 frames) |
|---|---:|---:|
| before | 1860 M | 227 M |
| texts bumped into frame blocks (`frame_bytes.zig`), `print` straight into them | 1643 M | 213 M |
| a node added without a call while there is room; short texts copied in two halves | 1483 M | 203 M |
| a style copied 16 bytes at a time, not by compiler_rt's `memcpy` (80 instructions a call) | 1404 M | 194 M |

- A text was copied through the arena's interface (40 instructions) and
  `memcpy`. `print` grew a buffer, then copied it again.
- A retained island or row copies its texts into blocks of its own
  arena: its view runs with a fresh `Bytes`, the frame's put back after.
- Blocks start at 256 bytes and double to 16 KB, so a row with a few
  texts keeps a small block.
- Calling `childId` inline saved 0.5%: not kept.
- kept_filter: 1576 M to 1481 M.

Pixels are unchanged in all 18 scenes, with and without `--whole`.
- A text's style is only its width: only the focus pins it, without
  checking the rest (`cull.pinNew`). The open boxes' stack grows without
  a call while it has room. rows_hover: 1404 M to 1331 M.
- Tried and dropped: integers printed by a compile-time unrolled path
  (0.6%, and code in every `textf`); `row`/`column` setting the
  direction on the node rather than a copy of the style (slower).

## Comparing like with like: kept_scroll

mygo's twin of every scene is retained: it builds its tree once. The
rows_* scenes and scroll run myzig's view again every frame, so they
compare immediate mode with retained. Running the view alone (3,000
rows of style literals and calls) costs more than mygo's whole
rows_hover frame. kept_* scenes run the same rows in a retained island.

- kept_scroll (`scroll_kept.zig`): scroll's 1,000 rows in an island
  moved by its offset. Its pixels are scroll's (`--hash`). mygo runs
  its scroll twin for it.
- First run: kept_scroll 0.078 ms, mygo 0.111 ms.

What a frame cost, per frame (instructions):

| change | kept_scroll |
|---|---:|
| before | 551 K |
| inks kept while the island moves with its box (`paint_ink.Held`) | 479 K |
| moved lines take last frame's glyphs, placed anew (`paint_keep.zig`) | 353 K |

- An island's box inks are kept relative to its box; layout_shift
  forgets those of rows it lays out or leaves out, and a binding's
  touch starts them anew.
- A line kept while moving up or down records how `textRun` placed it
  (its baseline's three terms, each glyph's two). Placed again from
  them, it lands as `textRun` would put it, to the bit.
- Lines moving up or down are now kept: kept_page, whose page jumps a
  screen a frame, keeps lines it never uses (+19 M over 60 frames),
  still below where it was before this session's work.
- Timed: kept_scroll 0.058 ms, mygo 0.101 ms (1.76×).

Pixels are unchanged in all scenes, with and without `--whole`.
