# Frame pacing

When a native UI window builds frames that no input asked for. This page
covers what drives animation frames on each platform, and how Windows
follows the monitor's refresh. Back to
[rendering native UI](architecture-rendering.md#surfaces).

## Per platform

Frames run on input, on a resize, on `Window.redraw()`, and while
something animates. Only the last needs a clock:

| platform | animation frames come from | idle |
|---|---|---|
| macOS | the view's display link (`CADisplayLink`), at the monitor's rate | the link is paused |
| Linux | GTK's frame clock, through a tick callback | the callback is removed |
| Windows | the monitor's refresh, on a thread (`windows/vblank.zig`); else a 16 ms timer | the thread is parked, the timer killed |
| Browsers | `requestAnimationFrame`, once per frame needed | nothing is asked |

A frame asked for later (`c.frame_in`) uses a one-shot timer on every
platform. On Windows it is `later_timer`.

## Windows

A timer cannot pace animation well on Windows:

- `WM_TIMER` ticks on the system's timer, about every 15.6 ms.
- Its messages are the queue's lowest priority, and they coalesce.
- So a 16 ms timer gives near 64 frames a second, in uneven steps.
- A 120, 144 or 165 Hz monitor never gets more.

So a thread waits for the window's monitor to refresh. It posts
`WM_VBLANK`, and the main thread builds a frame on it.

| Windows | the thread waits on |
|---|---|
| 11 | the compositor clock: `DCompositionWaitForCompositorClock` from `dcomp.dll` |
| 10 | the monitor's DXGI output: `IDXGIOutput::WaitForVBlank` |

Both are found with `GetProcAddress` the first time something animates.
An app that never animates loads neither.

**Behavior**

- The thread is made on the first animation. When nothing animates, it
  parks on an event, with no wakes. It keeps the monitor's output for
  the next animation.
- One `WM_VBLANK` waits at a time. A refresh while one waits posts none.
- The main thread never waits for the refresh.
- The thread follows the window's monitor. It binds again after
  `WM_MOVE` to another monitor, `WM_DPICHANGED` and `WM_DISPLAYCHANGE`.
- The refresh rate is the monitor's own (`EnumDisplaySettingsW`). A
  144 Hz monitor beside a 60 Hz primary paces at 144.
- The compositor clock may tick faster than the window's monitor. Only
  ticks near the monitor's own refreshes become frames.
- On Windows 11, the compositor clock is boosted while something
  animates (`DCompositionBoostCompositorClock`), for displays whose
  refresh rate varies.
- A frame's time is the refresh's time, not when the main thread got to
  it. Refreshes are whole periods apart, so animation steps are even.
- Frames for input read the clock, as before, so a drag keeps its
  speed.

**Falling back to the timer**

- Frames drawn on the CPU use the 16 ms timer. Drawing a whole window on
  the CPU at 144 Hz would cost too much.
- When Direct3D is ready during an animation, the next frame switches to
  the refresh.
- The clock fails when no output is found for the monitor. It also fails
  when waits return at once eight times in a row, as on a remote
  session or a display that is off.
- Each such quick wait sleeps out the rest of the period, so the thread
  never spins.
- Five timeouts or errors in a row fail it too. Until then each still
  gives a frame.
- After a failure, the timer drives frames until the display changes.

**With the swap chain's frame latency object**

The swap chain keeps one frame waiting ahead of the screen
([rendering native UI](architecture-rendering.md#surfaces)):

- A refresh while a frame waits to present builds no frame. The frame
  is built once the waiting one presented.
- So no frame waits for both the refresh and the latency object.
- Frames for input are built at once, as before.

Web pages and web views are not paced by this. WebView2 composes them
with its own clock.

<details>
<summary>Even steps, and where the ideas come from</summary>

The thread wakes a little late, at random. `ui/pacing.zig` turns its
wakes into times:

- A wake's time is the last time plus a whole number of periods.
- It moves a sixteenth of the way toward the real wake. So the phase
  follows a display slower or faster than its nominal rate, 59.94 Hz
  reported as 59 or 60.
- `ui/pacing.zig` has no platform code. Its tests run everywhere: the
  choice between refresh and timer, failures, coalescing of wakes, and
  even steps from jittered wakes.

The period floor against quick waits and the phase-locked filter for a
faster compositor clock follow [Rune](https://github.com/anomalyco/rune)'s
Windows pacing. No code was copied.

</details>
