//! rows.zig's table with its rows in a retained island (`ui.retained`):
//! the rows are made once, a signal a row holds whether the pointer is
//! over it (as mygo 1.0's selector does), and the page moves the island's
//! box. The pixels are rows.zig's, frame for frame (`--hash`).
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const Signal = ui.reactive.Signal;
const rows = @import("rows.zig");

pub const Action = enum { hover, page };

pub const Kept = struct {
    isl: ui.Island,
    t: *const rows.Table,
    hovered: [rows.count]Signal(bool) = @splat(.init(false)),
    /// The row the pointer is over.
    over: usize = 4,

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
    const offset: f32 = if (action == .page) @floatFromInt((frame % 100) * 600) else 0;

    ui.column(c, .{ .width = .fill, .height = .fill });
    defer ui.end(c);
    {
        ui.row(c, .{ .width = .fill, .height = .{ .px = 40 }, .padding = .xy(12, 0), .gap = 8, .align_items = .center, .background = .hex(0xf4f4f6) });
        defer ui.end(c);
        ui.column(c, .{ .width = .{ .px = 220 }, .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, "Search", .{ .size = 13 });
        ui.end(c);
        ui.column(c, .{ .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, "Active only", .{ .size = 13 });
        ui.end(c);
        ui.column(c, .{ .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, "ID ↑", .{ .size = 13 });
        ui.end(c);
    }
    ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
    defer ui.end(c);
    ui.retained(c, &k.isl, .{ .width = .fill, .offset = .{ .y = -offset } }, k, island);
}

fn island(k: *Kept, c: *ui.Context, isl: *ui.Island) void {
    for (0..rows.count) |i| {
        const r = &k.t.rows[i];
        const row = c.open(.{ .width = .fill, .height = .{ .px = rows.row_h }, .padding = .xy(12, 0), .gap = 10, .align_items = .center, .direction = .row, .background = .white }, null);
        isl.bind(row, .paint, &k.hovered[i], struct {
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
}
