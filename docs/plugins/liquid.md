# liquid

Liquid glass for native UI, learned from the liquid-glass kit by Bilal
Abdullah Gürşen. Use it for glass that moves: panes, cards, badges,
buttons that swell under the pointer, the kit's controls and menus, and
a page that turns behind a band of colour.

What is under a pane shows through it:

- bent toward the middle near its rim, as through the edge of a thick
  lens;
- split a little into colors there;
- tinted and frosted;
- lit: a rim line facing the light, a shade inside it, a sheen across the
  top.

The package is `plugins/liquid` (module `liquid`). See
[Plugins](../plugins.md) for adding it to an app. The `liquid` example
(`zig build run-liquid`) is laid out as the kit's docs: a page for each
component, its demo on a light-grey stage, and a theme switch at the top
right that turns the page.

```zig
const liquid = @import("liquid");

fn view(s: *State, c: *ui.Context) void {
    _ = liquid.card(c, .{ .width = .{ .px = 320 }, .height = .{ .px = 180 } }, .{});
    ui.text(c, "Card", .{ .size = 24, .weight = .bold, .color = .white });
    c.end();
    if (liquid.button(c, "Play", .{}).clicked) s.play();
    s.range = liquid.group(c, &.{ "Day", "Week", "Month" }, s.range, .{});
}
```

## Panes and materials

`liquid.pane(c, style, material, key)` opens a box of glass and returns
its index. Its children follow until `c.end()`. A `liquid.Material` has
four presets:

| preset | |
|---|---|
| `.frost` | blurred and lightened, the rim bent |
| `.clear` | no blur: a lens that bends and splits colors more |
| `.smoke` | dark and frosted, for text on a busy page |
| `.tinted(color)` | frosted a little, the color over it |

Its fields, in points; `bend` and `band` are fractions of the short side:

| Field | Default | |
|---|---|---|
| `tint` | white, alpha 0.14 | laid over what shows through, by its alpha |
| `blur` | 10 | how much what is under it blurs |
| `bend`, `bend_max` | 0.22, 26 | how far the rim bends, and its cap |
| `band`, `band_max` | 0.16, 26 | how wide the band that bends, and its cap |
| `dispersion` | 0.08 | how far colors split at the rim |
| `sheen` | 0.10 | the light across the top |
| `rim`, `rim_light` | 1, 0.6 | the rim line's width and strength |
| `shade` | 0.10 | the shade just inside the rim |
| `saturation` | 1.3 | 1 shows colors as they are |
| `light` | upper left | where light comes from |
| `glow_color` | white | the hover glow's color |
| `shadow` | 0.22 black, 28 blur, 10 down | a `ui.Shadow`, or null |
| `studio` | 0 | the kit's switch, slider and checkbox glass: their rim, lit from the right; their top reflection; a design unit this many points |
| `frost_edge` | `#e9ebef` | with `studio`, the frost's color at the rim; `tint` is its middle |

`liquid.apply(c, index, material, state)` makes any open box a pane.
`liquid.State` carries what changes frame to frame:

| Field | Default | |
|---|---|---|
| `glow` | 0 | the hover glow, 0 to 1 |
| `press`, `press_at` | 0, (0, 0) | the press flash, and where in the box |
| `swell` | 1 | the rim bends this many times as far |
| `light` | null | the light's direction, when not the material's |
| `lean` | 0 | with `studio`, how far the rim turns toward `light` |
| `shift` | 0 | with `studio`, how far the glass looks sideways, in points |

With `studio`, the glass is shaded as the kit's:

- three bands of shade inside the rim, and a thin fresnel line;
- frost from `tint` in the middle to `frost_edge` at the rim;
- `press` and `press_at` are the kit's pointer light: white, out to
  `press_reach`.

`liquid.studio` draws the rest of a held control:

