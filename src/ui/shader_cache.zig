//! Shaders compiled once: Windows' compiler takes tens of milliseconds a
//! shader and keeps nothing, while each window has a device of its own,
//! and a lost one is made again. What it makes is kept for the process,
//! by what it was made of, and in files for later runs: one a shader,
//! written through a temporary file renamed to its name. A file that is
//! cut short or altered is not used, and is written again.
const std = @import("std");

const magic = "MZS1";
const head = magic.len + 8;
const max_size = 1 << 20;

/// On the main thread, as the effects' passes are made.
pub const Cache = struct {
    /// Outlives the renderers; freed by `deinit` (tests).
    gpa: std.mem.Allocator = std.heap.page_allocator,
    made: std.AutoHashMapUnmanaged(u128, []const u8) = .empty,
    /// Where the files are; null: none.
    dir: ?[]const u8 = null,

    pub fn deinit(c: *Cache) void {
        var it = c.made.valueIterator();
        while (it.next()) |v| c.gpa.free(v.*);
        c.made.deinit(c.gpa);
        c.* = .{};
    }

    /// The bytecode of `entry` of `source` for `target`, the cache's:
    /// what `compile` (`d3d11_api.compile`'s type) makes, the first time.
    pub fn get(c: *Cache, source: []const u8, entry: [*:0]const u8, target: [*:0]const u8, compile: anytype) ![]const u8 {
        const k = keyOf(source, std.mem.span(entry), std.mem.span(target));
        if (c.made.get(k)) |code| return code;
        try c.made.ensureUnusedCapacity(c.gpa, 1);
        const code = c.read(k) orelse blk: {
            const code = try compile(c.gpa, source, entry, target);
            c.write(k, code) catch |e| std.log.info("myzig: shader cache: {s}", .{@errorName(e)});
            break :blk code;
        };
        c.made.putAssumeCapacity(k, code);
        return code;
    }

    fn read(c: *Cache, k: u128) ?[]const u8 {
        const path = c.pathOf(k) orelse return null;
        defer c.gpa.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(io(), path, c.gpa, .limited(max_size)) catch return null;
        defer c.gpa.free(data);
        if (data.len <= head or !std.mem.eql(u8, data[0..magic.len], magic)) return null;
        if (std.mem.readInt(u64, data[magic.len..head], .little) != sum(k, data[head..])) return null;
        return c.gpa.dupe(u8, data[head..]) catch null;
    }

    fn write(c: *Cache, k: u128, code: []const u8) !void {
        const path = c.pathOf(k) orelse return;
        defer c.gpa.free(path);
        const data = try c.gpa.alloc(u8, head + code.len);
        defer c.gpa.free(data);
        @memcpy(data[0..magic.len], magic);
        std.mem.writeInt(u64, data[magic.len..head], sum(k, code), .little);
        @memcpy(data[head..], code);
        const tmp = try std.fmt.allocPrint(c.gpa, "{s}.tmp", .{path});
        defer c.gpa.free(tmp);
        const cwd = std.Io.Dir.cwd();
        try cwd.createDirPath(io(), c.dir.?);
        try cwd.writeFile(io(), .{ .sub_path = tmp, .data = data });
        cwd.rename(tmp, cwd, path, io()) catch |e| {
            cwd.deleteFile(io(), tmp) catch {};
            return e;
        };
    }

    fn pathOf(c: *Cache, k: u128) ?[]u8 {
        const dir = c.dir orelse return null;
        return std.fmt.allocPrint(c.gpa, "{s}{c}{x:0>32}.bin", .{ dir, std.fs.path.sep, k }) catch null;
    }
};

fn io() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

fn sum(k: u128, code: []const u8) u64 {
    return std.hash.Wyhash.hash(@truncate(k), code);
}

fn keyOf(source: []const u8, entry: []const u8, target: []const u8) u128 {
    var k: u128 = 0;
    for ([_]u64{ 0x73686164, 0x65722d32 }) |seed| {
        var h: std.hash.Wyhash = .init(seed);
        for ([_][]const u8{ source, entry, target }) |s| {
            h.update(s);
            h.update(&.{0});
        }
        k = k << 64 | h.final();
    }
    return k;
}

const t = std.testing;

const Fake = struct {
    var runs: usize = 0;
    fn compile(gpa: std.mem.Allocator, source: []const u8, entry: [*:0]const u8, target: [*:0]const u8) ![]u8 {
        if (source.len == 0) return error.ShaderCompile;
        runs += 1;
        return std.fmt.allocPrint(gpa, "{s}|{s}|{s}", .{ source, entry, target });
    }
};

test "a shader is compiled once, for every window and the next run; a damaged file is not used" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [256]u8 = undefined;
    const dir = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}/shaders", .{tmp.sub_path});
    Fake.runs = 0;
    {
        var c: Cache = .{ .gpa = t.allocator, .dir = dir };
        defer c.deinit();
        const a = try c.get("src", "main", "ps", Fake.compile);
        try t.expectEqualStrings("src|main|ps", a);
        try t.expectEqual(a.ptr, (try c.get("src", "main", "ps", Fake.compile)).ptr);
        try t.expectEqual(@as(usize, 1), Fake.runs);
        // Another entry, and names that would run together, are others.
        try t.expectEqualStrings("src|mainp|s", try c.get("src", "mainp", "s", Fake.compile));
        try t.expectEqual(@as(usize, 2), Fake.runs);
        try t.expectError(error.ShaderCompile, c.get("", "main", "ps", Fake.compile));
    }
    {
        var c: Cache = .{ .gpa = t.allocator, .dir = dir };
        defer c.deinit();
        try t.expectEqualStrings("src|main|ps", try c.get("src", "main", "ps", Fake.compile));
        try t.expectEqual(@as(usize, 2), Fake.runs);
    }
    // Cut short, and a byte changed.
    for ([_][]const u8{ "MZS1", "MZS1\x00\x00\x00\x00\x00\x00\x00\x00src|main|ps" }) |bad| {
        var c: Cache = .{ .gpa = t.allocator, .dir = dir };
        defer c.deinit();
        const path = c.pathOf(keyOf("src", "main", "ps")).?;
        defer t.allocator.free(path);
        try std.Io.Dir.cwd().writeFile(t.io, .{ .sub_path = path, .data = bad });
        const before = Fake.runs;
        try t.expectEqualStrings("src|main|ps", try c.get("src", "main", "ps", Fake.compile));
        try t.expectEqual(before + 1, Fake.runs);
    }
}
