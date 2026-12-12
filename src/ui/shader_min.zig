//! Shader sources as apps embed them: without comments, indentation or
//! blank lines, at compile time. The renderers compile their sources at
//! run time (OpenGL, WebGL, Metal, and Direct3D's effect passes), and the
//! text is in every app: what explains it to people need not be. Neither
//! need the `#ifdef VK_BACKEND` branches, which only Vulkan's SPIR-V
//! (`vk.glsl`, compiled ahead of time) takes.
const std = @import("std");

/// `src` with `//` comments, leading spaces, blank lines and
/// `#ifdef VK_BACKEND` branches removed (an `#else` branch stays); lines
/// stay lines (preprocessor directives need theirs).
pub fn minify(comptime src: []const u8) *const [minifiedLen(src):0]u8 {
    comptime {
        @setEvalBranchQuota(src.len * 40 + 1000);
        var out: [minifiedLen(src):0]u8 = undefined;
        var n: usize = 0;
        var it: Lines = .{ .it = std.mem.splitScalar(u8, src, '\n') };
        while (it.next()) |line| {
            @memcpy(out[n..][0..line.len], line);
            out[n + line.len] = '\n';
            n += line.len + 1;
        }
        out[n] = 0;
        const final = out;
        return &final;
    }
}

fn minifiedLen(comptime src: []const u8) usize {
    @setEvalBranchQuota(src.len * 40 + 1000);
    var n: usize = 0;
    var it: Lines = .{ .it = std.mem.splitScalar(u8, src, '\n') };
    while (it.next()) |line| n += line.len + 1;
    return n;
}

/// The lines kept: stripped, not blank, outside Vulkan's branches.
const Lines = struct {
    it: std.mem.SplitIterator(u8, .scalar),
    /// Inside `#ifdef VK_BACKEND`: dropping its lines, or keeping its
    /// `#else` branch's; `depth` counts the `#if`s opened inside.
    vk: enum { none, drop, keep } = .none,
    depth: usize = 0,

    fn next(self: *Lines) ?[]const u8 {
        while (self.it.next()) |raw| {
            const line = strip(raw);
            if (line.len == 0) continue;
            if (self.vk == .none) {
                if (std.mem.eql(u8, line, "#ifdef VK_BACKEND")) {
                    self.vk = .drop;
                    self.depth = 0;
                    continue;
                }
                return line;
            }
            if (std.mem.startsWith(u8, line, "#if")) {
                self.depth += 1;
            } else if (std.mem.startsWith(u8, line, "#endif")) {
                if (self.depth == 0) {
                    self.vk = .none;
                    continue;
                }
                self.depth -= 1;
            } else if (self.depth == 0 and self.vk == .drop and std.mem.startsWith(u8, line, "#else")) {
                self.vk = .keep;
                continue;
            }
            if (self.vk == .keep) return line;
        }
        return null;
    }
};

/// A line without its comment and the spaces around it.
fn strip(raw: []const u8) []const u8 {
    var line = raw;
    if (std.mem.indexOf(u8, line, "//")) |at| line = line[0..at];
    return std.mem.trim(u8, line, " \t\r");
}

test "comments, indentation and blank lines go; code and directives stay" {
    const out = comptime minify(
        \\#version 330 core
        \\// A comment.
        \\
        \\float f(float x) { // trailing
        \\    return x * 2.0;
        \\}
        \\
    );
    try std.testing.expectEqualStrings("#version 330 core\nfloat f(float x) {\nreturn x * 2.0;\n}\n", out);
}

test "Vulkan's branches go, their #else stays, nested #ifs are followed" {
    const out = comptime minify(
        \\#ifdef VK_BACKEND
        \\#ifdef VERTEX
        \\vk_vertex();
        \\#endif
        \\vk();
        \\#else
        \\#ifdef VERTEX
        \\gl_vertex();
        \\#endif
        \\gl();
        \\#endif
        \\#ifdef VK_BACKEND
        \\only_vk();
        \\#endif
        \\after();
        \\
    );
    try std.testing.expectEqualStrings("#ifdef VERTEX\ngl_vertex();\n#endif\ngl();\nafter();\n", out);
}
