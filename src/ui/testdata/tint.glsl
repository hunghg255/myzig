// gpu_fx_test.zig's tint effect (`tint_shader.glsl`): the backdrop 3
// pixels to the right, times params[0].xyz, plus params[0].w.
vec3 effect_color(EffectIn i) {
    vec3 b = backdrop_at(i, i.p + vec2(3.0, 0.0));
    return b * i.params[0].xyz + i.params[0].w;
}
