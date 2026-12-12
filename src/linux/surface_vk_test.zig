//! Native UI's surface on Linux through a window that is made but never
//! shown (Xvfb in the container): with `-Dvulkan=true` its frames are drawn
//! by Vulkan, whole and then in part, and read back as the pixels cairo
//! shows. Skipped without a display or GTK; the Vulkan checks need a driver.
const std = @import("std");
const gtk = @import("gtk.zig");
const more = @import("gtk_more.zig");
const App = @import("app.zig").App;
const ui = @import("../ui/ui.zig");
const options = @import("build_options");
const t = std.testing;

const use_vulkan = @hasDecl(options, "vulkan") and options.vulkan;

const View = struct {
    hot: bool = false,
    fn view(s: *View, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .background = ui.Color.hex(0x2040c0) });
        defer ui.end(c);
        ui.column(c, .{ .width = .{ .px = 30 }, .height = .{ .px = 30 }, .background = if (s.hot) ui.Color.hex(0xff0000) else ui.Color.hex(0x00ff00) });
        ui.end(c);
    }
};

/// The pixel at (x, y) as b, g, r, a.
fn at(px: []const u8, w: usize, x: usize, y: usize) [4]u8 {
    const o = (y * w + x) * 4;
    return px[o..][0..4].*;
}

fn near(got: [4]u8, want: [4]u8) bool {
    for (got, want) |a, b| if (@abs(@as(i32, a) - @as(i32, b)) > 2) return false;
    return true;
}

test "a native UI window's frames: whole, then in part, drawn by the renderer it reports" {
    const app = App.createHidden(t.allocator, t.io, .{ .name = "myzig-surface-tests", .quit_on_signal = false }) catch return error.SkipZigTest;
    defer app.destroy();
    if (!more.load()) return error.SkipZigTest;
    const size_allocate = @as(?*const fn (*anyopaque, *const [4]c_int) callconv(.c) void, @ptrCast(std.c.dlsym(std.c.dlopen("libgtk-3.so.0", .{ .NOW = true, .GLOBAL = true }) orelse return error.SkipZigTest, "gtk_widget_size_allocate"))) orelse return error.SkipZigTest;
    var v: View = .{};
    const win = try app.newWindow(.{ .title = "Surface", .content = .{ .view = ui.View.init(&v, View.view) } });
    defer win.close();
    more.api.gtk_widget_realize(win.gtkwindow.?);
    const s = win.surface.?;
    // Shown in a window that is not: allocated a size, never on a screen.
    more.api.gtk_widget_show(s.area);
    const rect: [4]c_int = .{ 0, 0, 120, 80 };
    size_allocate(win.gtkwindow.?, &rect);
    size_allocate(s.area, &rect);
    try t.expect(s.size.w > 0);
    if (use_vulkan) {
        const probe = @import("../ui/vk.zig").Renderer.init(t.allocator);
        var r = probe catch return error.SkipZigTest;
        r.deinit();
        try t.expect(s.vkr != null);
    }
    s.drawNow();
    const w = s.pixel_w;
    try t.expect(w > 0 and s.pixels.len == w * s.pixel_h * 4);
    try t.expect(near(at(s.pixels, w, 10, 10), .{ 0x00, 0xff, 0x00, 0xff }));
    try t.expect(near(at(s.pixels, w, w - 5, s.pixel_h - 5), .{ 0xc0, 0x40, 0x20, 0xff }));

    // A change in a corner draws in part, over the last frame.
    v.hot = true;
    s.frame();
    s.drawNow();
    try t.expect(near(at(s.pixels, w, 10, 10), .{ 0x00, 0x00, 0xff, 0xff }));
    try t.expect(near(at(s.pixels, w, w - 5, s.pixel_h - 5), .{ 0xc0, 0x40, 0x20, 0xff }));
    if (use_vulkan) {
        try t.expect(s.vkr.?.held);
        // The same frame again changes nothing, and is not drawn.
        const before = s.pixels.ptr;
        s.frame();
        s.drawNow();
        try t.expectEqual(before, s.pixels.ptr);
    }
}
