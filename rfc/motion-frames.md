# RFC: frames that only animate don't run the view

Status: built (2026-12-19), phases 0 to 3; 4 not done; 5 partial.
Results and decisions in
[hillclimb/notes/motion-frames-2026-12-19.md](../hillclimb/notes/motion-frames-2026-12-19.md):

- Phase 0: `c.stats.cause`, `c.seen.counts`.
- Phase 1: paint tracks, motion frames, check mode in `ui.Tester`.
  Button, list and table row hovers, `ui.spinner`, popover and listbox
  fades use tracks. 3,000 rows + a turning box: 2.12 → 0.25 ms a frame
  (goal 0.3). Hashes unchanged. counter +7.9 KB, not within the 2 KB
  goal: the button's track links the motion frame path (5.3 KB of it).
- Phase 2: transitions move in motion frames (60 rows reversed: no view
  after the first frame).
- Phase 3: `.width`, `.height`, `.grow` tracks; the motion frame lays out
  the kept tree (3,000 rows + a panel growing: 2.08 → 0.89 ms). Not
  `offset` or `collapse`; a full frame where `ui.memo` parts are shown.
- Phase 4: not done. Liquid is render-bound (build and layout 1% to 3%);
  the wheel glide's offsets are read by the view.
- Phase 5: `ui.memo` parts keep their tracks. Frames with a retained
  island or a web view shown are full frames; island widgets fade with
  `motion.fade`, the tracks' approach.

Related: [retained UI](retained-ui.md) ("Animation below the view"),
[liquid](liquid.md).

## Why

myzig's native UI is immediate. Every frame runs the view, builds every
box, lays the tree out and paints it. That holds for frames nothing asked
for but an animation:

- a spinner turning, a hover fading out, a switch's knob sliding;
- a dialog or menu springing open after the click;
- boxes moving to their new places (`motion.transition`);
- a wheel's notch gliding.

In such a frame the state is the same as in the last one. Only time
moved. The view runs anyway, because widgets read animated values
(`c.animate`, `motion.animateTo`) and write them into styles.

Rune's rule is the opposite: "Views never run just to animate." This RFC
asks what that rule would save in myzig, and how to get it without
leaving immediate mode.

**The short answer.** For most screens the win is small: build and
layout are 1% to 17% of an animating frame, often under 0.05 ms. The
CPU renderer or the GPU dominate. The win is large in one case: a big
view (thousands of boxes) with a small thing moving. There a prototype
motion frame costs 0.20 ms against 2.23 ms, with identical instances.

## Goals

- A frame that only animates runs no view code and no layout. It paints
  the last frame's tree with values sampled at this frame's time.
- Its instances are exactly those a full frame would make. Renderers,
  `damage.zig` and the CPU twin see no difference.
- **Opt-in per animated value**, inside today's immediate API. Views
  that read animated values keep working, and keep running.
- Every backend at once: the path lives in `ui/frame.zig`, which every
  surface and `ui.Tester` call.
- Apps that never use it pay nothing (`counter`, `hello` measured).

## Non-goals

- A render thread, or presenting while the main thread is busy (Rune's
  `ThreadedPresenter` and `PoseOnly` lease).
- Replacing immediate mode. Retained islands stay the way to skip the
  view for state changes ([retained UI](retained-ui.md)).
- Making the renderer cheaper. Where render dominates (below), this RFC
  saves nothing visible.

## What Rune does

Rune (MIT, read at `/home/user/anomalyco/rune`) splits a frame in two.
`ARCHITECTURE.md` ("One frame") and `PLAN.md` §2, §3 describe it.

**Commit**, only when something asks:

- Triggers: app state changed, a layout read changed, the viewport
  resized, or a virtual list's window moved.
- The view runs and returns an `El` tree. It is flattened into the
  retained node array, text is shaped, and Taffy lays it out **at the
  target state**.
