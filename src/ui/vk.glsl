// The Vulkan renderer's shaders (vk.zig): gl.glsl, in Vulkan GLSL 450.
// This file only fixes the version and says what is different; the code is
// gl.glsl's, included, so the arithmetic is one for OpenGL, WebGL and
// Vulkan, and what the CPU renderer (raster.zig) finds for each pixel is
// what this finds. `zig build vk-shaders` compiles it to src/ui/vk_spv/
// (vk_vert.spv with -DVERTEX, vk_frag.spv with -DFRAGMENT).
//
// Interface:
//
//   Vertex input: binding 0, per instance (`gpu.Instance`, 96 bytes), six
//   vec4s: location 0 rect, 1 color, 2 border_color, 3 uv, 4 clip,
//   5 params. Four vertices a quad, a triangle strip (gl_VertexIndex 0..3).
//   Varyings: flat vec4s at locations 0..5, the same six, in that order.
//   Output: location 0, premultiplied; blend ONE, ONE_MINUS_SRC_ALPHA.
//
//   Push constants (vertex and fragment stages), 16 bytes:
//     offset 0: vec4 frame: x, y the target's size in pixels,
//               z pixels a point (w unused).
//
//   Descriptor set 0, combined image samplers (nearest, clamped; the
//   shaders filter by hand), used by the fragment stage, except `rows`,
//   which both stages read:
//     binding 0 atlas   R8_UNORM glyph atlas
//     binding 1 images  R8G8B8A8_UNORM image atlas (BGRA bytes, as GL's)
//     binding 2 rows    R32G32B32A32_SFLOAT, 1024 texels a row
//
//   Rows start at the top, as the CPU's: the viewport is (0, 0, w, h)
//   with positive height and no flip, clip space's y points down as the
//   rows do, and gl_FragCoord's origin is the upper left, so gl.glsl's
//   flips (the vertex shader's, and the fragment shader's count back from
//   the target's height) are not made.

#version 450
#extension GL_GOOGLE_include_directive : require
#define VK_BACKEND 1
#include "gl.glsl"
