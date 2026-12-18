# Glyph instances replayed from the last frame (2026-12-18)

Rune (github.com/anomalyco/rune, `research/33-real-bottlenecks.md` and
`research/38-view-rerun-and-commit-cost.md`) measured that emitting every
visible glyph again in paint was 21–37% of a scroll frame, while shaping
was 0–3.5%. This checks whether that holds for myzig, and acts on it.

Linux x86_64, 4 cores shared with other builds, CPU renderer,
`--only myzig`, ReleaseFast. Times in ms, medians.

## Is glyph emission a real share?

An experiment build returned from `paint.zig`'s `textRun` right before
its glyph loop: layout lookups, culling, selection and decorations still
ran, no glyph instance was made. `--repeat 5`:

| scene | frame | frame, no glyphs | paint | paint, no glyphs |
|---|---|---|---|---|
| text | 0.278 | 0.143 | 0.139 | 0.048 |
| scroll | 0.302 | 0.230 | 0.058 | 0.022 |
| list | 0.071 | 0.026 | 0.044 | 0.008 |
| dashboard | 0.038 | 0.023 | 0.022 | 0.008 |
| layout | 0.155 | 0.053 | 0.109 | 0.019 |
| caret | 0.100 | 0.041 | 0.078 | 0.020 |
| rows_hover | 2.071 | 1.978 | 0.179 | 0.097 |
| kept_scroll | 0.070 | 0.024 | 0.040 | 0.014 |

The glyph loop was 46–83% of paint. Per glyph it finds the sprite in
the atlas's hash map, works out the subpixel bin and the pen, walks the
spans, and appends the instance. (Callgrind could not run the release
build here, so the share was measured by taking the loop out.)

## The change

`paint_glyphs.zig` keeps each plain line's glyphs, by box id and row:
their x, size, uv and the two parts of their y. A line drawn with the
same layout key, the same x (bit for bit), color, scale, fonts and glyph
atlas, whose rightmost glyph stays inside its clip, is replayed: its
instances are written from what was kept, the y worked out from the new
baseline as paint works it out. Lines with spans, cut lines and a
retained island's recording paint as before. Two frames are kept,
swapped as paint begins.

## Results

Labeled runs, one after the other (`history.jsonl`: "before glyph
reuse ..." and "paint: replay ..."):

| scene | frame before | frame after | paint before | paint after |
|---|---|---|---|---|
| boxes | 0.127 | 0.111 | 0.039 | 0.032 |
| text | 0.302 | 0.279 | 0.146 | 0.146 |
| scroll | 0.308 | 0.287 | 0.059 | 0.036 |
| list | 0.084 | 0.050 | 0.048 | 0.024 |
| dashboard | 0.040 | 0.038 | 0.023 | 0.022 |
| layout | 0.157 | 0.084 | 0.112 | 0.040 |
| caret | 0.101 | 0.049 | 0.079 | 0.028 |
| spinner | 0.102 | 0.051 | 0.079 | 0.029 |

- Paint halves or better where lines stay or move vertically: scroll
  -39%, list -51%, layout, caret and spinner -64%.
- The text scene's labels change every frame: those lines are new each
  frame and paint as before; the cost of keeping them is lost in the noise.
- boxes has no text: its change is noise on a shared machine.
- `--hash` is unchanged for every scene, drawn in part and `--whole`.
- `tests_paint_glyphs.zig` paints frames both ways (scrolled by whole and
  fractional points, moved sideways, recolored, cut, wrapped, selectable,
  styled, fonts changed) and compares the instances byte for byte.

## An open-addressed table of its own

The first version kept lines in `std.AutoHashMapUnmanaged`. The table
of its own needs no hashing (slots are box ids, hashes already) and no
map instantiated for apps. With it, the change costs counter and hello
3.3 KB in ReleaseSmall (the map version was not measured alone). Its run ("paint:
glyph lines in an open-addressed table ..."), against the baseline:

| scene | paint before | paint, table |
|---|---|---|
| scroll | 0.059 | 0.034 |
| list | 0.048 | 0.026 |
| layout | 0.112 | 0.042 |
| caret | 0.079 | 0.030 |
| text | 0.146 | 0.155 |

The text scene is within the noise of a shared machine (boxes, with no
text, read 0.039 then 0.053 in these runs). `--hash` is unchanged again,
in part and whole.