| function | |
|---|---|
| `studio.shadow(c, x, y, w, h, radius, shadow, canvas)` | the kit's shadow under a lens, heavier below; open it before the glass |
| `studio.Shadow.kit(press, clear, k, unit)` | the kit's opacity, softness and offset for a press |
| `studio.light(c, index, w, h, held, strength, *State)` | the kit's pointer light: it springs in when held and fades out |
| `studio.stretch(c, id, speed)` | the kit's stretch for a speed in design units: ±0.04 at most, eased at rate 18 |
| `studio.follow(c, id, key, target, rate)` | a value that eases toward `target` at `rate` per second |

- The shadow is cut at `canvas`, the kit's canvas around the control,
  and fades out within 14 px of its edge.
- It is an over shader that never reads the backdrop.

## Widgets

| function | returns | |
|---|---|---|
| `button(c, label, opts)` | `liquid.Button` | a pill that swells and flashes |
| `card(c, style, opts)` | the box's index | a frosted pane, radius 28, padding 24; close with `c.end()` |
| `badge(c, label, opts)` | | a small pill with a word; with `paint`, the word runs through it |
| `group(c, labels, chosen, opts)` | the choice | a segmented control |

`liquid.Button` has `clicked`, `hovered`, `pressed` and `scale`, the
swell this frame. Its label is semibold, as the kit's.

A running badge is the kit's:

| `BadgeOptions` | Default | |
|---|---|---|
| `paint` | null | the color under the glass; set, the word runs through the badge |
| `dot` | the text's | the dot between copies of the word |
| `width` | 64 | the badge's width |
| `speed` | 0.4 | loops a second |
| `fast` | false | 3.5 times as fast, eased in, as when the kit's card is hovered |

Under reduced motion the word stands still in the middle.

Behavior:

- A button swells to ×1.04 under the pointer and ×1.08 held, on a
  spring of ω 16, ζ 0.6.
- Its width and height wobble out of step, on springs of ω 17, ζ 0.42
  and ω 12, ζ 0.34. Release makes a short wobble.
- A spring of ω and ζ is `liquid.spring(omega, zeta)`: stiffness ω²,
  damping 2ζω.
- Its rim bends more as it swells, and its shadow deepens.
- A press flashes light where it was pressed.
- The rim's light leans toward the pointer while it is over the button.
- The group's lens slides on a spring of ω 14, ζ 0.75. On its way it
  swells and clears, and bends the labels it passes.
- Buttons and the group's items take focus and keys, as `ui.button` does.
- Reduced motion jumps to each target.

## Controls

```zig
_ = liquid.switchControl(c, &s.on, .{ .label = "Notifications", .description = "Banners and sounds" });
_ = liquid.slider(c, &s.brightness, .{ .label = "Brightness", .start_icon = "moon", .end_icon = "sun" });
_ = liquid.checkbox(c, &s.remember, "Remember this device", .{});
```

Each returns true when the user changed it. The track or box is drawn
flat; over it is a white pill that turns to clear glass while held.

That glass is the kit's controls' own (`liquid.lens(press, height, unit,
rest_bend, bend, frost)`):

- its rim line is lit from the right, with a cool bounce on the left;
- with the pointer on the window, the light leans 0.4 toward it
  (`liquid.pointerLight`);
- its top darkens a little, and only its outer bevel bends;
- its own shadow does not show through it.

`liquid.knob(press, height)` is the plugin's plainer pill, lit from the
upper left as panes are.

| function | | sizes, after the kit |
|---|---|---|
| `switchControl(c, *bool, opts)` | the knob slides, swelling ×1.55 into a lens while it travels | track 28 high |
| `slider(c, *f32, opts)` | a value from 0 to 1; the thumb opens into a wide lens while held | track 12, thumb 50×26, lens 92×45 |
| `checkbox(c, *bool, label, opts)` | the box fills as the check draws in, under a cap of clear glass ×1.2 | box 22 |

- `liquid.Tokens` holds the kit's colours: `.light` and `.dark`, accent `#3291FF`.
- A press springs on ω 16, ζ 0.6; the knob on ω 15, ζ 0.7.
- `SliderOptions` is comptime: its icons are Lucide's names.

## Tabs, actions and groups

