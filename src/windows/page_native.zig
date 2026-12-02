//! What a WebView2 page does that Electron's `webContents` does and a
//! page's script cannot: print without a dialog to a printer and paper of
//! the app's choosing (ICoreWebView2_16::Print), call the DevTools
//! protocol, and type into the focused element as the user would (the
//! protocol's `Input` domain: trusted events, not a script's).
const std = @import("std");
const com = @import("com.zig");
const types = @import("../page_types.zig");
const webview2 = @import("webview2.zig");
const extra = @import("page_extra.zig");
const Page = @import("page.zig").Page;
const Op = extra.Op;

// WebView2.h (Microsoft.Web.WebView2 1.0.3240.44).
const iid_webview16 = com.GUID.parse("0EB34DC9-9F91-41E1-8639-95CD5943906B");
const iid_env6 = com.GUID.parse("e59ee362-acbd-4857-9a8e-d3644d9459a9");
const iid_settings2 = com.GUID.parse("CA7F0E1F-3484-41D1-8C1A-65CD44A63F8D");
const wv16_print = 113;
const env6_create_print_settings = 14;
const ps_put_orientation = 4;
const ps_put_page_width = 8;
const ps_put_page_height = 10;
const ps_put_margin_top = 12;
const ps_put_margin_bottom = 14;
const ps_put_margin_left = 16;
const ps_put_margin_right = 18;
const ps_put_backgrounds = 20;
const ps_put_header_footer = 24;
const ps2_put_copies = 34;
const ps2_put_media_size = 42;
const ps2_put_printer_name = 44;

/// Prints the page's document to `o.printer` (the default printer when
/// empty) without a dialog, on `o`'s paper. Runtimes before 1.0.1518
/// (ICoreWebView2_16) answer `.unsupported`.
pub fn printSilently(page: *Page, o: types.PrintOptions, cb: types.PrintCallback) void {
    const wv = page.webview orelse return cb.func(cb.ctx, .failed);
    const env = webview2.environment.env orelse return cb.func(cb.ctx, .unsupported);
    const wv16 = com.query(wv, &iid_webview16) orelse return cb.func(cb.ctx, .unsupported);
    defer com.release(wv16);
    const env6 = com.query(env, &iid_env6) orelse return cb.func(cb.ctx, .unsupported);
    defer com.release(env6);
    var settings: ?com.Object = null;
    if (com.failed(com.call(env6, env6_create_print_settings, .{&settings}))) return cb.func(cb.ctx, .unsupported);
    const s = settings orelse return cb.func(cb.ctx, .unsupported);
    defer com.release(s);
    _ = com.call(s, ps_put_orientation, .{@as(i32, @intFromBool(o.landscape))});
    const custom = o.width > 0 and o.height > 0;
    if (custom) {
        // Portrait sizes: the orientation turns them.
        _ = com.call(s, ps_put_page_width, .{@min(o.width, o.height)});
        _ = com.call(s, ps_put_page_height, .{@max(o.width, o.height)});
    }
    _ = com.call(s, ps_put_margin_top, .{o.margin_top});
    _ = com.call(s, ps_put_margin_bottom, .{o.margin_bottom});
    _ = com.call(s, ps_put_margin_left, .{o.margin_left});
    _ = com.call(s, ps_put_margin_right, .{o.margin_right});
    _ = com.call(s, ps_put_backgrounds, .{@as(i32, @intFromBool(o.background))});
    _ = com.call(s, ps_put_header_footer, .{@as(i32, 0)});
    if (com.query(s, &iid_settings2)) |s2| {
        defer com.release(s2);
        _ = com.call(s2, ps2_put_copies, .{@as(i32, @intCast(@max(1, o.copies)))});
        // COREWEBVIEW2_PRINT_MEDIA_SIZE_CUSTOM takes the page's width and height.
        _ = com.call(s2, ps2_put_media_size, .{@as(i32, @intFromBool(custom))});
        if (o.printer.len > 0) {
            const name = com.wide(page.gpa, o.printer) catch return cb.func(cb.ctx, .failed);
            defer page.gpa.free(name);
            _ = com.call(s2, ps2_put_printer_name, .{name.ptr});
        }
    } else if (o.printer.len > 0) return cb.func(cb.ctx, .unsupported);
    const op = Op.create(page, .{ .print = cb }) orelse return cb.func(cb.ctx, .failed);
    const hr = com.withHandler(op, printed, print, .{ wv16, s });
    if (com.failed(hr)) extra.failOp(op, "print");
}

fn print(wv16: com.Object, settings: com.Object, handler: com.Object) com.HRESULT {
    return com.call(wv16, wv16_print, .{ settings, handler });
}

/// COREWEBVIEW2_PRINT_STATUS: succeeded, printer unavailable, other error.
fn printed(ctx: ?*anyopaque, hr: usize, status: usize) void {
    const op: *Op = @ptrCast(@alignCast(ctx));
    if (op.page == null) return op.finish();
    const cb = op.data.print;
    op.finish();
    const failed = com.failed(@bitCast(@as(u32, @truncate(hr))));
    cb.func(cb.ctx, if (failed) .failed else switch (@as(u32, @truncate(status))) {
        0 => .printed,
        1 => .printer_unavailable,
        else => .failed,
    });
}

