//! Serial ports (COM ports on Windows), as Node's serialport: the ports
//! plugged in, with their USB vendor and product, and a port to read and
//! write, with its speed, framing and the DTR and RTS lines.
//!
//!     const ports = try serial.list(gpa);
//!     defer serial.free(gpa, ports);
//!     var port = try serial.Port.open(gpa, "COM3", .{ .baud = 9600, .dtr = true, .rts = true });
//!     defer port.close();
//!     try port.write("hello");
//!     const n = try port.read(&buf, 100); // waits up to 100 ms
//!
//! Reads block: read on a thread of your own and hand what comes to the
//! main thread (the mainthread plugin). `close` from another thread ends a
//! read under way. Windows only for now: elsewhere `list` and `open` fail
//! with `error.Unsupported`.
const std = @import("std");
const builtin = @import("builtin");
const win = if (builtin.os.tag == .windows) @import("windows.zig") else struct {
    // Elsewhere for now: no port opens.
    pub const Handle = void;
    pub fn list(_: std.mem.Allocator) ![]PortInfo {
        return error.Unsupported;
    }
    pub fn open(_: std.mem.Allocator, _: []const u8, _: Options) Error!Handle {
        return error.Unsupported;
    }
    pub fn read(_: Handle, _: []u8, _: u32) Error!usize {
        return error.Unsupported;
    }
    pub fn write(_: Handle, _: []const u8) Error!void {
        return error.Unsupported;
    }
    pub fn setLines(_: Handle, _: bool, _: bool) void {}
    pub fn cancel(_: Handle) void {}
    pub fn close(_: Handle) void {}
};

pub const PortInfo = struct {
    /// "COM3": what `Port.open` takes.
    path: []const u8,
    /// The device's name as the system shows it ("USB Serial Device (COM3)").
    friendly_name: []const u8 = "",
    manufacturer: []const u8 = "",
    /// The device instance ("USB\VID_05E0&PID_1701\S/N").
    pnp_id: []const u8 = "",
    /// A USB device's serial number, its instance's last part.
    serial_number: []const u8 = "",
    /// A USB device's vendor and product, four hex digits ("05E0"); empty otherwise.
    vendor_id: []const u8 = "",
    product_id: []const u8 = "",
};

/// The ports, sorted by number (COM2 before COM10). Owned: `free`.
pub fn list(gpa: std.mem.Allocator) ![]PortInfo {
    const ports = try win.list(gpa);
    std.mem.sort(PortInfo, ports, {}, lessThan);
    return ports;
}

pub fn free(gpa: std.mem.Allocator, ports: []PortInfo) void {
    for (ports) |p| freeInfo(gpa, p);
    gpa.free(ports);
}

pub fn freeInfo(gpa: std.mem.Allocator, p: PortInfo) void {
    inline for (.{ "path", "friendly_name", "manufacturer", "pnp_id", "serial_number", "vendor_id", "product_id" }) |f| {
        const s = @field(p, f);
        if (s.len > 0) gpa.free(s);
    }
}

fn lessThan(_: void, a: PortInfo, b: PortInfo) bool {
    const na = number(a.path);
    const nb = number(b.path);
    if (na != nb) return na < nb;
    return std.mem.lessThan(u8, a.path, b.path);
}

/// The number at the end of a port's name ("COM12" → 12).
fn number(path: []const u8) u32 {
    var i = path.len;
    while (i > 0 and std.ascii.isDigit(path[i - 1])) i -= 1;
    return std.fmt.parseInt(u32, path[i..], 10) catch std.math.maxInt(u32);
}

/// The vendor and product of a USB device instance ("USB\VID_05E0&PID_1701\...").
pub fn usbIds(pnp_id: []const u8) ?struct { vendor: []const u8, product: []const u8 } {
    const v = std.ascii.findIgnoreCase(pnp_id, "VID_") orelse return null;
    const p = std.ascii.findIgnoreCase(pnp_id, "PID_") orelse return null;
    if (v + 8 > pnp_id.len or p + 8 > pnp_id.len) return null;
    return .{ .vendor = pnp_id[v + 4 .. v + 8], .product = pnp_id[p + 4 .. p + 8] };
}

pub const Parity = enum { none, odd, even };

pub const Options = struct {
    baud: u32 = 9600,
    data_bits: u8 = 8,
    stop_bits: u8 = 1,
    parity: Parity = .none,
    /// The DTR and RTS lines, on (as .NET's DtrEnable and RtsEnable) or off.
    dtr: bool = true,
    rts: bool = true,
};

pub const Error = error{
    /// Another program has the port open.
    AccessDenied,
    /// No such port (unplugged).
    NotFound,
    Unsupported,
    /// The port went away or failed.
    PortFailed,
    /// Closed while reading or writing.
    Closed,
    OutOfMemory,
};

pub const Port = struct {
    handle: win.Handle,
    closed: std.atomic.Value(bool) = .init(false),

    pub fn open(gpa: std.mem.Allocator, path: []const u8, options: Options) Error!*Port {
        const h = try win.open(gpa, path, options);
        const p = gpa.create(Port) catch {
            win.close(h);
            return error.OutOfMemory;
        };
        p.* = .{ .handle = h };
        return p;
    }

    /// Reads what comes within `timeout_ms` (0 when nothing did).
    pub fn read(p: *Port, buf: []u8, timeout_ms: u32) Error!usize {
        if (p.closed.load(.acquire)) return error.Closed;
        return win.read(p.handle, buf, timeout_ms) catch |err| if (p.closed.load(.acquire)) error.Closed else err;
    }

    /// Writes all of `bytes`.
    pub fn write(p: *Port, bytes: []const u8) Error!void {
        if (p.closed.load(.acquire)) return error.Closed;
        return win.write(p.handle, bytes);
    }

    pub fn setLines(p: *Port, dtr: bool, rts: bool) void {
        win.setLines(p.handle, dtr, rts);
    }

    /// Ends a read under way (from any thread); the port takes nothing more.
    /// `destroy` frees it once no thread uses it.
    pub fn close(p: *Port) void {
        if (p.closed.swap(true, .acq_rel)) return;
        win.cancel(p.handle);
    }

    pub fn isOpen(p: *Port) bool {
        return !p.closed.load(.acquire);
    }

    /// Closes the handle and frees the port: once its reading thread is done.
    pub fn destroy(p: *Port, gpa: std.mem.Allocator) void {
        p.close();
        win.close(p.handle);
        gpa.destroy(p);
    }
};

test "ports sort by number, and USB ids come from the instance" {
    var ports = [_]PortInfo{ .{ .path = "COM10" }, .{ .path = "COM2" }, .{ .path = "COM1" } };
    std.mem.sort(PortInfo, &ports, {}, lessThan);
    try std.testing.expectEqualStrings("COM1", ports[0].path);
    try std.testing.expectEqualStrings("COM10", ports[2].path);
    const ids = usbIds("USB\\VID_05E0&PID_1701\\USB_CDC_SYMBOL_SCANNER").?;
    try std.testing.expectEqualStrings("05E0", ids.vendor);
    try std.testing.expectEqualStrings("1701", ids.product);
    try std.testing.expect(usbIds("ACPI\\PNP0501\\1") == null);
}

test {
    std.testing.refAllDecls(Port);
}
