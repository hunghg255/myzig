//! md-stream: a model's long reply (prose, a long list, code, a 500-row
//! table, about 50 KB) streamed into Markdown token by token, as a chat
//! shows it. Reports what the parse costs per token (the document alone,
//! fed its whole text each token, as a view is), and what a frame of
//! `ui.markdown` in `ui.Tester` costs (the view's build, and the frame
//! with layout and paint), with the worst of each.
//!
//!     cd hillclimb && zig build md-stream -- [--tokens N] [--no-view] [--plain]
//!
//! `--plain` feeds the view without a stream key (`Options.stream`), as
//! an app that does not give one.
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const clock = @import("clock.zig");

const words = [_][]const u8{ "the", "cache", "keeps", "each", "block", "it", "parsed", "and", "a", "token", "appended", "costs", "only", "its", "line", "while", "views", "build", "what", "changed", "since", "frame", "**bold**", "`code`", "[link](https://example.com/x)", "*emphasis*", "streaming", "Markdown" };

/// A reply of about `n` bytes of each part, deterministic.
pub fn reply(gpa: std.mem.Allocator) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var rng: u32 = 12345;
    const W = struct {
        fn sentence(o: *std.ArrayList(u8), g: std.mem.Allocator, r: *u32, n: usize) !void {
            for (0..n) |k| {
                r.* = r.* *% 1103515245 +% 12345;
                if (k > 0) try o.append(g, ' ');
                try o.appendSlice(g, words[(r.* >> 16) % words.len]);
            }
            try o.appendSlice(g, ".");
        }
    };
    try out.appendSlice(gpa, "# A long reply\n\n");
    for (0..14) |_| {
        for (0..5) |_| {
            try W.sentence(&out, gpa, &rng, 14);
            try out.append(gpa, ' ');
        }
        try out.appendSlice(gpa, "\n\n");
    }
    try out.appendSlice(gpa, "## Steps\n\n");
    for (1..61) |i| {
        try out.print(gpa, "{d}. Step {d}: ", .{ i, i });
        try W.sentence(&out, gpa, &rng, 10);
        try out.appendSlice(gpa, "\n   - ");
        try W.sentence(&out, gpa, &rng, 6);
        try out.appendSlice(gpa, "\n   - ");
        try W.sentence(&out, gpa, &rng, 6);
        try out.append(gpa, '\n');
    }
    try out.append(gpa, '\n');
    for (0..6) |k| {
        try out.print(gpa, "### Code {d}\n\n```zig\n", .{k});
        for (0..12) |l| try out.print(gpa, "    const value_{d} = compute({d}, \"text\") + {d}; // note\n", .{ l, l * k, k });
        try out.appendSlice(gpa, "```\n\n");
        try W.sentence(&out, gpa, &rng, 20);
        try out.appendSlice(gpa, "\n\n");
    }
    try out.appendSlice(gpa, "| # | Name | Time | Status |\n|---:|---|---:|:---:|\n");
    for (0..500) |i| try out.print(gpa, "| {d} | item **{d}** | {d}.{d} ms | ok |\n", .{ i, i * 7, i % 97, i % 10 });
    try out.append(gpa, '\n');
    for (0..12) |_| {
        for (0..5) |_| {
            try W.sentence(&out, gpa, &rng, 14);
            try out.append(gpa, ' ');
        }
        try out.appendSlice(gpa, "\n\n");
    }
    return out.toOwnedSlice(gpa);
}

/// Token ends: 4 to 16 bytes each, deterministic.
fn tokens(gpa: std.mem.Allocator, len: usize, max: usize) ![]usize {
    var ends: std.ArrayList(usize) = .empty;
    var rng: u32 = 99;
    var at: usize = 0;
    while (at < len and ends.items.len < max) {
        rng = rng *% 1103515245 +% 12345;
        at = @min(len, at + 4 + (rng >> 16) % 13);
        try ends.append(gpa, at);
    }
    return ends.toOwnedSlice(gpa);
}

const Stat = struct {
    total: f64 = 0,
    worst: f64 = 0,
    n: usize = 0,

    fn add(s: *Stat, t: f64) void {
        s.total += t;
        s.worst = @max(s.worst, t);
        s.n += 1;
    }

    fn print(s: Stat, name: []const u8) void {
        std.debug.print("{s:<22} total {d:>9.1} ms   per token {d:>8.3} µs   worst {d:>8.3} ms\n", .{ name, s.total * 1e3, s.total * 1e6 / @as(f64, @floatFromInt(@max(1, s.n))), s.worst * 1e3 });
    }
};

const Chat = struct {
    md: ui.Markdown,
    src: []const u8,
    len: usize = 0,
    plain: bool = false,
    build: Stat = .{},

    fn view(s: *Chat, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .height = .fill, .padding = .all(12) });
        defer ui.end(c);
        const t0 = clock.now();
        var o: ui.MarkdownOptions = .{ .state = &s.md, .streaming = s.len < s.src.len };
        if (!s.plain and @hasField(ui.MarkdownOptions, "stream")) o.stream = 1;
        _ = ui.markdown(c, s.src[0..s.len], o);
        s.build.add(clock.now() - t0);
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var max_tokens: usize = std.math.maxInt(usize);
    var with_view = true;
    var plain = false;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args, 0..) |a, i| {
        if (std.mem.eql(u8, a, "--no-view")) with_view = false;
        if (std.mem.eql(u8, a, "--plain")) plain = true;
        if (std.mem.eql(u8, a, "--tokens") and i + 1 < args.len) max_tokens = try std.fmt.parseInt(usize, args[i + 1], 10);
    }
    const src = try reply(gpa);
    defer gpa.free(src);
    const ends = try tokens(gpa, src.len, max_tokens);
    defer gpa.free(ends);
    std.debug.print("md-stream: {d} bytes in {d} tokens ({s})\n", .{ src.len, ends.len, @tagName(@import("builtin").mode) });

    // The document alone, given the whole text each token.
    {
        var d = ui.MarkdownDocument.init(gpa, .{});
        defer d.deinit();
        d.setStreaming(true);
        var parse: Stat = .{};
        for (ends) |e| {
            const t0 = clock.now();
            if (!plain and @hasDecl(ui.MarkdownDocument, "setStream")) d.setStream(src[0..e], 1) else d.set(src[0..e]);
            parse.add(clock.now() - t0);
        }
        parse.print("parse (set)");
        std.debug.print("{s:<22} {d} bytes parsed, {d:.1} per token\n", .{ "", d.stats.parsed_bytes, @as(f64, @floatFromInt(d.stats.parsed_bytes)) / @as(f64, @floatFromInt(ends.len)) });
    }
    if (!with_view) return;
    var chat: Chat = .{ .md = .init(gpa), .src = src, .plain = plain };
    defer chat.md.deinit();
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&chat, Chat.view), .{ .width = 800, .height = 900, .scale = 1 });
    defer t.deinit();
    chat.build = .{};
    var frame: Stat = .{};
    for (ends) |e| {
        chat.len = e;
        const t0 = clock.now();
        t.frame();
        frame.add(clock.now() - t0);
    }
    chat.build.print("view build");
    frame.print("frame (build+layout+paint)");
}
