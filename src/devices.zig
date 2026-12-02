//! The computer's screens and printers, as Electron's `screen` and
//! `webContents.getPrintersAsync`: Windows has them; macOS and Linux
//! answer `error.Unsupported` for now.
//!
//!     const list = try myzig.screen.displays(gpa);
//!     defer gpa.free(list);
//!     const printers = try myzig.printers.list(gpa);
//!     defer myzig.printers.free(gpa, printers);
const std = @import("std");
const builtin = @import("builtin");

const impl = if (builtin.os.tag == .windows) @import("windows/devices.zig") else struct {
    pub fn displays(_: std.mem.Allocator) ![]Display {
        return error.Unsupported;
    }
    pub fn printers(_: std.mem.Allocator) ![]Printer {
        return error.Unsupported;
    }
};

/// A rectangle of the virtual screen, in physical pixels from the primary
/// screen's top left.
pub const Rect = struct {
    x: i32 = 0,
    y: i32 = 0,
    width: i32 = 0,
    height: i32 = 0,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }

    /// The area two rectangles share, 0 when they don't meet.
    pub fn overlap(a: Rect, b: Rect) i64 {
        const w = @min(a.x + a.width, b.x + b.width) - @max(a.x, b.x);
        const h = @min(a.y + a.height, b.y + b.height) - @max(a.y, b.y);
        return if (w > 0 and h > 0) @as(i64, w) * h else 0;
    }
};

pub const Display = struct {
    /// The system's name of it (`\\.\DISPLAY2`), stable while it stays plugged in the same way.
    id: [32]u8 = @splat(0),
    id_len: u8 = 0,
    bounds: Rect,
    /// Without the taskbar and docked bars.
    work_area: Rect,
    primary: bool = false,
    /// Pixels per point (1 at 96 DPI, 1.5 at 144).
    scale: f64 = 1,

    pub fn name(d: *const Display) []const u8 {
        return d.id[0..d.id_len];
    }
};

pub const screen = struct {
    /// The screens plugged in, the primary first (owned: free with `gpa.free`).
    pub fn displays(gpa: std.mem.Allocator) ![]Display {
        return impl.displays(gpa);
    }

    /// The display that has most of `r` (the primary one when none does).
    pub fn matching(list: []const Display, r: Rect) ?*const Display {
        var best: ?*const Display = null;
        var most: i64 = 0;
        for (list) |*d| {
            const o = d.bounds.overlap(r);
            if (o > most) {
                most = o;
                best = d;
            }
        }
        if (best) |b| return b;
        for (list) |*d| if (d.primary) return d;
        return if (list.len > 0) &list[0] else null;
    }
};

pub const Printer = struct {
    name: []const u8,
    /// The user's default printer.
    default: bool = false,
};

pub const printers = struct {
    /// The printers the user can print to, the default one first (owned:
    /// free with `free`).
    pub fn list(gpa: std.mem.Allocator) ![]Printer {
        return impl.printers(gpa);
    }

    pub fn free(gpa: std.mem.Allocator, l: []Printer) void {
        for (l) |p| gpa.free(p.name);
        gpa.free(l);
    }
};

test "the display that has most of a rectangle" {
    const list = [_]Display{
        .{ .bounds = .{ .width = 1920, .height = 1080 }, .work_area = .{ .width = 1920, .height = 1040 }, .primary = true },
        .{ .bounds = .{ .x = 1920, .width = 1280, .height = 720 }, .work_area = .{ .x = 1920, .width = 1280, .height = 720 } },
    };
    try std.testing.expectEqual(&list[1], screen.matching(&list, .{ .x = 1800, .y = 0, .width = 400, .height = 300 }).?);
    try std.testing.expectEqual(&list[0], screen.matching(&list, .{ .x = -5000, .y = 0, .width = 10, .height = 10 }).?);
}
