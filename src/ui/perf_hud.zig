//! A performance HUD over a window, after Rune's live performance monitor:
//! frames a second and what the last frames cost (a bar a frame, against a
//! refresh at 60 Hz), and the app's memory, CPU, threads and open files
//! (`procstat.zig`), read once a second. Ctrl+Alt+Cmd+P on macOS,
//! Ctrl+Alt+Shift+P elsewhere, shows and hides it, in every build: costs
//! are worth seeing in a release build most.
//!
//!     // In the app's state:
//!     hud: ui.PerfHud = .{},
//!     // Last in the view, after the inspector and the knobs panel:
//!     ui.perfHud(c, &s.hud);
//!
//! Hidden it costs a key check. Shown, it reads the system once a second
//! and asks for a frame a second to show what it read.
const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const ctx_mod = @import("context.zig");
const widgets = @import("widgets.zig");
const direction = @import("direction.zig");
const procstat = @import("procstat.zig");
const Context = ctx_mod.Context;

/// Frames the graph shows.
pub const history = 90;

pub const PerfHud = struct {
    open: bool = false,
    /// The last frames' costs in milliseconds, newest at `at - 1`.
    costs: [history]f32 = @splat(0),
    at: usize = 0,
    count: usize = 0,
    noted_frame: u64 = std.math.maxInt(u64),
    /// Frames in the second under way, and in the last whole one.
    second_start: f64 = 0,
    second_frames: u32 = 0,
    fps: u32 = 0,
    /// The last reading and the one before, a second or so apart.
    usage: procstat.Usage = .{},
    read_at: f64 = -1,
    cpu: f64 = 0,
    /// Reads the system with this (tests give their own).
    read: *const fn () procstat.Usage = procstat.usage,

    pub fn toggle(h: *PerfHud) void {
        h.open = !h.open;
        h.read_at = -1;
    }

    /// The mean cost of the frames the graph shows.
    pub fn meanCost(h: *const PerfHud) f32 {
        if (h.count == 0) return 0;
        var sum: f32 = 0;
        for (0..h.count) |k| sum += h.costs[(h.at + history - 1 - k) % history];
        return sum / @as(f32, @floatFromInt(h.count));
    }

    fn note(h: *PerfHud, c: *const Context) void {
        if (h.noted_frame == c.frame) return;
        h.noted_frame = c.frame;
        if (c.frame > 0) {
            const f = c.stats;
            h.costs[h.at] = @floatCast(f.build_ms + f.layout_ms + f.paint_ms);
            h.at = (h.at + 1) % history;
            h.count = @min(history, h.count + 1);
        }
        h.second_frames += 1;
        if (c.time - h.second_start >= 1) {
            h.fps = h.second_frames;
            h.second_frames = 0;
            h.second_start = c.time;
        }
        if (h.read_at < 0 or c.time - h.read_at >= 1) {
            const u = h.read();
            if (h.read_at >= 0) h.cpu = u.cpuSince(h.usage, c.time - h.read_at);
            h.usage = u;
            h.read_at = c.time;
        }
    }
};

/// The keys that show and hide the HUD.
pub const keys: ctx_mod.Shortcut = if (builtin.os.tag == .macos)
    .{ .key = 'p', .cmd = true, .ctrl = true, .alt = true }
else
    .{ .key = 'p', .ctrl = true, .alt = true, .shift = true };

/// The room panels docked at the window's right took (`inspector.zig`
/// and `knobs.zig` widen the content's right padding by it).
fn docked(c: *Context) f32 {
    if (c.nodes.items.len == 0) return 0;
    return c.node(0).style.padding.right;
}

/// Builds the HUD over the view: call it last in the view, after the
/// inspector and the knobs panel.
pub fn perfHud(c: *Context, h: *PerfHud) void {
    if (c.shortcut(keys)) h.toggle();
    if (!h.open) return;
    h.note(c);
    // What it read changes a second on.
    c.frameIn(1);
    const th = c.theme;
    const width: f32 = 232;
    const box = c.openOverlay(.{
        .absolute = true,
        // Left of a panel docked at the right (the inspector, the knobs).
        .offset = .{ .x = @max(8, c.size.w - docked(c) - width - 8), .y = 8 },
        .width = .{ .px = width },
        .padding = .xy(10, 8),
        .gap = 4,
        .radius = 8,
        .background = th.surface.alpha(0.96),
        .border = th.border,
        .direction = .column,
    }, "myzig.perfhud");
    direction.scope(c, box, .ltr);
    defer c.end();
    const mono: types.TextStyle = .{ .size = 11, .mono = true };
    const muted: types.TextStyle = .{ .size = 11, .mono = true, .color = th.muted };
    widgets.text(c, c.print("{d} fps · {d:.2} ms a frame", .{ h.fps, h.meanCost() }), mono);
    graph(c, h, width - 20);
    if (procstat.supported) {
        const u = h.usage;
        widgets.text(c, c.print("mem {s} · cpu {d:.0}%", .{ bytes(c, u.footprint), h.cpu * 100 }), mono);
        widgets.text(c, c.print("rss {s} · peak {s}", .{ bytes(c, u.resident), bytes(c, u.peak_resident) }), muted);
        widgets.text(c, c.print("{d} thread{s} · {d} file{s}", .{ u.threads, plural(u.threads), u.files, plural(u.files) }), muted);
    }
    const f = c.stats;
    widgets.text(c, c.print("{d} boxes · {d} instances", .{ f.nodes, f.instances }), muted);
}

fn plural(n: u32) []const u8 {
    return if (n == 1) "" else "s";
}

/// A bar a frame across `inner` points, as many as `history` fit.
fn graph(c: *Context, h: *const PerfHud, inner: f32) void {
    const th = c.theme;
    const tall: f32 = 28;
    const gap: f32 = 0.5;
    const bar_w = (inner - gap * (history - 1)) / history;
    _ = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = tall }, .gap = gap, .align_items = .end }, "myzig.perfhud.graph");
    defer c.end();
    for (0..h.count) |k| {
        const ms = h.costs[(h.at + history - h.count + k) % history];
        const bar: f32 = @max(1, @min(tall, ms / 16.7 * tall));
        _ = c.leaf(.{ .width = .{ .px = bar_w }, .height = .{ .px = bar }, .background = if (ms > 16.7) th.danger else th.accent }, .none, null);
    }
}

/// `n` bytes for a person: 812 KB, 84.2 MB, 1.31 GB.
pub fn bytes(c: *Context, n: u64) []const u8 {
    const f: f64 = @floatFromInt(n);
    if (n < 1 << 20) return c.print("{d:.0} KB", .{f / 1024});
    if (n < 1 << 30) return c.print("{d:.1} MB", .{f / (1 << 20)});
    return c.print("{d:.2} GB", .{f / (1 << 30)});
}
