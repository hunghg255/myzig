# Five ideas from Rune, measured first (2026-12-19)

Rune (MIT) fixed five performance problems in its own renderer. Each was
measured here before any change. Two became code, one became
instrumentation, and two are not problems in myzig.

All timings: ReleaseFast, Linux, CPU renderer, portable text, base cd4adc3.

| item | result |
|---|---|
| 1. resize re-breaks lines without reshaping | already true off macOS; bench `md-resize` added |
| 2. full-tree scans per frame | none found; skipped |
| 3. allocations per phase | `allocs` in `MYZIG_FRAME_LOG`; steady state is already 0 |
| 4. Vulkan pipeline cache | added; no gain on lavapipe |
| 5. memory pressure | `App.onMemoryPressure`, `ui.trimCaches`, `Tester.trimCaches` |

## 1. Resize (`zig build md-resize`)

A 47,645-byte Markdown note (6,208 nodes) in a 900×900 window at 2x. The
width steps 1 px a frame, 900 → 700 → 900, over 200 frames.

| | median | worst |
|---|---:|---:|
| frame | 1.11–1.28 ms | 1.55–2.07 ms |
| layout | 0.54–0.61 ms | |
| paint | 0.16–0.17 ms | |

Rune went from 16.1 ms to 4.6 ms. Here `text_tt` already caches shaping
without the width and only re-breaks (`text_wrap.breakLines`). Nothing to
gain off macOS.

Left open: `text_mac` makes a `CTTypesetter` for each width, so macOS does
reshape. It can't be measured on this machine.

## 2. Full-tree scans

Callgrind on rows_hover (15.5 M instructions a frame), rows_page and
kept_filter. The top costs are `textLeaf`, `childId`, `add` and the
rasterizer. Focus, hover, hit and tab order only visit painted boxes.
`frame.rects` (109 K) and `Rects.put` (218 K) are needed. `selection.beginPaint`'s
scan is negligible.

## 3. Allocations per phase

Inspector builds with `MYZIG_FRAME_LOG` now print
`"allocs":{"build":[n,bytes],"layout":[..],"paint":[..]}`.

Steady-state frames already allocate nothing: hover, caret, spinner, boxes,
liquid, kept_hover, kept_scroll, memo_hover. The rest depends on content:

| scene | allocations a frame | note |
|---|---:|---|
| text | 124 | `shapeLine`, 1.6% of non-raster instructions |
| rows_page | 237 | new rows |
| list | 9 | |
| scroll | ~2 | |
| turn | 1 | canvas picture |
| md-stream | 13 + 15 remaps a token | frame 387 µs a token |
| kept_filter | 4,000 | signals' SmpAllocator, ~3% of build |

None is worth removing.

Also fixed: `frame_log.begin` was never called, so `cpu_ms` counted from
the thread's start.

## 4. Vulkan pipeline cache

The cache is saved to the app's cache directory as `vulkan-pipelines.bin`. A
file from another driver or device is ignored.

| lavapipe | cold | warm |
|---|---:|---:|
| default | 138.0 ms | 138.2 ms |
| `MESA_SHADER_CACHE_DISABLE=1` | 217.5 ms | 172.6 ms |

lavapipe returns a 32-byte cache, header only, so there's nothing to gain
here. Hardware drivers return real data. Default builds (`-Dvulkan=false`)
don't pay: binary sizes are unchanged.

## 5. Memory pressure

| platform | source |
|---|---|
| macOS | libdispatch memory-pressure source |
| Linux | PSI trigger on `/proc/pressure/memory`, in the GLib loop |
| Windows | `CreateMemoryResourceNotification`, a wait thread posts to the window |
| web | `error.Unsupported` |

`ui.trimCaches` drops fonts, the glyph atlas, decoded pictures, the layout
cache and paint glyphs, then asks for a frame. Pixels after a trim equal
those before (`tests_trim.zig`).

## Checks

- `--hash`: all 32 scenes are unchanged, partial and `--whole`, 300 frames.
- Frame CPU before and after is within noise. Example: rows_hover went from
  1.888 to 1.697 ms, spinner from 0.057 to 0.062 ms.
- ReleaseSmall sizes are unchanged: counter 846,376 and hello 981,000 (Linux);
  counter.exe 1,364,480 and hello.exe 1,371,648 (Windows).
