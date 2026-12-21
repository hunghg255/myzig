# Native UI performance

Views are immediate mode: the view runs on every frame and builds the
whole tree again. A [retained island](retained.md) is the other mode: its
boxes are made once. Immediate is cheap for two reasons:

- A frame is only built when something happens: input, a resize, an
  animation, a request from outside the view.
- What is expensive is kept across frames:

| What | How it is kept |
|---|---|
| **Layout** | each text box's text, width and last two wraps, by its id (`layout_cache.zig`, after mygo's layout cache) |
| **Text layouts** | cached by string and style; glyphs rasterized once into the glyph atlas |
| **Glyph instances** | each line of plain text's, by its box's id and row, while it is drawn as it was or only moved up or down (`paint_glyphs.zig`) |
| **Pictures** | decoded once and packed into the image atlas |
| **Rows out of view** | measured once, then only placed until they come into view |
| **The frame's memory** | an arena reset each frame; strings in 16 KB blocks |
| **Control animations** | values kept by widget id |
| **Drawing** | one instanced draw call a frame on the GPU (see [Rendering](rendering.md)) |

**Layout**

- A box whose text is as it was, as most are, asks the text system
  nothing. One whose text changed allocates nothing.
- Within a frame, a box measured again at the same width is as it was.
  Deep trees are measured once, not once per level around them.
- A row of a clipped column that lies out of view is measured, not
  arranged. Its children are arranged when it scrolls into view.
- A focused text field out of view is still arranged, with the rows
  around it, so the caret and input methods keep their place.
- Every 60 frames, entries unused for more than two frames are discarded.
  The sweep drains all expired entries, so continuous scrolling builds no
  backlog. If scratch allocation fails, it still removes a small batch.

**Text layouts**

