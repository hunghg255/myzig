//! `Tester.tree` and `--myzig-tree`: the element tree as JSON, checked by
//! parsing it back.
const std = @import("std");
const ui = @import("ui.zig");

const App = struct {
    remember: bool = true,
    volume: f32 = 0.25,
    name: ui.TextBuffer = .{},

    fn view(s: *App, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(12), .gap = 8 });
        defer ui.end(c);
        ui.heading(c, "Settings \"quoted\"");
        _ = ui.button(c, "Save", .{});
        _ = ui.button(c, "Delete", .{ .disabled = true });
        _ = ui.checkbox(c, "Remember me", &s.remember);
        _ = ui.slider(c, &s.volume, .{ .label = "Volume" });
        _ = ui.textField(c, &s.name, .{ .label = "Name", .placeholder = "Your name" });
    }
};

const J = std.json.Value;

fn treeOf(t: *ui.Tester) !std.json.Parsed(J) {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try t.tree(&out.writer);
    return std.json.parseFromSlice(J, std.testing.allocator, out.written(), .{});
}

/// The first node, depth first, with this role and name.
fn find(nodes: []const J, role: []const u8, name: []const u8) ?std.json.ObjectMap {
    for (nodes) |n| {
        const o = n.object;
        const nm = if (o.get("name")) |v| v.string else "";
        if (std.mem.eql(u8, o.get("role").?.string, role) and std.mem.eql(u8, nm, name)) return o;
        if (o.get("children")) |ch| if (find(ch.array.items, role, name)) |f| return f;
    }
    return null;
}

fn has(o: std.json.ObjectMap, key: []const u8, flag: []const u8) bool {
    const list = o.get(key) orelse return false;
    for (list.array.items) |v| if (std.mem.eql(u8, v.string, flag)) return true;
    return false;
}

test "tree: roles, names, rectangles and states as JSON" {
    var app: App = .{};
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&app, App.view), .{ .height = 400 });
    defer t.deinit();
    const parsed = try treeOf(&t);
    defer parsed.deinit();
    const root = parsed.value.object;
    try std.testing.expectEqual(@as(i64, 480), root.get("width").?.integer);
    const nodes = root.get("nodes").?.array.items;

    const heading = find(nodes, "heading", "Settings \"quoted\"") orelse return error.NoHeading;
    try std.testing.expectEqual(@as(i64, 1), heading.get("level").?.integer);
    const save = find(nodes, "button", "Save") orelse return error.NoSave;
    try std.testing.expect(has(save, "states", "focusable") and has(save, "actions", "press"));
    // Its rectangle is where the Tester finds its text, around it.
    const r = save.get("rect").?.array.items;
    const text = t.findText("Save").?;
    const x: f32 = @floatCast(switch (r[0]) {
        .integer => |i| @as(f64, @floatFromInt(i)),
        .float => |f| f,
        else => return error.BadRect,
    });
    try std.testing.expect(x <= text.x);
    const del = find(nodes, "button", "Delete") orelse return error.NoDelete;
    try std.testing.expect(has(del, "states", "disabled") and !has(del, "actions", "press"));
    const remember = find(nodes, "checkbox", "Remember me") orelse return error.NoCheckbox;
    try std.testing.expect(has(remember, "states", "checked"));
    const volume = find(nodes, "slider", "Volume") orelse return error.NoSlider;
    try std.testing.expectEqual(@as(f64, 0.25), volume.get("range").?.object.get("now").?.float);
    const name = find(nodes, "text_field", "Name") orelse return error.NoField;
    try std.testing.expectEqualStrings("Your name", name.get("placeholder").?.string);
    // Describing left accessibility as it was, and moved no time.
    try std.testing.expect(!t.ctx.access.enabled);
}

test "tree: states after a script, with no time passing" {
    var app: App = .{};
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&app, App.view), .{ .height = 400 });
    defer t.deinit();
    const time = t.time;
    try t.runScript("click:Remember me");
    try std.testing.expect(!app.remember);
    const parsed = try treeOf(&t);
    defer parsed.deinit();
    const nodes = parsed.value.object.get("nodes").?.array.items;
    const remember = find(nodes, "checkbox", "Remember me") orelse return error.NoCheckbox;
    try std.testing.expect(!has(remember, "states", "checked"));
    try std.testing.expect(t.time > time);
    const after = t.time;
    var sink: std.Io.Writer.Discarding = .init(&.{});
    try t.tree(&sink.writer);
    try std.testing.expectEqual(after, t.time);
}
