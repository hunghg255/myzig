# Motion frames, 2026-12-19

[rfc/motion-frames.md](../../rfc/motion-frames.md), built: paint tracks,
motion frames, transitions in motion frames, layout tracks. A frame only
the clock asked for, whose animations are all tracks, keeps the last tree
and paints it again. No view, and no layout unless a size track moved.

## How it was measured

- Linux container, 4 cores, `-Doptimize=ReleaseFast`, CPU renderer drawing
  only what changed.
- **Before:** the RFC commit (27e5c33). **After:** this branch.
- A throwaway bench (not committed), as in the RFC: 1280 × 800 at 2x,
  `dt` 1/120 s. Each scene settles, then gets four interactions; every
  frame after them is timed while something animates. A frame asked for
  in a while (`frameIn`) comes then, as in a window.
- Three runs of each build, interleaved (before, after, before, ...).
  Medians are the median of the three runs' medians. Worst is the worst
  frame of all runs.
- "Frame CPU" is the frame as `frame.run` takes it: build, layout,
  paint, hits. "Render" is the CPU renderer's partial draw. "fps" is
  1000 / (frame CPU + render), medians.
- The scenes with a box turning use `motion.spin` after and `motion.loop`
  before. `rows_grow` grows a panel over the rows with a `.height` track
  after, `animateTo` before.

## The bench, before → after (ms)

| scene | frames | build | layout | paint | render | frame CPU | worst CPU | fps | motion frames |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 3,000 rows + `ui.spinner` | 480 | 1.199 → 0 | 0.573 → 0 | 0.221 → 0.203 | 0.094 → 0.083 | 1.997 → **0.204** | 4.777 → 1.181 | 478 → 3484 | 480 / 482 |
| 3,000 rows + a box turning | 480 | 1.246 → 0 | 0.628 → 0 | 0.225 → 0.247 | 0.240 → 0.236 | 2.122 → **0.248** | 4.136 → 0.674 | 423 → 2066 | 840 / 842 |
| the same, rows in `ui.memo` | 480 | 0.578 → 0 | 0.251 → 0 | 0.180 → 0.243 | 0.238 → 0.235 | 1.020 → **0.244** | 1.593 → 1.373 | 795 → 2088 | 840 / 842 |
| 3,000 rows + a panel growing | 548 | 1.233 → 0 | 0.598 → 0.642 | 0.229 → 0.240 | 2.051 → 2.045 | 2.084 → **0.886** | 4.979 → 3.554 | 242 → 341 | 548 / 554 |
| 176 cards + a box turning | 480 | 0.009 → 0 | 0.018 → 0 | 0.105 → 0.112 | 0.309 → 0.320 | 0.133 → **0.112** | 0.761 → 0.418 | 2262 → 2315 | 840 / 842 |
| 60 rows reversed (`transition`) | 652 | 0.020 → 0 | 0.015 → 0 | 0.056 → 0.058 | 1.980 → 1.921 | 0.092 → **0.059** | 0.476 → 2.168 | 483 → 505 | 652 / 658 |
| gallery motion: Shuffle | 568 | 0.008 → 0 | 0.008 → 0 | 0.015 → 0.015 | 0.116 → 0.109 | 0.032 → **0.016** | 0.203 → 0.085 | 6757 → 8000 | 500 / 652 |
| gallery motion: Go (springs) | 708 | 0.008 → 0.009 | 0.008 → 0.008 | 0.014 → 0.016 | 0.057 → 0.055 | 0.030 → 0.033 | 0.260 → 0.594 | 11494 → 11364 | 0 / 792 |
| gallery motion: intro (timeline) | 288 | 0.008 → 0.009 | 0.008 → 0.009 | 0.015 → 0.016 | 0.073 → 0.075 | 0.031 → 0.034 | 0.144 → 0.387 | 9615 → 9174 | 0 / 372 |
| 1,000 rows, a wheel notch gliding | 72 | 0.127 → 0.122 | 0.154 → 0.144 | 0.052 → 0.049 | 1.129 → 1.091 | 0.342 → 0.326 | 0.694 → 2.386 | 680 → 706 | 0 / 78 |
| liquid: switch | 424 | 0.008 → 0.008 | 0.009 → 0.009 | 0.025 → 0.025 | 1.208 → 1.185 | 0.045 → 0.043 | 0.211 → 0.800 | 798 → 814 | 0 / 438 |
| liquid: select | 1194 | 0.022 → 0.023 | 0.021 → 0.020 | 0.040 → 0.039 | 1.977 → 2.014 | 0.085 → 0.083 | 0.501 → 0.368 | 485 → 477 | 0 / 1208 |
| liquid: dropdown | 564 | 0.033 → 0.031 | 0.024 → 0.022 | 0.045 → 0.042 | 3.332 → 3.249 | 0.103 → 0.098 | 0.637 → 0.335 | 291 → 299 | 0 / 578 |
| liquid: dialog | 562 | 0.043 → 0.039 | 0.029 → 0.027 | 0.057 → 0.051 | 5.077 → 4.901 | 0.132 → 0.121 | 0.612 → 0.557 | 192 → 199 | 0 / 576 |
| liquid: toast | 2400 | 0.013 → 0.013 | 0.015 → 0.015 | 0.033 → 0.033 | 0.015 → 0.014 | 0.063 → 0.062 | 0.796 → 1.117 | 12821 → 13158 | 0 / 2414 |
| liquid: theme sweep | 1596 | 0.416 → 0.420 | 0.034 → 0.035 | 0.070 → 0.068 | 9.629 → 9.729 | 0.520 → 0.526 | 2.556 → 2.364 | 99 → 98 | 0 / 1610 |
| liquid: tabs | 580 | 0.009 → 0.008 | 0.009 → 0.009 | 0.026 → 0.026 | 0.657 → 0.653 | 0.046 → 0.045 | 0.378 → 0.186 | 1422 → 1433 | 0 / 727 |

