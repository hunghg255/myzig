//! The kit's components through `ui.Tester`: what a click, a drag, typing
//! or the wheel does to each, and that their motion settles.
const std = @import("std");
const testing = std.testing;
const liquid = @import("liquid");
const ui = @import("myzig").ui;

const Demo = struct {
    on: bool = false,
    value: f32 = 0.2,
    checked: bool = false,
    tab: usize = 0,
    action: liquid.ActionState = .{},
    slide: liquid.SlideState = .{},
    group_hit: ?usize = null,
    select: liquid.SelectState = .{},
    speed: ?usize = null,
    menu: liquid.PopupState = .{},
    picked: ?usize = null,
    dialog: bool = false,
    open: ?usize = null,
    toast: liquid.ToastState = .{},
    text: ui.TextBuffer = .{},
    bad: ?f64 = null,
    month: usize = 3,
    reel: liquid.ReelState = .{},

    fn view(s: *Demo, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .background = .hex(0xececee), .padding = .all(20), .gap = 24, .direction = .row }, "page");
        defer c.end();
        _ = c.open(.{ .gap = 24, .width = .{ .px = 420 } }, "left");
        _ = liquid.switchControl(c, &s.on, .{ .label = "Wi-Fi" });
        _ = liquid.slider(c, &s.value, .{ .label = "Volume", .width = 400 });
        _ = liquid.checkbox(c, &s.checked, "Remember", .{});
        s.tab = liquid.tabs(c, &.{ "Day", "Week", "Month" }, s.tab, .{});
        _ = liquid.actionButton(c, &s.action, "Deploy", .{});
        _ = liquid.slideToConfirm(c, &s.slide, "Slide to stop", .{ .shimmer = false });
        if (liquid.buttonGroup(c, &.{ .{ .label = "Archive", .icon = ui.lucide.svg("archive") }, .{ .label = "Report", .icon = ui.lucide.svg("flag") } }, .{})) |k| s.group_hit = k;
        c.end();
        _ = c.open(.{ .gap = 24, .width = .{ .px = 420 } }, "right");
        s.speed = liquid.select(c, &s.select, &.{ "Standard", "Express" }, s.speed, "Choose a speed", .{ .key = "speed" });
        _ = c.open(.{ .direction = .row, .gap = 16 }, "row");
        if (liquid.menu(c, &s.menu, .{ .label = "Options" }, &.{ .{ .label = "Edit" }, .{ .label = "Share" } }, .{ .key = "options" })) |k| s.picked = k.item;
        if (liquid.button(c, "Rename", .{}).clicked) s.dialog = true;
        if (liquid.button(c, "Notify", .{}).clicked) s.toast.since = c.time;
        c.end();
        _ = liquid.field(c, &s.text, .{ .placeholder = "Search", .icon = ui.lucide.svg("search"), .invalid_at = s.bad, .message = "Enter a word." });
        s.open = liquid.accordion(c, &.{ .{ .title = "Salah", .text = "Five prayers a day." }, .{ .title = "Hajj", .text = "The pilgrimage." } }, s.open, .{ .width = 420 });
        _ = liquid.reel(c, &s.reel, &.{.{ .values = &.{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul" }, .index = &s.month }}, .{ .intro = false });
        c.end();
        if (liquid.dialog(c, &s.dialog, .{})) |_| {
            ui.text(c, "Rename Board", .{ .size = 18, .weight = .bold });
            c.end();
            c.end();
        }
        _ = liquid.toast(c, &s.toast, .{ .title = "Message sent", .description = "To the team", .action = "Undo" }, .{});
    }
};

fn tester(t: *ui.Tester, s: *Demo) !void {
    try t.init(testing.allocator, .init(s, Demo.view), .{ .width = 900, .height = 760, .scale = 1 });
    t.settle(2);
}

fn at(t: *ui.Tester, label: []const u8) ![2]f32 {
    const r = t.findText(label) orelse return error.TextNotFound;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

fn effects(t: *ui.Tester) usize {
    var n: usize = 0;
    for (t.ctx.nodes.items) |nd| if (nd.style.effect != null) {
        n += 1;
    };
    return n;
}

test "a switch flips on a click, its knob swelling while it travels, and settles" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const p = try at(&t, "Wi-Fi");
    t.click(p[0], p[1]);
    try testing.expect(s.on);
    t.advance(0.12);
    try testing.expect(t.ctx.animating);
    t.settle(3);
    try testing.expect(!t.ctx.animating);
    t.click(p[0], p[1]);
    try testing.expect(!s.on);
}

test "a slider takes the value where it is pressed" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const l = try at(&t, "Volume");
    // The track starts at the field's left and is 400 points wide.
    t.drag(40, l[1] + 34, 320, l[1] + 34);
    try testing.expect(s.value > 0.6 and s.value < 0.8);
    t.settle(3);
    var buf: [8]u8 = undefined;
    try testing.expect(t.hasText(try std.fmt.bufPrint(&buf, "{d}", .{@as(i32, @intFromFloat(@round(s.value * 100)))})));
}

test "a checkbox and the tabs take a click; the tabs' lens shows only while it travels" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const r = try at(&t, "Remember");
    const bare = pictures(&t);
    t.click(r[0], r[1]);
    try testing.expect(s.checked);
    t.settle(3);
    // The mark is a drawing of its own, there while the box is checked.
    try testing.expectEqual(bare + 1, pictures(&t));
    const resting = effects(&t);
    const m = try at(&t, "Month");
    t.click(m[0], m[1]);
    try testing.expectEqual(@as(usize, 2), s.tab);
    t.advance(0.1);
    try testing.expect(effects(&t) == resting + 1);
    // As the kit's: the white pill is back while the slide's tail comes in.
    t.advance(0.3);
    try testing.expect(pill(&t) > 0.5);
    t.settle(3);
    try testing.expectEqual(resting, effects(&t));
    t.click(r[0], r[1]);
    t.settle(3);
    try testing.expectEqual(bare, pictures(&t));
}

