//! The benchmark scenes, myzig's side; mygo/zz_myzig_hillclimb_test.go
//! builds the same ones with mygo. Each frame changes what it shows, as an
//! animation would, so every frame does all its work; but `caret` and
//! `spinner` (myzig's only), which change a few pixels of a full page, as
//! a caret blinking and a spinner turning do: what drawing only what
//! changed saves (`ui.damage`).
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const rows_table = @import("rows.zig");
const rows_kept = @import("rows_kept.zig");
const scroll_kept = @import("scroll_kept.zig");
const liquid_scene = @import("liquid_scene.zig");
const turn_scene = @import("turn_scene.zig");
const wave_scene = @import("wave_scene.zig");

pub const Scene = enum {
    boxes,
    text,
    scroll,
    list,
    dashboard,
    layout,
    caret,
    spinner,
    // mygo 1.0's benchmark: 3,000 rows built whole, and one interaction
    // again each frame (rows.zig).
    rows_hover,
    rows_filter,
    rows_sort,
    rows_search,
    rows_page,
    // The same rows in a retained island (rows_kept.zig): what a frame
    // costs when the view does not run again.
    kept_hover,
    kept_filter,
    kept_sort,
    kept_search,
    kept_page,
    // scroll's rows in a retained island (scroll_kept.zig).
    kept_scroll,
    // rows_*, each row kept by ui.memo while its item is the same.
    memo_hover,
    memo_filter,
    memo_sort,
    memo_search,
    memo_page,
    // 20 frosted panes over stripes that move every frame.
    glass,
    // 20 panes of the liquid plugin's glass at rest, one button swelling.
    liquid,
    // The liquid plugin's page turn, over and over.
    turn,
    // The liquid plugin's wave: a turn and a ring, over and over.
    wave,
    // Motion frames (rfc/motion-frames.md): the 3,000 rows standing still
    // (built whole, or in ui.memo) and a box a track turns; the rows and a
    // card a track fades in and out; the 108 cards and a turning box. The
    // view runs every 60th frame (an input), the others only animate.
    rows_spin,
    memo_spin,
    rows_fade,
    cards_spin,

    /// Whether mygo's twin has the scene.
    pub fn inMygo(s: Scene) bool {
        return @backingInt(s) < @backingInt(Scene.caret) or (@backingInt(s) >= @backingInt(Scene.rows_hover) and @backingInt(s) <= @backingInt(Scene.memo_page));
    }

    /// Whether frames between inputs are those only the clock asks for
    /// (`ui.Tester.tick`): motion frames where tracks are all that moves.
    pub fn ticks(s: Scene) bool {
        return @backingInt(s) >= @backingInt(Scene.rows_spin);
    }
};

