//! A table of 2,000 invoices in a retained island (`ui.retained`): the
//! rows are made once and changed by signals. The toolbar above it is an
//! ordinary immediate view that sets those signals.
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const Signal = ui.reactive.Signal;

const count = 2000;
const names = [_][]const u8{ "Ada", "Grace", "Linus", "Margaret", "Alan", "Barbara", "Ken", "Edsger" };

const Invoices = struct {
    isl: ?ui.Island = null,
    search: ui.TextBuffer = .{},
    only_open: bool = false,
    by_amount: bool = false,
    // What the island reads. When one changes, its rows follow.
    query: Signal(u64) = .init(0),
    open_only: Signal(bool) = .init(false),
    sorted: Signal(bool) = .init(false),
    paid: [count]Signal(bool) = @splat(.init(false)),
    shown: [count]u32 = undefined,
    shown_len: usize = count,

    fn name(i: u32) []const u8 {
        return names[i % names.len];
    }

    fn amount(i: u32) u32 {
        return (i * 7919) % 10_000;
    }

    pub fn view(s: *Invoices, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
        defer ui.end(c);
        // The toolbar runs every frame, as any view does.
        ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center });
        if (ui.textField(c, &s.search, .{ .placeholder = "Name starts with", .label = "Search", .width = .{ .px = 180 } }).changed)
            s.query.set(s.search.gen);
        if (ui.toggle(c, "Unpaid only", &s.only_open)) s.open_only.set(s.only_open);
        if (ui.checkbox(c, "Largest first", &s.by_amount)) s.sorted.set(s.by_amount);
        ui.spacer(c);
        ui.textf(c, .{ .color = c.theme.muted }, "{d} invoices", .{s.shown_len});
        ui.end(c);
        // The rows are made once, in the island.
        ui.scroll(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        if (s.isl == null) s.isl = .init(c.gpa);
        ui.retained(c, &s.isl.?, .{ .width = .fill, .direction = .column }, s, island);
    }

    fn island(s: *Invoices, c: *ui.Context, isl: *ui.Island) void {
        _ = isl.each(c, u32, .{ .width = .fill, .direction = .column }, s, items, key, row);
    }

    /// The invoices shown. It reads signals, so the list follows them.
    fn items(s: *Invoices) []const u32 {
        _ = s.query.get();
        const only = s.open_only.get();
        const q = s.search.text();
        var n: usize = 0;
        for (0..count) |k| {
            const i: u32 = @intCast(k);
            if (only and s.paid[i].get()) continue;
            if (q.len > 0 and !std.ascii.startsWithIgnoreCase(name(i), q)) continue;
            s.shown[n] = i;
            n += 1;
        }
        const list = s.shown[0..n];
        if (s.sorted.get()) std.mem.sort(u32, list, {}, struct {
            fn more(_: void, a: u32, b: u32) bool {
                return amount(a) > amount(b) or (amount(a) == amount(b) and a < b);
            }
        }.more);
        s.shown_len = n;
        return list;
    }

    fn key(_: *Invoices, i: u32) u64 {
        return i;
    }

    /// One row, made once for its invoice.
    fn row(s: *Invoices, c: *ui.Context, isl: *ui.Island, i: u32) void {
        const box = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 32 }, .gap = 12, .align_items = .center, .padding = .xy(8, 0) }, null);
        defer c.end();
        // Paid, the row is green: only this box is written again.
        isl.bind(box, .paint, &s.paid[i], struct {
            fn f(p: *Signal(bool), n: *ui.Node) void {
                n.style.background = if (p.get()) ui.Color.hex(0xe6f4ea) else null;
            }
        }.f);
        _ = c.open(.{ .width = .{ .px = 48 } }, null);
        ui.textf(c, .{ .size = 13, .color = c.theme.muted }, "#{d:0>4}", .{i});
        c.end();
        ui.text(c, name(i), .{ .size = 13 });
        ui.spacer(c);
        ui.textf(c, .{ .size = 13 }, "${d}.{d:0>2}", .{ amount(i) / 100, amount(i) % 100 });
        _ = ui.island.button(c, isl, "Paid", .{ .size = 12 }, &s.paid[i], struct {
            fn f(p: *Signal(bool)) void {
                p.set(!p.peek());
            }
        }.f);
    }
};

pub fn main(init: std.process.Init) !void {
    const app = try myzig.App.create(init, .{ .name = "Invoices" });
    defer app.destroy();
    var state: Invoices = .{};
    defer if (state.isl) |*isl| isl.deinit();
    _ = try app.newWindow(.{
        .title = "Invoices",
        .width = 600,
        .height = 480,
        .content = .{ .view = .init(&state, Invoices.view) },
    });
    try app.run();
}
