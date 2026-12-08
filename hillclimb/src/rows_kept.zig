//! rows.zig's table with its rows in a retained island (`ui.retained`):
//! the rows are made once, a signal a row holds whether the pointer is
//! over it (as mygo 1.0's selector does), and the page moves the island's
//! box. The filter, the sort and the search are a keyed list
//! (`Island.each`) over signals: rows stay, move, come and go by their
//! ids. The pixels are rows.zig's, frame for frame (`--hash`).
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const Signal = ui.reactive.Signal;
const rows = @import("rows.zig");

pub const Action = enum { hover, filter, sort, search, page };

pub const Kept = struct {
    isl: ui.Island,
    t: *const rows.Table,
    hovered: [rows.count]Signal(bool) = @splat(.init(false)),
    /// The row the pointer is over.
    over: usize = 4,
    only_active: Signal(bool) = .init(false),
    sorted: Signal(bool) = .init(false),
    /// Of `rows.queries`.
    query: Signal(usize) = .init(0),
    /// The list's rows, by `items`; they live until the next list.
    buf: [rows.count]u32 = undefined,

    pub fn init(gpa: std.mem.Allocator, t: *const rows.Table) !*Kept {
        const k = try gpa.create(Kept);
        k.* = .{ .isl = .init(gpa), .t = t };
        k.hovered[k.over] = .init(true);
        return k;
    }

    pub fn deinit(k: *Kept, gpa: std.mem.Allocator) void {
        k.isl.deinit();
        gpa.destroy(k);
    }
};

pub fn view(k: *Kept, action: Action, frame: usize, c: *ui.Context) void {
    const flip = frame % 2 == 1;
    const over: usize = if (action == .hover and flip) 5 else 4;
    if (over != k.over) {
        // Two bindings run: the row left, the row entered.
        k.hovered[k.over].set(false);
        k.hovered[over].set(true);
        k.over = over;
    }
    const only_active = action == .filter and flip;
    const sorted = action == .sort and flip;
    const query = if (action == .search) frame % rows.queries.len else 0;
    // Set alike, a signal changes nothing.
    k.only_active.set(only_active);
    k.sorted.set(sorted);
    k.query.set(query);
    const offset: f32 = if (action == .page) @floatFromInt((frame % 100) * 600) else 0;

    ui.column(c, .{ .width = .fill, .height = .fill });
    defer ui.end(c);
    {
        ui.row(c, .{ .width = .fill, .height = .{ .px = 40 }, .padding = .xy(12, 0), .gap = 8, .align_items = .center, .background = .hex(0xf4f4f6) });
        defer ui.end(c);
        ui.column(c, .{ .width = .{ .px = 220 }, .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, if (query > 0) rows.queries[query] else "Search", .{ .size = 13 });
        ui.end(c);
        ui.column(c, .{ .padding = .xy(8, 4), .radius = 6, .background = if (only_active) ui.Color.hex(0x0a84ff) else ui.Color.white });
        ui.text(c, "Active only", .{ .size = 13 });
        ui.end(c);
        ui.column(c, .{ .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, if (sorted) "Amount ↓" else "ID ↑", .{ .size = 13 });
        ui.end(c);
    }
    ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
    defer ui.end(c);
    const style: ui.Style = .{ .width = .fill, .offset = .{ .y = -offset } };
    switch (action) {
        .hover, .page => ui.retained(c, &k.isl, style, k, island),
        .filter, .sort, .search => ui.retained(c, &k.isl, style, k, list),
    }
}

/// Every row, made once.
fn island(k: *Kept, c: *ui.Context, isl: *ui.Island) void {
    for (0..rows.count) |i| row(k, c, isl, @intCast(i));
}

/// The rows the filter, the sort and the search let through.
fn list(k: *Kept, c: *ui.Context, isl: *ui.Island) void {
    _ = isl.each(c, u32, .{ .width = .fill }, k, items, key, row);
}

fn items(k: *Kept) []const u32 {
    const only = k.only_active.get();
    const by = k.sorted.get();
    const q = rows.queries[k.query.get()];
    var n: usize = 0;
    for (0..rows.count) |j| {
        const i = if (by) k.t.by_amount[j] else j;
        const r = &k.t.rows[i];
        if (only and r.status != 0) continue;
        if (!rows.contains(r.name, q)) continue;
        k.buf[n] = @intCast(i);
        n += 1;
    }
    return k.buf[0..n];
}

fn key(_: *Kept, i: u32) u64 {
    return i;
}

fn row(k: *Kept, c: *ui.Context, isl: *ui.Island, i: u32) void {
    const r = &k.t.rows[i];
    const row_box = c.open(.{ .width = .fill, .height = .{ .px = rows.row_h }, .padding = .xy(12, 0), .gap = 10, .align_items = .center, .direction = .row, .background = .white }, null);
    isl.bind(row_box, .paint, &k.hovered[i], struct {
        fn f(h: *Signal(bool), n: *ui.Node) void {
            n.style.background = if (h.get()) ui.Color.hex(0xe8f0fe) else ui.Color.white;
        }
    }.f);
    _ = c.leaf(.{ .width = .{ .px = 14 }, .height = .{ .px = 14 }, .radius = 3, .background = .hex(0xd0d0d6) }, .none, null);
    ui.textf(c, .{ .size = 12 }, "#{d}", .{r.id});
    ui.text(c, r.name, .{ .size = 13 });
    ui.text(c, r.email, .{ .size = 12 });
    ui.column(c, .{ .padding = .xy(6, 1), .radius = 8, .background = .hex(0xe0e0e5) });
    ui.text(c, rows.statuses[r.status], .{ .size = 11 });
    ui.end(c);
    ui.textf(c, .{ .size = 13 }, "${d}.{d:0>2}", .{ r.amount / 100, r.amount % 100 });
    ui.text(c, r.date, .{ .size = 12 });
    ui.column(c, .{ .padding = .xy(8, 2), .radius = 4, .background = .hex(0xf0f0f2) });
    ui.text(c, "Open", .{ .size = 12 });
    ui.end(c);
    c.end();
}
