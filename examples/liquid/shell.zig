//! The showcase's page, laid out as the liquid-glass kit's docs are: a
//! header with the theme's switch at its right, the components down the
//! left, the page's title and words, and its demo on the light-grey stage
//! of a preview panel.
const std = @import("std");
const ui = @import("myzig").ui;
const theme = @import("theme.zig");
const pages = @import("pages.zig");

pub const Look = theme.Look;

/// What the shell asks of the app: the page shown, and its demo.
pub fn Shell(comptime State: type) type {
    return struct {
        /// Draws the page in `look`. `State` has `page: usize`,
        /// `fn demo(s, c, look)` and `fn switchTheme(s, c, center)`.
        pub fn draw(s: *State, c: *ui.Context, look: Look) void {
            const k = theme.of(look);
            _ = c.open(.{ .width = .fill, .height = .fill, .background = k.background }, "shell");
            defer c.end();
            header(s, c, k, look);
            _ = c.open(.{ .direction = .row, .width = .fill, .grow = 1, .padding = .{ .left = 41, .right = 49, .top = 28 }, .gap = 0 }, "body");
            defer c.end();
            sidebar(s, c, k);
            main(s, c, k, look);
            aside(c, k);
        }

        fn header(s: *State, c: *ui.Context, k: *const theme.Colors, look: Look) void {
            _ = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 64 }, .align_items = .center, .padding = .{ .left = 48, .right = 49 }, .border = k.border, .border_width = 0 }, "header");
            // The logo.
            _ = c.open(.{ .width = .{ .px = 200 }, .gap = 0 }, "logo");
            ui.text(c, "Liquid Glass", .{ .size = 17, .weight = .bold, .color = k.foreground });
            ui.text(c, "myzig", .{ .size = 11, .color = k.muted_fg });
            c.end();
            _ = c.open(.{ .grow = 1, .align_items = .center }, "nav-wrap");
            _ = c.open(.{ .direction = .row, .gap = 26, .padding = .xy(18, 10), .radius = 20, .border = k.border_strong, .background = k.background, .align_items = .center }, "nav");
            for ([_][]const u8{ "Docs", "Components", "For AI", "Sponsors" }, 0..) |n, i| {
                c.keyed(i);
                ui.text(c, n, .{ .size = 13, .weight = if (i == 1) .medium else .regular, .color = if (i == 1) k.foreground else k.muted_fg });
            }
            c.end();
            c.end();
            _ = c.open(.{ .width = .{ .px = 200 }, .direction = .row, .justify = .end, .align_items = .center, .gap = 18 }, "tools");
            ui.text(c, "7.1K", .{ .size = 13, .color = k.foreground });
            // The theme's switch.
            const b = c.open(.{ .width = .{ .px = 32 }, .height = .{ .px = 32 }, .radius = 16, .align_items = .center, .justify = .center, .control = true }, "theme");
            const it = c.interact(b, .{ .focusable = true, .keys = true });
            if (it.hovered) {
                c.cursor = .hand;
                c.node(b).style.background = k.muted;
            }
            _ = ui.svg(c, if (look == .dark) ui.lucide.svg("moon") else ui.lucide.svg("sun"), .{ .width = 16, .height = 16, .crisp = true, .color = k.foreground });
            c.end();
            if (it.clicked) if (it.rect) |r| s.switchTheme(c, .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2 });
            c.end();
            c.end();
            // The header's line.
            _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1 }, .background = k.border }, .none, "rule");
        }

        fn sidebar(s: *State, c: *ui.Context, k: *const theme.Colors) void {
            _ = c.open(.{ .width = .{ .px = 216 }, .gap = 0, .height = .fill, .scroll = true, .scrollbar = false }, "sidebar");
            defer c.end();
            ui.text(c, "Components", .{ .size = 12, .weight = .medium, .color = k.muted_fg });
            _ = c.leaf(.{ .height = .{ .px = 10 } }, .none, "gap");
            for (pages.all, 0..) |p, i| {
                c.keyed(i);
                const row = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 32 }, .padding = .xy(12, 0), .align_items = .center, .radius = 8, .control = true }, null);
                const it = c.interact(row, .{ .focusable = true, .keys = true });
                const chosen = i == s.page;
                if (chosen) c.node(row).style.background = k.muted;
                if (it.hovered) {
                    c.cursor = .hand;
                    if (!chosen) c.node(row).style.background = k.muted;
                }
                if (it.clicked and !chosen) {
                    s.page = i;
                    c.changed = true;
                }
                ui.text(c, p.title, .{ .size = 13, .weight = if (chosen) .medium else .regular, .color = if (chosen) k.foreground else k.muted_fg });
                c.end();
            }
        }

        fn main(s: *State, c: *ui.Context, k: *const theme.Colors, look: Look) void {
            const p = pages.all[s.page];
            _ = c.open(.{ .grow = 1, .padding = .{ .left = 72, .right = 48 }, .gap = 0 }, "main");
            defer c.end();
            ui.text(c, "Components", .{ .size = 12, .mono = true, .color = k.muted_fg });
            _ = c.leaf(.{ .height = .{ .px = 14 } }, .none, "g1");
            _ = c.open(.{ .direction = .row, .gap = 12, .align_items = .center }, "title");
            ui.text(c, p.title, .{ .size = 40, .weight = .bold, .color = k.foreground });
            _ = c.open(.{ .padding = .xy(6, 1), .radius = 4, .background = k.improved.alpha(0.12) }, "badge");
            ui.text(c, "Updated", .{ .size = 11, .weight = .medium, .color = k.improved });
            c.end();
            c.end();
            _ = c.leaf(.{ .height = .{ .px = 12 } }, .none, "g2");
            ui.text(c, p.description, .{ .size = 17, .color = k.muted_fg, .wrap = true, .leading = 1.4 });
            _ = c.leaf(.{ .height = .{ .px = 26 } }, .none, "g3");
            // The preview: a bar over a stage.
            _ = c.open(.{ .width = .fill, .radius = 12, .border = k.border, .clip = true, .background = k.background }, "preview");
            _ = c.open(.{ .direction = .row, .width = .fill, .padding = .xy(8, 8), .gap = 4, .align_items = .center }, "bar");
            _ = c.open(.{ .padding = .xy(10, 4), .radius = 6, .background = k.muted }, "tab");
            ui.text(c, "Preview", .{ .size = 13, .weight = .medium, .color = k.foreground });
            c.end();
            _ = c.open(.{ .padding = .xy(10, 4) }, "code");
            ui.text(c, "Code", .{ .size = 13, .color = k.muted_fg });
            c.end();
            c.end();
            const stage = c.open(.{ .width = .fill, .height = .{ .px = p.stage }, .background = k.stage, .align_items = .center, .justify = .center, .clip = true }, "stage");
            if (p.grid) grid(c, k, stage);
            s.demo(c, look);
            c.end();
            c.end();
        }

        /// The grid some demos stand on, as the kit's: 13 by 7 cells of 40
        /// points about the middle, each drawing its top and left line,
        /// fainter the further it is from the middle.
        fn grid(c: *ui.Context, k: *const theme.Colors, stage: u32) void {
            const r = c.rects.get(c.node(stage).id) orelse return;
            const cols: f32 = 13;
            const rows: f32 = 7;
            const step: f32 = 40;
            const x0 = r.w / 2 - cols * step / 2;
            const y0 = r.h / 2 - rows * step / 2;
            for (0..7) |j| for (0..13) |i| {
                const col: f32 = @floatFromInt(i);
                const row: f32 = @floatFromInt(j);
                const dx = (col - (cols - 1) / 2.0) / (cols / 2.0);
                const dy = (row - (rows - 1) / 2.0) / (rows / 2.0);
                const fade = std.math.clamp((1 - @sqrt(dx * dx + dy * dy)) / 0.45, 0, 1);
                if (fade <= 0) continue;
                const line = k.line.alpha(fade);
                c.keyed(j * 13 + i);
                _ = c.open(.{ .absolute = true, .offset = .{ .x = x0 + col * step, .y = y0 + row * step }, .width = .{ .px = step }, .height = .{ .px = step } }, null);
                _ = c.leaf(.{ .absolute = true, .width = .fill, .height = .{ .px = 1 }, .background = line }, .none, "t");
                _ = c.leaf(.{ .absolute = true, .width = .{ .px = 1 }, .height = .fill, .background = line }, .none, "l");
                c.end();
            };
        }

        fn aside(c: *ui.Context, k: *const theme.Colors) void {
            _ = c.open(.{ .width = .{ .px = 200 }, .gap = 14, .padding = .{ .top = 0 } }, "aside");
            defer c.end();
            ui.text(c, "On this page", .{ .size = 12, .weight = .medium, .color = k.muted_fg });
            for ([_][]const u8{ "Installation", "Usage", "Examples", "API reference", "Accessibility" }, 0..) |n, i| {
                c.keyed(i);
                ui.text(c, n, .{ .size = 13, .color = if (i == 0) k.foreground else k.muted_fg });
            }
        }
    };
}