Notes:

- "Motion frames" counts frames of the after build since the window
  opened, settle included, over all frames.
- The worst frames of the unchanged scenes moved both ways between runs
  (0.2 to 2.4 ms): other jobs ran on the machine. Their medians agree
  within 0.003 ms.
- With rows in `ui.memo`, paint goes from 0.180 to 0.243: a full frame
  paints kept parts from what they painted, a motion frame paints the
  whole kept tree. Frame CPU still drops four times.

## Phase 0: why frames ran (after build, motion frames on)

| scene | frames | only the clock asked | motion frames | why not |
|---|---:|---:|---:|---|
| liquid (all seven pages) | 7,551 | 7,429 | 0 | the view animates (`animateTo`, `c.animate`) |
| gallery Go, intro | 1,164 | 1,136 | 0 | springs and a timeline through `animateTo` |
| gallery Shuffle | 652 | 638 | 500 | transitions move in motion frames |
| wheel glide | 78 | 72 | 0 | the glide moves the view's scroll offset |
| the turning, spinner, growing and 60-row scenes | — | all but the first frames | all of those | — |

## hillclimb

- `--hash`, 120 frames, the 28 scenes the RFC commit has: before and
  after the same, partial and `--whole`.
- New scenes (`rows_spin`, `memo_spin`, `rows_fade`, `cards_spin`; the view
  runs every 60th frame, the others only animate): with
  `MYZIG_MOTION_FRAMES=0` and without, the same hashes over 240 frames,
  partial and `--whole`.
- Their frame CPU (median of 3 runs, 300 frames), motion frames off → on,
  two interleaved rounds:

| scene | off | on |
|---|---:|---:|
| `rows_spin` | 2.094, 1.864 | **0.201, 0.179** |
| `memo_spin` | 0.919, 0.777 | **0.135, 0.122** |
| `rows_fade` | 2.070, 1.799 | **0.224, 0.226** |
| `cards_spin` | 0.084, 0.080 | **0.063, 0.067** |

- Full frames cost the same. Frame CPU median, before vs after, two
  interleaved rounds: boxes 0.095/0.098 vs 0.090/0.095, text
  0.214/0.239 vs 0.223/0.226, layout 0.139/0.129 vs 0.117/0.110,
  `rows_hover` 1.989/1.766 vs 1.699/1.744, `memo_hover` 0.932/0.830 vs
  0.792/0.736.
- The labeled run is in `history.jsonl` ("motion frames: ...").

## Size (`zig build size -Doptimize=ReleaseSmall`)

| app | before | after | delta |
|---|---:|---:|---:|
| counter | 835,256 | 843,144 | **+7,888** |
| hello | 975,624 | 977,416 | +1,792 |

- The first build was counter +17,352. Trimmed: one function per kind of
  track, so an app links only the kinds it makes; size tracks link the
  motion frame's layout only when tracked; `trackWith` keeps its value in
  `motion`'s store and is not inlined; check mode only in tests and Debug
  builds; a frame's cause compares input and theme byte for byte.
- counter's buttons fade with a track, which links the motion frame
  path. Built with the button on `c.animate` (measured, not kept),
  counter is +2,544: phase 0 and the frame split. The button's track is
  the other 5.3 KB.
- **The phase 1 goal (counter within 2 KB) is missed.** Kept because the
  button hover is the most common fade in a big view, and the RFC's risks
  name this cost.

## Decisions

- **Phase 3, layout tracks:** done for `.width`, `.height` and `.grow`. A
  motion frame lays the kept tree out again only when a size changed.
  With `ui.memo` parts or islands shown, a moving size makes a full frame:
  kept parts lay out from what they kept. `offset` and `collapse` are not
  tracks; transitions and toasts still size from the view.
- **Phase 4, liquid and scroll momentum:** not done. Liquid's frames are
  render-bound: build and layout are 1.3% to 2.6% of them, and no liquid
  frame qualifies. The wheel glide qualifies by cause in 72 of 78 frames;
  its build and layout are 0.27 ms of a 1.4 ms frame. A glide below the
  view needs scroll offsets no view reads, a larger change; deferred.
- **Phase 5, islands:** partial. `ui.memo` parts record their uses and use
  them again when kept. A frame with a retained island shown is a full
  frame (`island_paint.zig` paints from what it kept). Island widgets
  fade with `motion.fade`, the same approach as the tracks, so they look
  as immediate ones frame for frame; they do not take tracks by handle.
- Frames with a web view shown are full frames: web views are placed,
  and their covers drawn, after a full frame.
