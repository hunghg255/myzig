# RFC: retained native UI with signals

Status: phases 1 to 4 done, phase 5 begun (2026-12-07): `ui.reactive`,
`ui.retained`, `ui.island.button`, keyed lists (`Island.each`),
`ui.island.textField`, checkboxes, switches, radio buttons, sliders,
selects, menu buttons, popovers, selectors, several islands, `ui.memo`.
Follows mygo 1.0 (`egoist/mygo`, `docs/rfc/retained-ui.md`, released as
1.0.0-beta on 2026-12-07).

## Why

myzig's native UI is immediate: every frame runs the view, builds every
box, measures and arranges them, and paints what shows. Its frames are
already cheap (8-20 times mygo 0.x's on hillclimb's scenes), but their
cost follows the size of the window, not what changed. hillclimb's
3,000 rows (about 33,000 boxes, `hillclimb/src/rows.zig`), after the
optimizations of December 2026 (`hillclimb/notes/rows-3000-2026-12-07.md`):

| a frame of 3,000 rows where... | build | layout | paint |
|---|---:|---:|---:|
| one row's background changes (hover) | ~2 ms | ~3.5 ms | ~1 ms |
| the rows are sorted | ~2 ms | ~6 ms | ~1 ms |

What remains is per box: writing a 456-byte node (a 224-byte style, a
144-byte content), its id, its text's cache entry, its measure. The
next factor of ten is not in those: it is in not doing them for the
32,990 boxes that did not change. mygo 1.0 measured the same: 1,000
labels of which none changed, 239 µs in 0.11 and 2 µs in 1.0.

### Measured against mygo 1.0

hillclimb's twin follows mygo 1.0 (1.0.0-beta.2) as a 1.0 app is
written: signals, a `For` keyed by id, a selector for the hovered row.
Linux, CPU renderers, frame CPU (build, layout and paint) in ms, the
median of 300 frames (`hillclimb/history.jsonl`, 2026-12-07):

| scene | myzig (immediate) | mygo 1.0 (retained) |
|---|---:|---:|
| rows_hover: one row's look | 4.54 | **0.072** |
| rows_sort: every row moves | 7.81 | **2.82** |
| rows_page: the rows move a page | 6.14 | **1.29** |
| rows_search: a query hides most rows | **4.44** | 6.94 |
| rows_filter: 2,000 rows go and come back | **4.88** | 207.7 |
| boxes, text, list, dashboard, layout | **0.04–0.28** | 0.21–4.74 |
| scroll: 1,000 rows moving | 0.59 | **0.17** |

Retained wins by one or two orders of magnitude where little changes,
and loses as much where much of the tree is made and dropped: mounting
is its cost, as zortax measured for zgui. myzig's engine has to keep
both: the update of a retained engine, and mounts and unmounts as cheap
as a box of today's tree.

## The model

As mygo 1.0, Solid and Leptos: **a view runs once**, making boxes that
live while they show. State lives in signals; a property of a box takes a
value, a signal, a computed or a function, and only the bindings that
read a signal run again when it changes, writing only the properties they
change. Structure that changes is a box of its own: `show` (one branch or
another), `each` (a row per item, by key), `dynamic` (runs immediate-mode
code again when what it read changes).

```zig
const Counter = struct {
    n: signals.Signal(i64) = .init(0),

    fn view(s: *Counter, r: *ui.R) void {
        r.column(.{ .gap = 12, .align_items = .center }, struct {
            fn body(s: *Counter, r: *ui.R) void {
                r.textf(.{ .size = 40 }, "{d}", .{&s.n});
                r.button("Reset", .{ .disabled = ui.when(s, isZero) }).onClick(s, reset);
                r.button("Increment", .{ .primary = true }).onClick(s, increment);
            }
        }.body);
    }
};
```

(The syntax is a sketch: Zig has no closures, so a binding is a context
pointer and a function, as `plugins/signals`' `effectWith` already is.)

### Why run-once, in Zig too

- An update runs exactly the bindings that read what changed and writes
  exactly the properties that changed. Nothing is diffed.
- An update allocates nothing: a binding computes a value and compares it.
- Zig has no closures to capture state by accident: a binding names its
  context, and a read outside a binding (a signal read once, in a view's
  body) can be found exactly, as mygo's development builds report it.

### The signals

`plugins/signals` is alien-signals 3.2.1 ported to Zig, with its tests:
signals, computeds, effects, scopes, batching, cleanups, one graph on the
main thread. It is the graph mygo's model needs. It moves into `src/ui`
(the plugin re-exports it), gains owners (a box, a `show` branch, an
`each` row) whose disposal disposes their bindings, and writes made in
event handlers batch until the frame.

## The engine

Each stage costs what changed, as mygo 1.0's and zgui's do.

- **Box store.** Boxes live in slabs whose addresses do not move, reached
  by generational handles. The hot record keeps links as indices and a
  style as an index into interned styles (equal styles share one), so
  1,000 alike buttons hold one style. Text and handlers sit in side
  tables. Removed boxes are recycled after the frame.
- **Dirty bits.** A box keeps its own bits and the union of its subtree's
  in one word: restyle, remeasure, rearrange, repaint, children, access,
  hits. Marking costs one step per ancestor until one already has the
  bit; a stage skips a clean subtree by reading one word.
- **Layout.** Today's flexbox, grid and absolute boxes
  (`layout.zig`, `layout_flex.zig`, `grid_layout.zig`), keeping each box's
  measures across frames. A change climbs to the first ancestor whose
  size it does not change, and arranges from there. Text keeps its shaping
  (`layout_keep.zig`) and breaks lines again only at another width.
- **Paint.** Each box keeps its range of instances; a clean box copies
  them again, moved if it only moved. `damage.zig` and every renderer
  already draw only what changed.
- **Hits, accessibility, culling.** Hit rectangles kept as layout changes
  them; the accessibility tree updated per box that changed;
  `layout_cull.zig`'s rule (no layout far out of a clip's view) stays.
