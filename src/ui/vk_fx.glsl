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
//
// An effect's own GLSL (`effect.Shader.glsl`) needs a compiler at run
// time: Vulkan draws such an effect as the plain one.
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
//     binding 0 src  combined image sampler, nearest, the pass's source
//
//   Every texture and the frame hold their rows from the top, and the
//   viewport is (0, 0, target w, target h) with no flip, so no pass
//   counts rows back from the target's height (`target.z`, which says in
//   GL which a pass draws, is not read) and copies between the frame and
//   a texture do not flip.

#version 450
#extension GL_GOOGLE_include_directive : require
#define VK_BACKEND 1
#ifdef EFFECT_PLAIN
#define EFFECT 1
#endif
#include "gl_fx.glsl"
#ifdef EFFECT_PLAIN
#ifndef VERTEX
// gl_fx.zig's `plain_color` and `effect_main`, as they are there.

vec3 effect_color(EffectIn i) { return backdrop_at(i, i.p); }

void main() {
    EffectIn i = effect_in();
    float cov = effect_cover(i);
    if (cov <= 0.0) discard;
    // Rounded as the CPU rounds where the shape covers the pixel whole.
    vec3 c = floor(clamp(effect_color(i), 0.0, 1.0) * 255.0 + 0.5) / 255.0;
    out_color = vec4(c * cov, cov);
}
#endif
#endif
