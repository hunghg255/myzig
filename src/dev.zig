//! Command line flags for trying and testing apps without touching the
//! screen, the mouse or the keyboard:
//!
//!   --myzig-generate=DIR    write the generated client (myzig.js, myzig.d.ts) and exit
//!   --myzig-snapshot=PNG    render the first native UI window offscreen to PNG and exit
//!   --myzig-script=STEPS    with --myzig-snapshot: steps run first (see ui.Tester.runScript:
//!                            click, move, type, key, scroll, drag:A>B, wait, frames:N, live, resize)
//!   --myzig-tree[=JSON]     write the first native UI window's element tree (roles, names,
//!                            rectangles, states) as JSON, to the file or stdout, and exit;
//!                            with --myzig-script, after the steps; with --myzig-snapshot too.
//!                            In builds with the inspector (Debug, -Dinspector=true)
//!   --myzig-times=FILE      with --myzig-snapshot: each frame's wall time (ms), with the
//!                            script step it ran in, written as `step<TAB>ms` lines: a
//!                            benchmark of the whole app, headless
//!   --myzig-dark            with --myzig-snapshot: the dark appearance
//!   --myzig-wait=SECONDS    with --myzig-snapshot: run the event loop that long first, so
//!                            processes, timers and replies the app waits for arrive
//!   --myzig-hidden          never show windows; the app's directories are temporary
//!   --myzig-eval=JS         evaluate JS in each page once its DOM is ready (implies hidden);
//!                            pages report with myzig.log() and finish with myzig.window.close()
const std = @import("std");
const ui = @import("ui/ui.zig");
const runFor = @import("platform.zig").runFor;
const inspector = @import("ui/inspector.zig").enabled;

pub const Flags = struct {
    generate_dir: ?[]const u8 = null,
    snapshot: ?[]const u8 = null,
    /// `--myzig-tree`: where to write the element tree; "" for stdout.
    /// Never set, and no room, without the inspector.
    tree: if (inspector) ?[]const u8 else ?noreturn = null,
    script: []const u8 = "",
    times: ?[]const u8 = null,
    dark: bool = false,
    hidden: bool = false,
    eval: ?[]const u8 = null,
    wait: f64 = 0,

    pub fn parse(init: std.process.Init) !Flags {
        const arena = init.arena.allocator();
        var f: Flags = .{};
        // Windows decodes its command line: that needs memory.
        for (try init.minimal.args.toSlice(arena)) |arg| {
            if (value(arg, "--myzig-generate=")) |v| f.generate_dir = try arena.dupe(u8, v);
            if (value(arg, "--myzig-snapshot=")) |v| f.snapshot = try arena.dupe(u8, v);
            if (value(arg, "--myzig-script=")) |v| f.script = try arena.dupe(u8, v);
            if (value(arg, "--myzig-times=")) |v| f.times = try arena.dupe(u8, v);
            if (value(arg, "--myzig-eval=")) |v| f.eval = try arena.dupe(u8, v);
            if (value(arg, "--myzig-wait=")) |v| f.wait = std.fmt.parseFloat(f64, v) catch 0;
            // `--myzig-tree` (stdout) or `--myzig-tree=PATH`; without the
            // inspector an unknown flag, ignored as others are.
            if (inspector) if (value(arg, "--myzig-tree")) |v| {
                f.tree = try arena.dupe(u8, if (v.len > 0) v[1..] else v);
            };
            if (std.mem.eql(u8, arg, "--myzig-dark")) f.dark = true;
            if (std.mem.eql(u8, arg, "--myzig-hidden")) f.hidden = true;
        }
        if (f.offscreen() or f.eval != null or f.generate_dir != null) f.hidden = true;
        return f;
    }

    /// Whether the run renders or describes a window offscreen and exits
    /// (`--myzig-snapshot`, `--myzig-tree`): no display is needed.
    pub fn offscreen(f: Flags) bool {
        return f.snapshot != null or (inspector and f.tree != null);
    }

    /// Whether the run is headless (hidden, a snapshot, evaluating pages,
    /// writing the client): the app's directories are then a temporary
    /// one's (`headless.zig`), so no user state is touched.
    pub fn headless(f: Flags) bool {
        return f.hidden;
    }

    fn value(arg: []const u8, comptime flag: []const u8) ?[]const u8 {
        return if (std.mem.startsWith(u8, arg, flag)) arg[flag.len..] else null;
    }
};

/// Renders the first window of native UI offscreen, after the script,
/// and writes its element tree (`--myzig-tree`).
pub fn snapshot(app: anytype) !void {
    // Live state first: the event loop runs, without a visible window.
    var waited: f64 = 0;
    while (waited < app.flags.wait) : (waited += 0.05) runFor(0.05);
    for (app.windows.items) |w| {
        const s = w.nativeView() orelse continue;
        var t: ui.Tester = undefined;
        try t.init(app.gpa, s.view, .{ .width = s.width, .height = s.height, .scale = s.scale, .dark = app.flags.dark, .theme = s.theme });
        defer t.deinit();
        const App = @TypeOf(app.*);
        if (@hasDecl(App, "accelerator")) t.accelerator = .{ .ctx = app, .run = struct {
            fn f(ctx: *anyopaque, sc: ui.Shortcut) bool {
                const a: *App = @ptrCast(@alignCast(ctx));
                return a.accelerator(sc);
            }
        }.f };
        var times: ui.Tester.Times = .{ .io = app.io, .gpa = app.gpa };
        defer times.deinit();
        if (app.flags.times != null) t.times = &times;
        t.settle(2);
        try t.runScript(app.flags.script);
        if (app.flags.times) |path| try writeTimes(app.io, &times, path);
        // Without the inspector, only a snapshot runs offscreen.
        if (!inspector or app.flags.snapshot != null) {
            const path = app.flags.snapshot.?;
            try t.screenshot(path);
            std.debug.print("myzig: wrote {s} ({d}x{d} points at {d}x)\n", .{ path, t.size.w, t.size.h, t.scale });
        }
        // A debug tool, in builds with the inspector (Debug,
        // -Dinspector=true), as the frame log: a release pays nothing.
        if (inspector) if (app.flags.tree) |path| try writeTree(app.io, &t, path);
        return;
    }
    return error.NoNativeWindow;
}

/// The frames' times, a `step<TAB>ms` line each, into the file at `path`.
fn writeTimes(io: std.Io, times: *const ui.Tester.Times, path: []const u8) !void {
    var buf: [4096]u8 = undefined;
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var out = file.writer(io, &buf);
    for (times.rows.items) |r| try out.interface.print("{s}\t{d:.3}\n", .{ r.step, r.ms });
    try out.interface.flush();
}

/// The tester's element tree as JSON, into the file at `path` ("": stdout).
fn writeTree(io: std.Io, t: *ui.Tester, path: []const u8) !void {
    var buf: [4096]u8 = undefined;
    if (path.len == 0) {
        var out = std.Io.File.stdout().writer(io, &buf);
        try t.tree(&out.interface);
        return out.interface.flush();
    }
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var out = file.writer(io, &buf);
    try t.tree(&out.interface);
    try out.interface.flush();
}
