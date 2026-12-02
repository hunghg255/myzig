//! COM ports on Windows: listed from the Ports device class (SetupAPI),
//! opened as files ("\\.\COM10"), read with timeouts.
const std = @import("std");
const serial = @import("serial.zig");

pub const Handle = *anyopaque;
const HKEY = *anyopaque;
const BOOL = i32;
const GUID = extern struct { a: u32, b: u16, c: u16, d: [8]u8 };
const DevInfo = extern struct { cbSize: u32 = @sizeOf(DevInfo), ClassGuid: GUID = undefined, DevInst: u32 = 0, Reserved: usize = 0 };
// GUID_DEVCLASS_PORTS {4D36E978-E325-11CE-BFC1-08002BE10318}
const ports_class: GUID = .{ .a = 0x4D36E978, .b = 0xE325, .c = 0x11CE, .d = .{ 0xBF, 0xC1, 0x08, 0x00, 0x2B, 0xE1, 0x03, 0x18 } };
const invalid: usize = std.math.maxInt(usize);

extern "setupapi" fn SetupDiGetClassDevsW(class: ?*const GUID, enumerator: ?[*:0]const u16, parent: ?*anyopaque, flags: u32) callconv(.winapi) usize;
extern "setupapi" fn SetupDiEnumDeviceInfo(set: usize, index: u32, data: *DevInfo) callconv(.winapi) BOOL;
extern "setupapi" fn SetupDiGetDeviceInstanceIdW(set: usize, data: *DevInfo, buf: [*]u16, size: u32, needed: ?*u32) callconv(.winapi) BOOL;
extern "setupapi" fn SetupDiGetDeviceRegistryPropertyW(set: usize, data: *DevInfo, prop: u32, typ: ?*u32, buf: [*]u8, size: u32, needed: ?*u32) callconv(.winapi) BOOL;
extern "setupapi" fn SetupDiOpenDevRegKey(set: usize, data: *DevInfo, scope: u32, profile: u32, key_type: u32, access: u32) callconv(.winapi) usize;
extern "setupapi" fn SetupDiDestroyDeviceInfoList(set: usize) callconv(.winapi) BOOL;
extern "advapi32" fn RegQueryValueExW(key: HKEY, name: [*:0]const u16, reserved: ?*u32, typ: ?*u32, data: ?[*]u8, size: *u32) callconv(.winapi) i32;
extern "advapi32" fn RegCloseKey(key: HKEY) callconv(.winapi) i32;

const DCB = extern struct {
    DCBlength: u32 = @sizeOf(DCB),
    BaudRate: u32 = 0,
    flags: u32 = 0,
    wReserved: u16 = 0,
    XonLim: u16 = 0,
    XoffLim: u16 = 0,
    ByteSize: u8 = 8,
    Parity: u8 = 0,
    StopBits: u8 = 0,
    XonChar: u8 = 0,
    XoffChar: u8 = 0,
    ErrorChar: u8 = 0,
    EofChar: u8 = 0,
    EvtChar: u8 = 0,
    wReserved1: u16 = 0,
};
const COMMTIMEOUTS = extern struct { ReadIntervalTimeout: u32, ReadTotalTimeoutMultiplier: u32, ReadTotalTimeoutConstant: u32, WriteTotalTimeoutMultiplier: u32, WriteTotalTimeoutConstant: u32 };

extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?*anyopaque) callconv(.winapi) usize;
extern "kernel32" fn CloseHandle(h: Handle) callconv(.winapi) BOOL;
extern "kernel32" fn ReadFile(h: Handle, buf: [*]u8, n: u32, read: *u32, ov: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn WriteFile(h: Handle, buf: [*]const u8, n: u32, written: *u32, ov: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn GetCommState(h: Handle, dcb: *DCB) callconv(.winapi) BOOL;
extern "kernel32" fn SetCommState(h: Handle, dcb: *const DCB) callconv(.winapi) BOOL;
extern "kernel32" fn SetCommTimeouts(h: Handle, t: *const COMMTIMEOUTS) callconv(.winapi) BOOL;
extern "kernel32" fn EscapeCommFunction(h: Handle, func: u32) callconv(.winapi) BOOL;
extern "kernel32" fn PurgeComm(h: Handle, flags: u32) callconv(.winapi) BOOL;
extern "kernel32" fn CancelIoEx(h: Handle, ov: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;

pub fn list(gpa: std.mem.Allocator) ![]serial.PortInfo {
    var out: std.ArrayList(serial.PortInfo) = .empty;
    errdefer {
        for (out.items) |p| serial.freeInfo(gpa, p);
        out.deinit(gpa);
    }
    const set = SetupDiGetClassDevsW(&ports_class, null, null, 0x2); // DIGCF_PRESENT
    if (set == invalid) return out.toOwnedSlice(gpa);
    defer _ = SetupDiDestroyDeviceInfoList(set);
    var i: u32 = 0;
    while (true) : (i += 1) {
        var data: DevInfo = .{};
        if (SetupDiEnumDeviceInfo(set, i, &data) == 0) break;
        const path = portName(gpa, set, &data) orelse continue;
        if (!std.ascii.startsWithIgnoreCase(path, "COM")) {
            gpa.free(path);
            continue;
        }
        var info: serial.PortInfo = .{ .path = path };
        errdefer serial.freeInfo(gpa, info);
        info.friendly_name = property(gpa, set, &data, 0x0C) orelse ""; // SPDRP_FRIENDLYNAME
        info.manufacturer = property(gpa, set, &data, 0x0B) orelse ""; // SPDRP_MFG
        var id: [512]u16 = undefined;
        if (SetupDiGetDeviceInstanceIdW(set, &data, &id, id.len, null) != 0) {
            const pnp = try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&id, 0));
            info.pnp_id = pnp;
            if (serial.usbIds(pnp)) |ids| {
                info.vendor_id = try std.ascii.allocUpperString(gpa, ids.vendor);
                info.product_id = try std.ascii.allocUpperString(gpa, ids.product);
                if (std.mem.lastIndexOfScalar(u8, pnp, '\\')) |s| if (s + 1 < pnp.len) {
                    info.serial_number = try gpa.dupe(u8, pnp[s + 1 ..]);
                };
            }
        }
        try out.append(gpa, info);
    }
    return out.toOwnedSlice(gpa);
}

fn portName(gpa: std.mem.Allocator, set: usize, data: *DevInfo) ?[]u8 {
    // DICS_FLAG_GLOBAL, DIREG_DEV, KEY_READ.
    const key = SetupDiOpenDevRegKey(set, data, 1, 0, 1, 0x20019);
    if (key == invalid or key == 0) return null;
    const k: HKEY = @ptrFromInt(key);
    defer _ = RegCloseKey(k);
    var buf: [64]u16 = undefined;
    var size: u32 = @sizeOf(@TypeOf(buf));
    const name = std.unicode.utf8ToUtf16LeStringLiteral("PortName");
    if (RegQueryValueExW(k, name, null, null, @ptrCast(&buf), &size) != 0) return null;
    const n = @min(size / 2, buf.len);
    return std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(buf[0..n], 0)) catch null;
}

