//! Tracks and motion frames (`motion_track.zig`, `frame_motion.zig`).
//! Tests run check mode: every motion frame is compared with the full
//! frame at its time, instance for instance and hit for hit.
const std = @import("std");
const ui = @import("ui.zig");
const motion = @import("motion.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const testing = std.testing;

const S = struct {
    open: bool = false,
    builds: u32 = 0,
    spin: bool = false,
    read: bool = false,
    rows: u32 = 20,
    memo: bool = false,
    with: bool = false,
    dots: bool = false,

    const Look = struct {
        base: ui.Color,
        fn apply(l: Look, t: f32, n: *Node) void {
            n.style.background = l.base.alpha(0.2 + 0.8 * t);
        }
    };

    fn row(s: *const S, c: *Context) void {
        _ = s;
        const b = c.open(.{ .width = .fill, .height = .{ .px = 10 }, .background = .hex(0xeeeeee) }, null);
        motion.trackColor(c, b, .background, .hex(0xdddddd), .approach(20));
        c.end();
    }

    fn view(s: *S, c: *Context) void {
        s.builds += 1;
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 2 });
        defer ui.end(c);
        for (0..s.rows) |i| {
            c.keyed(i);
            if (s.memo) ui.memo(c, .{ .width = .fill }, .{i}, s, row) else s.row(c);
        }
        const card = c.open(.{ .width = .{ .px = 80 }, .height = .{ .px = 40 }, .background = .hex(0x0a84ff) }, "card");
        motion.track(c, card, .opacity, if (s.open) 1 else 0.2, .snappy);
        motion.track(c, card, .x, if (s.open) 100 else 0, .snappy);
        motion.trackColor(c, card, .border, if (s.open) ui.Color.hex(0xff0000) else ui.Color.hex(0x00ff00), .approach(20));
        if (s.with) motion.trackWith(c, card, "look", if (s.open) 1 else 0, .approach(20), Look{ .base = .hex(0x112233) }, Look.apply);
        _ = c.interact(card, .{});
        c.end();
        if (s.spin) {
            const icon = c.leaf(.{ .width = .{ .px = 16 }, .height = .{ .px = 16 }, .background = .hex(0x333333) }, .none, "spin");
            motion.spin(c, icon, 1);
        }
        if (s.dots) ui.spinner(c, .{});
        if (s.read) _ = motion.animateTo(c, 7, "read", if (s.open) 1 else 0, .curve(5, .linear));
    }
};

/// In place: a tester points into itself.
fn tester(t: *ui.Tester, s: *S) !void {
    try t.init(testing.allocator, .init(s, S.view), .{ .width = 300, .height = 400 });
    t.dt = 1.0 / 120.0;
}

test "a frame only tracks ask for keeps the tree: the view does not run" {
    var s: S = .{};
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    s.open = true;
    const builds = s.builds;
    const motions = t.ctx.seen.counts.motion;
    const frames = t.ctx.seen.counts.frames;
    t.settle(2);
    try testing.expect(!t.ctx.animating);
    // In check mode each motion frame is followed by the full one it
    // stands for: the view ran in those and in a few frames of their own
    // (the settle's first, the one the pointer's box changed in).
    const ran = t.ctx.seen.counts.motion - motions;
    const full = t.ctx.seen.counts.frames - frames - ran;
    try testing.expect(ran > 10);
    try testing.expectEqual(full, s.builds - builds);
    try testing.expect(full - ran <= 3);
}

test "a view reading a moving value runs every frame" {
    var s: S = .{ .read = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    s.open = true;
    const motions = t.ctx.seen.counts.motion;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion == motions);
}