- **Animation below the view.** `motion.zig`'s springs and transitions
  move retained properties; a running animation paints, and may lay out,
  but runs no binding.

## Keeping what works

Everything below the box tree stays: `gpu.zig`'s instances, the
renderers (Metal, Direct3D 11, OpenGL, WebGL, the CPU), `damage.zig`, the
text systems, the atlases, every backend's surface, input, IME and
accessibility bridge, and all of `myzig` outside `ui` (pages, IPC, apps,
windows). Widgets' behavior (text editing, IME, selection, scrolling,
menus, the editor's buffer) is kept and ported, with its tests.

## Getting there

Each phase ends with hillclimb measured before and after (instructions,
by callgrind, as `hillclimb/notes` records), the pixels of every scene
the same (`--hash`), and `zig build test` as before.

1. **Measure both models.** hillclimb's twin of mygo follows mygo 1.0's
   API, so that the same scenes compare myzig with mygo as it is now.
2. **Signals in `ui`.** Move `plugins/signals` into `src/ui/reactive`,
   with owners and batching by frame; the plugin stays as a re-export.
3. **A retained island.** `ui.retained(c, &state, view)`: a box of
   today's tree whose children a run-once view makes and keeps, flushed
   by its bindings, laid out and painted by today's code, measured from
   its kept boxes. hillclimb's rows written for it, beside the immediate
   ones, are the measure of the engine from here on. Done: the island's
   boxes are kept at the start of the tree, not built or copied again,
   and its size is kept until a `.layout` binding runs. hillclimb's
   `kept_hover` and `kept_page` paint rows_hover's and rows_page's
   pixels with a ninth of the work: 34.0 M instructions a frame to 3.6 M
   and 3.8 M (`hillclimb/notes/retained-island-2026-12-07.md`).
4. **Incremental stages** inside the island: dirty bits, kept measures,
   kept paint ranges, kept hits. Done for measures and places: a
   `.layout` binding marks its box and those it is in (`Node.stale`),
   only they are measured again, and the island keeps its places while
   its box, its view and its sizes stay; painting finds inks only for
   the boxes it reaches (`paint_ink.zig`). 1.6 M and 2.4 M instructions
   a frame (`hillclimb/notes/retained-island-2026-12-07.md`). Kept paint
   ranges and places (`Context.rects`) are left.