fn pictures(t: *ui.Tester) usize {
    var n: usize = 0;
    for (t.ctx.nodes.items) |nd| if (nd.content == .image) {
        n += 1;
    };
    return n;
}

/// The tabs' white pill: how much of it shows (0 none).
fn pill(t: *ui.Tester) f32 {
    for (t.ctx.nodes.items) |nd| {
        const bg = nd.style.background orelse continue;
        if (nd.style.absolute and nd.style.radius == 20 and bg.r == 1 and bg.g == 1 and bg.a == 1) return nd.style.opacity;
    }
    return 0;
}

test "an action button runs, says so, and ends; start over by its state" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const d = try at(&t, "Deploy");
    try testing.expectEqual(@as(f32, 0), s.action.closing);
    t.click(d[0], d[1]);
    // The droplet melts in at once, and the new label comes in by letters.
    try testing.expect(!t.hasText("Deploying"));
    t.advance(0.4);
    try testing.expect(t.hasText("Deploying"));
    try testing.expectEqual(@as(f32, 1), s.action.closing);
    t.advance(1.6);
    try testing.expect(t.hasText("Deployed"));
    try testing.expectEqual(@as(f32, 1), s.action.closing);
    s.action = .{};
    t.settle(6);
    try testing.expect(t.hasText("Deploy"));
    try testing.expectEqual(@as(f32, 0), s.action.closing);
    try testing.expect(!t.ctx.animating);
}

test "a select's list swells out on a neck that snaps, and joins the button again as it folds" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try testing.expect(s.select.joined);
    const b = try at(&t, "Choose a speed");
    t.click(b[0], b[1]);
    // Early on the list hangs from the button by its neck.
    t.advance(0.05);
    try testing.expect(s.select.joined);
    try testing.expect(s.select.spring.x > 0 and s.select.spring.x < 0.9);
    t.settle(2);
    try testing.expect(!s.select.joined);
    try testing.expect(s.select.snapped);
    try testing.expectEqual(@as(f32, 1), s.select.spring.x);
    t.click(b[0], b[1]);
    t.settle(6);
    try testing.expect(s.select.joined);
    try testing.expectEqual(@as(f32, 0), s.select.out);
    try testing.expect(!t.ctx.animating);
}

