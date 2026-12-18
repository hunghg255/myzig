//! The demos of the kit's badge, card, date reel, carousel and sweep:
//! what `demos.zig` hands on.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");
const theme = @import("theme.zig");
const Look = theme.Look;

const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
const days = blk: {
    @setEvalBranchQuota(100_000);
    var d: [31][]const u8 = undefined;
    for (&d, 1..) |*x, i| x.* = std.fmt.comptimePrint("{d}", .{i});
    break :blk d;
};
/// As the kit's: a hundred years back and twenty on.
const years = blk: {
    @setEvalBranchQuota(100_000);
    var d: [121][]const u8 = undefined;
    for (&d, 0..) |*x, i| x.* = std.fmt.comptimePrint("{d}", .{1926 + i});
    break :blk d;
};
const hours = [_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12" };
const minutes = blk: {
    @setEvalBranchQuota(100_000);
    var d: [12][]const u8 = undefined;
    for (&d, 0..) |*x, i| x.* = std.fmt.comptimePrint("{d:0>2}", .{i * 5});
    break :blk d;
};
const halves = [_][]const u8{ "AM", "PM" };

/// The pills behind the card demo's glass: their colours, as the kit's.
const blobs = [_]u24{ 0x34c759, 0xff3b5c, 0xffd60a, 0xff2d55, 0x0a84ff, 0xbf5af2, 0xff9f0a, 0x5ac8fa };

pub const Show = struct {
    month: usize = 11,
    day: usize = 17,
    year: usize = 100,
    reel: liquid.ReelState = .{},
    hour: usize = 8,
    minute: usize = 0,
    half: usize = 0,
    slide: usize = 2,
    /// The sweep demo's button was pressed here: the app turns the page.
    turn: ?ui.Point = null,

    pub fn draw(s: *Show, c: *ui.Context, slug: []const u8, look: Look) bool {
        const k = theme.of(look);
        const dark = look == .dark;
        const tokens: liquid.Tokens = if (dark) .dark else .light;
        if (eq(slug, "badge")) {
            // The kit's: a plain card (no glass), its badge on the corner.
            _ = c.open(.{}, "badge-demo");
            const card = c.open(.{ .width = .{ .px = 320 }, .padding = .all(24), .gap = 8, .radius = 28, .border = if (dark) .{ .r = 1, .g = 1, .b = 1, .a = 0.2 } else .{ .r = 0.04, .g = 0.04, .b = 0.04, .a = 0.15 } }, "card");
            // Hover the card: the badge's word runs faster.
            const hot = if (c.rects.get(c.node(card).id)) |r| r.contains(c.input.mouse) else false;
            if (hot) c.wants_moves = true;
            ui.text(c, "Aralık", .{ .size = 24, .color = k.foreground });
            ui.text(c, "Sliders, switches and checkboxes, now in liquid glass.", .{ .size = 14, .color = if (dark) .hex(0xa3a3a3) else .hex(0x525252), .wrap = true, .leading = 1.15 });
            c.end();
            _ = c.open(.{ .absolute = true, .offset = .{ .x = 266, .y = -10 } }, "where");
            liquid.badge(c, "New", .{ .paint = .hex(0xf54900), .fast = hot });
            c.end();
            c.end();
        } else if (eq(slug, "card")) {
            _ = c.open(.{ .width = .fill, .height = .fill, .align_items = .center, .justify = .center, .clip = true }, "card-demo");
            // Two rows of bright pills behind the glass.
            for (0..2) |row| for (0..10) |i| {
                c.keyed(row * 10 + i);
                const x = @as(f32, @floatFromInt(i)) * 108 - 40 - @as(f32, @floatFromInt(row)) * 54;
                const y: f32 = 158 + @as(f32, @floatFromInt(row)) * 60;
                _ = c.leaf(.{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = 96 }, .height = .{ .px = 48 }, .radius = 24, .background = .hex(blobs[(row * 3 + i) % blobs.len]) }, .none, null);
            };
            // The kit's sizes: 176 square and 256 by 176, 20 apart.
            _ = c.open(.{ .direction = .row, .gap = 20 }, "cards");
            var m: liquid.Material = .frost;
            m.tint = if (dark) .{ .r = 0.1, .g = 0.1, .b = 0.12, .a = 0.55 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.6 };
            m.blur = 14;
            _ = liquid.card(c, .{ .width = .{ .px = 176 }, .height = .{ .px = 176 } }, .{ .material = m, .radius = 22, .padding = 16, .gap = 2 });
            ui.text(c, "Istanbul", .{ .size = 13, .weight = .bold, .color = k.foreground });
            ui.text(c, "16°", .{ .size = 44, .weight = .regular, .color = k.foreground });
            _ = c.leaf(.{ .grow = 1 }, .none, "gap");
            ui.text(c, "Cloudy", .{ .size = 12, .weight = .bold, .color = k.foreground });
            ui.text(c, "H:19° L:15°", .{ .size = 12, .weight = .bold, .color = k.foreground.alpha(0.6) });
            c.end();
            _ = liquid.card(c, .{ .width = .{ .px = 256 }, .height = .{ .px = 176 } }, .{ .material = m, .radius = 22, .padding = 20, .gap = 8 });
            _ = c.open(.{ .direction = .row, .width = .fill }, "head");
            ui.text(c, "Thursday", .{ .size = 14, .weight = .bold, .color = k.foreground });
            _ = c.leaf(.{ .grow = 1 }, .none, "gap");
            ui.text(c, "17", .{ .size = 34, .weight = .bold, .color = k.foreground });
            c.end();
            _ = c.leaf(.{ .grow = 1 }, .none, "push");
            event(c, k, "Design review", "10:00 · Studio", .hex(0x0a84ff));
            event(c, k, "Team standup", "14:30 · Room 4", .hex(0xff6b3d));
            c.end();
            c.end();
            c.end();
        } else if (eq(slug, "date-reel")) {
            // The kit's: the reels, and under them three quick picks of
            // glass, two tinted and one clear.
            _ = c.open(.{ .gap = 20, .align_items = .center }, "reel-demo");
            _ = liquid.reel(c, &s.reel, &.{
                .{ .values = &months, .index = &s.month },
                .{ .values = &days, .index = &s.day },
                .{ .values = &years, .index = &s.year, .cyclic = false },
                .{ .values = &hours, .index = &s.hour },
                .{ .values = &minutes, .index = &s.minute },
                .{ .values = &halves, .index = &s.half, .cyclic = false },
            }, .{ .tokens = tokens, .dark = dark });
            _ = c.open(.{ .direction = .row, .gap = 8 }, "quick");
            if (chip(c, "In an hour", .hex(0xf97316), dark)) {
                s.hour = 9;
            }
            if (chip(c, "Tomorrow, 9:00", null, dark)) {
                s.day = 18;
                s.hour = 8;
                s.minute = 0;
                s.half = 0;
            }
            if (chip(c, "Monday, 9:00", .hex(0x9333ea), dark)) {
                s.day = 21;
                s.hour = 8;
                s.minute = 0;
                s.half = 0;
            }
            c.end();
            c.end();
        } else if (eq(slug, "carousel")) {
            carousel(s, c, k, dark);
        } else if (eq(slug, "sweep")) {
            // The kit's: paying is the one step that changes the screen.
            _ = c.open(.{ .gap = 14, .align_items = .center }, "sweep-demo");
            ui.text(c, "$48.00", .{ .size = 36, .weight = .bold, .color = k.foreground });
            _ = c.open(.{ .direction = .row, .gap = 8, .align_items = .center }, "pay");
            var solid = liquid.Material.tinted(if (dark) .white else .hex(0x0b0b0c));
            solid.tint.a = 1;
            solid.blur = 0;
            const ink: ui.Color = if (dark) .hex(0x0b0b0c) else .white;
            const b = liquid.button(c, "Pay now", .{ .material = solid, .color = ink, .size = 15, .padding = .xy(22, 12) });
            const up = liquid.button(c, "", .{ .material = solid, .color = ink, .size = 16, .padding = .all(12), .icon = ui.lucide.svg("arrow-up"), .key = "up" });
            c.end();
            ui.text(c, "Two tickets, Friday at 20:00", .{ .size = 13, .color = k.muted_fg });
            c.end();
            if (b.clicked or up.clicked) s.turn = c.input.mouse;
        } else return false;
        return true;
    }
};

