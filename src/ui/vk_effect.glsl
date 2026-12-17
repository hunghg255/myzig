// The Vulkan effect pass (vk_fx.zig) of an effect with a shader of its
// own: gl_fx.glsl's EFFECT program, in Vulkan GLSL 450, with gl_fx.zig's
// `effect_main`. An effect's `effect_color` follows it, as in OpenGL, and
// its SPIR-V goes in `effect.Shader.spirv`. Vulkan has no compiler at run
// time, so an app compiles each effect ahead of time, through a file of
// its own that includes this one and then the effect's GLSL (the same
// file `effect.Shader.glsl` embeds); ZSL shaders (`ui.shader.compile`)
// need none of this, they make theirs at compile time (shader/spirv.zig):
//
//   // tint_vk.glsl
//   #version 450
//   #extension GL_GOOGLE_include_directive : require
//   #include "vk_effect.glsl"
//   #include "tint.glsl"
//
//   glslangValidator -V --target-env vulkan1.0 -S frag -I<myzig>/src/ui -o tint.spv tint_vk.glsl
//
// testdata/tint_vk.glsl is one (`zig build vk-shaders` compiles it), and
// vk_fx.glsl's plain effect includes this file too. Its interface is
// vk_fx.glsl's, with the effect's params (`EffectIn.params`) at
//
//   Descriptor set 1:
//     binding 0 params  uniform buffer, dynamic offset, `vec4 params[4]`
//                       (`vec4 params[8]` for a wide shader: define
//                       FX_WIDE before including this file)

#define VK_BACKEND 1
#define EFFECT 1
#include "gl_fx.glsl"

// An over shader (`effect.Shader.over`, FX_OVER defined before this file)
// has `effect_rgba` in place of `effect_color`: the main below draws it
// through `effect_cover` (its alpha) and `effect_color` (its color, not
// premultiplied), as the emitted GLSL of one does (shader/emit.zig).
#ifdef FX_OVER
vec4 effect_rgba(EffectIn i);
vec4 fx_over;
float fx_cover(EffectIn i) {
    float k = effect_cover(i);
    if (k <= 0.0) return 0.0;
    fx_over = effect_rgba(i);
    return k * fx_over.a;
}
vec3 effect_color(EffectIn i) { return fx_over.a > 0.0 ? fx_over.rgb / fx_over.a : vec3(0.0); }
#define effect_cover fx_cover
#else
vec3 effect_color(EffectIn i);
#endif

void main() {
    EffectIn i = effect_in();
    float cov = effect_cover(i);
    if (cov <= 0.0) discard;
    // Rounded as the CPU rounds where the shape covers the pixel whole.
    vec3 c = floor(clamp(effect_color(i), 0.0, 1.0) * 255.0 + 0.5) / 255.0;
    out_color = vec4(c * cov, cov);
}