pub const State = struct {
    scene: Scene,
    frame: usize = 0,
    time: f32 = 0,
    kept: ?*rows_kept.Kept = null,
    scroll_kept: ?*scroll_kept.Kept = null,

    pub fn deinit(s: *State) void {
        if (s.kept) |k| k.deinit(std.heap.page_allocator);
        if (s.scroll_kept) |k| k.deinit(std.heap.page_allocator);
    }

    pub fn view(s: *State, c: *ui.Context) void {
        switch (s.scene) {
            .boxes => boxes(s, c),
            .text => text(s, c),
            .scroll => scroll(s, c),
            .list => list(s, c),
            .dashboard => dashboard(s, c),
            .layout => layoutScene(s, c),
            .caret, .spinner => page(s, c),
            .glass => glass(s, c),
            .liquid => liquid_scene.view(s.time, c),
            .turn => turn_scene.view(s.time, c),
            .wave => wave_scene.view(s.time, c),
            .rows_hover => rowsScene(.hover, s, c),
            .memo_hover => memoScene(.hover, s, c),
            .memo_filter => memoScene(.filter, s, c),
            .memo_sort => memoScene(.sort, s, c),
            .memo_search => memoScene(.search, s, c),
            .memo_page => memoScene(.page, s, c),
            .rows_filter => rowsScene(.filter, s, c),
            .rows_sort => rowsScene(.sort, s, c),
            .rows_search => rowsScene(.search, s, c),
            .rows_page => rowsScene(.page, s, c),
            .kept_hover => keptScene(.hover, s, c),
            .kept_filter => keptScene(.filter, s, c),
            .kept_sort => keptScene(.sort, s, c),
            .kept_search => keptScene(.search, s, c),
            .kept_page => keptScene(.page, s, c),
            .rows_spin, .memo_spin => {
                rows_table.view(tableOf(), .hover, 0, c, s.scene == .memo_spin);
                ui.motion.spin(c, turning(c, 8), 1.0);
            },
            .rows_fade => {
                rows_table.view(tableOf(), .hover, 0, c, false);
                const card = c.leaf(.{ .absolute = true, .offset = .{ .x = 520, .y = 40 }, .width = .{ .px = 200 }, .height = .{ .px = 120 }, .radius = 12, .background = .hex(0x0a84ff) }, .none, null);
                ui.motion.track(c, card, .opacity, if (s.frame / 60 % 2 == 0) 1 else 0.15, .smooth);
                ui.motion.track(c, card, .y, if (s.frame / 60 % 2 == 0) 0 else 24, .smooth);
            },
            .cards_spin => page(s, c),
            .kept_scroll => {
                if (s.scroll_kept == null) s.scroll_kept = scroll_kept.Kept.init(std.heap.page_allocator) catch @panic("OOM");
                scroll_kept.view(s.scroll_kept.?, s.time, c);
            },
        }
    }
};

/// The rows' data, made once for the process (a benchmark's).
var table: ?*rows_table.Table = null;

fn tableOf() *rows_table.Table {
    return table orelse blk: {
        table = rows_table.Table.init(std.heap.page_allocator) catch @panic("OOM");
        break :blk table.?;
    };
}

fn rowsScene(action: rows_table.Action, s: *State, c: *ui.Context) void {
    rows_table.view(tableOf(), action, s.frame, c, false);
}

fn memoScene(action: rows_table.Action, s: *State, c: *ui.Context) void {
    rows_table.view(tableOf(), action, s.frame, c, true);
}

fn keptScene(action: rows_kept.Action, s: *State, c: *ui.Context) void {
    const k = s.kept orelse blk: {
        s.kept = rows_kept.Kept.init(std.heap.page_allocator, tableOf()) catch @panic("OOM");
        break :blk s.kept.?;
    };
    rows_kept.view(k, action, s.frame, c);
}

fn boxes(s: *State, c: *ui.Context) void {
    const t = s.time;
    ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(10), .gap = 4 });
    defer ui.end(c);
    for (0..20) |r| {
        ui.row(c, .{ .gap = 4 });
        defer ui.end(c);
        for (0..30) |col| {
            const i: f32 = @floatFromInt(r * 30 + col);
            _ = c.leaf(.{
                .width = .{ .px = 24 },
                .height = .{ .px = 24 },
                .radius = 6,
                .background = hsl(@mod(t * 60 + i * 3, 360)),
                .shadow = .{ .color = .{ .a = 0.2 }, .blur = 4, .y = 2 },
                .offset = .{ .y = 6 * @sin(t * 3 + i * 0.1) },
            }, .none, null);
        }
    }
}

fn text(s: *State, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(10), .gap = 6 });
    defer ui.end(c);
    for (0..15) |r| {
        ui.row(c, .{ .gap = 4 });
        defer ui.end(c);
        for (0..20) |col| {
            const i = r * 20 + col;
            ui.column(c, .{ .width = .{ .px = 40 } });
            defer ui.end(c);
            ui.textf(c, .{ .size = 13 }, "{d}", .{(s.frame * 7 + i * 13) % 10000});
        }
    }
}