- Printable ASCII has an exact fast path on macOS (`shaper.zig`, tested
  to match CoreText's shaping).
- Where DirectWrite or HarfBuzz shapes, simple text has a fast path too
  (`text_simple.zig`). Each character, pair and context symbol is
  learned once from the engine. Tests check it places glyphs as the
  engine does.
- A font is kept for each size text is shown at. Past 256 of them, a
  frame lets them all go and starts over, rasterizing its glyphs again.
  That happens with sizes that change every frame, as a zoom slider
  gives.

**Glyph instances**

- A line drawn as in the last frame, or only moved up or down, is
  painted from that frame's glyph instances. Paint looks up no sprite
  and works out no subpixel bin for it.
- It is replayed only when its text, style, x, color, the scale, the
  fonts and the glyph atlas are as they were.
- Lines with spans, and lines their clip cuts, are painted anew.
- Replayed instances are bit for bit those paint makes
  (`tests_paint_glyphs.zig`).
- Emitting every glyph again was most of paint: 60 to 80% of it on the
  hill climb's text scenes, as [Rune](https://github.com/anomalyco/rune)
  measured. Replaying halves paint on scroll, layout, caret and list.

**Pictures**

- The image atlas starts at 512 pixels a side and doubles as pictures
  need, up to 2048.
- Where the GPU draws (Metal, Direct3D 11), pictures go straight to its
  texture. No copy of the atlas stays in memory.

**The frame's memory.** Strings made with `c.print` and `c.alloc()` cost
a bump of a pointer.

- `c.print` and text boxes copy their strings into 16 KB blocks, reset
  each frame. A short string costs a copy, not an allocation.
- A new box is written in place, not built on the stack and copied.

**Control animations.** Every 120 frames, values unused for more than 120
frames are discarded in one sweep. Scrolling past buttons does not pile
up old hover and press states. If scratch allocation fails, the sweep
still removes a small batch.

## Immediate or retained

| | Immediate view | [Retained island](retained.md) |
|---|---|---|
| The view runs | every frame | once |
| A change reaches the screen by | the view running again | a signal and its binding |
| Cost of a frame | grows with the boxes built | grows with the boxes that changed |
| Widgets | all | boxes, text, buttons, fields, form controls, selects, menus |
| Best for | most views, and long lists with `ui.list` | thousands of rows that stay, changing little |

- Start with an immediate view. It is the simplest, and it is fast enough
  for most windows.
- Reach for `ui.list` when a list is long. It builds only the rows in view.
- Reach for [`ui.memo`](memo.md) when rows or cards change one at a
  time. It keeps a part of the view while its deps stay, with no new code.
- Reach for an island when every row must exist at once and each frame
  changes few of them. A hover over 3,000 rows is the example.
- Both can share a window: an immediate toolbar setting signals that an
  island reads. [The invoices example](../../examples/retained/main.zig)
  does that.

## Writing fast views

- Show long collections with a virtual [list](lists.md) (`ui.list`, after
  GPUI's `uniform_list`), a table or a grid view. They build only the
  rows in view, so 100 000 rows cost what 30 do.
- Keep ids stable with `ui.key` or `c.keyed` for items of a collection.
  Their state (hover, focus, animations) then follows them.
- Set `c.changed` only when an interaction changed state. Each one builds
  the frame again (`FrameStats.passes`).
- Ask for pointer moves (`c.wants_moves`) and the wheel (`c.wants_wheel`)
  only in views that follow them, as a graph does. Without them, moving
  the pointer over a still view builds frames only when what is under it
  changes.
- Do work outside the view. The view reads the state; it does not compute
  it. Work from other threads reaches the main thread through the event
  loop and asks for a frame.

## Out of sight

While nothing of a window shows, myzig draws no frames for it. Browsers
do the same for pages out of sight, and Apple asks it of Mac apps.

- "Out of sight" means, on macOS: hidden, minimized, on another Space, or
  entirely covered by other windows. In a browser: a tab in the
  background.
- The view does not run, drawings are not painted, and the frames an
  animation or a timer asks for wait.
- As soon as some of the window shows, it draws once, with everything
  that changed meanwhile. Until then the screen shows its last frame, for
  about a refresh.
- A frame still builds after input, such as keys typed into a key window
  another app's window covers. It also builds for assistive technology,
  and for a snapshot (`--myzig-snapshot`), so that it shows the window as
  it is now.
- Windows and Linux do not tell myzig when a window is out of sight.
  There it draws as it always did.

What this means for motion:

- **What myzig animates goes on from where the time puts it.** Springs,
  curves on their way, loops, keyframes and timelines run on `c.time`,
  the clock, not on a count of frames. Ones running when the window went
  out of sight are further along, or done, when it shows.
- **A target that changed out of sight animates when the window shows.**
  The view first sees the new target then. The value moves to it from
  where it was, as a CSS transition does for a change made in a hidden
  tab.
- **Compute your own motion from the time, not from frames.** A start
  time taken in the first frame that draws, or a count of frames, starts
  over when the window shows. It plays what happened meanwhile as if it
  just began.

Take the time from when the state changed, in the code that changes it.
Then the view shows a change made out of sight as done:

```zig
/// Eases from one value to the next over 400 ms, by the clock.
const Counter = struct {
    from: f32 = 0,
    to: f32 = 0,
    changed: f64 = 0, // ui.clock.now() when it changed

    const ease = 0.4;

    fn at(n: Counter, t: f64) f32 {
        const p: f32 = @floatCast(@min((t - n.changed) / ease, 1));
        return n.from + (n.to - n.from) * ui.motion.Easing.at(.ease_out, p);
    }
};

// Where the count changes, outside the view:
const now = ui.clock.now();
app.count = .{ .from = app.count.at(now), .to = @floatFromInt(n), .changed = now };
win.redraw();

// In the view:
const value = app.count.at(c.time);
if (c.time - app.count.changed < Counter.ease) c.animationFrame();
```

- **Keep work out of the view.** Polling, saving, or starting jobs from
  the view, from a timer it asks for, or from a drawing waits while the
  window is out of sight. Run such work from the app: a thread, or a
  timer of the app (`myzig.App.after`). Show what it does by asking the
  window for a frame (`redraw`).

## Measuring

`c.stats` (`ui.FrameStats`) holds the last frame's costs: build, layout
and paint in milliseconds, the passes, the boxes and the instances. The
[inspector](inspector.md) graphs them for the last 60 frames.

### The HUD

`ui.perfHud(c, &s.hud)`, last in the view (after the inspector and the knobs panel), shows over the window what
the inspector shows beside it, in every build: frames a second, the last
90 frames' costs, and the app's memory (what the system counts against
it: macOS's physical footprint, Windows's private bytes, Linux's
anonymous resident memory), its resident memory and peak, CPU, threads
and open files, read once a second (`ui.procstat.usage()`).
Ctrl+Alt+Cmd+P on macOS, Ctrl+Alt+Shift+P elsewhere, shows and hides it.
Hidden it costs a key check.

### Knobs

`s.knobs.number("spring.stiffness", 300, .{ .min = 50, .max = 1000 })`
reads a value where a constant was; `choice` and `toggle` read labels and
switches. `ui.knobsPanel(c, &s.knobs)`, last in the view, opens on
Ctrl+Alt+Cmd+K (Ctrl+Alt+Shift+K) at the window's right: the knobs by
group (what comes before the first dot), a filter, a slider, segments or
a switch each, Reset, and Copy, which puts the values that differ from
their defaults on the clipboard to write back into the code. As the
inspector, the panel is in debug builds only; elsewhere a knob is its
default.

### The frame log

```sh
MYZIG_FRAME_LOG=/tmp/frames.jsonl zig-out/bin/gallery
```

```json
{"frame":42,"window":"7f3a…","t":1.204,"dt_ms":16.7,"cpu_ms":0.41,"ms":{"build":0.08,"layout":0.12,"paint":0.15,"total":0.35},"passes":1,"nodes":812,"instances":1201,"lines":{"used":300,"shaped":3},"arena_bytes":65536,"damage":{"px":4800,"rects":2,"of":1152000},"allocs":{"build":[3,512],"layout":[0,0],"paint":[1,96]}}
```

`MYZIG_FRAME_LOG=path` writes one JSON line per frame of native UI. It
shows tools and agents what frames cost without a profiler.

| Field | |
|---|---|
| `frame`, `window` | the line's number, and which window's frame it is |
| `t`, `dt_ms` | seconds since the first line, milliseconds since the last |
| `cpu_ms` | the thread's CPU time for build, layout and paint |
| `ms` | each phase's wall time, as `c.stats` holds it |
| `passes`, `nodes`, `instances` | as `c.stats` |
| `lines` | lines of text the frame used, and those shaped anew rather than found in the cache |
| `arena_bytes` | the frame's arena |
| `damage` | pixels a renderer drawing in part redraws, the rectangles, and the frame's pixels; `rects` 0 with `px` equal to `of` is a frame drawn whole |
| `allocs` | per phase (build, layout, paint), the allocations made through the context's and the text system's allocators and the bytes they asked for; a frame where nothing changed makes none |

- It is a debug tool like the [inspector](inspector.md). It is compiled in
  Debug builds and with `-Dinspector=true` only, so a release pays nothing.
- The renderer's own time is not in it: it draws after the frame, in the
  window's surface. The hill climb measures it.
- Every window and `ui.Tester` write to the one file. It is made anew
  when the first frame comes.
- Browsers have no environment to read it from.

The benchmarks are hill-climbed. [`hillclimb/`](../../hillclimb/README.md)
is a terminal app, built on myzig as a library. It renders the same
scenes through myzig's frames and through mygo's, without a window, and
records every run in `hillclimb/history.jsonl`:

```sh
cd hillclimb
zig build run                                  # every scene, myzig and mygo
zig build run -- --label "what changed"        # name the run in history.jsonl
zig build run -- --scene text,list --only myzig --frames 600 --repeat 5
zig build run -- --only myzig --hash           # and hash the CPU renderer's pixels
```

- Each scene runs 30 frames of warm-up, then 300 measured, three times.
- The run with the lowest median frame is kept. It is compared with mygo,
  with myzig's previous run and with its best.
- Changes within 5% are noise.

Performance work is done this way:

- Run before and after, keep changes that climb, and label runs.
- Never trade correctness for speed. Fast paths come with tests proving
  they match the slow path. `--hash` proves a faster CPU renderer draws
  the same pixels.

The scenes:

- **boxes**: 600 rounded, shadowed boxes moving and changing color.
- **text**: 300 labels whose numbers change every frame.
- **scroll**: a plain column of 1000 rows, clipped, moving every frame.
- **list**: a virtualized list of 100 000 rows, scrolled every frame.
- **dashboard**: 12 cards of text, a large number and a progress bar.
- **layout**: nested rows and columns that wrap, resized every frame.
- **rows_…** (`rows_*`): 3,000 rows built every frame: a hover moves, rows are
  filtered, sorted, searched or paged.
- **kept_…** (`kept_*`): the same rows in a retained island, as mygo keeps them.
  **kept_scroll** is scroll's column in an island.
- **memo_…** (`memo_*`): the rows built every frame, each in a
  [`ui.memo`](memo.md). Its [cost](memo.md#cost) is on its page.

## Results

On Linux, an Intel Xeon at 2.10 GHz with 4 threads. Both frameworks'
CPU renderers draw only what changed. Zig 0.17.0 against mygo
v1.0.0-beta.4, medians per frame in milliseconds:

| scene | myzig | mygo | myzig is |
|---|---:|---:|---:|
| boxes | 0.134 | 0.950 | 7.1× faster |
| text | 0.351 | 7.126 | 20× faster |
| list | 0.081 | 0.877 | 11× faster |
| dashboard | 0.054 | 0.988 | 18× faster |
| layout | 0.154 | 0.197 | 1.3× faster |
| kept_scroll | 0.083 | 0.182 | 2.2× faster |
| kept_hover | 0.012 | 0.070 | 5.8× faster |
| kept_filter | 6.08 | 292.3 | 48× faster |
| kept_sort | 0.786 | 2.783 | 3.5× faster |
| kept_search | 3.13 | 8.43 | 2.7× faster |
| kept_page | 0.954 | 1.281 | 1.3× faster |

The same rows built every frame, against mygo's kept rows:

| scene | myzig, immediate | mygo, kept | myzig is |
|---|---:|---:|---:|
| scroll | 0.344 | 0.264 | 0.77× |
| rows_hover | 2.228 | 0.072 | 0.03× |
| rows_filter | 2.499 | 284.5 | 114× faster |
| rows_sort | 2.115 | 2.196 | 1.04× |
| rows_search | 2.004 | 8.268 | 4.1× faster |
| rows_page | 2.764 | 1.326 | 0.48× |

- Compare like with like: mygo builds its tree once.
- In an island, myzig is faster than mygo in every scene.
- Built every frame, 3,000 rows cost about 2 ms. Where mygo changes one
  row, as in rows_hover, that loses.

On an Apple M3 Ultra, with the frames drawn by each framework's offscreen
Metal renderer. Medians per frame in milliseconds, lower is better:

| scene | frame CPU myzig | frame CPU mygo | GPU myzig | GPU mygo |
|---|---:|---:|---:|---:|
| boxes (600 shadowed boxes) | 0.061 | 0.301 | 0.140 | 1.616 |
| text (300 changing labels) | 0.108 | 0.418 | 0.065 | 0.056 |
| scroll (1000-row column) | 0.315 | 2.076 | 0.055 | 0.122 |
| list (100 000-row virtual list) | 0.060 | 0.367 | 0.046 | 0.045 |
| dashboard (12 cards) | 0.015 | 0.087 | 0.098 | 0.295 |

On Windows, an Intel Core i5-1145G7 with 8 threads. Both frameworks' CPU
renderers draw every frame whole into memory, on several cores. Zig
0.17.0 against mygo 9c05b11
([the runs](../../hillclimb/notes/windows-results-2026-10-20.md)):

| scene | frame CPU myzig | frame CPU mygo | render myzig | render mygo | process CPU myzig | process CPU mygo |
|---|---:|---:|---:|---:|---:|---:|
| boxes | 0.094 | 0.646 | 5.6 | 17.2 | 37.3 | 125.4 |
| text | 0.276 | 0.993 | 0.8 | 2.5 | 4.8 | 20.3 |
| scroll | 0.658 | 4.094 | 0.7 | 0.9 | 5.8 | 7.4 |
| list | 0.065 | 0.731 | 0.5 | 1.1 | 3.9 | 8.9 |
| dashboard | 0.054 | 0.179 | 4.3 | 6.7 | 27.7 | 34.2 |
| layout | 0.166 | 0.473 | 1.4 | 2.6 | 8.8 | 12.9 |

Measurements of real windows (time to first frame, memory, idle CPU) are
in [hillclimb/notes/windowed-results-2026-10-17.md](../../hillclimb/notes/windowed-results-2026-10-17.md).
Idle, a myzig window uses no CPU at all.

## Size

A release binary of the counter is about 0.7 MB (`ReleaseSmall`; 1.14 MB
`ReleaseFast` on Windows), against 9 to 12 MB for mygo's. What an app
does not use is not linked:

- i18n's date data only into apps that format dates;
- myzig's own translations only into apps that ship those languages;
- the [inspector](inspector.md) only into debug builds.

See [the architecture guide](../architecture-testing.md) on binary size.

Timings depend on the machine, the renderer and what else runs. Recheck
small differences. Compare a run only with earlier runs of the same
platform (`history.jsonl` records each run's `os`).
