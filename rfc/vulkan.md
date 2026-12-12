# RFC: a Vulkan renderer

Status: phase 1 under way (2026-12-12).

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
| `Renderer.init(gpa)` | instance, physical device (any, lavapipe included), device, queue, command pool, pipeline; `error.NoVulkan` when there is none |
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
| `src/ui/vk_mem.zig` | buffers and images with their memory, uploads through a staging buffer, one-shot command buffers |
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
- The target is `R8G8B8A8_UNORM`, top row first. Vulkan's clip space has
  y down, so the vertex shader drops `gl.glsl`'s flip; the fragment
  shader's row count matches.
- Draws are recorded into one command buffer per frame, submitted and
  waited on with a fence (offscreen phase 1 needs no swapchain).

## Phases

1. **Offscreen renderer, Linux (and Windows compiling).** Loader,
   shaders, renderer, base instances (quads, borders, rounded clips,
   glyphs, pictures, shadows, transforms, gradients) matching the CPU in
   `gpu_fx_test.zig` and `vk_test.zig` on lavapipe; then effects and
   blurred layers (`vk_fx.zig`); damage parts.
2. **On screen.** Windows: `VK_KHR_win32_surface` and a swapchain on the
   surface's window, chosen by an option, Direct3D 11 the default.
   Linux: GTK has no Vulkan surface to draw into; first frames read back
   into the CPU path's presenter, later dmabuf export into a GTK
   texture. Chosen by `MYZIG_RENDERER=vulkan`.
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
