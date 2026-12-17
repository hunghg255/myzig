//! The Vulkan renderer's shaders as SPIR-V words, from `vk_spv/` (made by
//! `zig build vk-shaders` out of `vk.glsl` and `vk_fx.glsl`; their header
//! comments say what each takes). Each is a `[]const u32`, 4-byte aligned
//! as `vkCreateShaderModule` needs.
const std = @import("std");

fn words(comptime path: []const u8) []const u32 {
    const Bytes = struct {
        const data align(4) = @embedFile(path).*;
    };
    return @as([*]const u32, @ptrCast(&Bytes.data))[0 .. Bytes.data.len / 4];
}

/// `gl.glsl`'s program: the instanced quads.
pub const vert = words("vk_spv/vk_vert.spv");
pub const frag = words("vk_spv/vk_frag.spv");

/// `gl_fx.glsl`'s passes: one vertex shader, and a fragment shader each
/// for downsampling, blurring, copying a layer, clearing, and an effect
/// without a shader of its own (one with a shader brings its SPIR-V,
/// `effect.Shader.spirv`).
pub const fx_vert = words("vk_spv/vk_fx_vert.spv");
pub const fx_down = words("vk_spv/vk_fx_down.spv");
pub const fx_blur = words("vk_spv/vk_fx_blur.spv");
pub const fx_layer = words("vk_spv/vk_fx_layer.spv");
pub const fx_clear = words("vk_spv/vk_fx_clear.spv");
pub const fx_effect = words("vk_spv/vk_fx_effect.spv");
/// The base of wide ZSL shaders' modules (`shader/spirv.zig`, at compile
/// time): Vulkan apps do not draw from it.
pub const fx_effect_wide = words("vk_spv/vk_fx_effect_wide.spv");

const all = .{ vert, frag, fx_vert, fx_down, fx_blur, fx_layer, fx_clear, fx_effect, fx_effect_wide };

test "each module is SPIR-V: the magic number, whole words, aligned" {
    inline for (all) |m| {
        try std.testing.expect(m.len > 5);
        try std.testing.expectEqual(@as(u32, 0x07230203), m[0]);
        try std.testing.expect(@intFromPtr(m.ptr) % 4 == 0);
    }
}

test "the committed files are whole words" {
    inline for (.{ "vert", "frag", "fx_vert", "fx_down", "fx_blur", "fx_layer", "fx_clear", "fx_effect", "fx_effect_wide" }) |name| {
        const bytes = @embedFile("vk_spv/vk_" ++ name ++ ".spv");
        try std.testing.expect(bytes.len % 4 == 0);
    }
}

test "the effect pass's entry in vk_effect.glsl and the plain effect are gl_fx.zig's" {
    const fx = @import("gl_fx.zig");
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("vk_effect.glsl"), fx.effect_main) != null);
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("vk_fx.glsl"), fx.plain_color) != null);
}

test "the test effect's SPIR-V is a module" {
    const m = @import("effect.zig").spirv(@embedFile("testdata/tint.spv"));
    try std.testing.expectEqual(@as(u32, 0x07230203), m[0]);
}
