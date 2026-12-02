//! Screens (EnumDisplayMonitors) and printers (EnumPrintersW) on Windows.
const std = @import("std");
const devices = @import("../devices.zig");

const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const MONITORINFOEXW = extern struct {
    cbSize: u32 = @sizeOf(MONITORINFOEXW),
    rcMonitor: RECT = undefined,
    rcWork: RECT = undefined,
    dwFlags: u32 = 0,
    szDevice: [32]u16 = undefined,
};
const MonitorEnumProc = *const fn (mon: ?*anyopaque, hdc: ?*anyopaque, rect: ?*RECT, data: isize) callconv(.winapi) i32;
extern "user32" fn EnumDisplayMonitors(hdc: ?*anyopaque, clip: ?*const RECT, proc: MonitorEnumProc, data: isize) callconv(.winapi) i32;
extern "user32" fn GetMonitorInfoW(mon: ?*anyopaque, info: *MONITORINFOEXW) callconv(.winapi) i32;
extern "shcore" fn GetDpiForMonitor(mon: ?*anyopaque, kind: u32, x: *u32, y: *u32) callconv(.winapi) i32;

const PRINTER_INFO_4W = extern struct { pPrinterName: ?[*:0]u16, pServerName: ?[*:0]u16, Attributes: u32 };
extern "winspool" fn EnumPrintersW(flags: u32, name: ?[*:0]const u16, level: u32, buf: ?[*]u8, size: u32, needed: *u32, returned: *u32) callconv(.winapi) i32;
extern "winspool" fn GetDefaultPrinterW(buf: ?[*]u16, size: *u32) callconv(.winapi) i32;

const Collect = struct { gpa: std.mem.Allocator, list: std.ArrayList(devices.Display) = .empty, failed: bool = false };

fn rectOf(r: RECT) devices.Rect {
    return .{ .x = r.left, .y = r.top, .width = r.right - r.left, .height = r.bottom - r.top };
}

fn each(mon: ?*anyopaque, _: ?*anyopaque, _: ?*RECT, data: isize) callconv(.winapi) i32 {
    const c: *Collect = @ptrFromInt(@as(usize, @bitCast(data)));
    var info: MONITORINFOEXW = .{};
    if (GetMonitorInfoW(mon, &info) == 0) return 1;
    var d: devices.Display = .{ .bounds = rectOf(info.rcMonitor), .work_area = rectOf(info.rcWork), .primary = info.dwFlags & 1 != 0 };
    const dev = std.mem.sliceTo(&info.szDevice, 0);
    const n = std.unicode.utf16LeToUtf8(&d.id, dev[0..@min(dev.len, 16)]) catch 0;
    d.id_len = @intCast(n);
    var dx: u32 = 96;
    var dy: u32 = 96;
    if (GetDpiForMonitor(mon, 0, &dx, &dy) == 0) d.scale = @as(f64, @floatFromInt(dx)) / 96.0;
    c.list.append(c.gpa, d) catch {
        c.failed = true;
        return 0;
    };
    return 1;
}

pub fn displays(gpa: std.mem.Allocator) ![]devices.Display {
    var c: Collect = .{ .gpa = gpa };
    errdefer c.list.deinit(gpa);
    _ = EnumDisplayMonitors(null, null, each, @bitCast(@intFromPtr(&c)));
    if (c.failed) return error.OutOfMemory;
    // The primary first.
    for (c.list.items, 0..) |d, i| if (d.primary and i > 0) {
        c.list.items[i] = c.list.items[0];
        c.list.items[0] = d;
        break;
    };
    return c.list.toOwnedSlice(gpa);
}

pub fn printers(gpa: std.mem.Allocator) ![]devices.Printer {
    var out: std.ArrayList(devices.Printer) = .empty;
    errdefer {
        for (out.items) |p| gpa.free(p.name);
        out.deinit(gpa);
    }
    var def_buf: [512]u16 = undefined;
    var def_len: u32 = def_buf.len;
    const def: []const u16 = if (GetDefaultPrinterW(&def_buf, &def_len) != 0 and def_len > 0) def_buf[0 .. def_len - 1] else &.{};
    // PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS: this computer's and the network's the user added.
    const flags: u32 = 0x2 | 0x4;
    var needed: u32 = 0;
    var count: u32 = 0;
    _ = EnumPrintersW(flags, null, 4, null, 0, &needed, &count);
    if (needed > 0) {
        const buf = try gpa.alignedAlloc(u8, .of(PRINTER_INFO_4W), needed);
        defer gpa.free(buf);
        if (EnumPrintersW(flags, null, 4, buf.ptr, needed, &needed, &count) != 0) {
            const infos: [*]const PRINTER_INFO_4W = @ptrCast(buf.ptr);
            for (infos[0..count]) |info| {
                const n = info.pPrinterName orelse continue;
                const wname = std.mem.span(n);
                const name = try std.unicode.utf16LeToUtf8Alloc(gpa, wname);
                errdefer gpa.free(name);
                const is_default = std.mem.eql(u16, wname, def);
                try out.append(gpa, .{ .name = name, .default = is_default });
                if (is_default and out.items.len > 1) std.mem.swap(devices.Printer, &out.items[0], &out.items[out.items.len - 1]);
            }
        }
    }
    return out.toOwnedSlice(gpa);
}
