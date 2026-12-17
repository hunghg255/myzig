# RFC: `plugins/liquid`, liquid glass for myzig

Status: phase 1 done; phases 2 to 4 built in part, C2 done, without C3
(2026-12-17, below). Source studied:
bilalgursen/liquid-glass (MIT, React + WebGL2), commit eb79ea7, in three
reports: the engine, the waves and the components.

## Goals

- The kit's look and motion in myzig: glass that bends what is under it,
  swells under the pointer, flashes when pressed, melts droplets in and
  out, and turns pages behind a ring of colour.
- **A plugin of its own** (`plugins/liquid`, its own package like
  `plugins/glass`). Apps that don't import it are unchanged, byte for byte.
  `plugins/glass` stays as it is.
- **A skin and motion on myzig's existing widgets** (button, tabs, select,
  menu, popover, dialog, slider, switch, checkbox, text input), not new
  widgets: keyboard, focus and accessibility stay the widgets' job, as the
  kit leaves them to UI SDK.
- **Fast**, with numbers (below).
- Every pixel has a CPU twin (ZSL), so `ui.Tester` and every GPU backend
  draw the same thing, and tests compare them.

## What myzig does not need from the kit

About 70% of the kit is web plumbing: DOM snapshots as textures, a canvas
over the page, back/front layers, mip uploads, view transitions. myzig
draws the whole window itself: a ZSL effect reads the real backdrop with
`backdrop(p)`, and the router already draws both pages.

## Core changes (small, generic, pay-for-use)

| # | Change | Why | Size |
|---|---|---|---|
| C0 | Backdrop effects scale: shared and cached blurs (in progress, `claude/fx-perf`) | 20 frosted panes cost 35 ms/frame on the CPU renderer today | M |
| C1 | Variable effect params: a shader declares how many rows it needs (today 4 rows = 15 floats) | A faithful button needs ~20 floats, droplets and waves more | M, every renderer |
| C2 | An effect may return alpha < 1 over the *sharp* backdrop (or read a sharp and a blurred backdrop) | Shadows, halos, necks and droplets drawn outside the body; progressive blur | M |
| C3 | Optional: keep the previous frame as a texture | A page turn whose old page goes ahead of the ring | L, later |

Each core change: no change for apps that don't use it (sizes of `counter`
and `hello` measured), hillclimb hashes unchanged, tests on every backend.

## Performance rules

- Glass at rest costs nothing beyond its blur: frames run only while a
  spring or a wave moves (`c.animationFrame()`), and only damaged regions
  are drawn again.
- Blurs come from the renderer's down-and-blur passes, never from dozens
  of taps per pixel in the shader; shaders read `backdrop()` a few times
  (bend, colour split).
- Budgets, measured in a hillclimb scene `liquid` (CPU renderer and
  Vulkan):
  - a screen with 20 glass controls at rest: no frames;
  - one button swelling: its own rect only;
  - 20 glass panes drawn whole: under 8 ms/frame on the CPU renderer
    (after C0);
  - a running wave: under 4 ms/frame of shader on the CPU renderer at
    1280×800.
- Each phase reports its numbers before it merges.

## Phases

1. **Base material** (after C0 and C1): `liquid.zsl`, the SDF of a rounded
   body, the edge bend and colour split, tint and frost, the top
   reflection, inner shade, rim and caustic. `liquid.button`,
   `liquid.card`, `liquid.badge`, `liquid.group` on myzig's widgets, with
   the kit's springs (press ×1.08, hover ×1.04, wobble ω16/ζ.6, 17/.42,
   12/.34 → stiffness ω², damping 2ζω), GLOW and LIGHT, the shadow.
2. **Motion on existing widgets:** dialog rise, input shake and error pill,
   slider lens, switch knob, checkbox cap, popover morph, menu grow.
