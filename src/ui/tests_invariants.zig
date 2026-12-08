//! Invariants the text structures keep without saying so, checked against
//! plain models over random edits (fixed seeds): a counterexample, if
//! there is one, shows up as a failing case that repeats.
const std = @import("std");
const TextDoc = @import("textdoc.zig").TextDoc;
const TextBuffer = @import("textfield.zig").TextBuffer;
const testing = std.testing;
const gpa = testing.allocator;

fn randomText(rand: std.Random, buf: []u8) []u8 {
    const s = buf[0..rand.uintAtMost(usize, buf.len)];
    for (s) |*ch| ch.* = "ab \n"[rand.uintLessThan(usize, 4)];
    return s;
}

fn expectText(d: *const TextDoc, want: []const u8) !void {
    const got = d.text(gpa);
    defer gpa.free(got);
    try testing.expectEqualStrings(want, got);
}

test "TextDoc: undo and redo walk the texts each step made, and splices count its lines" {
    var prng = std.Random.DefaultPrng.init(83);
    const rand = prng.random();
    for (0..60) |_| {
        var d = TextDoc.init(gpa, "one\ntwo");
        defer d.deinit();
        d.max_undo = rand.intRangeAtMost(usize, 1, 6);
        // The model: the text, the texts before each step kept, and those
        // undone.
        var now: std.ArrayList(u8) = .empty;
        defer now.deinit(gpa);
        try now.appendSlice(gpa, "one\ntwo");
        var undos: std.ArrayList([]u8) = .empty;
        var redos: std.ArrayList([]u8) = .empty;
        defer {
            for (undos.items) |u| gpa.free(u);
            undos.deinit(gpa);
            for (redos.items) |r| gpa.free(r);
            redos.deinit(gpa);
        }
        var seen = d.spliceSeq();
        var lines = d.lineCount();
        for (0..80) |_| {
            switch (rand.uintLessThan(u8, 4)) {
                0, 1 => {
                    var buf: [6]u8 = undefined;
                    const s = randomText(rand, &buf);
                    const a = rand.uintAtMost(usize, now.items.len);
                    const b = rand.intRangeAtMost(usize, a, now.items.len);
                    d.replace(a, b, s);
                    if (a == b and s.len == 0) {
                        // An empty edit: a step with nothing in it.
                        try undos.append(gpa, try gpa.dupe(u8, now.items));
                    } else {
                        try undos.append(gpa, try gpa.dupe(u8, now.items));
                        try now.replaceRange(gpa, a, b - a, s);
                    }
                    for (redos.items) |r| gpa.free(r);
                    redos.clearRetainingCapacity();
                    if (undos.items.len > d.max_undo) gpa.free(undos.orderedRemove(0));
                },
                2 => if (undos.pop()) |before| {
                    try testing.expect(d.undo() != null);
                    try redos.append(gpa, try gpa.dupe(u8, now.items));
                    now.clearRetainingCapacity();
                    try now.appendSlice(gpa, before);
                    gpa.free(before);
                } else try testing.expect(d.undo() == null),
                else => if (redos.pop()) |after| {
                    try testing.expect(d.redo() != null);
                    try undos.append(gpa, try gpa.dupe(u8, now.items));
                    now.clearRetainingCapacity();
                    try now.appendSlice(gpa, after);
                    gpa.free(after);
                } else try testing.expect(d.redo() == null),
            }
            try expectText(&d, now.items);
            try testing.expectEqual(undos.items.len, d.undo_steps.items.len);
            try testing.expectEqual(redos.items.len, d.redo_steps.items.len);
            try testing.expectEqual(std.mem.count(u8, now.items, "\n") + 1, d.lineCount());
            // The splices since the last look take its line count to now's.
            if (d.splicesSince(seen)) |ss| {
                for (ss) |sp| {
                    try testing.expect(sp.line < lines and sp.old >= 1 and sp.line + sp.old <= lines);
                    lines = lines - sp.old + sp.new;
                }
            } else lines = d.lineCount();
            seen = d.spliceSeq();
            try testing.expectEqual(d.lineCount(), lines);
            try d.rope.check();
        }
    }
}

test "TextBuffer: a replacement keeps UTF-8 whole, the capacity, and the text around it" {
    var prng = std.Random.DefaultPrng.init(89);
    const rand = prng.random();
    const pieces = [_][]const u8{ "a", "é", "日本", "😀", " ", "\n" };
    var b: TextBuffer = .{};
    for (0..5000) |_| {
        var s: std.ArrayList(u8) = .empty;
        defer s.deinit(gpa);
        for (0..rand.uintAtMost(usize, 300)) |_| try s.appendSlice(gpa, pieces[rand.uintLessThan(usize, pieces.len)]);
        const old = try gpa.dupe(u8, b.text());
        defer gpa.free(old);
        // Ends on character boundaries, as the caret keeps them.
        var bounds: std.ArrayList(usize) = .empty;
        defer bounds.deinit(gpa);
        var i: usize = 0;
        while (true) {
            try bounds.append(gpa, i);
            if (i >= old.len) break;
            i += std.unicode.utf8ByteSequenceLength(old[i]) catch 1;
        }
        const from = bounds.items[rand.uintLessThan(usize, bounds.items.len)];
        var to = bounds.items[rand.uintLessThan(usize, bounds.items.len)];
        if (to < from) to = from;
        const n = b.replace(from, to, s.items);
        const now = b.text();
        try testing.expect(n <= s.items.len and now.len <= b.buf.len);
        try testing.expect(std.unicode.utf8ValidateSlice(now));
        try testing.expectEqualStrings(old[0..from], now[0..from]);
        try testing.expectEqualStrings(s.items[0..n], now[from .. from + n]);
        try testing.expectEqualStrings(old[to..], now[from + n ..]);
        // Cut only where the buffer is full.
        if (n < s.items.len) try testing.expect(now.len + (std.unicode.utf8ByteSequenceLength(s.items[n]) catch 1) > b.buf.len);
        if (rand.uintLessThan(u8, 6) == 0) b.clear();
    }
}
