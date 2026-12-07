//! Properties of what bugs once broke, each checked over many random
//! cases (fixed seeds, so a failure repeats): a mouse wheel's notches,
//! typing while the pointer is held, and empty compositions.
const std = @import("std");
const ui = @import("ui.zig");
const ta_mod = @import("textarea.zig");
const tv = @import("textarea_view.zig");
const testing = std.testing;

const Scroller = struct {
    id: u64 = 0,

    fn view(s: *Scroller, c: *ui.Context) void {
        s.id = c.peekId(null);
        _ = c.open(.{ .width = .fill, .height = .fill, .scroll = true }, null);
        _ = c.leaf(.{ .width = .fill, .height = .{ .px = 1000 } }, .none, null);
        c.end();
    }
};

test "wheel: the offset stays in the content, settles, and turns with the notch" {
    var prng = std.Random.DefaultPrng.init(61);
    const rand = prng.random();
    for (0..60) |_| {
        var s: Scroller = .{};
        var t: ui.Tester = undefined;
        try t.init(testing.allocator, .init(&s, Scroller.view), .{ .width = 200, .height = 200 });
        defer t.deinit();
        t.moveTo(100, 100);
        const limit: f32 = 800;
        var last_up = false;
        // Which way the travel on its way goes.
        var last_dir_up = false;
        for (0..rand.intRangeAtMost(usize, 1, 12)) |_| {
            // A burst of notches one way, with no frame between them;
            // mostly against the last, while its travel is on its way.
            const up = if (rand.uintLessThan(u8, 10) < 7) !last_up else last_up;
            last_up = up;
            const before = t.ctx.scroll.get(s.id) orelse 0;
            const gliding = t.ctx.wheel.count() > 0;
            const k = rand.intRangeAtMost(usize, 1, 4);
            // The first notch's frame is where a glide the other way turns.
            t.wheel(100, 100, if (up) 100 else -100);
            const turn = t.ctx.scroll.get(s.id) orelse 0;
            for (1..k) |_| t.wheel(100, 100, if (up) 100 else -100);
            // Against a glide still on its way, now and then let it end:
            // it ends the burst's notches from where it turned, the rest of
            // the old travel dropped.
            if (gliding and up != last_dir_up and rand.boolean()) {
                t.advance(1);
                const moved: f32 = @as(f32, @floatFromInt(k)) * 100;
                const want = std.math.clamp(if (up) turn - moved else turn + moved, 0, limit);
                try testing.expectApproxEqAbs(want, t.ctx.scroll.get(s.id) orelse 0, 1);
                last_dir_up = up;
                continue;
            }
            last_dir_up = up;
            // However much was still on its way the other way, the box
            // goes the burst's way within a few frames (the first frame
            // of a glide from rest starts it, the next ones move).
            t.advance(0.06);
            const after = t.ctx.scroll.get(s.id) orelse 0;
            const at_end = if (up) before <= 0.01 else before >= limit - 0.01;
            if (!at_end) {
                if (up) try testing.expect(after < before) else try testing.expect(after > before);
            }
            try testing.expect(after >= 0 and after <= limit);
            if (rand.uintLessThan(u8, 8) == 0) t.advance(rand.float(f32) * 0.3);
        }
        t.advance(1);
        const end = t.ctx.scroll.get(s.id) orelse 0;
        try testing.expect(end >= 0 and end <= limit);
        try testing.expectEqual(@as(u32, 0), t.ctx.wheel.count());
        try testing.expect(!t.ctx.animating);
    }
}

const Notes = struct {
    ta: ta_mod.TextArea,
    field: ui.TextBuffer = .{},

    fn view(s: *Notes, c: *ui.Context) void {
        ui.column(c, .{ .padding = .all(10), .width = .fill, .height = .fill });
        defer ui.end(c);
        _ = tv.textArea(c, &s.ta, .{ .height = .{ .px = 200 } });
    }
};

test "typing while the pointer is held puts every letter where the caret goes, in order" {
    var prng = std.Random.DefaultPrng.init(67);
    const rand = prng.random();
    const gpa = testing.allocator;
    for (0..40) |_| {
        var s: Notes = .{ .ta = .init(gpa, "one two three") };
        defer s.ta.deinit();
        var t: ui.Tester = undefined;
        try t.init(gpa, .init(&s, Notes.view), .{ .width = 480, .height = 360 });
        defer t.deinit();
        const r = t.findText("one two three").?;
        // Press somewhere in the text, and keep the button down.
        t.moveTo(r.x + rand.float(f32) * r.w, r.y + r.h / 2);
        t.ctx.pointerDown();
        t.frame();
        const at = s.ta.sel.caret;
        var typed: [8]u8 = undefined;
        const n = rand.intRangeAtMost(usize, 1, typed.len);
        for (typed[0..n]) |*ch| ch.* = 'a' + rand.uintLessThan(u8, 26);
        for (typed[0..n]) |ch| {
            t.typeText(&.{ch});
            t.frame();
        }
        t.ctx.pointerUp();
        t.frame();
        const got = s.ta.text(gpa);
        defer gpa.free(got);
        const want = try std.mem.concat(gpa, u8, &.{ "one two three"[0..at], typed[0..n], "one two three"[at..] });
        defer gpa.free(want);
        try testing.expectEqualStrings(want, got);
    }
}

test "an empty composition with nothing composed changes nothing, whatever came before" {
    var prng = std.Random.DefaultPrng.init(71);
    const rand = prng.random();
    const gpa = testing.allocator;
    var s: Notes = .{ .ta = .init(gpa, "alpha beta gamma") };
    defer s.ta.deinit();
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, Notes.view), .{ .width = 480, .height = 360 });
    defer t.deinit();
    t.click(400, 40);
    const ops = [_]ui.TextOp{
        .{ .command = .select_word_left },
        .{ .command = .move_left },
        .{ .command = .select_all },
        .{ .insert = "x" },
        .{ .set_marked = .{ .text = "に", .sel_start = 3, .sel_len = 0 } },
        .{ .insert = "日" },
        .{ .command = .delete_backward },
    };
    for (0..400) |_| {
        t.textOps(&.{ops[rand.uintLessThan(usize, ops.len)]});
        if (s.ta.marked != null) continue;
        const before = s.ta.text(gpa);
        defer gpa.free(before);
        const sel = s.ta.sel;
        t.textOps(&.{.{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } }});
        const after = s.ta.text(gpa);
        defer gpa.free(after);
        try testing.expectEqualStrings(before, after);
        try testing.expectEqual(sel.anchor, s.ta.sel.anchor);
        try testing.expectEqual(sel.caret, s.ta.sel.caret);
    }
}
