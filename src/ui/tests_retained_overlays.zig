//! Menus and popovers opened from a retained island
//! (`retained_overlays.zig`) against `ui.menuButton` and `ui.popover`
//! built each frame: the same instances, frame for frame, as they open,
//! fade in, are chosen from, and close.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Key = @import("context.zig").Key;

const Form = struct {
    isl: ui.Island,
    retain: bool,
    file: ui.Menu = .{},
    more: ui.OverlayState = .{},
    made: signals.Signal(u32) = .init(0),
    pinned: signals.Signal(bool) = .init(false),
    renamed: signals.Signal(u32) = .init(0),

    fn view(s: *Form, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .gap = 8, .direction = .row }, s, island);
        } else {
            ui.row(c, .{ .gap = 8 });
            defer ui.end(c);
            if (ui.menuButton(c, "File", &s.file, .{})) |p| {
                items(s, p);
                p.end();
            }
            const more = ui.button(c, "More", .{});
            if (more.clicked) s.more.toggle();
            if (ui.popover(c, &s.more, more, .{})) |p| {
                content(s, c);
                p.end();
            }
        }
        ui.text(c, "After", .{});
    }

    fn items(s: *Form, p: *ui.MenuPanel) void {
        if (p.item("New", .{ .shortcut = "⌘N" })) s.made.set(s.made.peek() + 1);
        if (p.item("Pinned", .{ .checked = s.pinned.peek() })) s.pinned.set(!s.pinned.peek());
        p.separator();
        _ = p.item("Delete", .{ .disabled = true });
    }

    fn content(s: *Form, c: *Context) void {
        ui.text(c, "Actions", .{ .size = 12 });
        if (ui.button(c, "Rename", .{}).clicked) {
            s.renamed.set(s.renamed.peek() + 1);
            s.more.close();
        }
    }

    fn island(s: *Form, c: *Context, isl: *ui.Island) void {
        _ = ui.island.menuButton(c, isl, "File", &s.file, .{}, s, items);
        const more = ui.island.button(c, isl, "More", .{}, s, struct {
            fn f(x: *Form) void {
                x.more.toggle();
            }
        }.f);
        ui.island.popover(isl, more, &s.more, .{}, s, content);
    }
};

const Pair = struct {
    kept: Form,
    built: Form,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Form.view), .{ .width = 420, .height = 360 });
        try p.b.init(gpa, .init(&p.built, Form.view), .{ .width = 420, .height = 360 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.built.made.peek(), p.kept.made.peek());
        try std.testing.expectEqual(p.built.pinned.peek(), p.kept.pinned.peek());
        try std.testing.expectEqual(p.built.renamed.peek(), p.kept.renamed.peek());
        try std.testing.expectEqual(p.built.file.isOpen(), p.kept.file.isOpen());
        try std.testing.expectEqual(p.built.more.open, p.kept.more.open);
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
    }

    fn clickAt(p: *Pair, x: f32, y: f32) !void {
        p.a.click(x, y);
        p.b.click(x, y);
        try p.same();
    }

    fn click(p: *Pair, text: []const u8) !void {
        const r = p.b.findText(text).?;
        try p.clickAt(r.x + r.w / 2, r.y + r.h / 2);
    }

    fn key(p: *Pair, k: Key) !void {
        p.a.key(k);
        p.b.key(k);
        try p.same();
    }

    fn settle(p: *Pair) !void {
        for (0..40) |_| {
            p.a.advance(1.0 / 60.0);
            p.b.advance(1.0 / 60.0);
            try p.same();
        }
    }
};

test "a retained menu button opens its menu, chooses and closes as an immediate one" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    try p.same();
    // Pressed, the menu opens below it.
    try p.click("File");
    try std.testing.expect(p.kept.file.isOpen());
    try p.settle();
    try p.click("New");
    try std.testing.expectEqual(@as(u32, 1), p.kept.made.peek());
    try std.testing.expect(!p.kept.file.isOpen());
    try p.settle();
    // The keys: Down opens it, Down moves, Enter chooses (the item the
    // pointer rests over, the first, highlighted again).
    try p.key(.down);
    try p.settle();
    try p.key(.down);
    try p.key(.down);
    try p.key(.enter);
    try std.testing.expectEqual(@as(u32, 2), p.kept.made.peek());
    try p.settle();
    // Opened, then closed by a press outside or Escape.
    try p.click("File");
    try p.settle();
    try p.clickAt(400, 340);
    try std.testing.expect(!p.kept.file.isOpen());
    try p.settle();
    try p.click("File");
    try p.key(.escape);
    try p.settle();
    // The second item clicked: its check mark follows a signal.
    try p.click("File");
    try p.settle();
    try p.click("Pinned");
    try std.testing.expect(p.kept.pinned.peek());
    try p.settle();
    try p.click("File");
    try p.settle();
    // Its app closes it: it shows so in the next frame.
    p.kept.file.close();
    p.built.file.close();
    p.a.frame();
    p.b.frame();
    try p.same();
    try p.settle();
    // Its app opens it, the pointer and the focus elsewhere.
    try p.clickAt(400, 340);
    try p.settle();
    p.kept.file.openBelow(.{ .x = 20, .y = 60, .w = 80, .h = 30 });
    p.built.file.openBelow(.{ .x = 20, .y = 60, .w = 80, .h = 30 });
    try p.settle();
    try p.key(.escape);
    try p.settle();
    // Open while Tab takes the focus away.
    try p.click("File");
    try p.settle();
    try p.key(.tab);
    try p.settle();
}

test "a retained popover opens beside its button and closes as an immediate one" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    try p.click("More");
    try std.testing.expect(p.kept.more.open);
    try p.settle();
    // A button in it, an immediate one, closes it.
    try p.click("Rename");
    try std.testing.expectEqual(@as(u32, 1), p.kept.renamed.peek());
    try std.testing.expect(!p.kept.more.open);
    try p.settle();
    // Toggled by its button; a press outside and Escape close it.
    try p.click("More");
    try p.settle();
    try p.click("More");
    try std.testing.expect(!p.kept.more.open);
    try p.settle();
    try p.click("More");
    try p.clickAt(400, 340);
    try std.testing.expect(!p.kept.more.open);
    try p.settle();
    try p.click("More");
    try p.settle();
    try p.key(.escape);
    try std.testing.expect(!p.kept.more.open);
    try p.settle();
}
