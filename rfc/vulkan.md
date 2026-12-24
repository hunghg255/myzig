# RFC: a Vulkan renderer

Status: phase 1 done (2026-12-12). Phases 2 and 3 remain.

## Why

myzig draws native UI with one renderer per platform: Metal (macOS),
Direct3D 11 (Windows), OpenGL 3.3 / ES 3.0 (Linux), WebGL 2 (browsers),
and the CPU (`raster*.zig`), which every GPU renderer matches pixel for
pixel. A Vulkan renderer adds:

- a modern API on Linux, where OpenGL drivers vary most, and on Windows
  next to Direct3D 11;
- shaders compiled ahead of time (SPIR-V): no driver compiling GLSL on
  first frame;
- a path to compute (blurs and effects as compute passes) later.

It does not replace anything. OpenGL and Direct3D 11 stay the defaults;
the CPU stays the twin.

## Rules it keeps

- **No C.** Vulkan is loaded at run time: `dlopen("libvulkan.so.1")` on
  Linux, `LoadLibraryW("vulkan-1.dll")` on Windows, then
  `vkGetInstanceProcAddr`. macOS and the web return
  `error.Unsupported` (Metal and WebGL serve them).
- **The CPU twin.** Every pixel is what `raster.zig` computes, to the
  tolerance the OpenGL tests allow. The shaders are `gl.glsl` and
  `gl_fx.glsl`'s arithmetic, not a rewrite.
- **Apps pay only for what they use.** Nothing outside tests and an
  app's own choice references `vk*.zig`, so counter and hello do not
  grow.
- **Headless.** Tests draw offscreen and read back, on Mesa's lavapipe
  (a CPU Vulkan driver) in the container; they skip where no Vulkan
  driver is found.
- **600 lines a file**, Zig 0.17 APIs.

## Design

The renderer has the OpenGL renderer's API (`gl.zig`), so tests and
surfaces take either:

| Function | Does |
|---|---|
| `Renderer.init(gpa)` | instance, physical device (any, lavapipe included), device, queue, command pool, pipeline; `error.Unsupported` when there is none |
| `deinit`, `name` | |
| `syncAtlas(mask, generation, dirty)` | the glyph atlas, R8 |
| `syncImages(images)` | the image atlas, BGRA bytes in RGBA8 |
| `drawPart(instances, scale, w, h, clear, part)` into a target | one instanced draw, split at markers for effects and layers; `part` a scissor (`damage.zig`) |
| `newTarget`, `freeTarget`, `drawTarget`, `readTarget` | targets drawn across frames, for tests |
| `drawOffscreen(gpa, instances, size, scale, clear)` | BGRA premultiplied pixels, `w * 4` bytes a row |

Files (each under 600 lines):

| File | Holds |
|---|---|
| `src/ui/vk_api.zig` | the loader and the subset of Vulkan types, enums and functions used (instance, device and command functions, as `extern struct`s and function pointers) |
| `src/ui/vk.glsl`, `src/ui/vk_fx.glsl` | Vulkan GLSL 450: `gl.glsl` and `gl_fx.glsl` with bindings and push constants, kept as close to them as the language allows |
| `src/ui/vk_spv/*.spv` | the SPIR-V, committed, embedded with `@embedFile`; `zig build vk-shaders` makes it again with `glslangValidator -V` and checks it with `spirv-val` |
| `src/ui/vk.zig` | the renderer: device, buffers, images, descriptor set, render pass, pipeline, draw, targets, readback |
| `src/ui/vk_mem.zig` | buffers and images, uploads through a staging buffer, one-shot command buffers |
| `src/ui/vk_alloc.zig` | device memory in 16 MiB blocks per memory type and kind, a range for each buffer and image (below) |
| `src/ui/vk_fx.zig` | effects and blurred layers, as `gl_fx.zig` makes them |
| `src/ui/vk_test.zig` | the renderer against the CPU, as `gl_test.zig` |

How it draws:

- One graphics pipeline, `gpu.Instance`'s six `vec4`s as per-instance
  vertex attributes, four vertices a quad, triangle strip.
- Push constants carry `frame` (target size in pixels, pixels a point).
- Descriptor set: atlas (R8), image atlas (RGBA8), rows (RGBA32F, 1024
  texels a row), each a combined image sampler with nearest filtering;
  the shaders filter by hand, as `gl.glsl` does.
- Blending as OpenGL's: premultiplied output, `ONE, ONE_MINUS_SRC_ALPHA`.
- The target is `B8G8R8A8_UNORM` (see Deviations), top row first. Vulkan's clip space has
  y down, so the vertex shader drops `gl.glsl`'s flip; the fragment
  shader's row count matches.
- Draws are recorded into one command buffer per frame, submitted and
  waited on with a fence (offscreen phase 1 needs no swapchain).

## Phase 1 as built

Phase 1 is an offscreen renderer on Linux and Windows. `init` returns
`error.Unsupported` on macOS, the web and where there is no driver.
Nothing outside tests imports it, so apps do not grow.

