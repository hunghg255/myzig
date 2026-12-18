# The liquid wave on the CPU, Linux, 2026-12-18

Keep the changes: the wave's frames are drawn in about half the time.
They are still not under 8 ms at 1280×800 on four cores.

The `wave` scene (`src/wave_scene.zig`) turns the showcase's page light
to dark, then a ring from a button, dark to light, and a ring again. It
runs every 4.4 s, 900×640 points at 2x, Linux, ReleaseFast, four cores.

| run | render CPU (median) | process CPU / frame |
|---|---|---|
| baseline (partial) | 101.6 ms | 274.7 ms |
| baseline (whole) | 82.8 ms | 297.5 ms |
| coarse twins, over lens and colour, runs of texels (partial) | 53.2 ms | 213.8 ms |
| the same, in the one-job frame only (partial) | 56.0 ms | 215.4 ms |
| the same (whole) | 57.6 ms | 220.9 ms |

Every other scene's `--hash` is the same before and after, partial and
`--whole`. The wave's own changed (`9b0c55f532520e5f` to
`6db63eb7714eeacf`), and is the same partial and whole.

## What changed

- An over shader that never calls `backdrop()` (`Shader.reads` false)
  reads nothing under its box: no read step, no wait on it.
- `Shader.cpu_coarse`: an over shader's twin runs at the window's even
  pixels across and down. Pixels between them are their mean where
  they agree within 3/255 in every premultiplied channel and the twin
  marks none of them sharp (`Lanes.sharp`). Elsewhere eight pixels of
  the row are drawn by the twin. The grid is fixed to the window, so a
  part drawn again matches the whole frame.
- A chunk of a coarse effect has at least 16 rows. With one row a chunk,
  the grid was drawn twice for every row, and coarse cost as much as
  drawing every pixel.
- `Backdrop.sampleLanes` reads lanes a texel apart in one row as two runs
  of nine texels. These are the same bits (`tests_lanes.zig`).
- Both of the wave's shaders are over shaders. The lens owns what it
  moves or blurs, and only the 60 points where two pages fade into one
  another. Before, it owned the whole new page.
- The CPU twin's per-frame cache compares its 32 keys as one vector.

Coarse and skipped reads exist only in the one-job frame
(`raster_sched.zig`). That code is linked only by apps with a shader:
counter and hello grow by 16 B. In `raster_effect.zig` they cost about
430 B.

## Where the time goes

Callgrind, instructions to rasterize one 1280×800 frame:

| frame | before | after |
|---|---|---|
| the theme's wave, as it leaves (896 ms) | 866 M | 601 M |
| the theme's wave, gathering (512 ms) | 306 M (lens alone) | 342 M (all) |
| the action ring (2048 ms) | about 650 M | 301 M |

While the wave gathers, its pull moves the whole page by a few pixels
and splits it into colours. Each pixel takes five bilinear readings,
and the page stays sharp, so coarse helps little. As the wave leaves, a
quarter of the lens's eight-pixel runs disagree at text edges split into
colours. Another quarter are sharp (blurred by under 1.5 pixels).

To reach 8 ms, the lens needs fewer readings per pixel, or the GPU.
