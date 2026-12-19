//! Memory pressure on macOS: libdispatch's memory pressure source
//! (`DISPATCH_SOURCE_TYPE_MEMORYPRESSURE`), its handler on the main queue,
//! for the warning and critical levels (`memory_pressure.zig`).
const std = @import("std");
const objc = @import("objc.zig");
const Level = @import("memory_pressure.zig").Level;

extern "c" const _dispatch_source_type_memorypressure: opaque {};
extern "c" fn dispatch_source_create(kind: *const anyopaque, handle: usize, mask: usize, queue: objc.dispatch_queue_t) ?*anyopaque;
extern "c" fn dispatch_set_context(object: *anyopaque, context: ?*anyopaque) void;
extern "c" fn dispatch_source_set_event_handler_f(source: *anyopaque, handler: *const fn (?*anyopaque) callconv(.c) void) void;
extern "c" fn dispatch_source_get_data(source: *anyopaque) usize;
extern "c" fn dispatch_resume(object: *anyopaque) void;

const warn: usize = 0x2; // DISPATCH_MEMORYPRESSURE_WARN
const critical: usize = 0x4; // DISPATCH_MEMORYPRESSURE_CRITICAL

var source: ?*anyopaque = null;
var tell: *const fn (Level) void = undefined;

/// Calls `func` on the main thread as the system's memory pressure rises.
pub fn start(func: *const fn (Level) void) !void {
    tell = func;
    if (source != null) return;
    const s = dispatch_source_create(&_dispatch_source_type_memorypressure, 0, warn | critical, objc.mainQueue()) orelse return error.Unsupported;
    dispatch_set_context(s, s);
    dispatch_source_set_event_handler_f(s, fired);
    dispatch_resume(s);
    source = s;
}

fn fired(ctx: ?*anyopaque) callconv(.c) void {
    const s = ctx orelse return;
    const data = dispatch_source_get_data(s);
    if (data & (warn | critical) == 0) return;
    tell(if (data & critical != 0) .critical else .warning);
}