| function | returns | |
|---|---|---|
| `tabs(c, labels, chosen, opts)` | the choice | the chosen item on a white pill; a clear lens slides to a new one |
| `actionButton(c, *ActionState, label, opts)` | true on the press | its arrow is a droplet that melts in; then `pending`, then `success` |
| `slideToConfirm(c, *SlideState, label, opts)` | true once, past 9/10 | let go earlier and the thumb springs back |
| `buttonGroup(c, items, opts)` | the item clicked | one body of glass that swells under the pointer |

- A light band crosses the slide's words every 2 s, as the kit's shimmer.
  `SlideOptions.shimmer = false`, or reduced motion, leaves it out.
- A slider's knob stretches along its track while it moves fast, and
  the glass looks a little behind it.
- `ActionState` holds when it was pressed; set it to `.{}` to start over.
- `ActionOptions.takes` is how long the action takes, 1.4 s by default.
- The droplet stays melted in while `pending` and `success` show. Reset,
  it buds off again on the kit's slow spring, ω 5, ζ 0.72.
- Each new label comes in letter by letter, 0.25 s each, 0.01 s apart.
- `ActionOptions.color` is the glass's tint, `#0a6cff` by default.
- `ActionOptions.sweep` turns the page when the action succeeds, as the
  kit's `sweep` does. The button is drawn over the page then, so the
  wave passes under it.
- On success it sets `ActionState.turn`. The caller clears it and turns a
  `Sweep` with a ring from the button, as the kit's demo:
  `.wave = .{ .paint = liquid.wave.paint(liquid.wave.blue) }, .ring = rect`.
- `liquid.action_sweep` from `liquid.sweepFrom(c, rect, .top)`, with
  `.wave = null`, turns with the band instead.
  `ActionState.rect` is the button's last place.
- A `GroupItem`'s `icon` is an SVG document, such as `ui.lucide.svg("archive")`.
- `liquid.pill(dark)` is the glass these use: white on a light page, smoky on a dark one.

## Menus and popups

```zig
s.speed = liquid.select(c, &s.select, &.{ "Standard", "Express" }, s.speed, "Choose a speed", .{});
if (liquid.menu(c, &s.menu, .{ .icon = ui.lucide.svg("ellipsis"), .round = true, .height = 48 }, &.{
    .{ .label = "Share", .icon = ui.lucide.svg("share-2") },
    .{ .label = "Move to", .items = &.{ .{ .label = "Archive" }, .{ .label = "New folder…" } } },
    .{ .separator = true },
    .{ .label = "Delete", .icon = ui.lucide.svg("trash-2"), .destructive = true },
}, .{ .center = true })) |pick| s.run(pick.item, pick.sub);
```

The trigger's glass grows out of it into the panel, as one body, and
shrinks back to close. A select's list swells out of its button on a
neck that stretches and snaps, as the kit's.

| function | |
|---|---|
| `popup(c, *PopupState, trigger, opts)` | a panel to fill: returns `?Panel`, close it with `Panel.end()` |
| `menu(c, *PopupState, trigger, items, opts)` | the `MenuPick` made, if one was: `item`, and `sub` in a submenu |
| `select(c, *SelectState, options, chosen, placeholder, opts)` | the choice |
| `menuItem(c, item, tokens, dark)` | one row of a panel; true when clicked |
| `menuSeparator(c, tokens)` | a line between rows |
| `quietButton(c, item, tokens)` | a popover's button: a faint pill; true when clicked |

- A `Trigger` has `label`, `icon`, `chevron`, `round`, `width`, `height`,
  `weight`, `size` and `padding`.
- `PopupOptions` places the panel: `width`, `above`, `center`, `gap`.
  `padding` and `spacing` are its room inside.
- A `MenuItem` has `label`, `icon`, `checked`, `destructive` (red),
  `separator` and `items`, a submenu.
- A submenu opens beside its row when the pointer rests on it, or on a
  click. A separator takes no index.
- A press outside the panel or its submenu shuts it.
- Opened or shut by a key, Escape included, the panel is there or gone at
  once. A click keeps the motion.
