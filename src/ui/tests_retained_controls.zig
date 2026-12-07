//! Checkboxes, switches, radio buttons and sliders in a retained island
//! (`retained_controls.zig`) against their immediate twins: the same
//! instances, frame for frame, as they are clicked, dragged, moved with
//! the keys and set by their app.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const Key = @import("context.zig").Key;

const Size = enum { small, large };

const Controls = struct {
    isl: ui.Island,
    retain: bool,
    agree: signals.Signal(bool) = .init(false),
    dark: signals.Signal(bool) = .init(true),
    size: signals.Signal(Size) = .init(.small),
    volume: signals.Signal(f32) = .init(0.25),
    held: bool = false,

    fn view(s: *Controls, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .gap = 8, .direction = .column }, s, island);
        } else {
            ui.column(c, .{ .gap = 8 });
            defer ui.end(c);
            var agree = s.agree.peek();
            if (ui.checkbox(c, "Agree", &agree)) s.agree.set(agree);
            var dark = s.dark.peek();
            if (ui.toggle(c, "Dark", &dark)) s.dark.set(dark);
            var size = s.size.peek();
            if (ui.radio(c, &size, .small, "Small")) s.size.set(size);
            if (ui.radio(c, &size, .large, "Large")) s.size.set(size);
            var volume = s.volume.peek();
            if (ui.slider(c, &volume, .{ .label = "Volume", .held = &s.held })) s.volume.set(volume);
        }
        // The app sets them from outside the island.
        if (ui.button(c, "Reset", .{}).clicked) {
            s.agree.set(true);
            s.dark.set(false);
            s.size.set(.large);
            s.volume.set(0.9);
        }
    }

    fn island(s: *Controls, c: *Context, isl: *ui.Island) void {
        _ = ui.island.checkbox(c, isl, "Agree", &s.agree);
        _ = ui.island.toggle(c, isl, "Dark", &s.dark);
        _ = ui.island.radio(c, isl, Size, &s.size, .small, "Small");
        _ = ui.island.radio(c, isl, Size, &s.size, .large, "Large");
        _ = ui.island.slider(c, isl, &s.volume, .{ .label = "Volume", .held = &s.held });
    }
};

const Pair = struct {
    kept: Controls,
    built: Controls,
    a: ui.Tester = undefined,
    b: ui.Tester = undefined,

    fn init(p: *Pair) !void {
        const gpa = std.testing.allocator;
        p.kept = .{ .isl = .init(gpa), .retain = true };
        p.built = .{ .isl = .init(gpa), .retain = false };
        try p.a.init(gpa, .init(&p.kept, Controls.view), .{ .width = 400, .height = 360 });
        try p.b.init(gpa, .init(&p.built, Controls.view), .{ .width = 400, .height = 360 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqual(p.built.agree.peek(), p.kept.agree.peek());
        try std.testing.expectEqual(p.built.dark.peek(), p.kept.dark.peek());
        try std.testing.expectEqual(p.built.size.peek(), p.kept.size.peek());
        try std.testing.expectEqual(p.built.volume.peek(), p.kept.volume.peek());
        try std.testing.expectEqual(p.built.held, p.kept.held);
        try std.testing.expectEqual(p.b.ctx.focus, p.a.ctx.focus);
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        var it = p.b.ctx.rects.iterator();
        while (it.next()) |e| try std.testing.expectEqual(e.value_ptr.*, p.a.ctx.rects.get(e.key_ptr.*).?);
    }

    fn click(p: *Pair, text: []const u8) !void {
        const r = p.b.findText(text).?;
        p.a.click(r.x + r.w / 2, r.y + r.h / 2);
        p.b.click(r.x + r.w / 2, r.y + r.h / 2);
        try p.same();
    }

    fn key(p: *Pair, k: Key) !void {
        p.a.key(k);
        p.b.key(k);
        try p.same();
    }

    /// Frames until the controls rest.
    fn settle(p: *Pair) !void {
        for (0..40) |_| {
            p.a.advance(1.0 / 60.0);
            p.b.advance(1.0 / 60.0);
            try p.same();
        }
    }
};

test "retained checkboxes, switches and radio buttons are clicked as immediate ones" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    try p.same();
    try p.click("Agree");
    try std.testing.expect(p.kept.agree.peek());
    try p.settle();
    try p.click("Dark");
    try std.testing.expect(!p.kept.dark.peek());
    try p.settle();
    try p.click("Large");
    try std.testing.expectEqual(Size.large, p.kept.size.peek());
    try p.settle();
    // The keys: Tab to a control, Space flips it.
    try p.key(.tab);
    p.a.typeChars(" ");
    p.b.typeChars(" ");
    try p.same();
    try p.settle();
    // Its app sets them all; they ease to their new looks.
    try p.click("Reset");
    try p.settle();
    // Left alone long enough for idle animations to be forgotten, then
    // set again by the app: they ease from where they rest.
    for (0..250) |_| {
        p.a.frame();
        p.b.frame();
    }
    p.kept.agree.set(false);
    p.built.agree.set(false);
    p.kept.size.set(.small);
    p.built.size.set(.small);
    try p.settle();
}

test "a retained slider is dragged and moved with the arrows as an immediate one" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    // The slider is the fifth control: Tab to it, then the arrows.
    for (0..5) |_| try p.key(.tab);
    try p.key(.right);
    try p.key(.right);
    try p.key(.left);
    try p.settle();
    // Dragged along its track.
    var slider: ?@import("types.zig").Rect = null;
    for (p.b.ctx.nodes.items) |n| if (n.style.control and std.meta.eql(n.style.height, .{ .px = 22 })) {
        slider = n.rect;
    };
    const sr = slider.?;
    p.a.drag(sr.x + 20, sr.y + 11, sr.x + sr.w * 0.7, sr.y + 11);
    p.b.drag(sr.x + 20, sr.y + 11, sr.x + sr.w * 0.7, sr.y + 11);
    try p.same();
    try std.testing.expect(p.kept.volume.peek() > 0.5);
    try p.settle();
    // Held: its app sees the pointer holding it, then letting go.
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
        t.moveTo(sr.x + 30, sr.y + 11);
        t.ctx.pointerDown();
        t.frame();
        t.ctx.input.mouse.x = sr.x + 60;
        t.frame();
    }
    try std.testing.expect(p.kept.held);
    try p.same();
    for ([_]*ui.Tester{ &p.a, &p.b }) |t| {
        t.ctx.pointerUp();
        t.frame();
    }
    try std.testing.expect(!p.kept.held);
    try p.same();
    try p.click("Reset");
    try std.testing.expectEqual(@as(f32, 0.9), p.kept.volume.peek());
    try p.settle();
}