test "a spinner turns in motion frames and never settles" {
    var s: S = .{ .spin = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    const motions = t.ctx.seen.counts.motion;
    t.advance(0.5);
    try testing.expect(t.ctx.animating);
    try testing.expect(t.ctx.seen.counts.motion - motions > 40);
    try testing.expect(t.ctx.stats.motion == false); // check mode ends on the full frame
}

test "ui.spinner steps in motion frames, at its steps only" {
    var s: S = .{ .dots = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.frame();
    try testing.expect(t.ctx.frame_in != null);
    const builds = s.builds;
    const motions = t.ctx.seen.counts.motion;
    // At each step it asks for the next: a timer, and nothing else.
    for (0..60) |_| {
        t.time += t.ctx.frame_in.?;
        t.tick();
        try testing.expect(t.ctx.stats.cause.timer);
    }
    const ran = t.ctx.seen.counts.motion - motions;
    try testing.expectEqual(@as(u64, 60), ran);
    // Check mode ran the view once for each.
    try testing.expectEqual(builds + ran, s.builds);
}

test "trackWith's look and colors move in motion frames" {
    var s: S = .{ .with = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    s.open = true;
    const motions = t.ctx.seen.counts.motion;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion - motions > 10);
}

test "kept parts (ui.memo) use their tracks again" {
    var s: S = .{ .memo = true, .rows = 40 };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.settle(1);
    s.open = true;
    t.settle(2);
    s.open = false;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion > 10);
}

test "with motion frames off, the frames are full ones" {
    var s: S = .{ .spin = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.ctx.tracks.?.on = false;
    t.advance(0.2);
    try testing.expectEqual(@as(u64, 0), t.ctx.seen.counts.motion);
}

test "input makes the next frame a full one" {
    var s: S = .{ .spin = true };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.ctx.tracks.?.check = false;
    t.advance(0.1);
    try testing.expect(t.ctx.stats.motion);
    t.ctx.input.mouse = .{ .x = 10, .y = 10 };
    t.tick();
    try testing.expect(!t.ctx.stats.motion and t.ctx.stats.cause.input);
    t.tick();
    try testing.expect(t.ctx.stats.motion);
    // Something outside the view changed state.
    t.ctx.wantView();
    t.tick();
    try testing.expect(!t.ctx.stats.motion and t.ctx.stats.cause.redraw);
}

test "a box a track moves under the pointer becomes hot: the view runs" {
    var s: S = .{ .rows = 0 };
    var t: ui.Tester = undefined;
    try tester(&t, &s);
    defer t.deinit();
    t.ctx.tracks.?.check = false;
    t.moveTo(150, 20);
    s.open = true;
    t.frame();
    var hot_frame = false;
    for (0..120) |_| {
        const before = t.ctx.hot;
        t.tick();
        if (t.ctx.hot != before) {
            t.tick();
            hot_frame = !t.ctx.stats.motion and t.ctx.stats.cause.hot;
            break;
        }
    }
    try testing.expect(hot_frame);
}

const Grow = struct {
    open: bool = false,
    order: [6]u32 = .{ 0, 1, 2, 3, 4, 5 },
    enter: bool = false,

    fn view(s: *Grow, c: *Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 4 });
        defer ui.end(c);
        const panel = c.open(.{ .width = .fill, .height = .{ .px = 0 }, .clip = true, .background = .hex(0xffeecc) }, "panel");
        ui.text(c, "Details", .{});
        motion.track(c, panel, .height, if (s.open) 60 else 0, .snappy);
        c.end();
        for (s.order) |k| {
            c.keyed(k);
            const row = c.open(.{ .width = .fill, .height = .{ .px = 16 }, .background = .hex(0xdddddd) }, null);
            _ = c.interact(row, .{});
            motion.transition(c, row, .{ .animation = .snappy, .enter = if (s.enter) .{ .y = 12, .opacity = 0 } else null });
            c.end();
        }
    }
};

test "a size track lays the kept tree out again in motion frames" {
    var s: Grow = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Grow.view), .{ .width = 200, .height = 300 });
    defer t.deinit();
    t.dt = 1.0 / 120.0;
    s.open = true;
    const motions = t.ctx.seen.counts.motion;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion - motions > 10);
    const panel = t.ctx.rects.get(t.ctx.nodes.items[2].id).?;
    try testing.expectApproxEqAbs(@as(f32, 60), panel.h, 0.01);
}

test "transitions move boxes, and boxes enter, in motion frames" {
    var s: Grow = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&s, Grow.view), .{ .width = 200, .height = 300 });
    defer t.deinit();
    t.dt = 1.0 / 120.0;
    t.settle(1);
    std.mem.reverse(u32, &s.order);
    var motions = t.ctx.seen.counts.motion;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion - motions > 10);
    // A row comes in from below, faded.
    s.enter = true;
    t.settle(1);
    s.order[0] = 9;
    motions = t.ctx.seen.counts.motion;
    t.settle(2);
    try testing.expect(t.ctx.seen.counts.motion - motions > 10);
}
