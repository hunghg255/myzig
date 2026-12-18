//! Liquid glass, after the liquid-glass kit (MIT, Bilal Abdullah Gürşen):
//! its docs as a showcase, a page for each component with its demo on a
//! light-grey stage, and the theme's switch at the top right, which turns
//! the page behind a wave (Distortion Waves, as the kit draws its sweep).
//! The glass is the liquid plugin's (`plugins/liquid`).
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const liquid = @import("liquid");
const theme = @import("theme.zig");
const shell = @import("shell.zig");
const demos = @import("demos.zig");

pub const Look = theme.Look;
pub const pages = @import("pages.zig");

pub const State = struct {
    page: usize = 0,
    sweep: liquid.Sweep(Look) = .{ .look = .light },
    demos: demos.Demos = .{},

    pub fn view(s: *State, c: *ui.Context) void {
        s.sweep.draw(c, s, Shell.draw);
    }

    pub fn demo(s: *State, c: *ui.Context, look: Look) void {
        s.demos.draw(c, pages.all[s.page].slug, look);
        // The sweep's demo turns the page, as the theme's switch does.
        if (s.demos.show.turn) |at| {
            s.demos.show.turn = null;
            s.switchTheme(c, at);
        }
        // The action button's sweep, as the kit's demo has it: a ring of
        // blue opens from the button, and the page stays in its look.
        if (s.demos.action.turn) {
            s.demos.action.turn = false;
            if (s.demos.action.rect) |r| s.sweep.turn(c, s.sweep.look, .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2 }, .{
                .old_bg = theme.of(s.sweep.look).background,
                .new_bg = theme.of(s.sweep.look).background,
                .wave = .{ .paint = liquid.wave.paint(liquid.wave.blue) },
                .ring = r,
            });
        }
    }

    /// The theme's switch was pressed at `center`: the page turns.
    pub fn switchTheme(s: *State, c: *ui.Context, center: ui.Point) void {
        const to: Look = if (s.sweep.look == .dark) .light else .dark;
        s.sweep.turn(c, to, center, .{
            .wave = .{ .paint = if (to == .dark) to_dark else to_light },
            .old_bg = theme.of(s.sweep.look).background,
            .new_bg = theme.of(to).background,
        });
    }
};

const Shell = shell.Shell(State);

/// The wave's colours on the way to dark and to light: the kit's theme
/// palettes, read as its `paletteOf` reads a band's.
const to_dark = liquid.wave.paint(liquid.wave.ofBand(liquid.SweepPalette.to_dark));
const to_light = liquid.wave.paint(liquid.wave.ofBand(liquid.SweepPalette.to_light));

pub fn main(init: std.process.Init) !void {
    const app = try myzig.App.create(init, .{ .name = "Liquid" });
    defer app.destroy();
    var state: State = .{};
    _ = try app.newWindow(.{
        .title = "Liquid",
        .width = 1280,
        .height = 800,
        .content = .{ .view = .init(&state, State.view) },
    });
    try app.run();
}

test {
    _ = @import("tests.zig");
}