3. **One body of several shapes** (needs C2): droplets that bud and melt
   (action button, search, input's clear button), the tabs lens, select's
   list on a neck that stretches and snaps (polynomial smooth-min of SDFs,
   the kit's `melt`).
4. **Waves:** the page lean and ripple (toasts), Jakub Antalik's ring wave
   (its timeline, three blur levels, Oklab band, edge colour, particles),
   the page turn through a circular clip of the new page; with C3 if the
   clip falls short.

Rolling numbers and the date reel are not glass; they come last, if wanted.

## Licences

- The kit: MIT, © Bilal Abdullah Gürşen. Distortion Waves: MIT, © Jakub
  Antalik (keep the notice verbatim). glimm (Noman Ijaz), Glass HQ,
  Liquid Glass Studio, Glisse, Arc UI: MIT as the kit states; fetch each
  licence text before porting its numbers.
- Transitions.dev, Lué Studio, Skiper UI and HorizonX state no licence
  in the kit: re-derive those effects or leave them out.
- Notices go in `THIRD_PARTY_NOTICES.md` and `third_party/licenses/`.

## Phase 1, as built

- `plugins/liquid`: `liquid.zsl` (24 floats of uniforms, wide), the
  `Material` presets `frost`, `clear`, `smoke` and `tinted(color)`,
  `pane`, `apply`, `button`, `card`, `badge` and `group`, the kit's
  springs (`spring(omega, zeta)`). Shadows are `Style.shadow`.
- `examples/liquid` takes the plugin's sources as its `liquid` module,
  as `examples/loading` takes `plugins/loading`'s.
- Built before C0 and C1 landed: the shader fits the 31 floats wide
  shaders already take.
- Numbers (hillclimb `liquid`, `hillclimb/notes/liquid-2026-12-17.md`):
  - at rest: no frames;
  - one button swelling: its own rect, 1.35 ms a frame;
  - 20 panes drawn whole: 39.5 ms on the CPU renderer, over the 8 ms
    budget. Any shader effect over 20 panes costs at least 21 ms there,
    so meeting it needs the CPU renderer to run shader twins over
    several pixels at once (a core change, like C0).
- `counter` and `hello` are byte for byte main's.

## Phases 2 to 4, as built

- The kit's theme switch, `liquid.Sweep`: its timeline, band and lean
  ported with their numbers (`glass-sweep.ts`'s band look, not the
  Distortion Waves wave, which the theme switch does not use). Both
  pages are drawn live: the new one clipped on a straight line behind
  the band, which hides the cut by fading each page towards the other's
  background. No core change; C3 was not needed.
- Controls after the kit's sizes and springs: `switchControl`, `slider`,
  `checkbox`, `tabs`, `actionButton`, `slideToConfirm`, `buttonGroup`,
  `select`, `menu`, `popup`, `dialog`, `accordion`, `toast`, `field`,
  `reel`. Each is a skin over myzig's boxes and motion, with tests.
- C2 is done as over shaders: `ui.shader.compileWith(.., .{ .over =
  true })`. The shader draws its own shape and shadow, and its alpha
  shows the sharp frame. The renderers' effect entry is unchanged: an
  over shader's GLSL and HLSL adapt `effect_rgba` to it, Metal runs it
  twice, Vulkan starts from `vk_fx_effect_over.spv`. `counter` and
  `hello` grow by 80 bytes; hillclimb hashes are unchanged.
- `liquid.melt` draws one body of several shapes with it, the kit's
  `melt`: the action button's droplet buds off and melts in, the
  select's list swells out on a neck that snaps, the field's clear
  button pinches off, and the search field's layers bud off. A failed
  field shakes and raises its message.
- Still approximated: a menu's glass grows from the trigger's box to
  the panel's; the search has no completion or layer chips; toasts have
  no lean or ripple.
- `examples/liquid` is now the kit's docs: a sidebar of its 22 pages,
  each demo on its stage and grid, in a light and a dark look.
- Numbers (1280×800, 1x, Tester timing in ReleaseFast): see
  `docs/plugins/liquid.md#cost`. On the CPU renderer a turn averages
  3.4 ms a frame at 1x, 7.7 at worst while the page leans in (13 and 31
  at 2x): the band is a picture worked out on a coarse grid, and the
  lean's twin is written by hand, drawn only where it moves the page,
  reads its field from a table and its wide blur from the backdrop's
  coarser copies. 2x stays over 16 ms while the lean covers the window:
  it reads every device pixel.