test "slide to confirm confirms past nine tenths and springs back short of it" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const w = try at(&t, "Slide to stop");
    // As the kit's, the words are centred in the track right of the
    // thumb's place: the track is 288 wide and 64 high, so they stand
    // 176 from its left.
    const track = for (t.ctx.nodes.items) |n| {
        const r = n.rect;
        if (r.w == 288 and r.h == 64 and w[0] > r.x and w[0] < r.x + r.w and w[1] > r.y and w[1] < r.y + r.h) break r;
    } else return error.NoTrack;
    try testing.expectApproxEqAbs(track.x + 176, w[0], 1);
    const x0 = track.x + 32;
    t.drag(x0, w[1], x0 + 120, w[1]);
    try testing.expect(!s.slide.done);
    t.settle(3);
    t.drag(x0, w[1], x0 + 300, w[1]);
    try testing.expect(s.slide.done);
}

test "a button group says which of its buttons was clicked" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const r = try at(&t, "Report");
    t.click(r[0], r[1]);
    try testing.expectEqual(@as(?usize, 1), s.group_hit);
}

test "a select grows its list out of the button, takes a pick, and folds back" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try testing.expect(!t.hasText("Express"));
    const b = try at(&t, "Choose a speed");
    t.click(b[0], b[1]);
    t.settle(2);
    const e = try at(&t, "Express");
    t.click(e[0], e[1]);
    try testing.expectEqual(@as(?usize, 1), s.speed);
    t.settle(2);
    try testing.expect(t.hasText("Express"));
    try testing.expect(!t.hasText("Standard"));
}

test "a menu shuts on a press outside it" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const o = try at(&t, "Options");
    t.click(o[0], o[1]);
    t.settle(2);
    try testing.expect(t.hasText("Share"));
    t.click(880, 740);
    t.settle(2);
    try testing.expect(!s.menu.open);
    try testing.expect(!t.hasText("Share"));
    try testing.expectEqual(@as(?usize, null), s.picked);
}

test "a dialog comes up over the page and a press on the dimmed page shuts it" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const r = try at(&t, "Rename");
    t.click(r[0], r[1]);
    t.settle(2);
    try testing.expect(t.hasText("Rename Board"));
    t.click(20, 740);
    t.settle(2);
    try testing.expect(!s.dialog);
    try testing.expect(!t.hasText("Rename Board"));
}

test "an accordion's pill opens into its card and shuts again" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const words = "Salah. Five prayers a day.";
    try testing.expect(!t.hasText(words));
    const shut = t.findText("Hajj").?.y - t.findText("Salah").?.y;
    const column = t.findText("Salah").?.x;
    const p = try at(&t, "Salah");
    t.click(p[0], p[1]);
    t.settle(2);
    try testing.expectEqual(@as(?usize, 0), s.open);
    // The card says its title in its words, bold, and no longer as a label.
    try testing.expect(t.hasText(words));
    try testing.expect(!t.hasText("Salah"));
    // The card grows by the whole of its text: the next pill makes room,
    // and the column stays where it was across.
    const card = t.findText(words).?;
    try testing.expect(card.h > 10);
    try testing.expect(t.findText("Hajj").?.y - card.y >= shut);
    try testing.expectApproxEqAbs(column, t.findText("Hajj").?.x, 0.5);
    // A press on the card does nothing; Escape hands it back to its pill.
    t.click(card.x + 10, card.y + 4);
    t.settle(1);
    try testing.expectEqual(@as(?usize, 0), s.open);
    t.key(.escape);
    t.settle(2);
    try testing.expectEqual(@as(?usize, null), s.open);
    try testing.expect(!t.hasText(words));
    try testing.expect(t.hasText("Salah"));
}

test "a toast stands five seconds, then goes" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const n = try at(&t, "Notify");
    t.click(n[0], n[1]);
    t.advance(0.5);
    try testing.expect(t.hasText("Message sent"));
    t.advance(5);
    try testing.expect(!t.hasText("Message sent"));
    try testing.expect(s.toast.since == null);
}

test "a reel turns to a row tapped under the band, a notch of the wheel, a flick, and a value set" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    // A row below the band is one row of the drum's arc down: tapped, it
    // turns in on the spring, and is chosen once it lands.
    const m = try at(&t, "May");
    t.click(m[0], m[1]);
    try testing.expectEqual(@as(usize, 3), s.month);
    t.settle(2);
    try testing.expectEqual(@as(usize, 4), s.month);
    // 60 points of the wheel turn it one entry.
    const n = try at(&t, "May");
    t.moveTo(n[0], n[1]);
    t.wheel(n[0], n[1], -60);
    t.settle(2);
    try testing.expectEqual(@as(usize, 5), s.month);
    // A flick up glides on past several entries, and goes round.
    t.drag(n[0], n[1] + 60, n[0], n[1] - 100);
    try testing.expect(s.reel.wheels[0].motion == .glide);
    t.settle(4);
    try testing.expect(s.reel.wheels[0].motion == .rest);
    const turned = (s.month + 7 - 5) % 7;
    try testing.expect(turned >= 3);
    try testing.expectEqual(@round(s.reel.wheels[0].pos), s.reel.wheels[0].pos);
    // A value set from outside turns the reel to it.
    s.month = 1;
    t.frame();
    try testing.expect(s.reel.wheels[0].motion == .spring);
    t.settle(3);
    try testing.expectEqual(@as(f32, 1), s.reel.wheels[0].pos);
    try testing.expectEqual(@as(usize, 1), s.month);
}

