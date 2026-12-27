//! The terminal's view through `ui.Tester`, offscreen: its grid from the
//! box's size, the text and colors it draws (rendered by the CPU renderer
//! where text is myzig's own), the keys and text it sends the program,
//! the wheel through the scrollback, and selecting and copying.
const std = @import("std");
const testing = std.testing;
const terminal = @import("terminal");
const ui = @import("myzig").ui;

const Fixture = struct {
    t: *terminal.Terminal = undefined,
    tester: ui.Tester = undefined,

    fn view(f: *Fixture, c: *ui.Context) void {
        terminal.view(c, f.t, .{ .autofocus = true });
    }

    /// A terminal with no program, whose input stays in its queue.
    fn init(f: *Fixture) !void {
        terminal.library.load(testing.allocator, testing.io) catch |err| switch (err) {
            error.GhosttyMissing => return error.SkipZigTest,
            else => return err,
        };
        f.t = try terminal.Terminal.create(testing.allocator, testing.io, .{ .no_program = true, .theme = terminal.Theme.dark });
        try f.tester.init(testing.allocator, .init(f, Fixture.view), .{ .width = 400, .height = 240 });
        f.tester.frame();
        f.tester.frame();
    }

    fn deinit(f: *Fixture) void {
        f.tester.deinit();
        f.t.destroy();
    }

    /// What the view sent the program so far, which it then forgets.
    fn sent(f: *Fixture, buf: []u8) []const u8 {
        const n = @min(buf.len, f.t.queue.items.len);
        @memcpy(buf[0..n], f.t.queue.items[0..n]);
        f.t.queue.clearRetainingCapacity();
        return buf[0..n];
    }
};

test "the view sizes the terminal in cells of its font" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    const g = f.t.view_state.grid;
    try testing.expect(g.cell_w > 4 and g.cell_h > 8);
    const size = f.t.vt.size();
    try testing.expectEqual(g.cols, size[0]);
    try testing.expectEqual(@as(u16, @intFromFloat(@floor((400 - 8) / g.cell_w))), size[0]);
    try testing.expectEqual(@as(u16, @intFromFloat(@floor((240 - 8) / g.cell_h))), size[1]);
    f.tester.resize(200, 120);
    f.tester.frame();
    // A new size waits to hold before the terminal takes it.
    try testing.expectEqual(size[0], f.t.vt.size()[0]);
    try testing.expect(f.tester.ctx.frame_in != null);
    testing.io.sleep(.fromMilliseconds(160), .awake) catch {};
    f.tester.frame();
    try testing.expect(f.t.vt.size()[0] < size[0]);
}

test "the view draws text, colors and the cursor" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("hello \x1b[1;32mgreen\x1b[0m \x1b[41m  \x1b[0m");
    f.tester.frame();
    try testing.expect(f.tester.hasText("hello"));
    try testing.expect(f.tester.hasText("green"));
    const px = try f.tester.render(testing.allocator);
    defer px.deinit(testing.allocator);
    const g = f.t.view_state.grid;
    // The red background of cells 12 and 13, in the CPU renderer's pixels.
    const sx: usize = @intFromFloat((g.pad + 12.5 * g.cell_w) * 2);
    const sy: usize = @intFromFloat((g.pad + 0.5 * g.cell_h) * 2);
    const i = (sy * px.width + sx) * 4;
    // BGRA: red, VS Code's palette's 0xcd3131.
    try testing.expect(px.bytes[i + 2] > 150 and px.bytes[i + 1] < 90 and px.bytes[i] < 90);
    // The background is the theme's.
    const bg = (sy * px.width + @as(usize, @intFromFloat((g.pad + 30 * g.cell_w) * 2))) * 4;
    try testing.expect(px.bytes[bg + 2] < 0x30 and px.bytes[bg + 1] < 0x30);
}

test "keys and text the view sends the program" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    var buf: [64]u8 = undefined;
    f.tester.typeText("ls");
    f.tester.key(.enter);
    try testing.expectEqualStrings("ls\r", f.sent(&buf));
    try testing.expect(f.tester.shortcut(.{ .key = 'c', .ctrl = true }));
    try testing.expectEqualStrings("\x03", f.sent(&buf));
    f.tester.key(.up);
    f.tester.key(.backspace);
    try testing.expectEqualStrings("\x1b[A\x7f", f.sent(&buf));
    try testing.expect(f.tester.shortcut(.{ .key = 'b', .alt = true }));
    try testing.expectEqualStrings("\x1bb", f.sent(&buf));
    // Bracketed paste, as the program asks.
    f.t.feed("\x1b[?2004h");
    f.t.paste("a\nb");
    try testing.expectEqualStrings("\x1b[200~a\nb\x1b[201~", f.sent(&buf));
}

