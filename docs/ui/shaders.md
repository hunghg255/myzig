# Shaders

A view can fill a box with a shader of its own: a function from a point of
the box to a color, run for every pixel. You write it once, in ZSL, a
small language in Zig's syntax. `ui.shader.compile` compiles it at compile
time into:

- HLSL (Direct3D 11);
- GLSL (OpenGL 3.3, OpenGL ES 3.0 and WebGL 2);
- Metal;
- SPIR-V for Vulkan, in builds that may draw with it;
- a CPU twin of Zig code that draws the same pixels, within rounding,
  where no GPU draws: the CPU renderer and `ui.Tester`.

So a shader works on every platform and in tests, and a mistake in it is
a compile error of the app.

<!-- demo: shaders height=288 -->

![The waves shader from this guide, rendered by myzig's CPU twin.](../images/ui/shaders.png)

*The waves shader from this guide, rendered by myzig's CPU twin.*

```zig
const waves = ui.shader.compile("waves",
    \\uniform time: f32;
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const v = 0.5 + 0.5 * sin(pos.x / 20 + time);
    \\    return vec4(v * 0.2, v * 0.4, v, 1);
    \\}
);

fn view(_: *State, c: *ui.Context) void {
    _ = ui.shaderBox(c, &waves, .{}, .{ .width = .fill, .height = .{ .px = 120 }, .radius = 12 });
    c.end();
}
```

Longer shaders live in files of their own, `.zsl`, embedded:

```zig
pub const shader = ui.shader.compile("wind", @embedFile("wind.zsl"));
```

The examples are made of shaders. Run them with `zig build run-blackhole`
and so on:

- `blackhole`: light traced through gravity; a drag orbits the camera.
- `wind`: a texture of characters stirred by the wind.
- `chat-glow`: an orb, a ring, an edge glow and a shimmer, sharing a
  palette.
- `effort-slider`, `mayoi`, and the gallery.

## Shader boxes

`ui.shaderBox(c, &shader, values, style)` opens a box styled by `style`,
filled by the shader. Its children follow until `c.end()`.

- The shader replaces the box's background, clipped to its rounded
  corners.
- `values` is a struct whose fields set the shader's uniforms (below).
- `ui.shaderBoxWith(c, &shader, values, style, options)` takes
  `ui.ShaderBoxOptions`. Its `blur` blurs what is under the box before
  the shader reads it with `backdrop(p)`.

`ui.shaderEffect(c, &shader, values, last_rect, options)` makes the shader
an effect for any box's `Style.effect`, allocated for this frame. The box
is drawn from what is under it, as frosted glass is ([Transforms and
effects](transforms.md#backdrop-effects)). `last_rect` is the box's rect
in the last layout, for the `pointer` uniform.

```zig
const id = c.peekId("lens");
const fx = ui.shaderEffect(c, &lens, .{ .strength = 0.4 }, c.rects.get(id), .{ .blur = 2 });
_ = c.open(.{ .width = .{ .px = 200 }, .height = .{ .px = 120 }, .radius = 16, .effect = fx }, "lens");
c.end();
```

## The fragment function

```zig
pub fn fragment(pos: vec2) vec4 { ... }
```

- `pos` is the point in the box, in points from its top left corner.
- It returns the pixel's color, premultiplied:
  `vec4(r * a, g * a, b * a, a)`.
- The color is drawn over what is under the box. Alpha 0 leaves it as it
  is.

A shader may draw a shape of its own, with shadows or halos past it.
Compile it with `.over = true`:

```zig
const drop = ui.shader.compileWith("drop", @embedFile("drop.zsl"), .{ .over = true });
```

- Its alpha shows the frame under it sharp, not the blurred backdrop.
- Give its box no radius and room around the shape for the shadow.
- `backdrop()` still reads the blurred backdrop, for the glass itself.
- The liquid plugin's melted glass is drawn this way (`liquid.melt`).
- One that never calls `backdrop()` reads nothing under its box on the
  CPU, so a wide one costs only its own pixels.

## Uniforms

`uniform name: type;` at the top declares a value the view gives each
frame:

```zig
const root = ui.shaderBox(c, &shader, .{
    .seed = w.seed,                               // u32
    .time = t,                                    // f32
    .heading = [2]f32{ @cos(w.heading), @sin(w.heading) }, // vec2
    .tap = s.tap,                                 // vec3, as [3]f32
}, .{ .width = .fill, .height = .fill });
defer c.end();
```

| uniform | field |
|---|---|
| `f32`, `i32`, `u32` | a number |
| `bool` | a `bool` |
| vectors | an array or vector of floats |
| `vec3`, `vec4` | also a `ui.Color` |
| `vec2` | also a `ui.Point` |

A field naming no uniform is a compile error. A uniform left out is zero,
with two exceptions:

- `time`, an `f32` left out, is the context's clock (`c.time`), and the
  box then draws every frame. Give `time` yourself to freeze it (as tests
  do) or to start it at zero.
- `pointer`, a `vec2` left out, is where the pointer is, in the box's
  points. Set `c.wants_moves = true` for frames as the pointer moves.

Uniforms share the effect's floats, and the last float holds the pixels
in a point. A `vec3` takes three floats.

| Uniforms take | The effect carries | Cost |
|---|---|---|
| up to 15 floats | 16 floats, `Effect.params` | none |
| 16 to 31 floats | 32 floats, `params` then `Effect.more` | 4 more rows (64 bytes) for that effect only |
| more than 31 floats | a compile error | |

A shader of more than 15 floats is wide (`Shader.wide`). Only its own
effects pay: each GPU uploads 128 bytes of params for them, not 64. Its
GPU code compiles with `FX_WIDE` defined.

`ui.shader.params(&shader, values, scale)` packs values into an effect's
parameters, for an `ui.Effect` built by hand. It returns four `[4]f32`,
or eight for a wide shader: the first four go in `params`, the rest in
`more`.

## The language

ZSL is Zig's syntax for what a shader needs:

- At the top: `uniform name: type;`, `const name = value;`, and
  functions, `pub fn fragment` among them.
- A function is `fn name(a: f32, b: vec2) f32 { ... }`, with at most
  eight parameters. Functions may call each other in any order, but not
  themselves: shaders don't recurse.
- Types: `bool`, `i32`, `u32`, `f32`, `vec2`, `vec3`, `vec4`.
- Statements: `const` and `var` locals, assignments (`=`, `+=` and the
  others, components as `v.xy = ...`), `if` / `else`,
  `while (c) : (i += 1)`, `for (0..n) |i|`, `break`, `continue`,
  `return`.
- Numbers without a type take the one their use needs, as Zig's.
  Conversions are `f32(x)`, `i32(x)`, `u32(x)`.
- Vectors are made as `vec3(v.xy, 1)` or `vec3(0)`. A float scalar mixes
  with vectors (`v * 0.5`). `.xyzw` and `.rgba` swizzle.
- Integers wrap. `<<`, `>>`, `&`, `|`, `^`, `~` and `%` are theirs, and
  `mod()` is the floats'.
- Dividing an integer by zero gives all ones (`-1`, or the largest
  `u32`), as Direct3D does. So does its `%`.
- Hashes of `u32`s (PCG and the like) work the same on every backend.
- Comments are `//`.

Builtins are GLSL's `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2`,
`sinh`, `cosh`, `tanh`, `exp`, `exp2`, `log`, `log2`, `pow`, `sqrt`,
`inversesqrt`, `abs`, `sign`, `floor`, `ceil`, `fract`, `round`, `trunc`,
`mod`, `min`, `max`, `clamp`, `mix`, `step`, `smoothstep`, `length`,
`distance`, `dot`, `cross`, `normalize`, `reflect`; and myzig's:

| builtin | is |
|---|---|
| `size()` | the box's size, in points |
| `pixel_scale()` | the pixels in a point |
| `pixel()` | the pixel's center, in the window's pixels |
| `backdrop(p)` | what is drawn under the box at its point `p`, blurred by the box's `blur`, premultiplied |

A short example of most of it, from the wind example's start:

```zig
uniform seed: u32;
uniform time: f32;
uniform pointer: vec2;

const cell_w = 9.0;
const tau = 6.2831853;

fn pcg(v: u32) u32 {
    const s = v * 747796405 + 2891336453;
    const w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737;
    return (w >> 22) ^ w;
}

pub fn fragment(pos: vec2) vec4 {
    const cell = floor(pos / vec2(cell_w, 18));
    const h = f32(pcg(u32(cell.x) * 7919 + u32(cell.y) + seed) & 1023) / 1023;
    const glow = 1 - smoothstep(0, 120, distance(pos, pointer));
    const v = 0.5 + 0.5 * sin(h * tau + time);
    return vec4(vec3(v * 0.3 + glow * 0.5), 1);
}
```

Prefixes are a way to share code. `chat-glow` compiles each of its
shaders from `palette ++ @embedFile("orb.zsl")`, a file of functions they
all use.

## Errors

Errors are compile errors of the app, with the shader's name, line and
column:

```
shader 'waves':3:24: mismatched types i32 and f32
```

- Types are checked as Zig checks them. There are no implicit conversions
  between `i32`, `u32` and `f32`, beyond untyped numbers.
- Names must be declared.
- A shader too long for its tables is an error (`shader 'x' is too long`),
  and so is recursion.
- `ui.shader.checkSource(&program, src, msg)` compiles at run time, for
  tests of the compiler.

## How it is drawn

A shader box is a backdrop effect ([Transforms and effects](transforms.md)):

1. Paint marks it in paint order.
2. At the mark, each renderer reads what it has drawn so far around the
   box, blurred if asked.
3. It draws the box with the shader, then draws on.

- Direct3D, OpenGL, WebGL and Metal compile the generated source once per
  shader, the first time they draw it.
- On Windows the compiled shader is kept: for the app's other windows, and
  in `shaders` in the app's cache directory for its next runs.
- The CPU renderer runs the twin, a function generated from the same
  program at compile time. A second twin runs eight pixels at once, each
  a lane of a vector, with the same pixels to the bit.
- The generated sources are in `shader.effect` (`hlsl`, `glsl`, `msl`,
  `spirv`). The uniforms' layout is in `shader.uniforms`.
- The experimental Vulkan renderer compiles nothing at run time. ZSL
  makes the SPIR-V at compile time, with no external tools.
- Only builds that may draw with Vulkan make it: `-Dvulkan=true` on Linux,
  and tests. Elsewhere `spirv` is empty, so other apps neither wait for it
  nor carry it.

<details>
<summary>How the SPIR-V is made</summary>

- The module starts from the plain effect's SPIR-V
  (`src/ui/vk_spv/vk_fx_effect.spv`). Its pass is `gl_fx.glsl`'s, so
  sampling, shape, clip and rounding match OpenGL.
- ZSL replaces that module's `effect_color` with the shader's functions
  (`src/ui/shader/spirv*.zig`). Math builtins are GLSL.std.450's.
- Each module adds about 26 KB to a Vulkan build. It costs about a quarter
  of a second of compile time.

</details>

A shader box whose `time` is left to the clock asks for every frame, so
it keeps the app drawing while it is shown. One without it is drawn with
the frames the rest of the view asks for, as any box is.

## Testing shaders

The CPU twin draws in the Tester, so a test renders the view and looks at
its pixels. Freeze `time` by giving it:

```zig
var s: Pane = .{ .frozen = 4 }; // its view passes .time = s.frozen
var t: ui.Tester = undefined;
try t.init(gpa, .init(&s, Pane.view), .{ .width = 240, .height = 160, .scale = 1 });
defer t.deinit();
t.settle(1);
const px = try t.render(gpa);
defer px.deinit(gpa);
// px.bytes: BGRA, px.width × px.height
```

- The examples' views are tested this way. `zig build test` runs the
  tests in `examples/blackhole`, `wind`, `chat-glow`, `effort-slider` and
  `mayoi`.
- `src/ui/shader/tests_gpu.zig` draws shaders that use every part of the
  language with Direct3D 11 (on Windows), OpenGL (through EGL, on Linux)
  and Vulkan. It checks that they match the CPU twin within a level or two.
- `src/ui/shader/tests_spirv.zig` checks each SPIR-V module with
  `spirv-val`, where it is installed.
- `ui.gpu_testing` offers the same comparison to plugins' tests.
