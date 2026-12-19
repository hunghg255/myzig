const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // Benchmarks measure release code unless told otherwise.
    const optimize = b.option(std.lang.Optimize, "optimize", "Optimization mode (default fast)") orelse .fast;

    const dep = b.dependency("myzig", .{ .target = target, .optimize = optimize });
    const myzig = dep.module("myzig");
    // The liquid plugin's sources, on the same myzig (the `liquid` scene).
    const liquid = b.createModule(.{
        .root_source_file = dep.path("plugins/liquid/src/liquid.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "myzig", .module = myzig }},
    });
    const exe = b.addExecutable(.{
        .name = "hillclimb",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "myzig", .module = myzig }, .{ .name = "liquid", .module = liquid } },
        }),
    });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.setCwd(b.path("."));
    run.addPassthruArgs();
    b.step("run", "Run the hill-climb benchmarks (headless)").dependOn(&run.step);

    // Markdown streamed token by token (src/md_stream.zig).
    const md = b.addExecutable(.{
        .name = "md-stream",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/md_stream.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "myzig", .module = myzig }},
        }),
    });
    b.installArtifact(md);
    const md_run = b.addRunArtifact(md);
    md_run.addPassthruArgs();
    b.step("md-stream", "Stream a long Markdown reply token by token (headless)").dependOn(&md_run.step);

    // A long Markdown note through a live resize (src/md_resize.zig).
    const mr = b.addExecutable(.{
        .name = "md-resize",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/md_resize.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "myzig", .module = myzig }},
        }),
    });
    b.installArtifact(mr);
    const mr_run = b.addRunArtifact(mr);
    mr_run.addPassthruArgs();
    b.step("md-resize", "Resize a window showing a long Markdown note (headless)").dependOn(&mr_run.step);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.step("test", "Check timing buffers and history comparability").dependOn(&b.addRunArtifact(tests).step);
}
