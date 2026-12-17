# liquid

Liquid glass for myzig apps of native UI, learned from the
[liquid-glass](https://github.com/bilalgursen/liquid-glass) kit (MIT,
Bilal Abdullah Gürşen): panes that bend what is under them at their rims,
split it into colours there, tint and light it; buttons that swell on
springs and flash where pressed; a lens that slides between choices.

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

One ZSL shader, `src/liquid.zsl`, draws the glass, so Metal, Direct3D 11,
OpenGL, WebGL 2, Vulkan and the CPU renderer draw the same pixels
(myzig's `docs/ui/shaders.md`). The effect re-derives the kit's maths; no
file of the kit is copied (`THIRD_PARTY_NOTICES.md`).

## What is here

- `material.zig`: `Material` (tint, blur, bend, band, dispersion, sheen,
  rim, shade, saturation, light, glow colour, shadow) and its presets
  `frost`, `clear`, `smoke` and `tinted(color)`; `State` (glow, press,
  swell, light); `pane`, `apply`, `effect`; `spring(omega, zeta)`, the
  kit's springs as stiffness ω² and damping 2ζω.
- `button.zig`: `button`, which swells ×1.04 hovered and ×1.08 held
  (ω16 ζ.6), its width and height wobbling out of step (ω17 ζ.42, ω12
  ζ.34), its rim bending more, its light leaning toward the pointer, a
  press flashing where it was pressed.
- `widgets.zig`: `card`, `badge`, and `group`, a segmented control whose
  lens slides on a spring (ω14 ζ.75), swelling and clearing on the way.
- `liquid.zsl`: the shader.

Glass at rest asks for no frames; springs ask while they move. A swelling
button redraws only its own rect (with its shadow and what it reads).

The example is myzig's `examples/liquid` (`zig build run-liquid` at the
repository's root), which takes this plugin's sources as its `liquid`
module.

```sh
zig build test                              # widgets through ui.Tester, frames, damage, Vulkan against the CPU
zig build check -Dtarget=x86_64-linux-gnu   # type-check another platform
```

## Left out (later phases of `rfc/liquid.md`)

Motion on myzig's own widgets (dialog, input, slider, switch, checkbox,
popover, menu), droplets and bodies of several shapes, the rim mirroring
its neighbours, and the waves.
