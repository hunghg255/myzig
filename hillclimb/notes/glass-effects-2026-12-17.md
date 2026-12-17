# Backdrop effects on the CPU renderer, 2026-12-17

20 frosted panes (`ui.Effect{ .blur = 12 }`) cost 34 ms of CPU render
time per frame on main. They now cost about 3.5 ms, with every pixel the
same.

## Scene

`glass` (new): 900×640 at 2x. Stripes move behind 20 frosted panes
(150×110, radius 20) in a 5×4 grid that drifts. Only myzig runs it,
because mygo has no backdrop effects.

## Profile on main

callgrind, 20 panes, 30 frames, 1280×800: 10.4 G instructions.

| part | share |
|---|---|
| `backdrop.zig` read and blur (downsample ~2 G, bilinear `sample` ~2.6 G of which `clampIndex` 1.2 G) | 51% |
| `raster_fx.drawEffect` (shading, coverage, blend) | 17% |
| `blurLine` | 5% |
| drawing the page under the panes | ~23% |

That is about 13 M instructions per pane per frame, run one effect after
another on the main thread. Each effect allocated its images. It blurred
the whole read area, and it sampled each pixel one at a time.

## Changes

| change | files | gain (fxb, 20 panes, wall ms) |
|---|---|---|
| Blur only the texels the shape samples (`texelsAt`, `Steps`), 16 floats at a time, scratch reused across frames | `backdrop.zig`, `backdrop_blur.zig`, `raster_effect.zig` | 31.3 → 7.9 |
| Draw consecutive effects as one run, split into steps that run on all cores with tickets in single-thread order | `raster_effects.zig`, `raster_fx.zig`, `raster.zig` | 7.9 → 3.4 |
| Rows of the Gaussian 16 at a time where no tap is clamped | `backdrop_blur.zig` | 4.06 → 3.43 (best of 7) |
| `blendRun` converts through `i32` | `raster_lanes.zig` | 0 panes: 1.50 → 1.35 (x86_64_v3 build) |

The first change came in one piece: the span work and the vector work
were not measured apart.

After the single-thread change, a pane costs about 2.6 M instructions:
downsample 1.3 M, shading 1.2 M (blending 0.6 M of that), blur 0.16 M.

Exactness: each vector lane does the same IEEE operations, in the same
order, as the scalar code. Downsample sums keep their order (rows outer,
columns inner), and divisions stay divisions. Steps on other cores
compute disjoint rows, so the order of work does not change a value.
`src/ui/backdrop_test.zig` compares each path with a one-at-a-time copy
of main's code, bit for bit. It covers random scales, clips, rounded and
continuous corners, negative radius, a shader, and 12 overlapping effects
on several cores.

Tried and dropped:

- columns fused into shading: 4.15 ms against 3.3 ms
- downsample converting one pixel at a time: 450 B smaller, but
  3.8 → 5.3 ms
- blending through a copy: slower

## Results

fxb (1280×800, 160×90 panes, ReleaseFast, 4 threads, best of 5 to 7):

| panes | main wall ms | main CPU ms | now wall ms | now CPU ms |
|---|---|---|---|---|
| 0 | 1.30 | 4.84 | 1.33 | 4.88 |
| 1 | 2.92 | 6.67 | 1.66 | 5.91 |
| 5 | 9.26 | 14.34 | 2.02 | 7.50 |
| 20 | 31.3 | 36.5 | 3.4–3.7 | 13–14 |

CPU time is above wall time because workers spin while they wait for a
ticket. fxb hashes at 200 frames are main's for 0, 1, 5 and 20 panes.

hillclimb `glass`, `--only myzig` (history.jsonl, labelled):

| run | render CPU ms | process CPU / frame ms |
|---|---|---|
| main, partial | 33.63 | 38.01 |
| main, `--whole` | 33.51 | 37.81 |
| now, partial | 3.58 | 14.80 |
| now, `--whole` | 4.01 | 16.50 |

The `glass` hash is `1ddab44a3635228f` at 300 frames, on main and now.
At `--frames 120 --repeat 1`, all 25 scenes keep main's hashes, both
partial and `--whole`.

## Size

ReleaseSmall, stripped, native target:

| | main | now | change |
|---|---|---|---|
| counter | 824512 | 831352 | +6840 B (+0.83%) |
| hello | 964864 | 971688 | +6824 B (+0.71%) |

`Run.work` is 5.2 KB: it holds the vector read, blur and shade paths.
Effects come from a style field, so every app links them, as on main.
Making them pay-for-use would need a hook set by the first effect.

## GPU renderers

GL, Direct3D 11, Vulkan and Metal do as main's CPU path did. Each effect
copies its read area, then runs a down pass, a row blur and a column blur
over the whole texture, then the effect pass. The blur shaders compute
`exp` for every tap, and the sum of weights, per fragment.

Possible, not done:

- Limit the down and blur passes of a plain effect to the texels it
  samples, as `Steps` does. Texel coordinates come from the fragment
  position, and dividing by a power of two is exact, so pixels stay the
  same. Vulkan can be checked on lavapipe; the others cannot be checked
  here.
- Compute the Gaussian weights once per effect into the uniforms. That
  changes floating-point rounding on some drivers, so it needs a
  tolerance check.
