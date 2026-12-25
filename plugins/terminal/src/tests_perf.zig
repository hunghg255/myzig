//! Frame times of the terminal's view through `ui.Tester`, offscreen, on a
//! grid of about 190 by 60: output flooding in (colored lines, a screen's
//! worth and more each frame), the screen still, the scrollback scrolled,
//! and output fed by another thread while the window draws. Printed as
//! "perf:" lines; run built for speed (`-Doptimize=ReleaseFast
//! -Dtest-filter=perf:`).
const std = @import("std");
const testing = std.testing;
const terminal = @import("terminal");
const ui = @import("myzig").ui;

const io = testing.io;

/// Frame times mean something only built for speed.
fn fast() !void {
    if (@import("builtin").mode == .debug) return error.SkipZigTest;
}

fn nowNs() i96 {
    return std.Io.Clock.awake.now(io).toNanoseconds();
}

const Fixture = struct {
    t: *terminal.Terminal = undefined,
    tester: ui.Tester = undefined,

    fn view(f: *Fixture, c: *ui.Context) void {
        terminal.view(c, f.t, .{ .autofocus = true });
    }

    fn init(f: *Fixture) !void {
        terminal.library.load(testing.allocator, io) catch |err| switch (err) {
            error.GhosttyMissing => return error.SkipZigTest,
            else => return err,
        };
        f.t = try terminal.Terminal.create(testing.allocator, io, .{ .no_program = true, .theme = terminal.Theme.dark });
        try f.tester.init(testing.allocator, .init(f, Fixture.view), .{ .width = 1600, .height = 1000 });
        f.tester.frame();
        f.tester.frame();
    }

    fn deinit(f: *Fixture) void {
        f.tester.deinit();
        f.t.destroy();
    }
};

/// Lines as a build or a test run prints them: colors, a few backgrounds,
/// bold, and plain text, of varying length.
fn lines(gpa: std.mem.Allocator, n: usize, from: usize) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (from..from + n) |i| {
        switch (i % 5) {
            0 => try out.print(gpa, "\x1b[32m PASS \x1b[0m src/components/table/column-{d}.test.tsx \x1b[2m({d} ms)\x1b[0m\r\n", .{ i, i % 97 }),
            1 => try out.print(gpa, "\x1b[1;31merror\x1b[0m[E0308]: mismatched types at \x1b[36msrc/app/store.rs:{d}:{d}\x1b[0m expected `u32`, found `usize`\r\n", .{ i, i % 80 }),
            2 => try out.print(gpa, "\x1b[44;97m INFO \x1b[0m compiling module {d} of 4096 — {d}% done, cache hit ratio 0.{d}\r\n", .{ i, i % 100, i % 1000 }),
            3 => try out.print(gpa, "drwxr-xr-x  12 user staff   384 Dec 24 13:25 \x1b[1;34mfolder-{d}\x1b[0m\r\n", .{i}),
            else => try out.print(gpa, "    at Object.<anonymous> (/home/user/project/node_modules/some-package/dist/index.js:{d}:{d})\r\n", .{ i, i % 40 }),
        }
    }
    return out.toOwnedSlice(gpa);
}

const Stats = struct {
    name: []const u8,
    xs: std.ArrayList(f64) = .empty,

    fn add(s: *Stats, ms: f64) void {
        s.xs.append(testing.allocator, ms) catch {};
    }

    fn report(s: *Stats) void {
        defer s.xs.deinit(testing.allocator);
        const xs = s.xs.items;
        if (xs.len == 0) return;
        std.mem.sort(f64, xs, {}, std.sort.asc(f64));
        var sum: f64 = 0;
        var slow: usize = 0;
        for (xs) |v| {
            sum += v;
            if (v > 16) slow += 1;
        }
        std.debug.print("perf: {s:<46} frames={d:>4} avg={d:>7.2}ms p50={d:>7.2} p95={d:>7.2} max={d:>7.2} >16ms={d}\n", .{
            s.name, xs.len, sum / @as(f64, @floatFromInt(xs.len)), xs[xs.len / 2], xs[@min(xs.len - 1, xs.len * 95 / 100)], xs[xs.len - 1], slow,
        });
    }
};

fn timed(f: *Fixture, st: *Stats) void {
    const t0 = nowNs();
    f.tester.frame();
    st.add(@as(f64, @floatFromInt(nowNs() - t0)) / 1e6);
}