- `apply` reconciles `rune_motion::Scene` from the result. A paint
  property gets a track only when its value changes, starting from what
  was last drawn (`paint/tracks.rs`, `commit_paint`). Unchanged
  properties need no track at all.
- Layout rects animate per edge (`Scene::set_frame`). A stationary edge
  gets no motion. Children are laid out at the target.
- Presence: exiting nodes stay mounted until their opacity reaches 0.

**Motion and paint**, every drawn frame (`step_motion` then `build`):

- `Scene::frame()` advances every track. A track is an analytic segment
  (`layer.rs`): `value(t) = target + offset(t - t0)`, closed form for
  springs, tweens, decay and keyframes.
- Retargeting keeps exact position and velocity. "Merge" replaces the
  layer (SwiftUI); "additive" pushes another layer (Core Animation).
- Also stepped without the view: scroll momentum (`step_scroll`), growth
  stacks (rows easing their heights, positions derived from the heights
  above), streaming text reveals, text flights, loops, `Live<T>` and
  `Tween<T>` bindings (values set from app state or other threads,
  sampled at render time).
- Tracks waiting on a delay sleep, and wake the window at their start.
- Then paint emits the whole instance stream and the hit lists from the
  presented values. Hits follow what is drawn.

**What it costs them.** Rune's own measurements
(`research/33-real-bottlenecks.md`, `research/38-view-rerun-and-commit-cost.md`):

- In real apps the frames that miss 8.3 ms re-run a whole view after a
  small change. Shaping is 0% to 3.5% of busy time, Taffy 0% to 7.4%.
- Motion upkeep (`Scene::present_dirty`, `Scene::phase`) is 2% to 12.5%.
- Paint re-emits every visible glyph each frame: 21% to 37% of a scroll
  frame. Their next floor is paint, not the view.
- Arbitrary view helpers still need `memo`. Rust, like Zig, evaluates
  arguments eagerly and cannot tell what a helper read.

So Rune pays the view only on commits. Animation frames cost motion
stepping plus a full paint. That is the model this RFC sizes for myzig.

## What myzig does today

- `ui/frame.zig`'s `run`: build (up to four passes), layout, paint,
  commit hits. `c.stats` times build, layout and paint.
- A frame is asked for by input, a resize, `Window.redraw()`, a hot box
  that changed, `c.animating` or `c.frame_in`. Each surface (`linux/`,
  `windows/`, `web/`, `ui/surface.zig`) only schedules: all call
  `frame.run`.
- Animated values return to the view:
  - `Context.animate` (exponential approach, 45 call sites in `src/ui`):
    hover, focus and press fades, a switch's travel, a progress bar.
  - `motion.animateTo`, `animateColor`, `pose`, `keyframes`, `timeline`,
    `loop` (16 sites in `src/ui`, 40 in `plugins/liquid`).
- Some already sample in paint: `motion.transition`'s position offsets
  (`offsetOf`) and exit copies (`exitPose`) advance their channels at
  `c.time` inside `paint_motion.zig`. They are paint-time tracks, gated
  on the box being built this frame.
