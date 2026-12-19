//! `MYZIG_FRAME_LOG=path`: one JSON line per frame of native UI, for
//! tools and agents to see what frames cost without a profiler:
//!
//!     {"frame":42,"window":"7f3a…","t":1.204,"dt_ms":16.7,"cpu_ms":0.41,
//!      "ms":{"build":0.08,"layout":0.12,"paint":0.15,"total":0.35},
//!      "passes":1,"nodes":812,"instances":1201,
//!      "lines":{"used":300,"shaped":3},"arena_bytes":65536,
//!      "damage":{"px":4800,"rects":2,"of":1152000},
//!      "allocs":{"build":[3,512],"layout":[0,0],"paint":[1,96]}}
//!
//! - `t`: seconds since the first frame logged; `dt_ms`: since the last.
//! - `cpu_ms`: the thread's CPU time over the frame (its build, layout and
//!   paint); `ms`: each phase's wall time, as `c.stats` has them.
//! - `lines`: lines of text the frame used, and those shaped anew (the
//!   others came from the cache).
//! - `arena_bytes`: what the frame's arena holds.
//! - `damage`: the pixels a renderer drawing in part redraws, compared
//!   with the frame before as `damage.zig` does; `rects` 0 with `px`
//!   equal to `of` is a frame drawn whole.
//! - `allocs`: per phase, the allocations made through the context's and
//!   the text system's allocators and the bytes asked for
//!   (`frame_allocs.zig`); a frame that settled makes none.
//!
//! The renderer's own time is not in it: it draws after, in each window's
//! surface. Like the inspector, the log is a debug tool: it is compiled in
//! only where the inspector is (Debug builds, or `-Dinspector=true`), so
//! it costs a release nothing. Frames of every window and of `ui.Tester`
//! go to the one file, which is made anew when the first frame comes.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu.zig");
const text = @import("text.zig");
const damage = @import("damage.zig");
const Context = @import("context.zig").Context;
const now = @import("clock.zig").now;
const allocs = @import("frame_allocs.zig");

/// Whether this build can log frames (its inspector's builds); browsers
/// have no environment or files to log to.
pub const enabled = @import("inspector.zig").enabled and builtin.os.tag != .wasi and builtin.os.tag != .freestanding;

const State = struct {
    /// The environment was read: the file is open, or there is none.
    checked: bool = false,
    file: ?std.Io.File.Writer = null,
    buf: [1024]u8 = undefined,
    /// Each window's last frame, to compare the next with (by its context).
    differs: std.AutoHashMapUnmanaged(usize, damage.Differ) = .empty,
    seq: u64 = 0,
    start: f64 = 0,
    last: f64 = 0,
    /// At the frame's start: the thread's CPU time, and the lines cached.
    cpu0: i96 = 0,
    lines0: usize = 0,
    /// The allocations counted at each phase's start, and the end.
    marks: [4]allocs.Count = @splat(.{}),
    /// The allocators a logged frame swapped in front of.
    gpa: ?std.mem.Allocator = null,
    text_gpa: ?std.mem.Allocator = null,
};

var state: State = .{};
const gpa = std.heap.page_allocator;

fn io() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

fn open() ?*std.Io.Writer {
    if (!state.checked) {
        state.checked = true;
        const path = std.mem.span(std.c.getenv("MYZIG_FRAME_LOG") orelse return null);
        const file = std.Io.Dir.cwd().createFile(io(), path, .{}) catch |e| {
            std.debug.print("myzig: MYZIG_FRAME_LOG: {s}: {t}\n", .{ path, e });
            return null;
        };
        state.file = file.writerStreaming(io(), &state.buf);
    }
    return if (state.file) |*f| &f.interface else null;
}

fn cpuNow() i96 {
    return std.Io.Clock.cpu_thread.now(io()).nanoseconds;
}

/// A frame starts (`frame.full`, after the text system's `beginFrame`):
/// its allocations are counted from here.
pub fn begin(c: *Context, ts: *text.TextSystem) void {
    if (open() == null) return;
    state.cpu0 = cpuNow();
    state.lines0 = ts.layouts.map.count();
    state.gpa = c.gpa;
    state.text_gpa = ts.gpa;
    c.gpa = allocs.wrap(c.gpa);
    ts.gpa = allocs.wrap(ts.gpa);
    state.marks = @splat(allocs.total());
}

/// A phase ends: 1 the build, 2 layout, 3 paint.
pub fn mark(i: usize) void {
    if (state.gpa != null) state.marks[i] = allocs.total();
}

/// A frame was painted into `instances`: its line.
pub fn end(c: *Context, ts: *text.TextSystem, instances: []const gpu.Instance) void {
    const wr = open() orelse return;
    if (state.gpa) |g| c.gpa = g;
    if (state.text_gpa) |g| ts.gpa = g;
    state.gpa = null;
    state.text_gpa = null;
    write(c, ts, instances, wr);
}

