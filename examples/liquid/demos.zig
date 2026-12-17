//! Each page's demo, as the kit's docs show it first: drawn on the
//! preview's stage in the page's look.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");
const theme = @import("theme.zig");
const Look = theme.Look;

pub const Demos = struct {
    clicks: u32 = 0,

    pub fn draw(d: *Demos, c: *ui.Context, slug: []const u8, look: Look) void {
        const k = theme.of(look);
        if (std.mem.eql(u8, slug, "button")) {
            var m = liquid.button_glass;
            if (look == .light) m.tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.3 };
            if (liquid.button(c, "Play", .{ .material = m, .color = k.foreground, .size = 18 }).clicked) d.clicks += 1;
            return;
        }
        ui.text(c, "Soon", .{ .size = 15, .color = k.muted_fg });
    }
};
