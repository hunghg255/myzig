# The first effect made every pass (2026-12-24)

The first effect or layer a renderer drew made all its passes: down,
blur, layer, clear and the plain effect. Each is now made when it first
draws, in OpenGL, Direct3D, Metal and Vulkan. WebGL already did so. A box
with a shader needs one of the five, a plain blur three.

On Windows the compiled shaders are also kept for the process (each
window has a device of its own, and a lost one is made again) and in
`shaders` in the app's cache directory (`src/ui/shader_cache.zig`).

The first frame with an effect, a renderer each, `Renderer.drawOffscreen`,
400 × 200 pixels. OpenGL on llvmpipe, Mesa's shader cache off, ReleaseFast;
ms, median of three runs.

| the frame draws | before | now |
|---|---|---|
| a lens shader | 671 | 618 |
| a blurred backdrop | 722 | 695 |
| a blurred layer | 230 | 197 |
| a layer, not blurred | 160 | 111 |

Most of the time is llvmpipe compiling shaders for the CPU as they first
draw, which a GPU does not do. Before that, making each fixed pass took
about 10 ms and the plain effect 25. Not measured: Direct3D, Metal and Vulkan, and
the Windows cache, which only its unit test has run.

ReleaseSmall: Linux counter 850,392 → 850,440 bytes, hello 984,920 →
984,968. Windows counter 1,368,576 → 1,375,744, hello 1,375,744 →
1,382,912 (the cache and its files).
