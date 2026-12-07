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
