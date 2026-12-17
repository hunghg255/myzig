# liquid

Liquid glass for native UI, learned from the liquid-glass kit by Bilal
Abdullah Gürşen. Use it for glass that moves: panes, cards, badges,
buttons that swell under the pointer, and a lens that slides between
choices.

What is under a pane shows through it:

- bent toward the middle near its rim, as through the edge of a thick
  lens;
- split a little into colors there;
- tinted and frosted;
- lit: a rim line facing the light, a shade inside it, a sheen across the
  top.

The package is `plugins/liquid` (module `liquid`). See
[Plugins](../plugins.md) for adding it to an app. The `liquid` example
(`zig build run-liquid`) shows every piece.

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

`liquid.apply(c, index, material, state)` makes any open box a pane.
`liquid.State` carries what changes frame to frame:

| Field | Default | |
|---|---|---|
| `glow` | 0 | the hover glow, 0 to 1 |
| `press`, `press_at` | 0, (0, 0) | the press flash, and where in the box |
| `swell` | 1 | the rim bends this many times as far |
| `light` | null | the light's direction, when not the material's |

## Widgets

| function | returns | |
|---|---|---|
| `button(c, label, opts)` | `liquid.Button` | a pill that swells and flashes |
| `card(c, style, opts)` | the box's index | a frosted pane, radius 28, padding 24; close with `c.end()` |
| `badge(c, label, opts)` | | a small pill with a word |
| `group(c, labels, chosen, opts)` | the choice | a segmented control |

`liquid.Button` has `clicked`, `hovered`, `pressed` and `scale`, the
swell this frame.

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

## Tests

```sh
cd plugins/liquid
zig build test     # widgets through ui.Tester, frames, damage, the shader on Vulkan
```
