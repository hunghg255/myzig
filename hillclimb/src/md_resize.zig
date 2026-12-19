//! md-resize: a live resize of a window showing a long Markdown note
//! (md-stream's 50 KB reply, whole), its width stepped by 1 px a frame
//! from 900 to 700 and back, as dragging a window's edge does. Reports
//! the frame and its layout and paint per step, median and worst.
//!
//!     cd hillclimb && zig build md-resize -- [--steps N]
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const clock = @import("clock.zig");
const md_stream = @import("md_stream.zig");

const Note = struct {
    md: ui.Markdown,
    src: []const u8,

    fn view(s: *Note, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(12) });
        defer ui.end(c);
        _ = ui.markdown(c, s.src, .{ .state = &s.md });
    }
};

fn median(xs: []f64) f64 {
    std.mem.sort(f64, xs, {}, std.sort.asc(f64));
    return xs[xs.len / 2];
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var steps: usize = 200;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args, 0..) |a, i| {
        if (std.mem.eql(u8, a, "--steps") and i + 1 < args.len) steps = try std.fmt.parseInt(usize, args[i + 1], 10);
    }
    const src = try md_stream.reply(gpa);
    defer gpa.free(src);
    var note: Note = .{ .md = .init(gpa), .src = src };
    defer note.md.deinit();
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&note, Note.view), .{ .width = 900, .height = 900, .scale = 2 });
    defer t.deinit();
    t.frame();
    const frames = try gpa.alloc(f64, steps);
    defer gpa.free(frames);
    const lay = try gpa.alloc(f64, steps);
    defer gpa.free(lay);
    const pnt = try gpa.alloc(f64, steps);
    defer gpa.free(pnt);
    var worst: f64 = 0;
    for (0..steps) |i| {
        const half = steps / 2;
        const d: f32 = @floatFromInt(if (i < half) i + 1 else steps - i - 1);
        const t0 = clock.now();
        t.resize(900 - d, 900);
        frames[i] = (clock.now() - t0) * 1e3;
        lay[i] = t.ctx.stats.layout_ms;
        pnt[i] = t.ctx.stats.paint_ms;
        worst = @max(worst, frames[i]);
    }
    std.debug.print("md-resize: {d} bytes, {d} nodes, {d} steps ({s})\n", .{ src.len, t.ctx.stats.nodes, steps, @tagName(@import("builtin").mode) });
    std.debug.print("frame  median {d:>7.3} ms  worst {d:>7.3} ms\n", .{ median(frames), worst });
    std.debug.print("layout median {d:>7.3} ms\n", .{median(lay)});
    std.debug.print("paint  median {d:>7.3} ms\n", .{median(pnt)});
}