test "the pointer is reported to programs that ask, and the wheel scrolls back" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    var buf: [64]u8 = undefined;
    for (0..60) |i| {
        var line: [16]u8 = undefined;
        f.t.feed(try std.fmt.bufPrint(&line, "row {d}\r\n", .{i}));
    }
    f.tester.frame();
    try testing.expect(f.t.vt.atBottom());
    f.tester.moveTo(100, 100);
    f.tester.scroll(100, 100, 3 * f.t.view_state.grid.cell_h);
    try testing.expect(!f.t.vt.atBottom());
    // Typing scrolls back to the bottom.
    f.tester.typeText("x");
    try testing.expect(f.t.vt.atBottom());
    _ = f.sent(&buf);
    // A program taking the mouse gets presses, in SGR's format.
    f.t.feed("\x1b[?1000h\x1b[?1006h");
    const g = f.t.view_state.grid;
    f.tester.click(g.pad + 2.5 * g.cell_w, g.pad + 3.5 * g.cell_h);
    try testing.expectEqualStrings("\x1b[<0;3;4M\x1b[<0;3;4m", f.sent(&buf));
}

test "the scroll multiplier scales a touchpad's distance and a wheel's notches" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    for (0..60) |i| {
        var line: [16]u8 = undefined;
        f.t.feed(try std.fmt.bufPrint(&line, "row {d}\r\n", .{i}));
    }
    f.tester.frame();
    f.tester.moveTo(100, 100);
    const ch = f.t.view_state.grid.cell_h;
    f.t.opts.scroll_multiplier = .{ .precision = 0.1, .discrete = 6 };
    f.tester.scroll(100, 100, 3 * ch); // 0.3 rows
    try testing.expect(f.t.vt.atBottom());
    f.tester.wheel(100, 100, 0.5 * ch); // twice the notch: a row
    try testing.expect(!f.t.vt.atBottom());
    try testing.expectEqual(@as(f32, 1), (@import("terminal").ScrollMultiplier{}).factor(true));
}

test "a drag selects text, which copies" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("first line\r\nsecond words here");
    f.tester.frame();
    const g = f.t.view_state.grid;
    f.tester.drag(g.pad + 0.5 * g.cell_w, g.pad + 1.5 * g.cell_h, g.pad + 5.5 * g.cell_w, g.pad + 1.5 * g.cell_h);
    try testing.expect(f.tester.shortcut(.{ .key = 'c', .ctrl = true, .shift = true }));
    try testing.expectEqualStrings("second", f.tester.clipboard.items);
    // A double click selects a word.
    f.tester.doubleClick(g.pad + 8.5 * g.cell_w, g.pad + 1.5 * g.cell_h);
    try testing.expect(f.tester.shortcut(.{ .key = 'c', .ctrl = true, .shift = true }));
    try testing.expectEqualStrings("words", f.tester.clipboard.items);
}

test "Shift-click extends the selection from where it started" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("first line\r\nsecond words here");
    f.tester.frame();
    const g = f.t.view_state.grid;
    const Sel = struct {
        fn expect(t: *terminal.Terminal, want: ?[]const u8) !void {
            const got = t.vt.selectionText(testing.allocator);
            defer if (got) |s| testing.allocator.free(s);
            if (want) |w| try testing.expectEqualStrings(w, got orelse "(none)") else try testing.expect(got == null or got.?.len == 0);
        }
    };
    const shiftClick = struct {
        fn at(fx: *Fixture, x: f32, y: f32) void {
            fx.tester.ctx.input.shift = true;
            fx.tester.click(x, y);
            fx.tester.ctx.input.shift = false;
        }
    }.at;
    f.tester.drag(g.pad + 0.5 * g.cell_w, g.pad + 1.5 * g.cell_h, g.pad + 5.5 * g.cell_w, g.pad + 1.5 * g.cell_h);
    shiftClick(&f, g.pad + 10.5 * g.cell_w, g.pad + 1.5 * g.cell_h);
    try Sel.expect(f.t, "second word");
    // It shrinks, and goes back across lines, from the same start.
    shiftClick(&f, g.pad + 2.5 * g.cell_w, g.pad + 1.5 * g.cell_h);
    try Sel.expect(f.t, "sec");
    shiftClick(&f, g.pad + 6.5 * g.cell_w, g.pad + 0.5 * g.cell_h);
    try Sel.expect(f.t, "line\ns");
    // Without a selection, a Shift-click is a click.
    f.tester.click(g.pad + 2.5 * g.cell_w, g.pad + 0.5 * g.cell_h);
    shiftClick(&f, g.pad + 8.5 * g.cell_w, g.pad + 0.5 * g.cell_h);
    try Sel.expect(f.t, null);
}