5. **Widgets**, one family at a time (text, buttons and fields, lists and
   tables, overlays, the editor), each with its tests in both forms.
   Begun: an island's boxes answer the pointer and the keys
   (`Island.on`, `retained_events.zig`) as `interact` does, a frame
   answering only the boxes that may have changed; `ui.island.button`
   shares `ui.button`'s look (`widgets.buttonLook`) and matches it
   instance for instance through hover, presses, clicks, Tab and Enter.
   Keyed lists (`Island.each`, `retained_each.zig`): `items` read in an
   effect, a row made once per key with its own scope, memory and
   handlers; rows kept move, rows whose keys go are let go of, their
   boxes taken out when they outnumber the living. Rows have
   `c.keyed(key)`'s ids, so they match immediate keyed rows instance for
   instance; a list changed by the view building builds the frame again.
   Text fields (`ui.island.textField`): `ui.textField`'s parts
   (`textfield.frame`, `parts`, `tell`) shared, its five boxes made
   once and rewritten when answered, those not shown out of the flow
   with nothing to paint; a field is answered when hovered or focused,
   or when its buffer changed (`TextBuffer.gen`, `Options.watch`).
   Checkboxes, switches, radio buttons and sliders over signals
   (`retained_controls.zig`), their looks shared with `widgets.zig`
   (`checkLook`, `switchLook`, `sliderLook`, `sliderInput`); a control
   is also answered when its signal no longer holds what it shows,
   which handlers learn at the start of each build (`watch`), as an
   immediate view would. Selects (`retained_select.zig`): the box made
   once, the popup an overlay built each frame it shows by `ui.select`'s
   own code (`select.answer`) while the select is answered: an
   immediate part inside a retained view. Answers come in the tree's
   order (`Handler.seq`, kept by `reorder`), as an immediate view runs
   its widgets: one answer may move the focus another sees. Menu
   buttons and popovers (`retained_overlays.zig`) the same way, a
   popover by a passive handler beside its anchor's own; a handler that
   asks for another build is answered again in it. Selectors
   (`signals.Selector`, `ui.reactive.Selector`) wake only the rows whose
   answer changed. A window holds several islands (`retained_prefix.zig`):
   the first shown keeps every fast path, the others keep their boxes
   and are laid out and painted as views are. Islands keep their grids
   (`Island.keepGrid`) and wrapping text. `ui.memo` (`memo.zig`) keeps a
   part of an immediate view on such an island while its deps stay:
   hillclimb's memo_hover runs at 0.88 ms a frame against rows_hover's
   2.13, and memo_search, whose rows a query hides and shows, at 0.98
   against 2.08. Tables (`retained_table.zig`): `ui.table`'s header and
   rows made once, the rows a keyed list whose places stripe them
   (`Each.after`), the choice a key behind a selector, the sort a signal
   the items read. An island holding a scrolling box keeps its places
   while the offset stays, its limits put again (`Island.marks`); a
   write forgets the ink of its boxes only (`Held.touched`); a handler
   that writes none of its boxes is painted for nothing (`paints`). Its
   rows are virtual: a list may make rows only for a window of its items
   (`each_mod.Window`), checked as each build starts (`Fns.windows`), so
   a frame costs the rows in view: 0.02 ms of hover at 20,000 rows,
   against `ui.table`'s 0.10. Several rows are chosen as a set of keys
   (`retained_table_choice.zig`, `KeySet`), a signal per key a row asks
   about, as `ui.table` chooses with a selection: Cmd-clicks, Shift,
   Cmd+A and drags. A drag scrolls a list once a frame however many
   times the frame is built (`table_cells.firstInFrame`). Column widths have
   `ui.table`'s grips (`retained_table_widths.zig`): a width is written
   to the header and to each row's cell, which are measured again, and a
   grip placed by the last frame's layout follows its header through
   `watch`. Sideways scrolling and frozen columns
   (`retained_table_side.zig`) make the box of the columns that scroll
   in every row once, standing aside while the table is too narrow to
   freeze; a passive handler on the box scrolling sideways writes widths
   and offsets when its width or offset moves, and pins what it offsets
   (`layout_cull.pinNew`), else a frozen cell far from its place is left
   out. Cell menus (`retained_table_menu.zig`) are answered by a box
   after the rows, after what the cells hold; blocks of cells
   (`retained_table_cells.zig`) are the rows chosen times a run of
   columns in a signal each row reads. A drag past an edge scrolls as
   the build starts (`Table.window`), as `ui.table` scrolls before its
   rows: a scroll in a handler would build the frame again, and step
   the rows' hover twice. `ui.island.table` now has every option of
   `ui.table`. Scrolled sideways, its boxes move without being arranged
   (`layout_scroll.zig`): offsets `Island.offsetTo` writes and scrolled
   boxes are summed in one walk, which moves each box once and keeps
   its place in `Context.rects` and its ink, moved as far. A sideways
   frame costs 25% fewer instructions (callgrind, 2,000 rows). Its lines
   keep their glyphs moved sideways too (`paint_keep.shift`): each
   glyph's offset and subpixel bin are recorded, and placed again as
   `textRun` places them while every bin stays and nothing is cut. With
   the rest boxes' styles compared by the fields that vary, a sideways
   frame is 316M instructions against 396M (and `ui.table`'s 684M).
   Its boxes paint again from last frame (`island_replay.zig`): a box
   nothing wrote since, painting a background, a border and a kept
   line, takes its instance at its new place and its line moved, and
   `paintChildren` goes on into it; a write clears its record. A
   sideways frame is then 275M instructions, its paint 25% less.
   Its layout then: the island's places in `Context.rects` are kept by
   the box's index in the island (`Rects.slots`), so a box moved writes
   its place without hashing its id; the table writes each column's
   style once, not once a row; and the walk asks for grids only when
   there are some. A sideways frame is 252M instructions.
6. **The window's root retained**, immediate views running in a
   `dynamic` box, as mygo 1.0 keeps `ui.Dynamic`. Then the immediate API
   is retired, with a guide and the examples moved.

## Risks

- **Mounting.** A row made or dropped must cost about what a row built
  by today's immediate view costs: slabs, interned styles, no allocation
  per binding, and rows dropped after the frame in one sweep. hillclimb's
  rows_filter is the check (mygo 1.0: 207.7 ms a frame, myzig today 4.88).
- **Size.** mygo's rewrite changed 1,072 files. Phases 3 and 4 decide
  whether the engine pays for itself before widgets move.
- **Zig's lack of closures** makes bindings verbose. Comptime helpers
  (`ui.when(ctx, fn)`, `textf` reading signals among its arguments) keep
  the common cases short; measure them in the examples.
- **One graph per thread.** Signals belong to the main thread, as boxes
  do: writes from other threads post to it (`Event.emit`, `mainthread`).
- **Binary size.** Apps pay only for what they use: `counter` and
  `hello` measured with `-Doptimize=ReleaseSmall` at each phase.
