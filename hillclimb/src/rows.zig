//! A table of 3,000 rows built whole (none virtualized), 11 elements a
//! row, and the five interactions of mygo 1.0's benchmark on it: the
//! pointer over a row, a filter clicked, a sort clicked, a letter typed
//! into a search, and a page down. Each frame does one of them again, as
//! the frame after that input would: the state changes, the view builds,
//! lays out and paints. mygo/zz_myzig_hillclimb_rows_test.go is its twin,
//! with the same rows, text and changes.
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;

pub const count = 3000;
pub const row_h = 28;

const first = [_][]const u8{ "Ada", "Grace", "Alan", "Barbara", "Edsger", "Frances", "Ken", "Margaret", "Dennis", "Radia", "Linus", "Anita", "Niklaus" };
const last = [_][]const u8{ "Lovelace", "Hopper", "Turing", "Liskov", "Dijkstra", "Allen", "Thompson", "Hamilton", "Ritchie", "Perlman", "Torvalds", "Borg", "Wirth" };
pub const statuses = [_][]const u8{ "Active", "Paused", "Invited" };

pub const Row = struct {
    id: usize,
    name: []const u8,
    email: []const u8,
    status: usize,
    /// In cents.
    amount: usize,
    date: []const u8,
};

pub const Table = struct {
    arena: std.heap.ArenaAllocator,
    rows: [count]Row,
    /// The rows by amount, largest first: the sorted order.
    by_amount: [count]usize,

    pub fn init(gpa: std.mem.Allocator) !*Table {
        const t = try gpa.create(Table);
        t.arena = .init(gpa);
        const a = t.arena.allocator();
        for (&t.rows, 0..) |*r, i| {
            const f = first[(i * 7) % first.len];
            const l = last[(i * 13) % last.len];
            const email = try std.fmt.allocPrint(a, "{s}.{d}@example.com", .{ l, i });
            for (email) |*ch| ch.* = std.ascii.toLower(ch.*);
            r.* = .{
                .id = i,
                .name = try std.fmt.allocPrint(a, "{s} {s}", .{ f, l }),
                .email = email,
                .status = i % 3,
                .amount = (i * 7919) % 100_000,
                .date = try std.fmt.allocPrint(a, "2026-{d:0>2}-{d:0>2}", .{ i % 12 + 1, i % 28 + 1 }),
            };
        }
        for (&t.by_amount, 0..) |*o, i| o.* = i;
        const Ctx = struct {
            rows: *const [count]Row,
            fn lt(ctx: @This(), x: usize, y: usize) bool {
                const ax = ctx.rows[x].amount;
                const ay = ctx.rows[y].amount;
                return ax > ay or (ax == ay and x < y);
            }
        };
        std.mem.sort(usize, &t.by_amount, Ctx{ .rows = &t.rows }, Ctx.lt);
        return t;
    }

    pub fn deinit(t: *Table, gpa: std.mem.Allocator) void {
        t.arena.deinit();
        gpa.destroy(t);
    }
};

pub const Action = enum { hover, filter, sort, search, page };

pub const queries = [_][]const u8{ "", "a", "an", "ann" };

/// Whether `name` holds `q`, in any case.
pub fn contains(name: []const u8, q: []const u8) bool {
    if (q.len == 0) return true;
    if (q.len > name.len) return false;
    for (0..name.len - q.len + 1) |i| {
        if (std.ascii.eqlIgnoreCase(name[i .. i + q.len], q)) return true;
    }
    return false;
}

/// The rows built every frame; with `memo`, each row's boxes kept by
/// `ui.memo` while its item is the same (its look is the frame's).
pub fn view(t: *const Table, action: Action, frame: usize, c: *ui.Context, memo: bool) void {
    const flip = frame % 2 == 1;
    const hovered: usize = if (action == .hover and flip) 5 else 4;
    const only_active = action == .filter and flip;
    const sorted = action == .sort and flip;
    const query = if (action == .search) queries[frame % queries.len] else "";
    const offset: f32 = if (action == .page) @floatFromInt((frame % 100) * 600) else 0;

    ui.column(c, .{ .width = .fill, .height = .fill });
    defer ui.end(c);
    // The toolbar: the search, the filter and the sort.
    {
        ui.row(c, .{ .width = .fill, .height = .{ .px = 40 }, .padding = .xy(12, 0), .gap = 8, .align_items = .center, .background = .hex(0xf4f4f6) });
        defer ui.end(c);
        ui.column(c, .{ .width = .{ .px = 220 }, .padding = .xy(8, 4), .radius = 6, .background = .white });
        ui.text(c, if (query.len > 0) query else "Search", .{ .size = 13 });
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
    ui.column(c, .{ .width = .fill, .offset = .{ .y = -offset } });
    defer ui.end(c);
    for (0..count) |k| {
        const i = if (sorted) t.by_amount[k] else k;
        const r = &t.rows[i];
        if (only_active and r.status != 0) continue;
        if (!contains(r.name, query)) continue;
        // 11 elements: the row, a check box, five texts, a badge and its
        // text, a button and its text.
        const style: ui.Style = .{ .direction = .row, .width = .fill, .height = .{ .px = row_h }, .padding = .xy(12, 0), .gap = 10, .align_items = .center, .background = if (i == hovered) ui.Color.hex(0xe8f0fe) else ui.Color.white };
        const row: Line = .{ .r = r };
        if (memo) {
            c.keyed(@as(u64, i));
            ui.memo(c, style, .{}, row, Line.view);
        } else {
            _ = c.open(style, null);
            defer c.end();
            row.view(c);
        }
    }
}

/// What a row holds.
const Line = struct {
    r: *const Row,

    fn view(x: Line, c: *ui.Context) void {
        const r = x.r;
        _ = c.leaf(.{ .width = .{ .px = 14 }, .height = .{ .px = 14 }, .radius = 3, .background = .hex(0xd0d0d6) }, .none, null);
        ui.textf(c, .{ .size = 12 }, "#{d}", .{r.id});
        ui.text(c, r.name, .{ .size = 13 });
        ui.text(c, r.email, .{ .size = 12 });
        ui.column(c, .{ .padding = .xy(6, 1), .radius = 8, .background = .hex(0xe0e0e5) });
        ui.text(c, statuses[r.status], .{ .size = 11 });
        ui.end(c);
        ui.textf(c, .{ .size = 13 }, "${d}.{d:0>2}", .{ r.amount / 100, r.amount % 100 });
        ui.text(c, r.date, .{ .size = 12 });
        ui.column(c, .{ .padding = .xy(8, 2), .radius = 4, .background = .hex(0xf0f0f2) });
        ui.text(c, "Open", .{ .size = 12 });
        ui.end(c);
    }
};

test "the table: 3,000 rows, a third active, sorted by amount" {
    const t = try Table.init(std.testing.allocator);
    defer t.deinit(std.testing.allocator);
    var active: usize = 0;
    for (t.rows) |r| active += @intFromBool(r.status == 0);
    try std.testing.expectEqual(@as(usize, 1000), active);
    for (1..count) |k| try std.testing.expect(t.rows[t.by_amount[k - 1]].amount >= t.rows[t.by_amount[k]].amount);
    try std.testing.expectEqualStrings("Ada Lovelace", t.rows[0].name);
    try std.testing.expectEqualStrings("lovelace.0@example.com", t.rows[0].email);
}
