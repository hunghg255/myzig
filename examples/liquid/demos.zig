//! Each page's demo, as the kit's docs show it first: drawn on the
//! preview's stage in the page's look.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");
const theme = @import("theme.zig");
const Look = theme.Look;
const More = @import("demos_more.zig").More;
const Show = @import("demos_show.zig").Show;

pub const Demos = struct {
    clicks: u32 = 0,
    on: bool = true,
    brightness: f32 = 0.4,
    remember: bool = true,
    circle: bool = false,
    range: usize = 1,
    action: liquid.ActionState = .{},
    slide: liquid.SlideState = .{},
    more: More = .{},
    show: Show = .{},

    pub fn draw(d: *Demos, c: *ui.Context, slug: []const u8, look: Look) void {
        const k = theme.of(look);
        const tokens: liquid.Tokens = if (look == .dark) .dark else .light;
        if (eq(slug, "button")) {
            // The kit's xl button of clear glass (no tint) over the grid.
            var m = liquid.button_glass;
            m.tint = if (look == .light) .{ .r = 1, .g = 1, .b = 1, .a = 0.12 } else .{ .a = 0.12 };
            m.blur = 0;
            m.bend = 0.36;
            m.rim_light = 0.9;
            m.sheen = 0.2;
            m.shadow = .{ .color = .{ .a = if (look == .light) 0.16 else 0.5 }, .blur = 24, .y = 8 };
            const b = liquid.button(c, "Play", .{ .material = m, .color = k.foreground, .size = 20, .padding = .xy(30, 20), .icon = ui.lucide.svg("play") });
            if (b.clicked) d.clicks += 1;
        } else if (eq(slug, "switch")) {
            _ = liquid.switchControl(c, &d.on, .{ .label = "Notifications", .description = "Banners and sounds", .tokens = tokens });
        } else if (eq(slug, "slider")) {
            if (look == .dark) {
                _ = liquid.slider(c, &d.brightness, .{ .label = "Brightness", .tokens = .dark, .start_icon = "moon", .end_icon = "sun" });
            } else {
                _ = liquid.slider(c, &d.brightness, .{ .label = "Brightness", .start_icon = "moon", .end_icon = "sun" });
            }
        } else if (eq(slug, "checkbox")) {
            _ = c.open(.{ .gap = 16 }, "checks");
            _ = liquid.checkbox(c, &d.remember, "Remember this device", .{ .tokens = tokens });
            _ = liquid.checkbox(c, &d.circle, "Circle", .{ .tokens = tokens, .circle = true });
            c.end();
        } else if (eq(slug, "tabs")) {
            const distance = [_][]const u8{ "8.4", "52.1", "214", "2,480" };
            const names = [_][]const u8{ "day", "week", "month", "year" };
            _ = c.open(.{ .gap = 32, .align_items = .center }, "tabs-demo");
            _ = c.open(.{ .align_items = .center, .gap = 8 }, "figure");
            _ = c.open(.{ .direction = .row, .gap = 6, .align_items = .end }, "value");
            ui.text(c, distance[d.range], .{ .size = 60, .weight = .bold, .color = k.foreground });
            _ = c.open(.{ .padding = .{ .bottom = 10 } }, "unit");
            ui.text(c, "km", .{ .size = 24, .weight = .medium, .color = k.muted_fg });
            c.end();
            c.end();
            ui.textf(c, .{ .size = 14, .color = k.muted_fg }, "Distance this {s}", .{names[d.range]});
            c.end();
            d.range = liquid.tabs(c, &.{ "Day", "Week", "Month", "Year" }, d.range, .{ .tokens = tokens, .dark = look == .dark });
            c.end();
        } else if (eq(slug, "action-button")) {
            _ = c.open(.{ .gap = 24, .align_items = .center }, "action-demo");
            // With the kit's `sweep`: once it has deployed the page gathers
            // towards the top of the window and turns behind a band.
            _ = liquid.actionButton(c, &d.action, "Deploy to production", .{ .sweep = true });
            const again = c.open(.{ .direction = .row, .gap = 6, .align_items = .center, .control = true }, "again");
            const it = c.interact(again, .{ .focusable = true, .keys = true });
            if (it.hovered) c.cursor = .hand;
            if (it.clicked) {
                d.action = .{};
                c.changed = true;
            }
            _ = ui.svg(c, ui.lucide.svg("rotate-ccw"), .{ .width = 14, .height = 14, .crisp = true, .color = k.muted_fg });
            ui.text(c, "Start over", .{ .size = 14, .color = k.muted_fg });
            c.end();
            c.end();
        } else if (eq(slug, "slide-to-confirm")) {
            _ = c.open(.{ .direction = .row, .gap = 40, .align_items = .center }, "slide-demo");
            _ = c.open(.{ .gap = 4 }, "clock");
            _ = c.open(.{ .direction = .row, .gap = 6, .align_items = .center }, "wake");
            _ = ui.svg(c, ui.lucide.svg("alarm-clock"), .{ .width = 16, .height = 16, .crisp = true, .color = k.muted_fg });
            ui.text(c, "Time to wake up", .{ .size = 18, .weight = .medium, .color = k.muted_fg });
            c.end();
            ui.text(c, if (d.slide.done) "Stopped" else "12:22", .{ .size = 84, .weight = .bold, .color = k.foreground });
            c.end();
            _ = c.open(.{ .gap = 12 }, "actions");
            _ = c.open(.{ .width = .{ .px = 288 }, .height = .{ .px = 92 }, .radius = 46, .background = .hex(0xff6a00), .align_items = .center, .justify = .center, .shadow = .{ .color = .{ .a = 0.12 }, .blur = 12, .y = 4 } }, "snooze");
            ui.text(c, "Snooze", .{ .size = 20, .weight = .bold, .color = .white });
            c.end();
            _ = liquid.slideToConfirm(c, &d.slide, "Slide to stop", .{ .tokens = tokens, .dark = look == .dark, .height = 92 });
            c.end();
            c.end();
        } else if (eq(slug, "button-group")) {
            const dark = look == .dark;
            _ = c.open(.{ .direction = .row, .gap = 10, .align_items = .center }, "group-demo");
            _ = c.open(.{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .radius = 20, .background = if (dark) .white else .hex(0x0b0b0c), .align_items = .center, .justify = .center }, "back");
            _ = ui.svg(c, ui.lucide.svg("arrow-left"), .{ .width = 16, .height = 16, .crisp = true, .color = if (dark) .hex(0x0b0b0c) else .white });
            c.end();
            _ = liquid.buttonGroup(c, &.{ .{ .label = "Archive", .icon = ui.lucide.svg("archive") }, .{ .label = "Report", .icon = ui.lucide.svg("flag") } }, .{ .tokens = tokens, .dark = dark, .key = "main" });
            _ = liquid.buttonGroup(c, &.{.{ .icon = ui.lucide.svg("clock") }}, .{ .tokens = tokens, .dark = dark, .key = "clock" });
            _ = liquid.buttonGroup(c, &.{.{ .icon = ui.lucide.svg("ellipsis") }}, .{ .tokens = tokens, .dark = dark, .key = "more" });
            c.end();
        } else if (!d.more.draw(c, slug, look) and !d.show.draw(c, slug, look)) {
            ui.text(c, "Soon", .{ .size = 15, .color = k.muted_fg });
        }
    }
};

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
