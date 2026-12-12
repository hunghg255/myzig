// glass.glsl for Vulkan (`glass.spv`, which shader.zig embeds only where
// Vulkan can draw, `ui.effect.vulkan`): `zig build vk-shaders` in the
// plugin compiles it, as vk_effect.glsl says apps do.
#version 450
#extension GL_GOOGLE_include_directive : require
#include "vk_effect.glsl"
#include "glass.glsl"
