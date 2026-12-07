//! Text fields in a retained island (`ui.island.textField`) against
//! `ui.textField` built each frame: the same instances and the same text,
//! frame for frame, as they are clicked, typed into, selected, composed
//! in, scrolled, left with Escape and Tab, and set by their app.
const std = @import("std");
const ui = @import("ui.zig");
const signals = @import("signals");
const Context = ui.Context;
const TextBuffer = @import("textfield.zig").TextBuffer;

const Form = struct {
    isl: ui.Island,
    retain: bool,
    name: TextBuffer = .{},
    secret: TextBuffer = .{},
    edits: signals.Signal(u32) = .init(0),
    submits: signals.Signal(u32) = .init(0),

    const name_opts: ui.island.FieldOptions = .{ .placeholder = "Name", .suggestion = " Hopper", .width = .{ .px = 120 } };
    const secret_opts: ui.island.FieldOptions = .{ .placeholder = "Password", .password = true };

    fn view(s: *Form, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        defer ui.end(c);
        ui.text(c, "Before", .{});
        if (s.retain) {
            ui.retained(c, &s.isl, .{ .gap = 8, .direction = .column }, s, island);
        } else {
            ui.column(c, .{ .gap = 8 });
            defer ui.end(c);
            s.edited(ui.textField(c, &s.name, name_opts));
            s.edited(ui.textField(c, &s.secret, secret_opts));
            _ = ui.textField(c, &s.secret, .{ .placeholder = "Off", .disabled = true });
        }
        if (ui.button(c, "Reset", .{}).clicked) s.name.set("Lin");
    }

    fn edited(s: *Form, r: ui.island.FieldResult) void {
        if (r.changed) s.edits.set(s.edits.peek() + 1);
        if (r.submitted) s.submits.set(s.submits.peek() + 1);
    }

    fn island(s: *Form, c: *Context, isl: *ui.Island) void {
        _ = ui.island.textField(c, isl, &s.name, name_opts, s, edited);
        _ = ui.island.textField(c, isl, &s.secret, secret_opts, s, edited);
        _ = ui.island.textField(c, isl, &s.secret, .{ .placeholder = "Off", .disabled = true }, s, edited);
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
        try p.a.init(gpa, .init(&p.kept, Form.view), .{ .width = 400, .height = 300 });
        try p.b.init(gpa, .init(&p.built, Form.view), .{ .width = 400, .height = 300 });
    }

    fn deinit(p: *Pair) void {
        p.a.deinit();
        p.b.deinit();
        p.kept.isl.deinit();
        p.built.isl.deinit();
    }

    fn same(p: *Pair) !void {
        try std.testing.expectEqualStrings(p.built.name.text(), p.kept.name.text());
        try std.testing.expectEqualStrings(p.built.secret.text(), p.kept.secret.text());
        try std.testing.expectEqual(p.built.edits.peek(), p.kept.edits.peek());
        try std.testing.expectEqual(p.built.submits.peek(), p.kept.submits.peek());
        try std.testing.expectEqual(p.b.ctx.focus, p.a.ctx.focus);
        try std.testing.expectEqual(p.b.instances.items.len, p.a.instances.items.len);
        try std.testing.expect(std.mem.eql(u8, std.mem.sliceAsBytes(p.a.instances.items), std.mem.sliceAsBytes(p.b.instances.items)));
        // Its boxes are named as the immediate field's are.
        var it = p.b.ctx.rects.iterator();
        while (it.next()) |e| try std.testing.expectEqual(e.value_ptr.*, p.a.ctx.rects.get(e.key_ptr.*).?);
    }

    fn click(p: *Pair, text: []const u8) !void {
        const r = p.b.findText(text).?;
        p.a.click(r.x + 2, r.y + r.h / 2);
        p.b.click(r.x + 2, r.y + r.h / 2);
        try p.same();
    }

    fn chars(p: *Pair, s: []const u8) !void {
        p.a.typeChars(s);
        p.b.typeChars(s);
        try p.same();
    }

    fn key(p: *Pair, k: @import("context.zig").Key) !void {
        p.a.key(k);
        p.b.key(k);
        try p.same();
    }

    fn ops(p: *Pair, o: []const ui.TextOp) !void {
        p.a.textOps(o);
        p.b.textOps(o);
        try p.same();
    }

    /// Frames until the focus rings rest.
    fn settle(p: *Pair) !void {
        for (0..30) |_| {
            p.a.advance(1.0 / 60.0);
            p.b.advance(1.0 / 60.0);
            try p.same();
        }
    }
};

test "a retained field is typed into, selected and composed in as an immediate one" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    p.a.frame();
    p.b.frame();
    try p.same();
    try p.click("Name");
    try p.settle();
    try p.chars("Grace");
    try std.testing.expectEqualStrings("Grace", p.kept.name.text());
    // A word selected, then typed over.
    try p.ops(&.{.{ .command = .select_word_left }});
    try p.chars("Ada");
    // → at the end takes the suggestion; Return submits.
    try p.key(.right);
    try std.testing.expectEqualStrings("Ada Hopper", p.kept.name.text());
    try p.key(.enter);
    try std.testing.expectEqual(@as(u32, 1), p.kept.submits.peek());
    try p.key(.backspace);
    try p.key(.left);
    // Past its width: the text scrolls to keep the caret in view.
    try p.key(.end);
    try p.chars(" and a long tail");
    // Tab to the password: bullets, and an input method composing.
    try p.key(.tab);
    try p.settle();
    try p.chars("s3cret");
    try p.ops(&.{.{ .set_marked = .{ .text = "に", .sel_start = 3, .sel_len = 0 } }});
    try p.ops(&.{.{ .insert = "日" }});
    try std.testing.expectEqualStrings("s3cret日", p.kept.secret.text());
    // Escape gives the focus up; the ring fades.
    try p.key(.escape);
    try p.settle();
}

test "a retained field shows what its app sets" {
    var p: Pair = undefined;
    try p.init();
    defer p.deinit();
    // Left alone long enough for idle animations to be forgotten: the
    // ring still comes in from rest when Tab focuses it (no pointer
    // over it first).
    for (0..250) |_| {
        p.a.frame();
        p.b.frame();
    }
    try p.key(.tab);
    try p.settle();
    try p.key(.escape);
    try p.settle();
    // Set while it is not focused: no input reaches it, its app does.
    try p.click("Reset");
    try std.testing.expectEqualStrings("Lin", p.kept.name.text());
    p.a.frame();
    p.b.frame();
    try p.same();
    // Clicked at its start, the caret is there.
    try p.click("Lin");
    try p.settle();
    try p.chars("Ab ");
    try p.key(.end);
    try p.chars("us");
    try std.testing.expectEqualStrings("Ab Linus", p.kept.name.text());
    // Set again: the caret goes to the end.
    try p.click("Reset");
    try p.click("Lin");
    try p.key(.end);
    try p.chars("!");
    try std.testing.expectEqualStrings("Lin!", p.kept.name.text());
    try p.settle();
}