- A press on the trigger lights it where it lands (the kit's GLOW). A
  pick lights the panel around the choice.
- Without `over`, the glass grows as the kit's Menu (MENU, `grow_tune`):
  - The edge that leads and the size run on springs of their own, on each
    axis. The glass lands past the panel and settles.
  - It opens on a period of 0.94 s and shuts on 0.56 s, as one.
  - It is a pill on the way and takes its corners near the end.
  - The label goes at once. The content comes into focus from a blur of
    8 points, 22% larger, from the edge by the trigger.
- `PopupOptions.over` opens the panel over its trigger, centred on it, as
  the kit's dropdown menu with `over="center"` and its popover do (MORPH):
  - The press throws the trigger down. Its label goes at once.
  - 0.1 s later the card grows out of the trigger's box. The side with
    further to go runs on ω 30, ζ 1; the other on ω 16, ζ 0.58.
  - It is carried 60 points above its place and comes down on ω 9.
  - It is a pill on the way, and takes its corners as it settles (ω 12).
    The content comes into focus with it, from a blur of 5.5 points.
  - The light of the press covers the card until it is a tenth of the way
    out, then fades.
  - Shut, the content goes in 0.12 s and the card slides back on ω 14, ζ 1.
    The label comes back letter by letter, 0.01 s apart.
- A select opens on ω 11, ζ 1. Its neck lets go at a tenth of the way,
  with a recoil.
- Its options rise in one by one, 0.06 s apart.
- It shuts as its opening played backwards, at 26/11 of the pace, as the
  kit's does. The settled end of the opening is skipped.
- Opened, it highlights the chosen option, or the first. A pick lights
  the list where it is pressed.
- `SelectOptions.disabled` lists options shown at 40% and not picked.
- `SelectOptions` has `tokens`, `dark`, `width` (256), `height` (48) and
  `gap` (12).

## Panels and fields

| function | |
|---|---|
| `dialog(c, *bool, opts)` | a pane over the dimmed window; fill it, then `c.end()` twice |
| `accordion(c, items, open, opts)` | pills that open into cards; returns the open one |
| `toast(c, *ToastState, news, opts)` | stands at the window's top right for 5 s |
| `field(c, *ui.TextBuffer, opts)` | a frosted text field; its clear button is a droplet of it |
| `search(c, *SearchState, *ui.TextBuffer, layers, opts)` | the result picked; its layers bud off as droplets |
| `reel(c, *ReelState, wheels, opts)` | wheels of values that turn like a drum; true when one turned |

- `liquid.Tone` is `tokens` and `dark` together.
- `AccordionOptions` holds `look` (a `Tone`), `width` (576), `height`
  and `key`.
- The accordion's pills stay in one column at the left. The open card
  shows its title in bold before its words.
- An opening pill lights up from its middle, as the kit's: the light
  rises in 0.2 s and fades out over about a second.
- A close button stands at the top right, and up and down buttons at
  the left move between the items. Escape closes.
- A press on the dimmed window shuts a dialog. It rises on ω 14, ζ 0.55.
- Set `ToastState.since` to `c.time` to show a toast. Its action shuts it.
- The page meets it as the kit's does (`gatherPage`):
  - 48 ms after it is shown, the page leans in towards its place for 0.36 s.
  - Halfway in, the toast comes up from 0.8 of its size (stiffness 256, damping 19.2).
  - The page lets go over 0.22 s, and a ripple runs out from the place in 1.1 s.
- `ToastOptions` has `look`, `gather` (true) and `stays` (5 s).
  `gather = false`, or reduced motion, leaves the page still.
- `liquid.Gather` is the lean and the ripple alone: `start(c, point, tune)`,
  then `draw(c, keep)` each frame. `GatherTune` holds the kit's numbers.
- A field's clear button pinches off its end while there is text.
  `clearable = false` leaves it out.
- Set `FieldOptions.invalid_at` to `c.time` when the value fails. The
  field shakes for 0.2 s, two points each way.
- Then `message` rises in under it as a pill, and goes up and out 2 s later.
- Left empty for `layers_after` (2 s) under focus or the pointer, a
  search field's layers bud off its end, up to three.
- A droplet's press looks in that layer alone. Typed in, the field grows
  down into its results, at most `limit`.
- A reel is the kit's date reel:
  - Each `liquid.Wheel` has `values`, `index`, `cyclic` (true) and `width`
    (null: its widest value plus 16).
  - Rows shrink and fade away from the middle, as on a drum.
  - The middle row stands on a flat grey band, in dark text.
  - A drag moves a row for 42 px. Let go fast, the wheel glides on and
    snaps to a row.
  - A notch of the mouse wheel turns a row; a row clicked turns to the band.
  - Set `index` from outside and the wheel springs there, the wheels a
    little apart.
  - `ReelOptions.intro` turns the wheels into place when they are first shown.
  - Keep one `ReelState` for the reel in the app's state.

## Melted glass

```zig
liquid.melt.drops(c, .{ .x = 90, .y = 24, .hx = 90, .hy = 24 }, &.{
    .{ .x = 210, .y = 24, .r = 24, .k = 16 },
}, .{ .tint = .hex(0x0a6cff) });
```

One body of glass made of several shapes, melted by a smooth minimum, as
the kit's `melt`. The action button, the select, the field and the search
field draw theirs with it.

| function | |
|---|---|
| `melt.drops(c, body, drops, look)` | a rounded box with up to three droplets melted in |
| `melt.neck(c, body, blob, look, in)` | a box and a panel joined by a neck; `in` clips it |
| `melt.pill(w, h, t, closing, k, grow, gx, gy)` | the kit's pill and droplet shapes, `t` from merged to apart |
| `melt.pressLight(c, id, pressed, h)` | the kit's press light: its strength and reach |
| `melt.Spring` | the kit's spring, solved exactly a step at a time |

- Lengths are points from the corner of the open box.
- A `Drop`'s `k` is how soft its bridge is. 0 keeps it apart.
- A `Blob`'s neck is soft where `neck_x` and `neck_w` say, and fades
  toward the body's far edge.
- `Look` holds the tint, frost, bend, sheen and press light.
- The drop shadow is the kit's at the body's height: offset 22 and
  softness 34 design units of 120.
- The glass is an over shader. Its shadow and the gap between its shapes
  show the page sharp.

## Page turn

```zig
const Look = enum { light, dark };
sweep: liquid.Sweep(Look) = .{ .look = .light },

// the theme's button, pressed at `center`:
s.sweep.turn(c, .dark, center, .{ .old_bg = white, .new_bg = black });
// the view:
s.sweep.draw(c, s, page); // fn page(s: *State, c: *ui.Context, look: Look) void
```

`Sweep` turns a page drawn in one look to another. By default the new
page comes in behind a wave, the kit's sweep look: Jakub Antalik's
Distortion Waves.

1. For 0.5 s the wave gathers: the page is drawn in towards its edge.
2. A front leaves that edge and crosses the window. It bends and blurs
   the page, with colour on it and particles ahead of it.
3. The new page is behind the front. The window's edges keep colour in
   lumps and a fine line, which fade as the front leaves.

A turn takes about 3.6 s from an edge, and 4.2 s as a ring.

| `Wave` field | Default | |
|---|---|---|
| `type` | null | `.vertical`, `.horizontal` or `.center`; null: from the turn's side, a ring with `ring` |
| `paint` | `paint(kit)` | the colour's shader, one for each palette |
| `tune` | null | a function that changes the `Style` numbers |
| `light` | null | a light surface; null: the old background's luminance over 0.3 |
| `lens` | `wave.lens` | the lens's shader |

| `Options` field | Default | |
|---|---|---|
| `wave` | `.{}` | the wave; null turns with the band below |
| `ring` | null | a rect the wave opens from as a ring, such as a pressed button |

| Palette | |
|---|---|
| `liquid.wave.kit` | the kit's own, its cosine palette |
| `liquid.wave.blue` | the blue of the kit's action button demo |
| `liquid.wave.ofBand(p)` | a band's cosine palette, such as `SweepPalette.to_dark` |
| `liquid.wave.ofColors(.{ deep, vivid, light, pale })` | four colours of your own, hex |

- `liquid.wave.paint(palette)` compiles the colour's shader for a palette, once.
- The wave has a screen of its own: the window scaled to the area of a
  393×852 phone, between 0.6 and 2.2 times. It looks alike in any window.
- On a light surface the colour is softer, and the line and particles are near-black.

With `.wave = null` the band turns the page, as the kit's theme switch does:

1. For 620 ms the page leans in towards the point, blurred in a ring
   around it, and darkens a little away from it.
2. A band of colour comes down the window in 2.7 s, its ends trailing its
   middle. The new page is behind it.
3. Under the band the old page runs into the new one.
4. A ripple runs out of the point as the page lets go.

| `Tune` field | Default | |
|---|---|---|
| `gather`, `snap` | 0.62, 0.44 | the lean, and the blow after it, in seconds |
| `release`, `run` | 0.22, 2.7 | the lean letting go, and the band crossing |
| `tight`, `curve` | 28, 0.12 | how narrow the band is, how far its ends trail |
| `alpha`, `brightness`, `swell` | 1.1, 1.15, 0.15 | its strength, colour and highlights |
| `soft`, `dusk` | 1.2, 0.09 | how far the pages run together; how much the page darkens |
| `palette` | `.to_dark` | `.to_dark`, `.to_light` or `.kit`, a cosine palette |
| `from` | `.top` | the side the band or wave leaves: top, bottom, left or right |

- `draw` asks for a frame every frame while it turns, and none after.
- The old page takes no press while it shows. The new page's widgets keep their state.
- Under reduced motion, or with a turn on the screen, the look changes at once.
- `Options.old_bg` and `new_bg` are the pages' background colours: each side fades towards the other's.

<details>
<summary>The wave, beside the kit's</summary>

- Its model is ported line for line, f64 as JavaScript's numbers. Tests
  hold it to the kit's values.
- The kit lays a picture of the old page over the new one. myzig draws
  both pages live: the old one whole, the new one in at most 24 strips
  that follow the front's own shape within a few points.
- Where the kit mixes its two pictures across the front, each page fades
  towards the other's background, 60 points either side.
- The kit blurs by stacking two blurred pictures. The lens blurs by
  sixteen readings on a golden-angle spiral, as the lean does.
- Corners are square: a window has none of a phone's.
- The kit's own theme switch asks for the band, and so does the
  showcase's (`.wave = null`). Its action button turns with the wave.

</details>

## Frames

- Glass at rest asks for no frames. Only springs ask, while they move.
- A pointer moving over a button asks for frames, to move its light.
- A swelling button redraws only its own rect, with its shadow and what
  it reads, when no other glass is that close
  (`ui.damage`).
- A pane's shadow is `Style.shadow`. Glass reads what is drawn under it,
  so a shadow near a pane shows through it.

<details>
<summary>How it draws</summary>

One ZSL shader, `src/liquid.zsl`, draws the glass
([Shaders](../ui/shaders.md)). It takes 24 floats of uniforms, so it is
wide: only its own effects carry the four rows more. Every renderer runs
it, and the CPU renderer runs its twin:

1. The rounded box's distance gives the rim's band and normal. The normal
   comes from a rounder box, so square corners do not crease.
2. Inside the band, it reads what is under it further in, up to `bend`.
   Red and blue read a little further and nearer.
3. Saturation and tint, the shade ring, the rim line and a warm caustic
   along the bottom.
4. The sheen, then the glow: lightness lifted, the hue kept, and a cone
   of white from a press.

The tests compare Vulkan's pixels with the CPU renderer's on lavapipe.

</details>

## Cost

On the CPU renderer, 900×640 at 2x, 20 panes of 130×100:

| | ms a frame |
|---|---|
| one button swelling, drawn in part | 0.5 |
| all 20 panes drawn whole | about 11 |

A shader effect costs more on the CPU than a plain blur: its twin runs
the whole program, eight pixels at a time. The hillclimb scene `liquid`
measures it.

The melted glass, the showcase's page at 1280×800, 1x, every frame
drawn whole by the CPU renderer, ms a frame:

| | average | worst |
|---|---|---|
| the action button, pressed, through `success` | 1.0 | 2 to 4.4 |
| the select opening, its neck stretching and snapping | 1.9 to 2.0 | 2.7 to 3.6 |

The page turn, the showcase's page at 1280×800, every frame of a whole
turn, ms a frame:

| | average | worst |
|---|---|---|
| CPU renderer, 1x | 3.4 | 7.7 |
| CPU renderer, 2x | 13 | 31 |
| Vulkan on lavapipe, 1x | 28 | 54 |
| Vulkan on lavapipe, 2x | 106 | 234 |

- The worst frames are in the first 1.5 s, while the page leans in.
  Once the band crosses alone, a frame takes 1.5 ms at 1x and 5 to 6 at 2x.
- The band changes slowly across the window. It is worked out on a grid
  of 4 by 16 pixels into a `ui.picture`, which the renderer stretches.
- The lean is drawn only within the ring it moves. Its CPU twin is
  written by hand. It reads its field from a table by distance. Where
  the blur is wide, it reads the backdrop's coarser copies
  (`cpu_levels`) twice, not sixteen times on a spiral.
- lavapipe runs Vulkan on the CPU, so its numbers are no GPU's.
- The hillclimb scene `turn` measures it.

The page leaning in for a toast and for an action's sweep, a test page at
1280×800, 1x, every frame drawn whole by the CPU renderer, ms a frame:

| | worst |
|---|---|
| a toast coming in, its ripple running out | 4.5 to 5.6 |
| an action's sweep from the top, the band | 9.4 to 12.4 |

- The sweep's worst frames are while the page leans in: its ring covers
  most of the window then. Once the band runs, a frame takes under 2 ms.

The theme switch and the wave, the showcase's page at 1280×800, 1x,
every frame drawn whole by the CPU renderer on four cores, ms a frame,
all measured together:

| | average | worst |
|---|---|---|
| the theme's switch, the band | 4.8 | 10.9 |
| the wave from the theme's switch, light to dark | 11.1 | 30 |
| the wave from the theme's switch, dark to light | 10.7 | 25 |
| the action button's ring, light | 7.5 | 19 |
| the action button's ring, dark | 7.3 | 17 |

- The worst frames are as the wave leaves. Once only its edges are left,
  a frame takes under 4 ms; the ring's, under 8 and then under 3.
- The wave misses the 8 ms a frame. As it leaves, the lens and the colour
  each cover most of the window: the page bent, split into colours and
  blurred at every pixel.
- The lens owns only what it moves or blurs, and the 60 points where two
  pages fade into one another. It is drawn over the window while it
  gathers; otherwise near the front, as far round it as it reads.
- The colour is drawn in tiles of 32 points where it can show. It reads
  nothing under it (an over shader without `backdrop()`).
- Both CPU twins are written by hand and coarse (`cpu_coarse`). The
  twin runs at every fourth pixel across and down. A pixel between is
  the mean of those round it where they agree, else the twin's own.
  They agree within 3 levels and the twin's dither
  (`ui.effect.coarseWithin`).
- The lens marks the page bent but barely blurred as sharp, the colour
  its hairline; there they are drawn at every pixel.
- Where the page is blurred widely, the lens's four readings split into
  colours read the backdrop's coarser copies, chosen once for the four.

## Tests

```sh
cd plugins/liquid
zig build test     # widgets through ui.Tester, frames, damage, the shaders on Vulkan
```

The page turn's tests follow its timeline through `ui.Tester`, check
the band's colours and the blocked old page, and compare Vulkan with the
CPU renderer. The CPU's eight-pixel twin matches its one-pixel twin to
the bit. The lean's hand-written twin is held within a level or two of
its compiled one.

The wave's tests hold its model to values the kit's TypeScript gives,
and follow a turn and a ring through `ui.Tester`. The new page's strips
must follow the front's shape. The hand-written twins are held to the
compiled ones, and the tiles to the whole window. Vulkan is compared with
the compiled twins.
