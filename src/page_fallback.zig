//! WebKit's pages (macOS, Linux) for what WebView2 does natively
//! (`windows/page_native.zig`): no printing without a dialog and no
//! DevTools protocol; typing goes through the page's script, so its events
//! are untrusted (Enter does not submit a form by itself).
const std = @import("std");
const types = @import("page_types.zig");

pub fn printSilently(_: anytype, _: types.PrintOptions, cb: types.PrintCallback) void {
    cb.func(cb.ctx, .unsupported);
}

pub fn callDevTools(_: anytype, _: []const u8, _: []const u8, cb: types.DevToolsCallback) void {
    cb.func(cb.ctx, .{ .err = "the DevTools protocol is WebView2's" });
}

pub fn insertText(page: anytype, text: []const u8) void {
    var aw: std.Io.Writer.Allocating = .init(page.gpa);
    defer aw.deinit();
    aw.writer.writeAll("document.execCommand('insertText',false,") catch return;
    std.json.Stringify.encodeJsonString(text, .{}, &aw.writer) catch return;
    aw.writer.writeByte(')') catch return;
    page.eval(aw.written());
}

pub fn sendKey(page: anytype, key: types.Key) void {
    const name = switch (key) {
        .enter => "Enter",
        .tab => "Tab",
        .escape => "Escape",
        .backspace => "Backspace",
    };
    var buf: [400]u8 = undefined;
    const js = std.fmt.bufPrint(&buf, "(()=>{{const t=document.activeElement||document.body;for(const type of['keydown','keypress','keyup'])t.dispatchEvent(new KeyboardEvent(type,{{key:'{s}',code:'{s}',bubbles:true,cancelable:true}}))}})()", .{ name, name }) catch return;
    page.eval(js);
}

test "WebKit's pages type and press through their script" {
    const Fake = struct {
        gpa: std.mem.Allocator = std.testing.allocator,
        last: [512]u8 = undefined,
        len: usize = 0,
        fn eval(f: *@This(), js: []const u8) void {
            @memcpy(f.last[0..js.len], js);
            f.len = js.len;
        }
    };
    var f: Fake = .{};
    insertText(&f, "Nguyễn \"A\"");
    try std.testing.expectEqualStrings("document.execCommand('insertText',false,\"Nguyễn \\\"A\\\"\")", f.last[0..f.len]);
    sendKey(&f, .enter);
    try std.testing.expect(std.mem.indexOf(u8, f.last[0..f.len], "key:'Enter'") != null);
    const P = struct {
        var status: ?types.PrintStatus = null;
        fn done(_: ?*anyopaque, s: types.PrintStatus) void {
            status = s;
        }
    };
    printSilently(&f, .{}, .{ .ctx = null, .func = P.done });
    try std.testing.expectEqual(types.PrintStatus.unsupported, P.status.?);
}
