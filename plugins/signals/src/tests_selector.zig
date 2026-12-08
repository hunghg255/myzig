//! Selectors (`selector.zig`): a change of the source wakes only the
//! readers whose answer changed, and nothing leaks.
const std = @import("std");
const signals = @import("signals.zig");
const t = @import("tests.zig");
const Signal = signals.Signal;
const Computed = signals.Computed;
const expectEqual = std.testing.expectEqual;

const count = 100;

/// An effect per key, counting its runs.
fn Rows(comptime Src: type) type {
    return struct {
        sel: signals.Selector(u32),
        runs: [count]u32 = @splat(0),
        on: [count]bool = @splat(false),
        effects: [count]*signals.Effect = undefined,
        row: [count]Row = undefined,

        const Self = @This();
        const Row = struct { rows: *Self, i: u32 };

        fn init(r: *@This(), src: *Src) void {
            r.* = .{ .sel = .init(src) };
            for (0..count) |i| {
                r.row[i] = .{ .rows = r, .i = @intCast(i) };
                r.effects[i] = signals.effectWith(&r.row[i], run);
            }
        }

        fn run(x: *Row) void {
            x.rows.runs[x.i] += 1;
            x.rows.on[x.i] = x.rows.sel.is(x.i);
        }

        fn total(r: *const @This()) u32 {
            var n: u32 = 0;
            for (r.runs) |v| n += v;
            return n;
        }

        fn deinit(r: *@This()) void {
            for (r.effects) |e| e.dispose();
            r.sel.deinit();
        }
    };
}

test "a selector wakes the old key and the new one, and no other" {
    t.begin();
    defer t.end();
    var src = Signal(u32).init(4);
    var r: Rows(Signal(u32)) = undefined;
    r.init(&src);
    defer r.deinit();
    try expectEqual(count, r.total());
    try expectEqual(true, r.on[4]);
    src.set(5);
    try expectEqual(count + 2, r.total());
    try expectEqual(false, r.on[4]);
    try expectEqual(true, r.on[5]);
    try expectEqual(2, r.runs[5]);
    // The same value again, or a key no one reads: nothing runs.
    src.set(5);
    try expectEqual(count + 2, r.total());
    src.set(1000);
    try expectEqual(count + 3, r.total());
    try expectEqual(false, r.on[5]);
    src.set(7);
    try expectEqual(count + 4, r.total());
    try expectEqual(true, r.on[7]);
}

test "a selector of a computed follows it, and a batch tells only the last value" {
    t.begin();
    defer t.end();
    const S = struct {
        var base = Signal(u32).init(2);
        var twice = Computed(u32).init(get);
        fn get(_: ?u32) u32 {
            return base.get() * 2;
        }
    };
    S.base = .init(2);
    S.twice = .init(S.get);
    var r: Rows(Computed(u32)) = undefined;
    r.init(&S.twice);
    defer {
        r.deinit();
        S.twice.deinit();
    }
    try expectEqual(true, r.on[4]);
    signals.startBatch();
    S.base.set(3);
    S.base.set(5);
    signals.endBatch();
    try expectEqual(true, r.on[10]);
    try expectEqual(false, r.on[4]);
    try expectEqual(false, r.on[6]);
    try expectEqual(count + 2, r.total());
}

test "a key asked for after a change starts with the answer" {
    t.begin();
    defer t.end();
    var src = Signal(u32).init(1);
    var sel = signals.Selector(u32).init(&src);
    defer sel.deinit();
    try expectEqual(true, sel.is(1));
    src.set(9);
    try expectEqual(true, sel.is(9));
    try expectEqual(false, sel.is(1));
    try expectEqual(true, sel.of(9).peek());
}
