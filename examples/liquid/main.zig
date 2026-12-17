//! Liquid glass, after the liquid-glass kit (MIT, Bilal Abdullah Gürşen)
//! and Jakub Antalik's distortion waves (MIT): panes that bend the page at
//! their rims, buttons that swell on springs, a lens that slides between
//! choices, and a ring wave that leaves wherever the page is clicked.
//! Static glass costs no frames: only motion asks for them.
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const glass = @import("glass.zig");

const wave_shader = ui.shader.compile("wave", @embedFile("wave.zsl"));
/// How long a wave takes to cross the window, and its front's easing.
const wave_time = 3.43;
const wave_ease = ui.motion.Easing.cubicBezier(0.22, 1, 0.36, 1);

const stripes = [_]u24{ 0xf43f5e, 0xf59e0b, 0x10b981, 0x3b82f6, 0x8b5cf6, 0xec4899 };
const sky: ui.Gradient = .{ .kind = .linear, .angle = 135, .oklab = true, .stops = &.{
    .{ .color = .hex(0x1e1b4b), .at = 0 },
    .{ .color = .hex(0x0f172a), .at = 0.55 },
    .{ .color = .hex(0x042f2e), .at = 1 },
} };

pub const Demo = struct {
    choice: usize = 0,
    volume: f32 = 0.4,
    on: bool = true,
    clicks: u32 = 0,
    /// The wave: where it started, and when on the context's clock.
    wave_at: ?f64 = null,
    wave_center: [2]f32 = .{ 0, 0 },

    pub fn view(s: *Demo, c: *ui.Context) void {
        const root = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0x0f172a), .gradient = &sky, .padding = .all(28), .gap = 10 }, "page");
        const page = c.interact(root, .{});
        page_stripes(c);
        s.panes(c);
        if (page.clicked and c.hot == page.id) if (page.rect) |r| {
            s.wave_at = c.time;
            s.wave_center = .{ c.input.mouse.x - r.x, c.input.mouse.y - r.y };
        };
        s.wave(c);
        c.end();
    }

    fn page_stripes(c: *ui.Context) void {
        for (0..13) |i| {
            c.keyed(i);
            ui.row(c, .{ .width = .fill, .height = .{ .px = 26 }, .radius = 13, .background = .hex(stripes[i % stripes.len]), .padding = .{ .left = 14 }, .align_items = .center });
            ui.text(c, "Liquid glass in myzig — bends, swells and ripples, drawn by every renderer", .{ .size = 14, .weight = .bold, .color = .hex(0xffffff) });
            ui.end(c);
        }
    }

    fn panes(s: *Demo, c: *ui.Context) void {
        // A card.
        _ = glass.pane(c, .{ .absolute = true, .offset = .{ .x = 40, .y = 40 }, .width = .{ .px = 380 }, .height = .{ .px = 210 }, .radius = 28, .padding = .all(24), .gap = 8, .justify = .end }, .{ .bulge = 22, .blur = 10 }, "card");
        ui.text(c, "Card", .{ .size = 28, .weight = .bold, .color = .hex(0xffffff) });
        ui.text(c, "Frosted, and the page bends at its rim. Click the page for a wave.", .{ .size = 14, .color = .hex(0xe5e7eb), .wrap = true });
        c.end();
        // Buttons.
        place(c, 470, 52, "buttons");
        ui.row(c, .{ .gap = 16, .align_items = .center });
        if (glass.button(c, "Button", .{})) s.clicks += 1;
        if (glass.button(c, "Primary", .{ .tint = .{ 0.25, 0.45, 1, 0.45 } })) s.clicks += 1;
        ui.end(c);
        c.end();
        // Badges.
        place(c, 470, 136, "badges");
        ui.row(c, .{ .gap = 12 });
        var buf: [16]u8 = undefined;
        const count = std.fmt.bufPrint(&buf, "{d}", .{s.clicks}) catch "";
        for ([_][]const u8{ "New", "Beta", count }, 0..) |b, i| {
            c.keyed(i);
            _ = glass.pane(c, .{ .padding = .xy(16, 7), .radius = 16 }, .{ .bulge = 8, .blur = 4 }, null);
            ui.text(c, b, .{ .size = 13, .weight = .bold, .color = .hex(0xffffff) });
            c.end();
        }
        ui.end(c);
        c.end();
        // A clear lens, and a smoked card.
        _ = glass.pane(c, .{ .absolute = true, .offset = .{ .x = 470, .y = 200 }, .width = .{ .px = 150 }, .height = .{ .px = 150 }, .radius = 75 }, .{ .tint = glass.clear, .bulge = 38, .blur = 0 }, "lens");
        c.end();
        _ = glass.pane(c, .{ .absolute = true, .offset = .{ .x = 650, .y = 200 }, .width = .{ .px = 200 }, .height = .{ .px = 150 }, .radius = 34, .align_items = .center, .justify = .center, .gap = 4 }, .{ .tint = glass.smoke, .bulge = 20, .blur = 14 }, "stat");
        ui.textf(c, .{ .size = 32, .weight = .bold, .color = .hex(0xffffff) }, "{d:.0}%", .{s.volume * 100});
        ui.text(c, if (s.on) "Sound on" else "Sound off", .{ .size = 13, .color = .hex(0xd1d5db) });
        c.end();
        // Controls.
        place(c, 40, 290, "controls");
        ui.column(c, .{ .gap = 26 });
        s.choice = glass.segmented(c, &.{ "Day", "Week", "Month" }, s.choice, "range");
        ui.row(c, .{ .gap = 24, .align_items = .center });
        glass.slider(c, &s.volume, 260, "volume");
        glass.toggle(c, &s.on, "sound");
        ui.end(c);
        ui.end(c);
        c.end();
    }

    fn place(c: *ui.Context, x: f32, y: f32, key: []const u8) void {
        _ = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = y } }, key);
    }

    /// The ring wave over the whole window, while one runs.
    fn wave(s: *Demo, c: *ui.Context) void {
        const at = s.wave_at orelse return;
        const k: f32 = @floatCast((c.time - at) / wave_time);
        if (k >= 1) {
            s.wave_at = null;
            return;
        }
        c.animationFrame();
        const p = wave_ease.at(@max(k, 0));
        const reach = @sqrt(c.size.w * c.size.w + c.size.h * c.size.h);
        const fx = ui.shaderEffect(c, &wave_shader, .{
            .center = [2]f32{ s.wave_center[0] + 28, s.wave_center[1] + 28 },
            .radius = p * reach,
            .fade = std.math.pow(f32, 1 - k, 1.2),
        }, null, .{});
        _ = c.open(.{ .absolute = true, .offset = .{ .x = -28, .y = -28 }, .width = .{ .px = c.size.w }, .height = .{ .px = c.size.h }, .effect = fx }, "wave");
        c.end();
    }
};

pub fn main(init: std.process.Init) !void {
    const app = try myzig.App.create(init, .{ .name = "Liquid" });
    defer app.destroy();
    var state: Demo = .{};
    _ = try app.newWindow(.{
        .title = "Liquid",
        .width = 900,
        .height = 560,
        .content = .{ .view = .init(&state, Demo.view) },
    });
    try app.run();
}

test {
    _ = @import("tests.zig");
}
