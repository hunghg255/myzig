// The Vulkan renderer's passes for backdrop effects and blurred layers
// (vk_fx.zig): gl_fx.glsl, in Vulkan GLSL 450, as vk.glsl is of gl.glsl.
// `zig build vk-shaders` compiles it to src/ui/vk_spv/ (see below).
//
// Modules (one vertex shader, five fragment ones, as gl_fx.zig's programs):
//
//   vk_fx_vert.spv    -DVERTEX            every pass
//   vk_fx_down.spv    -DDOWN              gl_fx.zig's `down` program
//   vk_fx_blur.spv    -DBLUR              `blur`
//   vk_fx_layer.spv   -DLAYER             `layer`
//   vk_fx_clear.spv   -DCLEAR             `clear`
//   vk_fx_effect.spv  -DEFFECT_PLAIN      `plain`: an effect without a
//                     shader, gl_fx.zig's `plain_color` and `effect_main`
//   vk_fx_effect_wide.spv  -DEFFECT_PLAIN -DFX_WIDE   the same with eight
//                     vec4s of params: the base of wide ZSL shaders
//   vk_fx_effect_over.spv, vk_fx_effect_over_wide.spv  the same two with
//                     -DFX_OVER: the bases of over ZSL shaders
//                     (`effect.Shader.over`), whose `effect_rgba` is
//                     drawn as it is
//
// An effect with a shader of its own compiles through vk_effect.glsl
// instead, ahead of time (`effect.Shader.spirv`). A ZSL shader's module is
// vk_fx_effect.spv with its `effect_color` replaced (shader/spirv.zig, at
// Zig's compile time), found with `backdrop_at` by their debug names:
// compile it without stripping them (glslangValidator -V keeps them).
//
// Interface:
//
//   No vertex input: four vertices, a triangle strip (gl_VertexIndex
//   0..3) covering the pixels `area` (x, y, w, h) of the target.
//   Output: location 0; blend ONE, ONE_MINUS_SRC_ALPHA for `layer` and
//   `effect`, none for the others.
//
//   Push constants (vertex and fragment stages), 128 bytes, `vec4 fx[8]`
//   (gl_fx.glsl's `fx` without the effect's params, in this order):
//     offset   0: area    pixels drawn (x, y, w, h)
//     offset  16: info    down, sigma, radius, transparent past the ends
//     offset  32: dir     the blur's direction (x, y), the source's texels
//     offset  48: shape   the effect's box in pixels (x, y, w, h)
//     offset  64: shape2  radius in pixels, pixels a point, the clip's
//                         rounding
//     offset  80: clip    in points
//     offset  96: origin  the backdrop's corner in the frame, its texels
//     offset 112: target  the target's size in pixels (z unused)
//
//   Descriptor set 0 (its own pipeline layout, apart from vk.glsl's):
//     binding 0 src     combined image sampler, nearest, the pass's source
//   Descriptor set 1 (the effect passes only):
//     binding 0 params  uniform buffer, dynamic offset, the effect's
//                       params, `vec4 params[4]` (64 bytes; with
//                       FX_WIDE `vec4 params[8]`, 128 bytes, the range
//                       bound)
//
//   Every texture and the frame hold their rows from the top, and the
//   viewport is (0, 0, target w, target h) with no flip, so no pass
//   counts rows back from the target's height (`target.z`, which says in
//   GL which a pass draws, is not read) and copies between the frame and
//   a texture do not flip.

#version 450
#extension GL_GOOGLE_include_directive : require
#ifdef EFFECT_PLAIN
#include "vk_effect.glsl"

// gl_fx.zig's `plain_color`, as it is there; with FX_OVER, the base of
// over ZSL shaders, which replace its `effect_rgba`.
#ifdef FX_OVER
vec4 effect_rgba(EffectIn i) { return vec4(backdrop_at(i, i.p), 1.0); }
#else
vec3 effect_color(EffectIn i) { return backdrop_at(i, i.p); }
#endif
#else
#define VK_BACKEND 1
#include "gl_fx.glsl"
#endif
