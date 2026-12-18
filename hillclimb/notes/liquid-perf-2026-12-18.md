# The liquid band and wave on the CPU, again, Linux, 2026-12-18

Keep the changes: the wave's slowest frames take 10 to 25% less. The
targets are still missed: the action ring at 1x is about 17 to 19 ms a
frame at worst (target 8), the theme's wave 25 to 30 (target 16).

All numbers: the showcase's page (`examples/liquid`) at 1280×800, every
frame drawn whole with `ui.Tester.rasterize`, ReleaseFast, four cores,
the least of three or four runs taken in turn, frame by frame. The
machine is shared and about 30% slower than when PR #32 was measured:
the binary that measured 7.7 ms then measures 10.1 ms now.

## The band (theme switch)

No regression since PR #32. 200 frames, ms a frame. The first three
rows were run in turn in one session, the last two in a later, busier
one:

| build | 1x average | 1x worst | 2x average | 2x worst |
|---|---|---|---|---|
| 99487ae (after #32) | 4.4 | 10.5 | 17.0 | 39.0 |
| #32's own binary | 4.5 | 10.1 | 16.7 | 39.0 |
| main (ca9dedc) | | 10.2 to 10.4 | | 39.0 |
| main (ca9dedc), later | 4.7 | 10.4 | 18.5 | 44.7 |
| this branch, with it | 4.8 | 10.9 | 19.1 | 45.7 |

The branch does not change the band: callgrind counts 158.7 M
instructions a frame on main and 159.0 M here (frames 30 to 33). The
gap in time is the machine.

Where a band frame goes (frames 30 to 33, 159 M): the lean twin about
87 M, the dusk picture over the whole window 31 M, the bands 13 M, the
effect's plumbing 14 to 20 M. Taking the cross out of the lean's narrow
blur saved 5 M and failed the Vulkan turn test (mean 0.399 > 0.35); not
kept. The 8 ms target needs the lean itself cheaper.

## The wave

ms a frame, worst (average):

| | main | this branch |
|---|---|---|
| theme's wave, light to dark | 33.0 (12.9) | 29.9 (11.1) |
| theme's wave, dark to light | 33.3 (13.0) | 25.3 (10.7) |
| action ring, light | 21.2 (8.0) | 18.8 (7.5) |
| action ring, dark | 18.5 (8.1) | 17.1 (7.3) |

Callgrind, M instructions a frame (x86-64-v3 build):

| frame | main | this branch |
|---|---|---|
| theme's wave gathering (f15) | 330 | 325 |
| theme's wave leaving (f45) | 654 | 431 |
| theme's wave leaving (f66) | 547 | 479 |
| action ring (f63, dark) | 262 | 221 |

The hillclimb scene `wave` (900×640 at 2x, partial, ReleaseFast, run
just after main's in one session):

| run | render CPU (median) | process CPU / frame |
|---|---|---|
| main | 49.0 ms | 140.2 ms |
| this branch | 43.8 ms | 119.6 ms |

`turn` read 12.4 then 6.4 ms in the same runs; its pixels and
instructions are the same, so that is the machine.

## What changed

- The coarse grid (`raster_coarse.zig`) is itself coarse: the twin draws
  columns and rows a multiple of four; those between are the mean of the
  two round them where they agree. Where the wave is smooth, the twin
  runs at a sixteenth of the pixels, not a quarter.
- `Coarse.tolerance` per shader, widened by the twin's dither
  (`effect.coarseWithin`): the lens 1 level, the colour 2. The dither
  alone no longer makes the grid disagree (action ring: groups whose
  values differ, 36 K to 11 K a frame).
- A group of eight pixels checks clear first: most of a wave's box is.
- The lens's four spectral readings far apart choose the backdrop's
  coarser copies once (`sweep_cpu.levelsAt`), not four times.
- A soft reading blurred a point or more reads the copies, not the
  5-tap cross.
- The eight pixels decided on together start at the window's multiples
  of eight, and every grid column a row reads is filled, so a part drawn
  again reads what the whole frame does.

## Tried, not kept

- The four spectral readings from three places: 70 M fewer instructions
  as the wave leaves, but up to 160 levels off the twin's own look at
  0.6 to 0.9 s (the wave twin test allows 48).
- Taking only the channel each spectral reading weighs: slower (more
  shuffles than reads saved).

## Pixels and size

`--hash --frames 120`: every scene but `wave` is the same as main's,
partial and `--whole`. The wave's changed (`6db63eb7714eeacf` to
`9f34db439f458439`), and is the same partial and whole. counter and
hello (ReleaseSmall) are the same size as main's, to the byte.

## Look

Against main, frames 20 to 100 of each: the mean difference is 0.08 to
0.18 levels a channel; 0.04 to 0.16% of channels differ by more than 8,
at most 58 to 92 levels at a few pixels of text split into colours.
The liquid plugin's tests (the twins against the shaders, Vulkan on
lavapipe included) pass.