test "with the link key held, the link under the pointer is underlined" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("see src/app.zig:12 now\r\ngo https://ghostty.org ok");
    f.tester.frame();
    const g = f.t.view_state.grid;
    const at = struct {
        fn point(gr: anytype, x: f32, y: f32) [2]f32 {
            return .{ gr.pad + (x + 0.5) * gr.cell_w, gr.pad + (y + 0.5) * gr.cell_h };
        }
    }.point;
    const key_field = if (@import("builtin").os.tag == .macos) "cmd" else "ctrl";
    // Without the key: nothing.
    var p = at(g, 6, 0);
    f.tester.moveTo(p[0], p[1]);
    try testing.expect(f.t.view_state.link == null);
    // With it: the path's columns, then the URL's.
    @field(f.tester.ctx.input, key_field) = true;
    f.tester.moveTo(p[0], p[1]);
    try testing.expectEqual([3]u16{ 0, 4, 17 }, f.t.view_state.link.?);
    p = at(g, 10, 1);
    f.tester.moveTo(p[0], p[1]);
    try testing.expectEqual([3]u16{ 1, 3, 21 }, f.t.view_state.link.?);
    // Over plain words: none.
    p = at(g, 0, 0);
    f.tester.moveTo(p[0], p[1]);
    try testing.expect(f.t.view_state.link == null);
}

// `focus` takes the keyboard from a field that has it; `autofocus` does not.
const Beside = struct {
    t: *terminal.Terminal,
    take: bool = false,
    field: u64 = 0,
    fn view(b: *Beside, c: *ui.Context) void {
        _ = c.open(.{ .width = .fill, .height = .fill, .direction = .column }, null);
        defer c.end();
        const f = c.open(.{ .width = .fill, .height = .{ .px = 30 } }, "field");
        c.end();
        b.field = c.interact(f, .{ .focusable = true }).id;
        terminal.view(c, b.t, .{ .autofocus = true, .focus = b.take });
        b.take = false;
    }
};

test "the view takes the focus from a field when asked, not on its own" {
    terminal.library.load(testing.allocator, testing.io) catch |err| switch (err) {
        error.GhosttyMissing => return error.SkipZigTest,
        else => return err,
    };
    const t = try terminal.Terminal.create(testing.allocator, testing.io, .{ .no_program = true });
    defer t.destroy();
    var b: Beside = .{ .t = t };
    var tester: ui.Tester = undefined;
    try tester.init(testing.allocator, .init(&b, Beside.view), .{ .width = 400, .height = 240 });
    defer tester.deinit();
    tester.frame();
    tester.frame();
    tester.ctx.focus = b.field;
    tester.frame();
    try testing.expect(!t.view_state.focused);
    b.take = true;
    tester.frame();
    tester.frame();
    try testing.expect(t.view_state.focused);
}

// Herdr's output clock: a key's echo draws at once, a flood that lasts at
// 30 frames a second, the output in between waiting for the frame asked for.
test "a flood of output draws at the flood rate, a little output at once" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("a");
    f.tester.frame();
    try testing.expectEqual(@as(i96, 0), f.t.frame_due);
    var big: [8 << 10]u8 = undefined;
    for (&big, 0..) |*b, i| b.* = if (i % 80 == 79) '\n' else 'x';
    // One screenful (an editor redrawing) draws at once; a flood that
    // lasts is paced.
    f.t.feed(&big);
    f.tester.frame();
    try testing.expectEqual(@as(i96, 0), f.t.frame_due);
    f.t.feed(&big);
    f.tester.frame();
    f.t.feed(&big);
    f.tester.frame();
    const now = std.Io.Clock.awake.now(testing.io).toNanoseconds();
    try testing.expect(f.t.frame_due > now);
    try testing.expect(f.t.frame_due - now <= std.time.ns_per_s / terminal.flood_hz);
    try testing.expect(f.tester.ctx.frame_in != null);
    // The flood over, the next frame asks for no other.
    f.tester.frame();
    try testing.expectEqual(@as(i96, 0), f.t.frame_due);
}

// A program's synchronized output (mode 2026): the screen from before it
// shows until the program lets go, so a half-drawn screen never does.
test "synchronized output shows the screen once it is whole" {
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    f.t.feed("before");
    f.tester.frame();
    try testing.expect(f.tester.hasText("before"));
    f.t.feed("\x1b[?2026h\x1b[2J\x1b[Hhalf");
    f.tester.frame();
    try testing.expect(f.tester.hasText("before"));
    try testing.expect(!f.tester.hasText("half"));
    try testing.expect(f.tester.ctx.frame_in != null);
    f.t.feed(" done\x1b[?2026l");
    f.tester.frame();
    try testing.expect(f.tester.hasText("half done"));
    // A program that never lets go still shows, after the timeout.
    f.t.feed("\x1b[?2026h\x1b[2J\x1b[Hstuck");
    f.tester.frame();
    try testing.expect(!f.tester.hasText("stuck"));
    testing.io.sleep(.fromMilliseconds(160), .awake) catch {};
    f.tester.frame();
    try testing.expect(f.tester.hasText("stuck"));
}