fn property(gpa: std.mem.Allocator, set: usize, data: *DevInfo, prop: u32) ?[]u8 {
    var buf: [512]u16 = undefined;
    var needed: u32 = 0;
    if (SetupDiGetDeviceRegistryPropertyW(set, data, prop, null, @ptrCast(&buf), @sizeOf(@TypeOf(buf)), &needed) == 0) return null;
    const s = std.mem.sliceTo(buf[0..@min(needed / 2, buf.len)], 0);
    if (s.len == 0) return null;
    return std.unicode.utf16LeToUtf8Alloc(gpa, s) catch null;
}

pub fn open(gpa: std.mem.Allocator, path: []const u8, o: serial.Options) serial.Error!Handle {
    const full = std.fmt.allocPrint(gpa, "\\\\.\\{s}", .{path}) catch return error.OutOfMemory;
    defer gpa.free(full);
    const wide = std.unicode.utf8ToUtf16LeAllocZ(gpa, full) catch return error.OutOfMemory;
    defer gpa.free(wide);
    // GENERIC_READ | GENERIC_WRITE, no sharing, OPEN_EXISTING.
    const h = CreateFileW(wide.ptr, 0x80000000 | 0x40000000, 0, null, 3, 0, null);
    if (h == invalid) return switch (GetLastError()) {
        5 => error.AccessDenied,
        2, 3 => error.NotFound,
        else => error.PortFailed,
    };
    const handle: Handle = @ptrFromInt(h);
    errdefer _ = CloseHandle(handle);
    var dcb: DCB = .{};
    if (GetCommState(handle, &dcb) == 0) return error.PortFailed;
    dcb.BaudRate = o.baud;
    dcb.ByteSize = o.data_bits;
    dcb.Parity = switch (o.parity) {
        .none => 0,
        .odd => 1,
        .even => 2,
    };
    dcb.StopBits = if (o.stop_bits == 2) 2 else 0;
    // fBinary; fParity when checked; DTR and RTS on or off, no handshake.
    var flags: u32 = 1;
    if (o.parity != .none) flags |= 1 << 1;
    if (o.dtr) flags |= 1 << 4;
    if (o.rts) flags |= 1 << 12;
    dcb.flags = flags;
    if (SetCommState(handle, &dcb) == 0) return error.PortFailed;
    setLines(handle, o.dtr, o.rts);
    _ = PurgeComm(handle, 0x0004 | 0x0008); // PURGE_TXCLEAR | PURGE_RXCLEAR
    return handle;
}

pub fn read(h: Handle, buf: []u8, timeout_ms: u32) serial.Error!usize {
    // Back as soon as a byte came, or after the timeout with none.
    const t: COMMTIMEOUTS = .{ .ReadIntervalTimeout = std.math.maxInt(u32), .ReadTotalTimeoutMultiplier = std.math.maxInt(u32), .ReadTotalTimeoutConstant = @max(1, timeout_ms), .WriteTotalTimeoutMultiplier = 0, .WriteTotalTimeoutConstant = 2000 };
    if (SetCommTimeouts(h, &t) == 0) return error.PortFailed;
    var n: u32 = 0;
    if (ReadFile(h, buf.ptr, @intCast(@min(buf.len, std.math.maxInt(u32))), &n, null) == 0) return error.PortFailed;
    return n;
}

pub fn write(h: Handle, bytes: []const u8) serial.Error!void {
    var rest = bytes;
    while (rest.len > 0) {
        var n: u32 = 0;
        if (WriteFile(h, rest.ptr, @intCast(@min(rest.len, 1 << 20)), &n, null) == 0) return error.PortFailed;
        if (n == 0) return error.PortFailed;
        rest = rest[n..];
    }
}

pub fn setLines(h: Handle, dtr: bool, rts: bool) void {
    // SETDTR 5, CLRDTR 6, SETRTS 3, CLRRTS 4.
    _ = EscapeCommFunction(h, if (dtr) 5 else 6);
    _ = EscapeCommFunction(h, if (rts) 3 else 4);
}

pub fn cancel(h: Handle) void {
    _ = CancelIoEx(h, null);
}

pub fn close(h: Handle) void {
    _ = CloseHandle(h);
}