/// The line of the frame `c` just painted into `instances`, into `wr`.
pub fn write(c: *Context, ts: *text.TextSystem, instances: []const gpu.Instance, wr: *std.Io.Writer) void {
    const cpu_ms = @as(f64, @floatFromInt(cpuNow() - state.cpu0)) / 1e6;
    const t = now();
    if (state.seq == 0) {
        state.start = t;
        state.last = t;
    }
    const s = c.stats;
    const w: u32 = @intFromFloat(@max(1, @round(c.size.w * c.scale)));
    const h: u32 = @intFromFloat(@max(1, @round(c.size.h * c.scale)));
    const f: damage.Frame = .{ .instances = instances, .width = w, .height = h, .scale = c.scale, .clear = c.theme.background, .atlas = damage.atlasKey(&ts.atlas), .images = ts.images.generation };
    const entry = state.differs.getOrPut(gpa, @intFromPtr(c)) catch return;
    if (!entry.found_existing) entry.value_ptr.* = .init(gpa);
    const d = entry.value_ptr;
    const plan = d.plan(f, d.diff(f));
    d.remember(f);
    var px: u64 = @as(u64, w) * h;
    var rects: usize = 0;
    if (plan) |r| {
        px = 0;
        for (r.slice()) |b| px += damage.area(b);
        rects = r.len;
    }
    const lines = ts.layouts.map.count();
    const m = state.marks;
    const b = m[1].since(m[0]);
    const l = m[2].since(m[1]);
    const p = m[3].since(m[2]);
    wr.print("{{\"frame\":{d},\"window\":\"{x}\",\"t\":{d:.4},\"dt_ms\":{d:.3},\"cpu_ms\":{d:.3}," ++
        "\"ms\":{{\"build\":{d:.3},\"layout\":{d:.3},\"paint\":{d:.3},\"total\":{d:.3}}}," ++
        "\"passes\":{d},\"nodes\":{d},\"instances\":{d},\"lines\":{{\"used\":{d},\"shaped\":{d}}},\"arena_bytes\":{d}," ++
        "\"damage\":{{\"px\":{d},\"rects\":{d},\"of\":{d}}}," ++
        "\"allocs\":{{\"build\":[{d},{d}],\"layout\":[{d},{d}],\"paint\":[{d},{d}]}}}}\n", .{
        state.seq,  @intFromPtr(c), t - state.start,     (t - state.last) * 1000,               cpu_ms,
        s.build_ms, s.layout_ms,    s.paint_ms,          s.build_ms + s.layout_ms + s.paint_ms, s.passes,
        s.nodes,    s.instances,    ts.layouts.used_now, lines -| state.lines0,                 c.arena.queryCapacity(),
        px,         rects,          @as(u64, w) * h,     b.n,                                   b.bytes,
        l.n,        l.bytes,        p.n,                 p.bytes,
    }) catch {};
    wr.flush() catch {};
    state.seq += 1;
    state.last = t;
}

test "a frame's line: its phases, lines of text and damage, as JSON" {
    if (!enabled) return error.SkipZigTest;
    const ui = @import("ui.zig");
    const V = struct {
        n: u32 = 0,
        fn view(v: *@This(), c: *Context) void {
            ui.column(c, .{ .padding = .all(8) });
            defer ui.end(c);
            ui.textf(c, .{}, "count {d}", .{v.n});
            ui.text(c, "stays", .{});
        }
    };
    var v: V = .{};
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&v, V.view), .{ .width = 200, .height = 100 });
    defer t.deinit();
    defer {
        var it = state.differs.valueIterator();
        while (it.next()) |d| d.deinit();
        state.differs.deinit(gpa);
        state.differs = .empty;
    }
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    for (0..2) |k| {
        v.n = @intCast(k);
        out.clearRetainingCapacity();
        t.frame();
        write(&t.ctx, &t.text, t.instances.items, &out.writer);
    }
    const p = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, out.written(), .{});
    defer p.deinit();
    const o = p.value.object;
    try std.testing.expect(o.get("nodes").?.integer >= 3);
    try std.testing.expect(o.get("lines").?.object.get("used").?.integer >= 2);
    // The count changed: part of the frame, not all of it, is drawn again.
    const dmg = o.get("damage").?.object;
    try std.testing.expectEqual(@as(i64, 400 * 200), dmg.get("of").?.integer);
    try std.testing.expect(dmg.get("rects").?.integer >= 1);
    try std.testing.expect(dmg.get("px").?.integer < dmg.get("of").?.integer);
    try std.testing.expectEqual(@as(usize, 2), o.get("allocs").?.object.get("paint").?.array.items.len);
}