test "perf: the terminal's view, output flooding in, still, scrolled back" {
    try fast();
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    const gpa = testing.allocator;
    std.debug.print("perf: grid {d}x{d}\n", .{ f.t.view_state.grid.cols, f.t.view_state.grid.rows });

    // Flooding: 300 lines a frame, five screens of them.
    {
        var st: Stats = .{ .name = "flood: 300 colored lines a frame" };
        for (0..120) |i| {
            const b = try lines(gpa, 300, i * 300);
            defer gpa.free(b);
            f.t.feed(b);
            timed(&f, &st);
        }
        st.report();
    }
    // A line a frame, as a log tails.
    {
        var st: Stats = .{ .name = "tail: 1 line a frame" };
        for (0..120) |i| {
            const b = try lines(gpa, 1, 100_000 + i);
            defer gpa.free(b);
            f.t.feed(b);
            timed(&f, &st);
        }
        st.report();
    }
    // Still: frames drawn for something else (the pointer, a spinner).
    {
        var st: Stats = .{ .name = "still: nothing new" };
        for (0..120) |_| timed(&f, &st);
        st.report();
    }
    // The scrollback, scrolled by the wheel a few rows a frame.
    {
        var st: Stats = .{ .name = "scrollback: wheel up, 3 rows a frame" };
        for (0..120) |_| {
            f.tester.wheel(800, 500, 40);
            timed(&f, &st);
        }
        st.report();
        f.t.lock.lockUncancelable(io);
        f.t.vt.scrollToBottom();
        f.t.lock.unlock(io);
    }
}

const Feeder = struct {
    t: *terminal.Terminal,
    stop: std.atomic.Value(bool) = .init(false),
    fed: usize = 0,

    fn run(fd: *Feeder) void {
        var i: usize = 0;
        while (!fd.stop.load(.acquire)) : (i += 1) {
            const b = lines(std.heap.page_allocator, 400, 200_000 + i * 400) catch return;
            defer std.heap.page_allocator.free(b);
            // As the reader does: a slice at a time under the lock, a
            // frame waiting for it let in between.
            var off: usize = 0;
            while (off < b.len) {
                const end = @min(b.len, off + (16 << 10));
                fd.t.lock.lockUncancelable(io);
                fd.t.vt.write(b[off..end]);
                fd.t.lock.unlock(io);
                off = end;
                var spins: u32 = 0;
                while (fd.t.main_waiting.load(.acquire) > 0 and spins < 10_000) : (spins += 1) std.Thread.yield() catch break;
            }
            fd.fed += b.len;
        }
    }
};

test "perf: the terminal's view while another thread writes output nonstop" {
    try fast();
    var f: Fixture = .{};
    try f.init();
    defer f.deinit();
    var fd: Feeder = .{ .t = f.t };
    const th = try std.Thread.spawn(.{}, Feeder.run, .{&fd});
    var st: Stats = .{ .name = "contended: a thread writing nonstop" };
    const t0 = nowNs();
    for (0..120) |_| timed(&f, &st);
    const secs = @as(f64, @floatFromInt(nowNs() - t0)) / 1e9;
    fd.stop.store(true, .release);
    th.join();
    st.report();
    std.debug.print("perf: contended: fed {d:.1} MB/s meanwhile\n", .{@as(f64, @floatFromInt(fd.fed)) / 1e6 / secs});
}

test "perf: the terminal's view while a program floods it through the pty" {
    terminal.library.load(testing.allocator, io) catch |err| switch (err) {
        error.GhosttyMissing => return error.SkipZigTest,
        else => return err,
    };
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    try fast();
    var f: Fixture = .{};
    f.t = try terminal.Terminal.create(testing.allocator, io, .{
        .command = &.{ "/bin/sh", "-c", "i=0; while [ $i -lt 40 ]; do seq -f 'line %g \x1b[32mok\x1b[0m of the flood, padded to look like a real log line' 1 50000; i=$((i+1)); done" },
        .theme = terminal.Theme.dark,
    });
    try f.tester.init(testing.allocator, .init(&f, Fixture.view), .{ .width = 1600, .height = 1000 });
    defer f.deinit();
    var st: Stats = .{ .name = "pty flood: seq through sh" };
    const t0 = nowNs();
    var frames: usize = 0;
    while (frames < 2000) : (frames += 1) {
        timed(&f, &st);
        f.t.lock.lockUncancelable(io);
        const done = f.t.exited;
        f.t.lock.unlock(io);
        if (done) break;
        // As a display paces the window: about 60 frames a second.
        io.sleep(.fromMilliseconds(16), .awake) catch {};
    }
    const secs = @as(f64, @floatFromInt(nowNs() - t0)) / 1e9;
    st.report();
    std.debug.print("perf: pty flood: done in {d:.2} s, {d} frames\n", .{ secs, frames });
}