test "under reduced motion the switch's knob is where it goes at once" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    ui.motion.setReducedMotion(&t.ctx, true);
    const p = try at(&t, "Wi-Fi");
    t.click(p[0], p[1]);
    t.frame();
    try testing.expect(!t.ctx.animating);
}

test "a field's clear button pinches off while there is text, and clears it" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const r = t.findText("Search") orelse return error.TextNotFound;
    const f = [2]f32{ r.x + r.w / 2, r.y + r.h / 2 };
    t.click(f[0], f[1]);
    t.typeText("glass");
    t.settle(4);
    try testing.expectEqualStrings("glass", s.text.text());
    // The droplet sits at the field's end (the field starts 40 before
    // its words: padding, icon and gap): its cross clears the text.
    const end = r.x - 40 + 320 - 20;
    t.click(end, f[1]);
    try testing.expectEqual(@as(usize, 0), s.text.len);
    t.settle(4);
    try testing.expect(!t.ctx.animating);
}

test "a field whose value failed shakes, and its message rises in and goes" {
    var s: Demo = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    try testing.expect(!t.hasText("Enter a word."));
    s.bad = t.time;
    t.advance(0.04);
    try testing.expect(t.hasText("Enter a word."));
    try testing.expect(t.ctx.animating);
    t.advance(2.4);
    t.frame();
    try testing.expect(!t.hasText("Enter a word."));
}

const Finder = struct {
    s: liquid.SearchState = .{},
    q: ui.TextBuffer = .{},
    got: ?liquid.SearchPick = null,
    const layers = [_]liquid.SearchLayer{
        .{ .label = "Apps", .icon = ui.lucide.svg("layout-grid"), .items = &.{ "Notes", "Maps" } },
        .{ .label = "Files", .icon = ui.lucide.svg("folder"), .items = &.{"notes.txt"} },
    };
    fn view(f: *Finder, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .padding = .all(20) }, "page");
        if (liquid.search(c, &f.s, &f.q, &layers, .{ .width = 448 })) |p| f.got = p;
        c.end();
    }
};

test "a search field buds its layers off when left empty, and grows into its results" {
    var f: Finder = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&f, Finder.view), .{ .width = 600, .height = 400, .scale = 1 });
    defer t.deinit();
    t.settle(1);
    t.click(100, 44);
    try testing.expect(f.s.focused);
    // Two seconds empty under focus, and the layers come out one by one.
    t.advance(1.9);
    try testing.expectEqual(@as(f32, 0), f.s.buds[0].x);
    t.advance(0.3);
    try testing.expect(f.s.buds[0].x > 0.05);
    try testing.expect(f.s.buds[0].x > f.s.buds[1].x);
    t.settle(3);
    try testing.expectEqual(@as(f32, 1), f.s.buds[1].x);
    // The second droplet: the field looks in Files alone.
    t.click(20 + 448 - 24, 44);
    try testing.expectEqual(@as(?usize, 1), f.s.layer);
    // (Past the chip of the layer chosen.)
    t.click(250, 44);
    t.typeText("note");
    t.settle(3);
    try testing.expectEqual(@as(f32, 0), f.s.buds[0].x);
    try testing.expect(t.hasText("notes.txt"));
    try testing.expect(!t.hasText("Notes"));
    try testing.expect(f.s.tall.x > 48);
    try t.clickText("notes.txt");
    try testing.expectEqual(@as(usize, 1), f.got.?.layer);
    try testing.expectEqual(@as(usize, 0), f.q.len);
    t.settle(3);
    try testing.expectEqual(@as(f32, 48), f.s.tall.x);
}
