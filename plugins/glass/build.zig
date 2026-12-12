const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("myzig", .{ .target = target, .optimize = optimize });
    const myzig = dep.module("myzig");
    const mod = b.addModule("glass", .{
        .root_source_file = b.path("src/glass.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "myzig", .module = myzig }},
    });

    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names contain this") orelse &.{};
    const unit = b.addTest(.{ .filters = filters, .root_module = mod });
    const tests = b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "glass", .module = mod }, .{ .name = "myzig", .module = myzig } },
    }) });
    const test_step = b.step("test", "Run the tests (the effect over pixels, panes through ui.Tester)");
    const check = b.step("check", "Compile the tests without running them (any -Dtarget)");
    for ([_]*std.Build.Step.Compile{ unit, tests }) |t| {
        test_step.dependOn(&b.addRunArtifact(t).step);
        check.dependOn(&t.step);
    }

    // Rebuilds src/glass.spv, which is committed (builds need no tools).
    const vk = b.step("vk-shaders", "Compile glass_vk.glsl to SPIR-V (glslangValidator) and validate it (spirv-val)");
    const need = b.addSystemCommand(&.{ "sh", "-c", "command -v glslangValidator >/dev/null && command -v spirv-val >/dev/null || { echo 'vk-shaders needs glslangValidator and spirv-val on PATH (glslang-tools, spirv-tools); src/glass.spv is committed, so builds do not need them' >&2; exit 1; }" });
    const compile = b.addSystemCommand(&.{ "glslangValidator", "-V", "--target-env", "vulkan1.0", "-S", "frag" });
    compile.addPrefixedDirectoryArg("-I", dep.path("src/ui"));
    compile.addArgs(&.{ "-o", "glass.spv", "glass_vk.glsl" });
    compile.setCwd(b.path("src"));
    compile.step.dependOn(&need.step);
    const valid = b.addSystemCommand(&.{ "spirv-val", "--target-env", "vulkan1.0", "glass.spv" });
    valid.setCwd(b.path("src"));
    valid.step.dependOn(&compile.step);
    vk.dependOn(&valid.step);
}
