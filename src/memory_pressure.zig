//! The system is short of memory (`App.onMemoryPressure`): native UI
//! windows let go of their caches (`ui/trim.zig`) and draw again, then
//! the app's handler runs, on the main thread, to drop what it keeps. Each
//! system tells it its own way:
//!
//! - macOS: libdispatch's memory pressure source, on the main queue
//!   (`memory_pressure_mac.zig`).
//! - Linux: a pressure stall trigger on `/proc/pressure/memory`, watched
//!   by GLib's main loop (`linux/memory_pressure.zig`).
//! - Windows: the low memory resource notification, waited on by a thread
//!   of its own that posts to the app's hidden window
//!   (`windows/memory_pressure.zig`).
//! - Browsers: nothing tells a page; `error.Unsupported`.
//!
//! Nothing of it is in an app that never calls `onMemoryPressure`.
const std = @import("std");
const app_types = @import("app_types.zig");
const ui = @import("ui/ui.zig");

pub const Level = enum {
    /// Memory is getting short: let go of what can be made again.
    warning,
    /// Very short: the system is about to end processes.
    critical,
};

/// The one app listening, per app type (an app a process).
pub fn Listener(comptime App: type) type {
    return struct {
        var app: ?*App = null;
        var handler: app_types.Handler(Level) = undefined;

        /// `h` is told from now on (the last one given).
        pub fn listen(a: *App, h: app_types.Handler(Level)) void {
            app = a;
            handler = h;
        }

        /// The system said so: windows trim their caches, then the handler.
        pub fn fire(level: Level) void {
            const a = app orelse return;
            trimWindows(a);
            handler.call(level);
        }
    };
}

/// Every window of native UI lets go of its caches and draws again.
pub fn trimWindows(app: anytype) void {
    for (app.windows.items) |w| if (w.surface) |s| {
        ui.trimCaches(&s.ctx);
        w.redraw();
    };
}

test "memory pressure trims every native window, then calls the handler" {
    const Surface = struct { ctx: ui.Context };
    const Win = struct {
        surface: ?*Surface,
        redrawn: bool = false,
        fn redraw(w: *@This()) void {
            w.redrawn = true;
        }
    };
    const App = struct { windows: std.ArrayList(*Win) = .empty };
    const V = struct {
        fn view(_: *@This(), c: *ui.Context) void {
            ui.text(c, "hello", .{});
        }
    };
    const gpa = std.testing.allocator;
    var v: V = .{};
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&v, V.view), .{});
    defer t.deinit();
    try std.testing.expect(t.text.layouts.map.count() > 0);
    // The tester's context, as a window's surface holds one.
    const s: *Surface = @fieldParentPtr("ctx", &t.ctx);
    var w: Win = .{ .surface = s };
    var none: Win = .{ .surface = null };
    var app: App = .{};
    defer app.windows.deinit(gpa);
    try app.windows.appendSlice(gpa, &.{ &w, &none });
    const Got = struct {
        level: ?Level = null,
        fn on(g: *@This(), l: Level) void {
            g.level = l;
        }
    };
    var got: Got = .{};
    const L = Listener(App);
    L.listen(&app, .of(&got, Got.on));
    L.fire(.critical);
    try std.testing.expectEqual(Level.critical, got.level.?);
    try std.testing.expect(w.redrawn and !none.redrawn);
    try std.testing.expectEqual(@as(usize, 0), t.text.layouts.map.count());
}
