//! What the vblank thread (`vblank.zig`) waits on for a window's monitor:
//! Windows 11's compositor clock (`DCompositionWaitForCompositorClock`,
//! from `dcomp.dll`), else, on Windows 10, the monitor's own DXGI output
//! (`IDXGIOutput::WaitForVBlank`), found by its `HMONITOR` among every
//! adapter's outputs, so a 144 Hz monitor beside a 60 Hz primary paces at
//! 144. Both are looked up when first needed: an app that never animates
//! loads neither. Each `Display` is its thread's own.
const std = @import("std");
const w = @import("win32.zig");
const gdi = @import("gdi.zig");
const api = @import("../ui/d3d11_api.zig");

const HANDLE = *anyopaque;

const WaitClock = *const fn (count: u32, handles: ?[*]const HANDLE, ms: u32) callconv(.winapi) u32;
const BoostClock = *const fn (enable: w.BOOL) callconv(.winapi) api.HRESULT;
const CreateFactory = *const fn (iid: *const api.GUID, factory: *?api.Object) callconv(.winapi) api.HRESULT;

/// IDXGIFactory1.
const iid_factory1: api.GUID = .{ .a = 0x770aae78, .b = 0xf26f, .c = 0x4dba, .d = .{ 0xa8, 0x29, 0x25, 0x3c, 0x83, 0xd1, 0xb3, 0x87 } };
/// IDXGIFactory::EnumAdapters, IDXGIAdapter::EnumOutputs,
/// IDXGIOutput::GetDesc and WaitForVBlank.
const enum_adapters = 7;
const enum_outputs = 7;
const output_get_desc = 7;
const wait_for_vblank = 10;

/// DXGI_OUTPUT_DESC.
const OutputDesc = extern struct {
    device_name: [32]u16,
    desktop: w.RECT,
    attached: w.BOOL,
    rotation: u32,
    monitor: ?*anyopaque,
};

/// MONITORINFOEXW.
const MonitorInfo = extern struct {
    info: gdi.MONITORINFO = .{ .cbSize = @sizeOf(MonitorInfo) },
    device: [32]u16 = @splat(0),
};

/// DEVMODEW, up to its display frequency (220 bytes in all).
const DevMode = extern struct {
    device_name: [32]u16 = @splat(0),
    spec_version: u16 = 0,
    driver_version: u16 = 0,
    size: u16 = @sizeOf(DevMode),
    driver_extra: u16 = 0,
    fields: u32 = 0,
    position: [16]u8 = @splat(0),
    misc: [5]i16 = @splat(0),
    form_name: [32]u16 = @splat(0),
    log_pixels: u16 = 0,
    bits_per_pel: u32 = 0,
    pels_width: u32 = 0,
    pels_height: u32 = 0,
    display_flags: u32 = 0,
    display_frequency: u32 = 0,
    rest: [32]u8 = @splat(0),
};

comptime {
    std.debug.assert(@sizeOf(DevMode) == 220);
    std.debug.assert(@offsetOf(DevMode, "display_frequency") == 184);
}

extern "user32" fn EnumDisplaySettingsW(device: ?[*:0]const u16, mode: u32, dm: *DevMode) callconv(.winapi) w.BOOL;

const enum_current_settings: u32 = 0xffffffff;
const wait_timeout: u32 = 0x102;
/// The compositor clock's longest wait: it may pause while nothing on
/// screen changes; the thread then still gives frames, slower.
const clock_timeout_ms = 100;

/// The monitor's refresh rate, in Hz; 0 when Windows doesn't say.
pub fn refreshHz(monitor: *anyopaque) u32 {
    var mi: MonitorInfo = .{};
    if (gdi.GetMonitorInfoW(monitor, @ptrCast(&mi)) == 0) return 0;
    mi.device[mi.device.len - 1] = 0;
    var dm: DevMode = .{};
    if (EnumDisplaySettingsW(@ptrCast(&mi.device), enum_current_settings, &dm) == 0) return 0;
    return dm.display_frequency;
}

pub const Wait = enum { tick, halted, timeout, failed };

/// A monitor's clock, bound on the vblank thread.
pub const Display = struct {
    resolved: bool = false,
    wait_clock: ?WaitClock = null,
    boost_clock: ?BoostClock = null,
    boosted: bool = false,
    /// The monitor's DXGI output, without the compositor clock.
    output: ?api.Object = null,
    hz: u32 = 0,

    fn resolve(d: *Display) void {
        if (d.resolved) return;
        d.resolved = true;
        d.wait_clock = api.proc(WaitClock, "dcomp.dll", "DCompositionWaitForCompositorClock");
        d.boost_clock = api.proc(BoostClock, "dcomp.dll", "DCompositionBoostCompositorClock");
    }

    /// Binds to `monitor`'s clock; false when there is none to wait on
    /// (no output for it: a remote session, a driver without DXGI).
    pub fn bind(d: *Display, monitor: *anyopaque) bool {
        d.release();
        d.resolve();
        d.hz = refreshHz(monitor);
        if (d.wait_clock != null) {
            // A display whose refresh rate varies runs at its highest
            // while something animates.
            d.unpark();
            return true;
        }
        d.output = outputOf(monitor);
        return d.output != null;
    }

    /// Waits for the next refresh, or `halt`.
    pub fn wait(d: *Display, halt: HANDLE) Wait {
        if (d.wait_clock) |f| {
            const handles = [1]HANDLE{halt};
            return switch (f(1, &handles, clock_timeout_ms)) {
                0 => .halted,
                1 => .tick,
                wait_timeout => .timeout,
                else => .failed,
            };
        }
        const o = d.output orelse return .failed;
        return if (api.failed(api.call(o, wait_for_vblank, .{}))) .failed else .tick;
    }

    pub fn bound(d: *const Display) bool {
        return d.wait_clock != null or d.output != null;
    }

    /// Nothing animates: the clock's boost goes.
    pub fn park(d: *Display) void {
        if (d.boosted) if (d.boost_clock) |b| {
            _ = b(0);
        };
        d.boosted = false;
    }

    /// Animating again, on the monitor bound.
    pub fn unpark(d: *Display) void {
        if (d.wait_clock == null or d.boosted) return;
        if (d.boost_clock) |b| d.boosted = b(1) >= 0;
    }

    /// Lets go of the output and the clock's boost (rebinding, or going).
    pub fn release(d: *Display) void {
        d.park();
        api.release(d.output);
        d.output = null;
    }
};

/// `monitor`'s output on whichever adapter drives it, or null.
fn outputOf(monitor: *anyopaque) ?api.Object {
    const create = api.proc(CreateFactory, "dxgi.dll", "CreateDXGIFactory1") orelse return null;
    var factory: ?api.Object = null;
    if (api.failed(create(&iid_factory1, &factory))) return null;
    const f = factory orelse return null;
    defer api.release(f);
    var i: u32 = 0;
    while (true) : (i += 1) {
        var adapter: ?api.Object = null;
        if (api.failed(api.call(f, enum_adapters, .{ i, &adapter }))) return null;
        const a = adapter orelse return null;
        defer api.release(a);
        var j: u32 = 0;
        while (true) : (j += 1) {
            var output: ?api.Object = null;
            if (api.failed(api.call(a, enum_outputs, .{ j, &output }))) break;
            const o = output orelse break;
            var desc: OutputDesc = undefined;
            if (!api.failed(api.call(o, output_get_desc, .{&desc})) and desc.monitor == monitor) return o;
            api.release(o);
        }
    }
}