fn scroll(s: *State, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
    defer ui.end(c);
    ui.column(c, .{ .width = .fill, .offset = .{ .y = -scroll_kept.offset(s.time) } });
    defer ui.end(c);
    for (0..scroll_kept.rows) |i| scroll_kept.row(c, i);
}

/// A virtual list of 100 000 rows, scrolled to another row each frame.
fn list(s: *State, c: *ui.Context) void {
    const rows = 100_000;
    const row = (s.frame * 3) % (rows - 40);
    var it = ui.list(c, .{ .count = rows, .row_height = 28, .scroll_to = @as(f32, @floatFromInt(row)) * 28 });
    while (it.next()) |i| {
        ui.row(c, .{ .width = .fill, .height = .{ .px = 28 }, .padding = .xy(12, 0), .gap = 8, .align_items = .center });
        defer ui.end(c);
        ui.textf(c, .{ .size = 13 }, "Row {d} — a line of a long list", .{i});
        ui.spacer(c);
        ui.textf(c, .{ .size = 12 }, "{d}", .{i * 7 % 100});
    }
    it.end();
}

fn dashboard(s: *State, c: *ui.Context) void {
    const t = s.time;
    ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
    defer ui.end(c);
    for (0..3) |r| {
        ui.row(c, .{ .gap = 12 });
        defer ui.end(c);
        for (0..4) |col| {
            const i = r * 4 + col;
            const v = 0.5 + 0.5 * @sin(t * 2 + @as(f32, @floatFromInt(i)));
            ui.column(c, .{
                .width = .{ .px = 200 },
                .padding = .all(14),
                .gap = 8,
                .radius = 12,
                .background = .white,
                .shadow = .{ .color = .{ .a = 0.12 }, .blur = 16, .y = 4 },
            });
            defer ui.end(c);
            ui.textf(c, .{ .size = 13 }, "Metric {d}", .{i});
            ui.textf(c, .{ .size = 28, .weight = .bold }, "{d}", .{@as(u32, @intFromFloat(v * 1000))});
            ui.row(c, .{ .width = .{ .px = 172 }, .height = .{ .px = 6 }, .radius = 3, .background = .hex(0xe0e0e5) });
            _ = c.leaf(.{ .width = .{ .px = 172 * v }, .height = .{ .px = 6 }, .radius = 3, .background = .hex(0x0a84ff) }, .none, null);
            ui.end(c);
            ui.textf(c, .{ .size = 11 }, "updated {d}s ago", .{s.frame % 60});
        }
    }
}

/// Two columns of cards of wrapping text, tags and a counter: a document
/// mostly as it was, one card's counter changing each frame, as most
/// frames of an app are (laid out again only where it changed).
fn layoutScene(s: *State, c: *ui.Context) void {
    ui.row(c, .{ .width = .fill, .height = .fill, .padding = .all(12), .gap = 12 });
    defer ui.end(c);
    for (0..2) |col| {
        ui.column(c, .{ .width = .fill, .gap = 8, .align_items = .stretch });
        defer ui.end(c);
        for (0..10) |r| {
            const i = col * 10 + r;
            ui.column(c, .{ .padding = .all(10), .gap = 6, .radius = 8, .background = .white, .align_items = .stretch });
            defer ui.end(c);
            {
                ui.row(c, .{ .gap = 8, .align_items = .center });
                defer ui.end(c);
                ui.textf(c, .{ .size = 14, .weight = .semibold }, "Card {d}", .{i});
                ui.spacer(c);
                if (s.frame % 20 == i) ui.textf(c, .{ .size = 12 }, "{d}", .{s.frame}) else ui.text(c, "–", .{ .size = 12 });
            }
            ui.text(c, "A paragraph of words that wraps across the width its card is given, as prose does in a column of cards.", .{ .size = 13, .wrap = true });
            ui.row(c, .{ .gap = 6 });
            defer ui.end(c);
            for ([_][]const u8{ "layout", "text", "cache" }) |tag| {
                ui.column(c, .{ .padding = .xy(6, 2), .radius = 4, .background = .hex(0xe0e0e5) });
                defer ui.end(c);
                ui.text(c, tag, .{ .size = 11 });
            }
        }
    }
}

