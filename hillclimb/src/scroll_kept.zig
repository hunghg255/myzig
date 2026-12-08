//! scenes.zig's scroll with its rows in a retained island
//! (`ui.retained`), as mygo's twin keeps them: the rows are made once and
//! the page moves the island's box. The pixels are scroll's, frame for
//! frame (`--hash`).
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;

pub const row_h = 28;
pub const rows = 1000;

pub const Kept = struct {
    isl: ui.Island,

    pub fn init(gpa: std.mem.Allocator) !*Kept {
        const k = try gpa.create(Kept);
        k.* = .{ .isl = .init(gpa) };
        return k;
    }

    pub fn deinit(k: *Kept, gpa: std.mem.Allocator) void {
        k.isl.deinit();
        gpa.destroy(k);
    }
};

/// The page at `time` seconds.
pub fn offset(time: f32) f32 {
    return @mod(time * 600, row_h * rows - 640);
}

pub fn view(k: *Kept, time: f32, c: *ui.Context) void {
    ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
    defer ui.end(c);
    ui.retained(c, &k.isl, .{ .width = .fill, .offset = .{ .y = -offset(time) }, .direction = .column }, k, island);
}

fn island(_: *Kept, c: *ui.Context, _: *ui.Island) void {
    for (0..rows) |i| row(c, i);
}

/// One row, as scroll builds it.
pub fn row(c: *ui.Context, i: usize) void {
    ui.row(c, .{ .width = .fill, .height = .{ .px = row_h }, .padding = .xy(12, 0), .gap = 8, .align_items = .center });
    defer ui.end(c);
    ui.textf(c, .{ .size = 13 }, "Row {d} — a line of a long list", .{i});
    ui.spacer(c);
    ui.textf(c, .{ .size = 12 }, "{d}", .{i * 7 % 100});
}