/// Calls a DevTools protocol method (`"Input.insertText"`) with its
/// parameters as JSON; `cb` gets its answer as JSON.
pub fn callDevTools(page: *Page, method: []const u8, params_json: []const u8, cb: types.DevToolsCallback) void {
    const wv = page.webview orelse return cb.func(cb.ctx, .{ .err = "the page is not ready" });
    const gpa = page.gpa;
    const op = Op.create(page, .{ .devtools = cb }) orelse return cb.func(cb.ctx, .{ .err = "out of memory" });
    const m = com.wide(gpa, method) catch return extra.failOp(op, "out of memory");
    defer gpa.free(m);
    const p = com.wide(gpa, if (params_json.len == 0) "{}" else params_json) catch return extra.failOp(op, "out of memory");
    defer gpa.free(p);
    const hr = com.withHandler(op, answered, extra.devtools, .{ wv, m.ptr, p.ptr });
    if (com.failed(hr)) extra.failOp(op, "the DevTools protocol refused the call");
}

fn answered(ctx: ?*anyopaque, hr: usize, json_ptr: usize) void {
    const op: *Op = @ptrCast(@alignCast(ctx));
    if (op.page == null) return op.finish();
    if (com.failed(@bitCast(@as(u32, @truncate(hr)))) or json_ptr == 0) return extra.failOp(op, "the DevTools protocol method failed");
    const json = std.unicode.utf16LeToUtf8Alloc(op.gpa, std.mem.span(@as([*:0]const u16, @ptrFromInt(json_ptr)))) catch return extra.failOp(op, "out of memory");
    defer op.gpa.free(json);
    const cb = op.data.devtools;
    op.finish();
    cb.func(cb.ctx, .{ .ok = json });
}

fn ignored(_: ?*anyopaque, _: types.EvalResult) void {}
const no_answer: types.DevToolsCallback = .{ .ctx = null, .func = ignored };

/// Types `text` into the focused element, as an IME commits it: one
/// `input` event, whatever its letters (Electron's `insertText`).
pub fn insertText(page: *Page, text: []const u8) void {
    var aw: std.Io.Writer.Allocating = .init(page.gpa);
    defer aw.deinit();
    aw.writer.writeAll("{\"text\":") catch return;
    std.json.Stringify.encodeJsonString(text, .{}, &aw.writer) catch return;
    aw.writer.writeByte('}') catch return;
    callDevTools(page, "Input.insertText", aw.written(), no_answer);
}

/// Presses and releases `key` in the focused element: trusted events, so
/// Enter submits a form and Tab moves the focus, as a keyboard's would.
pub fn sendKey(page: *Page, key: types.Key) void {
    const k = keyOf(key);
    var buf: [256]u8 = undefined;
    const down = std.fmt.bufPrint(&buf, "{{\"type\":\"rawKeyDown\",\"key\":\"{s}\",\"code\":\"{s}\",\"windowsVirtualKeyCode\":{d},\"nativeVirtualKeyCode\":{d}}}", .{ k.name, k.name, k.vk, k.vk }) catch return;
    callDevTools(page, "Input.dispatchKeyEvent", down, no_answer);
    if (k.text.len > 0) {
        const char = std.fmt.bufPrint(&buf, "{{\"type\":\"char\",\"key\":\"{s}\",\"text\":\"{s}\",\"unmodifiedText\":\"{s}\",\"windowsVirtualKeyCode\":{d}}}", .{ k.name, k.text, k.text, k.vk }) catch return;
        callDevTools(page, "Input.dispatchKeyEvent", char, no_answer);
    }
    const up = std.fmt.bufPrint(&buf, "{{\"type\":\"keyUp\",\"key\":\"{s}\",\"code\":\"{s}\",\"windowsVirtualKeyCode\":{d},\"nativeVirtualKeyCode\":{d}}}", .{ k.name, k.name, k.vk, k.vk }) catch return;
    callDevTools(page, "Input.dispatchKeyEvent", up, no_answer);
}

const KeyInfo = struct { name: []const u8, vk: u8, text: []const u8 };

fn keyOf(key: types.Key) KeyInfo {
    return switch (key) {
        .enter => .{ .name = "Enter", .vk = 0x0D, .text = "\\r" },
        .tab => .{ .name = "Tab", .vk = 0x09, .text = "\\t" },
        .escape => .{ .name = "Escape", .vk = 0x1B, .text = "" },
        .backspace => .{ .name = "Backspace", .vk = 0x08, .text = "" },
    };
}

test "keys as the DevTools protocol names them" {
    try std.testing.expectEqualStrings("Enter", keyOf(.enter).name);
    try std.testing.expectEqual(@as(u8, 0x0D), keyOf(.enter).vk);
    try std.testing.expectEqualStrings("\\r", keyOf(.enter).text);
}