/// A page of 108 cards that stays as it is, but for a caret blinking (on
/// every other frame) or a spinner turning.
fn page(s: *State, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 8 });
    defer ui.end(c);
    for (0..18) |r| {
        ui.row(c, .{ .gap = 10 });
        defer ui.end(c);
        for (0..6) |col| {
            ui.column(c, .{ .padding = .all(8), .radius = 8, .background = .white, .shadow = .{ .color = .{ .a = 0.1 }, .blur = 8, .y = 2 } });
            defer ui.end(c);
            ui.textf(c, .{ .size = 13 }, "Card {d}, a line", .{r * 6 + col});
        }
    }
    if (s.scene == .caret) {
        if (s.frame % 2 == 0) _ = c.leaf(.{ .absolute = true, .offset = .{ .x = 300, .y = 200 }, .width = .{ .px = 2 }, .height = .{ .px = 18 }, .background = .hex(0x0a84ff) }, .none, null);
    } else if (s.scene == .cards_spin) {
        ui.motion.spin(c, turning(c, 20), 1.0);
    } else _ = c.leaf(.{ .absolute = true, .offset = .{ .x = 600, .y = 20 }, .width = .{ .px = 24 }, .height = .{ .px = 24 }, .radius = 4, .background = .hex(0x0a84ff), .transform = .rotation(@floatFromInt(s.frame * 6 % 360)) }, .none, null);
}

/// A small box at the top, for a track to turn.
fn turning(c: *ui.Context, y: f32) u32 {
    return c.leaf(.{ .absolute = true, .offset = .{ .x = 600, .y = y }, .width = .{ .px = 24 }, .height = .{ .px = 24 }, .radius = 4, .background = .hex(0x0a84ff) }, .none, null);
}

const frost: ui.Effect = .{ .blur = 12 };

/// 20 frosted panes (backdrop effects, `ui.Effect`) drifting over stripes
/// that move every frame: what many glass surfaces cost, each reading and
/// blurring what is under it.
fn glass(s: *State, c: *ui.Context) void {
    const t = s.time;
    ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
    ui.column(c, .{ .width = .fill, .padding = .all(10), .gap = 6, .offset = .{ .y = -@mod(t * 40, 40) } });
    for (0..34) |i| {
        const fi: f32 = @floatFromInt(i);
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = 14 }, .radius = 4, .background = hsl(@mod(t * 60 + fi * 25, 360)) }, .none, null);
    }
    ui.end(c);
    ui.end(c);
    for (0..20) |k| {
        const fk: f32 = @floatFromInt(k);
        const x = 20 + @as(f32, @floatFromInt(k % 5)) * 176 + 8 * @sin(t + fk);
        const y = 20 + @as(f32, @floatFromInt(k / 5)) * 150 + 8 * @cos(t * 1.3 + fk);
        _ = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = 150 }, .height = .{ .px = 110 }, .radius = 20, .effect = &frost }, null);
        c.end();
    }
}

fn hsl(h: f32) ui.Color {
    const sat: f32 = 0.7;
    const l: f32 = 0.55;
    const k = struct {
        fn f(n: f32, hh: f32, ss: f32, ll: f32) f32 {
            const kk = @mod(n + hh / 30, 12);
            const a = ss * @min(ll, 1 - ll);
            return ll - a * @max(-1, @min(@min(kk - 3, 9 - kk), 1));
        }
    }.f;
    return .{ .r = k(0, h, sat, l), .g = k(8, h, sat, l), .b = k(4, h, sat, l) };
}
