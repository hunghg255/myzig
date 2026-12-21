//! How tall blocks will be, reckoned from their text without shaping it,
//! for chunks never shown at this width (`view_chunks.zig`): each line of
//! source wraps at about half an em a character, code at six tenths of its
//! smaller size, as Rune reckons (`estimate.rs`). Off by a line here and
//! there; what shows is measured, and what was reckoned is only the room
//! of what does not.
const std = @import("std");
const doc = @import("document.zig");
const view = @import("view.zig");

/// The height blocks `[from, to)` of the root will take at `width`.
pub fn chunk(v: *const view.V, from: u32, to: u32, width: f32) f32 {
    var h: f32 = 0;
    var n: u32 = 0;
    var i = from;
    while (i < to) : (i = v.d.block(i).next) {
        h += block(v, i, width);
        n += 1;
    }
    return h + v.opts.size * 0.8 * @as(f32, @floatFromInt(n -| 1));
}

fn block(v: *const view.V, i: u32, width: f32) f32 {
    const b = v.d.block(i).*;
    const em = v.opts.size;
    const src = v.d.source()[b.start..@min(b.end, v.d.source().len)];
    return switch (b.kind) {
        .thematic_break => em * 0.8,
        .code_block => lines(src, width - em * 2, em * 0.9 * 0.6, v.opts.wrap_code) * em * 0.9 * 1.3 + em * 2.4,
        .table => rows(src) * (em * v.opts.leading + em * 0.7),
        .heading => lines(src, width, em * 1.3 * 0.55, true) * em * 1.6 + em * 0.5,
        else => lines(src, width, em * 0.52, true) * @ceil(em * v.opts.leading) + em * 0.3 * @as(f32, @floatFromInt(@max(1, count(src, "\n\n")))),
    };
}

/// The lines `src` takes at `width`, a character `cw` wide.
fn lines(src: []const u8, width: f32, cw: f32, wrap: bool) f32 {
    const per: f32 = @max(1, @floor(@max(width, cw) / cw));
    var n: f32 = 0;
    var it = std.mem.splitScalar(u8, src, '\n');
    while (it.next()) |l| {
        if (std.mem.trim(u8, l, " \t\r").len == 0) continue;
        // Characters, not bytes: a letter with marks is two or three.
        const chars: f32 = @floatFromInt(std.unicode.utf8CountCodepoints(l) catch l.len);
        n += if (wrap) @max(1, @ceil(chars / per)) else 1;
    }
    return @max(1, n);
}

fn rows(src: []const u8) f32 {
    return @floatFromInt(@max(1, count(src, "\n") -| 1));
}

fn count(s: []const u8, needle: []const u8) usize {
    return std.mem.count(u8, s, needle);
}