- The shaders share source with `gl.glsl` and `gl_fx.glsl` through
  `VK_BACKEND`. SPIR-V is committed in `src/ui/vk_spv/`; `zig build
  vk-shaders` makes it again and needs `glslangValidator` and `spirv-val`.
- Effects and blurred layers work (`vk_fx.zig`). An effect's shader
  draws from SPIR-V compiled ahead of time (`effect.Shader.spirv`, made
  through `vk_effect.glsl`); effect params are a uniform buffer, set 1.
- Tests compare with the CPU on lavapipe and skip without a driver. They
  ran under the Khronos validation layer, sync validation included, with
  0 errors.
- Memory is sub-allocated (`vk_alloc.zig`), not one `vkAllocateMemory`
  for each resource: drivers cap allocations (often 4096) and the
  best-practices layer warns on small ones. A block is 16 MiB of one
  memory type; ranges are first-fit with merging on free (`Ranges`, tested
  without a GPU). Buffers and images never share a block, so
  `bufferImageGranularity` needs no padding (buffers are linear, images
  optimal). Host blocks are coherent and mapped once, so
  `nonCoherentAtomSize` is not needed. Resources over 4 MiB get a block of
  their own, freed with them; an empty block is freed unless it is its
  pool's last. The "Vulkan" tests made 233 allocations before and 30 now,
  and the layer's best-practices warnings (small allocation, small
  dedicated allocation, command pool reset) are gone: 0 errors, 0 sync
  hazards, 0 warnings. The command pool is reset as a whole.
- Not run on Windows or on a real GPU yet.

### Deviations from the design

| Design | Built | Why |
|---|---|---|
| target `R8G8B8A8_UNORM` | `B8G8R8A8_UNORM` | the CPU's pixels are BGRA, so readback needs no swizzle; also the usual swapchain format for phase 2 |
| `drawPart(instances, scale, w, h, clear, part)` | `drawPart` also takes the target | as `gl.zig`'s does, so targets live across frames |
| effects with their own GLSL, compiled at run time | their SPIR-V, made ahead of time (`effect.Shader.spirv`); none draws the plain effect | no C, so no glslang in the app; ZSL makes its own at compile time (below); the glass plugin ships one (`plugins/glass/src/glass.spv`), embedded only where `ui.effect.vulkan` |
| effect params beside the other constants | a dynamic uniform buffer, set 1 | the 128 bytes of push constants are full |
| effect passes clipped to the part | not clipped | matches OpenGL and the CPU |

## Phases

1. **Offscreen renderer, Linux (and Windows compiling). Done.** Loader,
   shaders, renderer, base instances (quads, borders, rounded clips,
   glyphs, pictures, shadows, transforms, gradients) matching the CPU in
   `gpu_fx_test.zig` and `vk_test.zig` on lavapipe; then effects and
   blurred layers (`vk_fx.zig`); damage parts.
2. **On screen.** Windows: `VK_KHR_win32_surface` and a swapchain on the
   surface's window, chosen by an option, Direct3D 11 the default.
   Linux: GTK has no Vulkan surface to draw into; first frames read back
   into the CPU path's presenter, later dmabuf export into a GTK
   texture.
   - **Linux readback: done**, chosen at build time by `-Dvulkan=true`
     (`linux/surface_vk.zig`): a GtkDrawingArea, frames drawn in part
     into a kept target, the part read back and shown through cairo; no
     driver falls back to OpenGL or the CPU. Tested on lavapipe under Xvfb
     with the validation layer (`linux/surface_vk_test.zig`).
   - Remaining: the Windows swapchain, and Linux zero-copy presentation
     (dmabuf), with a run-time choice in place of the build option.
   - **ZSL shaders: done.** `ui.shader.compile` makes SPIR-V at Zig's
     compile time, with no external tool (`src/ui/shader/spirv*.zig`).
     The module is `vk_fx_effect.spv` with its `effect_color` replaced by
     the shader's functions, so the pass around them is glslang's output
     of `gl_fx.glsl`. Only builds with `-Dvulkan=true` on Linux, and
     tests, make it: other apps do not grow. Each module is about 26 KB
     and a quarter of a second of compile time. Checked by `spirv-val`
     and drawn against the CPU twin on lavapipe
     (`src/ui/shader/tests_spirv.zig`).
3. **Compute.** Blurs and effects as compute passes, if they measure
   faster.

## Who does what (phase 1)

| Task | Owner | Depends on |
|---|---|---|
| A. `vk_api.zig`: loader, types, a test that makes an instance and lists devices on lavapipe | subagent (Sonnet) | |
| B. `vk.glsl`, `vk_fx.glsl`, SPIR-V, `zig build vk-shaders` | subagent (Sonnet) | |
| C. `vk.zig`, `vk_mem.zig`, `vk_test.zig`, `withVk` in `gpu_fx_test.zig`: base instances | subagent (Opus) | A, B |
| D. `vk_fx.zig`: effects and blurred layers, damage parts | subagent (Opus) | C |
| E. Docs (en/vi), this RFC's status | subagent (Sonnet) | D |
| Review between steps, full test suites, sizes, PR | the lead | all |