fn event(c: *ui.Context, k: *const theme.Colors, title: []const u8, when: []const u8, color: ui.Color) void {
    c.keyed(title);
    _ = c.open(.{ .direction = .row, .gap = 10 }, null);
    _ = c.leaf(.{ .width = .{ .px = 4 }, .height = .{ .px = 30 }, .radius = 2, .background = color }, .none, "bar");
    _ = c.open(.{ .gap = 1 }, "words");
    ui.text(c, title, .{ .size = 13, .weight = .bold, .color = k.foreground });
    ui.text(c, when, .{ .size = 11, .weight = .medium, .color = k.foreground.alpha(0.6) });
    c.end();
    c.end();
}

/// The kit's GlassButton at size sm (32 high, 13 px): tinted glass, or
/// clear.
fn chip(c: *ui.Context, label: []const u8, tint: ?ui.Color, dark: bool) bool {
    var m = if (tint) |t| liquid.Material.tinted(t) else liquid.pill(dark);
    if (tint != null) m.tint.a = 0.9;
    const ink: ui.Color = if (tint != null or dark) .white else .hex(0x171717);
    return liquid.button(c, label, .{ .material = m, .color = ink, .size = 13, .padding = .xy(16, 8) }).clicked;
}

/// Five slides: the current one in the middle, its neighbours smaller and
/// dimmer at the sides, gliding on a spring as the arrows step.
fn carousel(s: *Show, c: *ui.Context, k: *const theme.Colors, dark: bool) void {
    const colors = [_]u24{ 0x0a84ff, 0xff9f0a, 0x34c759, 0xbf5af2, 0xff375f };
    const titles = [_][]const u8{ "Lisbon", "Kyoto", "Oaxaca", "Tromsø", "Petra" };
    const root = c.open(.{ .width = .fill, .height = .fill, .align_items = .center, .justify = .center }, "carousel-demo");
    const id = c.node(root).id;
    const at = ui.motion.animateTo(c, id, "liquid.at", @floatFromInt(s.slide), liquid.spring(12, 0.85));
    const w: f32 = 220;
    const h: f32 = 260;
    const r = c.rects.get(id) orelse ui.Rect{ .w = 654, .h = 420 };
    // The far ones first: the middle one lies over its neighbours.
    var order: [titles.len]usize = .{ 0, 1, 2, 3, 4 };
    std.mem.sort(usize, &order, at, struct {
        fn far(a: f32, x: usize, y: usize) bool {
            return @abs(@as(f32, @floatFromInt(x)) - a) > @abs(@as(f32, @floatFromInt(y)) - a);
        }
    }.far);
    for (order) |i| {
        const title = titles[i];
        c.keyed(i);
        const d = @as(f32, @floatFromInt(i)) - at;
        const sc = 1 - 0.18 * @min(@abs(d), 1.5);
        const x = r.w / 2 - w / 2 + d * 170;
        _ = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = r.h / 2 - h / 2 }, .width = .{ .px = w }, .height = .{ .px = h }, .radius = 28, .background = .hex(colors[i]), .transform = .scaling(sc, sc), .opacity = 1 - 0.45 * @min(@abs(d), 1.2), .padding = .all(18), .justify = .end, .shadow = .{ .color = .{ .a = 0.18 }, .blur = 20, .y = 8 } }, null);
        ui.text(c, title, .{ .size = 22, .weight = .bold, .color = .white });
        c.end();
    }
    _ = c.open(.{ .absolute = true, .offset = .{ .x = r.w / 2 - 50, .y = r.h - 56 }, .direction = .row, .gap = 20 }, "arrows");
    if (arrow(c, ui.lucide.svg("arrow-left"), "prev", dark, k) and s.slide > 0) s.slide -= 1;
    if (arrow(c, ui.lucide.svg("arrow-right"), "next", dark, k) and s.slide + 1 < titles.len) s.slide += 1;
    c.end();
    c.end();
}

fn arrow(c: *ui.Context, svg: []const u8, key: []const u8, dark: bool, k: *const theme.Colors) bool {
    const b = c.open(.{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .radius = 20, .align_items = .center, .justify = .center, .control = true }, key);
    liquid.apply(c, b, liquid.pill(dark), .{});
    const it = c.interact(b, .{ .focusable = true, .keys = true });
    if (it.hovered) c.cursor = .hand;
    if (it.clicked) c.changed = true;
    _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = k.foreground });
    c.end();
    return it.clicked;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