- Views read animated values in ways a paint pass cannot redo:
  - mixed into colors by arbitrary functions (`widgets.checkLook`);
  - in branches (`collapsible.zig`: `if (p > 0.5) "chevron.down"`);
  - as sizes that change layout (toasts' height, liquid's label width,
    `progress`'s `grow`);
  - as effect params (liquid's glow, press, swell).

## Measurements

A throwaway bench drives real views through `ui.Tester` and draws each
frame with the CPU renderer, only what changed, as hillclimb does.

- `-Doptimize=ReleaseFast`, Linux container, 4 cores.
- 1280 × 800 at 2x. `dt` 1/120 s.
- Each scene: settle, an interaction (a click, a wheel notch, a list
  reversed), then every frame while `c.animating`. Four interactions.
- Times in ms, medians of those frames. "b+l share" is build plus
  layout over the mean whole frame, render included.

| scene | frames | build | layout | paint | render (CPU) | b+l share | boxes |
|---|---:|---:|---:|---:|---:|---:|---:|
| 176 cards, a box turning (`motion.loop`) | 480 | 0.013 | 0.021 | 0.132 | 0.370 | 6.6% | 377 |
| gallery motion page: Go (6 springs) | 708 | 0.011 | 0.010 | 0.017 | 0.065 | 15.1% | 183 |
| gallery: Shuffle (transitions) | 568 | 0.011 | 0.010 | 0.017 | 0.146 | 11.0% | 183 |
| gallery: Play the intro (timeline) | 288 | 0.011 | 0.013 | 0.017 | 0.099 | 14.7% | 183 |
| 60 rows reversed, `transition` | 652 | 0.022 | 0.014 | 0.059 | 3.202 | 1.2% | 182 |
| 1,000 rows, a wheel notch gliding | 72 | 0.160 | 0.134 | 0.050 | 1.423 | 16.9% | 3,002 |
| liquid: switch | 424 | 0.011 | 0.011 | 0.033 | 1.494 | 1.8% | 100 |
| liquid: select opens and closes | 1194 | 0.026 | 0.026 | 0.049 | 3.387 | 1.4% | 336 |
| liquid: dropdown menu | 564 | 0.039 | 0.030 | 0.052 | 5.092 | 1.5% | 338 |
| liquid: dialog | 562 | 0.053 | 0.034 | 0.064 | 9.032 | 1.0% | 343 |
| liquid: toast | 2400 | 0.017 | 0.020 | 0.040 | 0.017 | 1.1% | 330 |
| liquid: theme sweep (page turn) | 1596 | 0.516 | 0.040 | 0.077 | 20.95 | 2.0% | 280 |
| liquid: tabs | 580 | 0.012 | 0.012 | 0.033 | 0.805 | 3.2% | 110 |
| 3,000 rows + a box turning | 480 | 1.487 | 0.483 | 0.221 | 0.275 | 80.1% | 33,012 |
| the same, rows in `ui.memo` | 480 | 0.498 | 0.240 | 0.184 | 0.271 | 61.7% | 33,012 |

Notes:

- The toast's median render is 0.017 ms: most of its frames change
  nothing (it waits on its timer). Its mean render is 5.75 ms.
- The sweep's build is 0.5 ms because the turning page is drawn twice.
  Its render (a full-window shader on the CPU) is 40 times that.
- On GPU backends "render" becomes encoding, about 0.02 to 0.3 ms
  (`docs/architecture-rendering.md`). Build and layout are then a larger
  share, but still under 0.1 ms below a few thousand boxes.

### A prototype motion frame

The bench also ran a motion frame by hand, through a temporary export of
`paint.zig` (reverted). It keeps the last frame's nodes, writes the
turning box's transform, then runs selection, paint and `commitHits`.
Each motion frame was compared with a full frame at the same time.

| scene | motion frame | full frame | instances identical |
|---|---:|---:|---:|
| 176 cards + turning box | 0.129 | 0.166 | 240 / 240 |
| 3,000 rows + turning box | **0.202** | 2.226 | 240 / 240 |
| 3,000 rows in `ui.memo` + turning box | 0.162 | 0.962 | 240 / 240 |

### What the numbers say

- **Liquid, the gallery, transitions:** 20 to 90 µs of build and layout a
  frame. Render is 1 to 20 ms on the CPU. Skipping the view is not
  visible here. The CPU renderer and effects are where these frames go.
- **Big immediate views:** a spinner, a hover fade or a toast over 3,000
  rows costs 2.2 ms a frame, 80% of it the view. A motion frame is 11
  times cheaper. `ui.memo` already takes it to 0.96 ms; a motion frame
  still saves 0.8 ms.
- **Battery:** an idle-looking window with a spinner runs its view 120
  times a second. Motion frames make that paint only.
- **Paint becomes the floor** (0.13 to 0.22 ms here), as Rune found.
  Damage-aware paint is a later, separate step.

## Design options

### (a) Tracks: animated properties the view does not read

A widget declares a property of a box and its target. The value lives in
a track, sampled into the box's style just before paint.

```zig
const card = c.open(.{ .radius = 12, .background = th.surface }, "card");
ui.motion.track(c, card, .opacity, if (s.open) 1 else 0, .snappy);
ui.motion.track(c, card, .y, if (s.open) 0 else 12, .snappy);
ui.motion.trackColor(c, card, .background, if (hovered) th.hover else th.surface, .approach(20));
ui.motion.spin(c, icon, 1.0); // a rotation from the clock: a spinner
```

- Returns nothing. A value the view cannot read cannot make a frame
  depend on it.
- `.approach(speed)` is a new `Animation` kind: `Context.animate`'s
  exponential approach, by time.
- Alone, tracks save nothing: the view still runs every frame. They are
  what makes (b) possible.

**Trade-off.** Clean, but a widget whose look is an arbitrary function
of the value (`checkLook(t, hover)`) cannot be written as a few
property targets.

### (b) Motion frames: keep the tree, replay paint

`frame.run` decides, before building, whether this frame only animates:

1. Nothing but animation asked for it: no input, resize, `redraw()`, hot
   change, or signal flush pending.
2. In the last full frame, every animation came from tracks.
   `animationFrame()`, `c.animate`, `animateTo` and `loop` set a second
   flag, `c.view_animating`. Any of them forces full frames.
3. No track that a view listens to settled (`motion.arrived`).

Then it keeps last frame's nodes and arena, samples each track into its
box's style, runs paint, hits and web view placement, and stops.

**Trade-off.** Correct only when nothing the view computed depends on
time. Condition 2 is checked by the runtime, not trusted to the app.

### (c) Extend retained islands

Islands already skip the view for state changes. The retained RFC plans
"a running animation paints, and may lay out, but runs no binding".

**Trade-off.** It covers only island boxes. Today's widgets and
`plugins/liquid` are immediate. Island boxes would need the same tracks
anyway, keyed by their handles.

### (d) Infer it: replay last frame's `animateTo` calls

Rejected. The runtime knows a channel's value, not what the view did
with it (a color mix, a branch, a size).

### Recommendation

**(a) and (b) together, one table, used by (c) later.** Tracks are the
API; the motion frame is how immediate views benefit; islands reuse the
tracks. For views whose look is a function of one value, a track may
carry a small pure function run at sample time:

```zig
const Look = struct {
    th: ui.Theme,
    fn apply(l: Look, t: f32, n: *ui.Node) void {
        n.style.background = l.th.text.alpha(0.05 * t);
    }
};
ui.motion.trackWith(c, head, "hover", if (it.hovered) 1 else 0, .approach(20), Look{ .th = c.theme }, Look.apply);
```

- The data is copied into the track (at most 48 bytes, checked at
  comptime). Zig has no closures; this is `plugins/signals`'
  `effectWith` shape.
- `apply` writes only the node it was given. It may not allocate.

## How it fits immediate mode

| concern | rule |
|---|---|
| widget reads an animated value | allowed; the frame is a full one (`view_animating`) |
| structure depends on a value (`p > 0.5`) | use a flag in state, or keep reading: full frames |
| layout depends on a value (size, `grow`, `collapse`) | a track marked `.layout` makes the motion frame re-run layout on the kept tree; the view still does not run (phase 3) |
| hit testing during motion | paint records hits (`hit.zig`), with inverse maps for transforms: hits follow what is drawn, as today |
| `Context.rects` (places by id) | unchanged when layout does not run; re-recorded when it does |
| damage | unchanged: `damage.Differ` compares instances |
| overlays anchored to a moving box | placed in layout; a `.layout` track re-places them, a paint track does not move the anchor's rect |
| assistive technology | the tree is built by the view; motion frames keep it, as frames at rest do |
| input during motion | a full frame; channels are sampled by time, so values continue |
| memo parts | a part whose only animations are tracks stays kept (today it runs again) |

**Time, not frames.** Tracks must be idempotent at a time. `motion`'s
channels are (`advance(c.time)`). `Context.animate` steps by `dt` per
call. Its closed form is `target + (v0 - target)·e^(-speed·Σdt)`, which
equals the stepped value under any `dt` but its 0.1 s clamp and f32
rounding. Migrated fades may differ by a unit in the last place.

**Sweeps.** `motion_store.sweep` and `Context.anims` forget values not
asked for in 120 frames. Motion frames stamp their tracks as asked.

## Migration

| user | today | with tracks | expected win |
|---|---|---|---|
| hover, focus, press fades (`c.animate`, ~38 sites) | value mixed into colors in the view | `trackWith` on the box | large in big lists, nil elsewhere |
| `ui.spinner`, caret | `frameIn` steps, view reads time | `spin`, a blink track | none per frame; fewer full frames |
| overlay fade-in (`overlay_base.fadeIn`) | opacity from the view | `.opacity` track | small |
| `motion.transition` position and exits | sampled in paint already | eligible once "built this frame" accepts kept boxes | b+l of the list |
| transition `size`, `collapse`, toasts' height, `progress` | sizes from the view | `.layout` tracks (phase 3) | layout still runs |
| liquid button, switch, select (scale, glow, press, gx, gy) | transform and effect params from the view | transform tracks, effect-param tracks | under 0.05 ms; render-bound |
| liquid sweep, waves | the page drawn from `c.time` | a clock param on the effect | none: 20 ms of render |
| wheel glide, momentum | offset moved before the view | offsets moved without the view where no view reads them (`layout_scroll.zig`) | up to 0.3 ms at 1,000 rows; not for virtual lists |

Liquid is last. Its frames are render-bound, and its looks read many
values at once. Migrating it buys code churn, not frames.

## Correctness

- **One source of instances.** A motion frame calls the same `paint.zig`
  on the same nodes. Renderers, the CPU twin and `damage.zig` cannot
  tell the difference.
- **Check mode.** `ui.Tester` runs, by default in tests, a full frame
  after each motion frame at the same time, into a scratch buffer. It
  compares instances and hits byte for byte, and panics naming the first
  differing box. Every widget test becomes an equivalence test.
  `MYZIG_MOTION_CHECK=1` does the same in apps.
- **`MYZIG_MOTION_FRAMES=0`** turns the path off, as `MYZIG_PARTIAL=0`
  does for damage.
- **hillclimb.** Existing scenes do not opt in: their `--hash` is
  unchanged, with and without `--whole`. New scenes (`rows_spin`,
  `rows_fade`, `cards_spin`) must hash the same with
  `MYZIG_MOTION_FRAMES=0` and without.
- **Time control.** `ui.Tester`'s `time` and `dt` drive tracks as they
  drive channels; `advance` and `settle` work unchanged. `settle` stops
  on `c.animating`, which tracks set too.
- **Idle.** `tests_idle.zig`'s checks hold: a settled window has no
  tracks moving and asks for no frame.

## Pay-for-use

- `frame.run` calls the motion path through a pointer installed by the
  first `track` call, as `c.island.fns` installs islands. An app that
  never tracks links none of it.
- But `ui.button`'s hover fade would track. Then `counter` links it.
  Budget: at most 2 KB in `counter` with `-Doptimize=ReleaseSmall`,
  measured at each phase.
- The track table is one array of 32-byte entries plus function data,
  cleared by each full frame. No allocation in a motion frame.

## Phases

Each phase reports hillclimb before and after, `--hash` unchanged,
`zig build test` and `-Dportable=true`, and `counter`/`hello` sizes.

0. **Count.** `FrameStats` gains why a frame ran (input, resize,
   redraw, hot, animation, timer) and `view_animating`. hillclimb and
   the inspector report how many frames would qualify. Goal: numbers
   from the gallery, liquid and `examples/notes` before building more.
1. **Paint tracks and motion frames.** Opacity, x, y, scale, rotation,
   background, border and text color, `spin`, `trackWith`. The path in
   `frame.zig`, check mode in `ui.Tester`. Migrate `ui.button`, list and
   table row hovers, `overlay_base.fadeIn`. Goal: a `rows_spin` scene at
   or under 0.3 ms a frame (2.2 ms today, prototype 0.20 ms); hashes of
   every existing scene unchanged; `counter` within 2 KB.
2. **Transitions in motion frames.** Kept boxes count as built for
   `offsetOf` and `keep`; enter poses become tracks. Goal: the 60-row
   shuffle runs no view after its first frame.
3. **Layout tracks.** Width, height, `grow`, `offset`, `collapse`. The
   motion frame lays out the kept tree; text keeps its measures
   (`layout_cache.zig`). Goal: a toast over 3,000 rows at or under
   layout plus paint (about 0.7 ms against 2.2).
4. **Optional, if phase 0 shows frames to save:** liquid's transform
   and effect-param tracks; scroll offsets without the view for boxes no
   view reads; `ui.memo` parts that stay kept while their tracks move.
5. **Islands.** Island boxes take tracks by handle. The retained RFC's
   "Animation below the view" is done by the same table.

## Risks

- **Stale frames.** A view that reads time some other way (`c.time`,
  its own clock) in a frame that qualified would show a stale value.
  Condition 2 catches every myzig API; `c.time` reads are not caught.
  Check mode catches them in tests. A debug build could also poison
  `c.time` during motion frames.
- **Two paths.** Every feature that touches the tree must work on a kept
  tree: islands, overlays, web views, selection, the inspector. Check
  mode is the guard; the list of conditions is the escape hatch.
- **Kept arena.** Text and gradients point into the frame's arena. A
  motion frame must not reset it, or allocate into it.
- **Little gain for most apps.** Build and layout are under 0.1 ms on
  most screens measured. The work pays only for big views and for
  battery. Phase 0 decides whether phases 2 to 4 happen.
- **Rounding.** Migrated `c.animate` fades may change a pixel mid-fade
  by a unit. Tests that compare such frames exactly are updated once.
- **Binary size.** Core widgets pulling in tracks grows every native
  app slightly.

## Open questions

- Should `Context.animate` itself become time-based (closed form), so
  that all 45 sites are idempotent before any is migrated?
- Rune lays out at the target and animates rects per edge. myzig's
  `transition` already does this for positions. Should size
  transitions do the same, instead of re-running layout (phase 3)?
- Effect params: does a track write into the effect's rows in the
  kept arena, or does `ui.Effect` gain animatable fields?
- Should a qualifying frame driven by `c.frame_in` (a caret blink) be a
  motion frame too? It runs twice a second; the saving is nil.
- Is check mode affordable on by default in `ui.Tester`? It doubles the
  cost of animated test frames.
- Should a motion frame paint only damaged subtrees? Rune's next floor
  is paint (21% to 37% of a scroll frame); ours is 0.13 to 0.22 ms here.

## Reproducing the measurements

The bench was throwaway (not committed). It is a package beside the
checkout depending on myzig by path, with `examples/liquid/main.zig`'s
`State`, `examples/gallery/motion.zig`'s `MotionPage` and
`hillclimb/src/rows.zig` as modules. Per scene:

```zig
t.dt = 1.0 / 120.0;
t.settle(3);
try t.clickText("Notifications"); // the interaction
while (t.ctx.animating) {
    t.frame();
    // c.stats: build_ms, layout_ms, paint_ms; then damage.drawCpu(..., false)
}
```

The prototype motion frame needed `paint.zig` and `selection.zig`
exported from `ui.zig` for the run, then reverted.
