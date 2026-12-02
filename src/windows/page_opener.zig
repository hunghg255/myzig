//! A `window.open` the app answers with a window of its own, as Electron's
//! `setWindowOpenHandler` allowing it: WebView2's NewWindowRequested waits
//! (a deferral) while the app makes the window, whose web view then
//! becomes the script's window (`put_NewWindow`), with its opener, its name
//! (a later `window.open` of it goes there) and the opener's blob: URLs.
const std = @import("std");
const com = @import("com.zig");
const types = @import("../page_types.zig");
const Page = @import("page.zig").Page;

const args_put_new_window = 4;
const args_put_handled = 6;
const args_get_deferral = 9;
const args2_get_name = 11;
const deferral_complete = 3;
const iid_args2 = com.GUID.parse("bbc7baed-74c6-4c92-b63a-7f5aeae03de3");

pub const Adoption = struct {
    args: com.Object,
    deferral: com.Object,
    /// A window's page took it (`PageOptions.opener`).
    taken: bool = false,
};

/// The request held for the listener; null when WebView2 gives no deferral.
pub fn begin(args: com.Object) ?*Adoption {
    var d: ?com.Object = null;
    if (com.failed(com.call(args, args_get_deferral, .{&d}))) return null;
    const deferral = d orelse return null;
    const a = std.heap.page_allocator.create(Adoption) catch {
        _ = com.call(deferral, deferral_complete, .{});
        com.release(deferral);
        return null;
    };
    com.addRef(args);
    a.* = .{ .args = args, .deferral = deferral };
    return a;
}

/// After the listener: a request no page took goes on as handled (the
/// script's `window.open` gets null).
pub fn afterListener(a: *Adoption) void {
    if (!a.taken) finish(a, null);
}

/// The page `options.opener` named takes the request.
pub fn take(o: *types.Opener) *Adoption {
    const a: *Adoption = @ptrCast(@alignCast(o));
    a.taken = true;
    return a;
}

/// The page's web view is set up and WebView2 took its scripts (the
/// bridge first: added asynchronously, they would miss the document the
/// opener writes otherwise): it is the script's window.
pub fn attachWhenReady(page: *Page) void {
    if (page.scripts_pending > 0) return; // page_scripts.added calls it again
    const a = page.adoption orelse return;
    const wv = page.webview orelse return;
    page.adoption = null;
    finish(a, wv);
    page.listenMessages();
}

/// The page closed before its web view was made: nothing for the script.
pub fn abandon(a: *Adoption) void {
    finish(a, null);
}

fn finish(a: *Adoption, webview: ?com.Object) void {
    // Handled without a window: the script's window.open gets null.
    if (webview) |wv| _ = com.call(a.args, args_put_new_window, .{wv}) else _ = com.call(a.args, args_put_handled, .{@as(i32, 1)});
    _ = com.call(a.deferral, deferral_complete, .{});
    com.release(a.deferral);
    com.release(a.args);
    std.heap.page_allocator.destroy(a);
}

/// The name `window.open` gave the window (owned); null without one.
pub fn name(args: com.Object, gpa: std.mem.Allocator) ?[]u8 {
    const a2 = com.query(args, &iid_args2) orelse return null;
    defer com.release(a2);
    var p: ?[*:0]u16 = null;
    if (com.failed(com.call(a2, args2_get_name, .{&p}))) return null;
    return com.takeString(gpa, p) catch null;
}
