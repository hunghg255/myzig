//! The fonts installed: found in the system's font folders once, each
//! face known by its family, weight, italics and width, and loaded when
//! first used. Matching a style picks the family's nearest face; a
//! character a font lacks is found in the fallback families, then in any
//! face that has it.
const std = @import("std");
const builtin = @import("builtin");
const font = @import("font.zig");
const lang = @import("../text_lang.zig");

pub const Face = struct {
    path: []const u8,
    index: u32,
    style: font.Style,
};

const Loaded = struct {
    data: []u8,
    font: font.Font,
};

/// Families tried when the theme names none (or one not installed).
const sans = [_][]const u8{ "Inter", "Geist", "Segoe UI", "Noto Sans", "Cantarell", "Ubuntu", "DejaVu Sans", "Liberation Sans", "Arial", "Helvetica" };
const monos = [_][]const u8{ "JetBrains Mono", "Geist Mono", "Cascadia Mono", "Consolas", "Noto Sans Mono", "DejaVu Sans Mono", "Ubuntu Mono", "Liberation Mono", "Menlo", "Courier New" };
/// Where characters a font lacks are looked for first.
const fallbacks = [_][]const u8{ "Noto Sans", "DejaVu Sans", "Segoe UI Symbol", "Noto Sans Symbols", "Noto Sans Symbols2", "Arial Unicode MS", "Symbola" };
/// CJK families by the language whose glyph forms they draw (those with
/// TrueType outlines are read; CFF ones, such as most of Noto Sans CJK and
/// Source Han Sans, are skipped where they fail to load). The text's
/// language's come first (`text_lang.zig`).
const groups = [_]lang.Cjk{ .ja, .zh_hans, .zh_hant, .ko };
const CjkFace = struct { face: u32, group: lang.Cjk };
const cjk_families = [_][]const []const u8{
    &.{ "Noto Sans JP", "Noto Sans CJK JP", "Source Han Sans JP", "Yu Gothic", "Yu Gothic UI", "Meiryo", "MS Gothic", "Hiragino Sans", "Hiragino Kaku Gothic ProN", "IPAexGothic", "IPAGothic", "IPAPGothic", "TakaoGothic", "VL Gothic" },
    &.{ "Noto Sans SC", "Noto Sans CJK SC", "Source Han Sans SC", "Microsoft YaHei", "Microsoft YaHei UI", "PingFang SC", "SimHei", "SimSun", "WenQuanYi Zen Hei", "WenQuanYi Micro Hei", "Droid Sans Fallback" },
    &.{ "Noto Sans TC", "Noto Sans CJK TC", "Source Han Sans TC", "Microsoft JhengHei", "Microsoft JhengHei UI", "PingFang TC", "MingLiU", "PMingLiU" },
    &.{ "Noto Sans KR", "Noto Sans CJK KR", "Source Han Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "NanumGothic", "UnDotum", "Gulim" },
};

extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;

fn env(name: [*:0]const u8) ?[]const u8 {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return null;
    const v = getenv(name) orelse return null;
    return std.mem.span(v);
}

pub const Db = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    faces: std.ArrayList(Face) = .empty,
    loaded: std.AutoHashMapUnmanaged(u32, *Loaded) = .empty,
    scanned: bool = false,
    /// Characters' fallback faces, found once (null: none has it).
    found: std.AutoHashMapUnmanaged(u21, ?u32) = .empty,
    /// The language whose CJK fonts are tried first, and the face the
    /// last CJK character was found in.
    cjk: lang.Cjk = .none,
    /// The installed CJK families' faces, in the order they are tried.
    cjk_faces: std.ArrayList(CjkFace) = .empty,
    cjk_ready: bool = false,
    cjk_weight: u16 = 0,

    pub fn init(gpa: std.mem.Allocator, io: std.Io) Db {
        return .{ .gpa = gpa, .io = io };
    }

    pub fn deinit(db: *Db) void {
        for (db.faces.items) |f| db.gpa.free(f.path);
        db.faces.deinit(db.gpa);
        var it = db.loaded.valueIterator();
        while (it.next()) |l| {
            db.gpa.free(l.*.data);
            db.gpa.destroy(l.*);
        }
        db.loaded.deinit(db.gpa);
        db.found.deinit(db.gpa);
        db.cjk_faces.deinit(db.gpa);
    }

    /// Adds the faces of the fonts in the system's font folders.
    pub fn scan(db: *Db) void {
        if (db.scanned) return;
        db.scanned = true;
        var buf: [1024]u8 = undefined;
        switch (builtin.os.tag) {
            .windows => {
                db.scanDir("C:\\Windows\\Fonts");
                // Under Wine, the Linux system's fonts are on drive Z:.
                if (db.faces.items.len < 8) db.scanDir("Z:\\usr\\share\\fonts");
            },
            .macos => {
                for ([_][]const u8{ "/System/Library/Fonts", "/Library/Fonts" }) |d| db.scanDir(d);
                if (env("HOME")) |home| db.scanDir(std.fmt.bufPrint(&buf, "{s}/Library/Fonts", .{home}) catch return);
            },
            else => {
                for ([_][]const u8{ "/usr/share/fonts", "/usr/local/share/fonts" }) |d| db.scanDir(d);
                if (env("HOME")) |home| {
                    db.scanDir(std.fmt.bufPrint(&buf, "{s}/.local/share/fonts", .{home}) catch return);
                    db.scanDir(std.fmt.bufPrint(&buf, "{s}/.fonts", .{home}) catch return);
                }
            },
        }
    }

    pub fn scanDir(db: *Db, path: []const u8) void {
        var dir = std.Io.Dir.cwd().openDir(db.io, path, .{ .iterate = true }) catch return;
        defer dir.close(db.io);
        var walker = dir.walk(db.gpa) catch return;
        defer walker.deinit();
        while (walker.next(db.io) catch null) |e| {
            if (e.kind != .file and e.kind != .sym_link) continue;
            const ext = std.fs.path.extension(e.basename);
            if (!std.ascii.eqlIgnoreCase(ext, ".ttf") and !std.ascii.eqlIgnoreCase(ext, ".ttc")) continue;
            var full: [1024]u8 = undefined;
            const p = std.fmt.bufPrint(&full, "{s}{c}{s}", .{ path, std.fs.path.sep, e.path }) catch continue;
            db.addFile(p);
        }
    }

    /// Reads a file's faces' styles, touching only the tables they need.
    pub fn addFile(db: *Db, path: []const u8) void {
        var file = std.Io.Dir.cwd().openFile(db.io, path, .{}) catch return;
        defer file.close(db.io);
        const len = file.length(db.io) catch return;
        if (len < 12 or len > 256 << 20) return;
        // Untouched pages of an anonymous mapping cost nothing: the
        // tables read land at their offsets, the rest stays unread.
        const data = std.heap.page_allocator.alloc(u8, @intCast(len)) catch return;
        defer std.heap.page_allocator.free(data);
        _ = file.readPositionalAll(db.io, data[0..@min(len, 64 * 1024)], 0) catch return;
        for (0..font.faces(data)) |i| {
            const t = font.Tables.read(data, i) catch continue;
            inline for (.{ "head", "os2", "name" }) |name| {
                const off = @field(t, name);
                const want: usize = if (std.mem.eql(u8, name, "name")) t.name_len else 100;
                if (off != 0 and off < len) _ = file.readPositionalAll(db.io, data[off..@min(len, off + want)], off) catch {};
            }
            const style = font.Style.read(data, t);
            if (style.family_len == 0) continue;
            const owned = db.gpa.dupe(u8, path) catch return;
            db.faces.append(db.gpa, .{ .path = owned, .index = @intCast(i), .style = style }) catch db.gpa.free(owned);
        }
    }

    /// The face of `family` nearest `weight` and `italic`, null when the
    /// family has none.
    pub fn family(db: *Db, name: []const u8, weight: u16, italic: bool) ?u32 {
        db.scan();
        var best: ?u32 = null;
        var best_score: u32 = std.math.maxInt(u32);
        for (db.faces.items, 0..) |f, i| {
            if (!std.ascii.eqlIgnoreCase(f.style.name(), name)) continue;
            const dw: u32 = @abs(@as(i32, f.style.weight) - @as(i32, weight));
            const score = dw + @as(u32, if (f.style.italic != italic) 1000 else 0);
            if (score < best_score) {
                best_score = score;
                best = @intCast(i);
            }
        }
        return best;
    }

    /// The face for a style: its family if installed, else the first
    /// installed of the defaults.
    pub fn match(db: *Db, name: ?[]const u8, weight: u16, italic: bool, mono: bool) ?u32 {
        if (name) |n| if (db.family(n, weight, italic)) |f| return f;
        for (if (mono) &monos else &sans) |n| if (db.family(n, weight, italic)) |f| return f;
        db.scan();
        for (db.faces.items, 0..) |f, i| if (f.style.mono == mono) return @intCast(i);
        return if (db.faces.items.len > 0) 0 else null;
    }

    /// A face's font, loaded on first use (null if it cannot be read).
    pub fn load(db: *Db, face: u32) ?*const font.Font {
        if (db.loaded.get(face)) |l| return &l.font;
        const f = db.faces.items[face];
        const data = std.Io.Dir.cwd().readFileAlloc(db.io, f.path, db.gpa, .limited(256 << 20)) catch return null;
        const parsed = font.Font.init(data, f.index) catch {
            db.gpa.free(data);
            return null;
        };
        const l = db.gpa.create(Loaded) catch {
            db.gpa.free(data);
            return null;
        };
        l.* = .{ .data = data, .font = parsed };
        l.font.data = l.data;
        db.loaded.put(db.gpa, face, l) catch {};
        return &l.font;
    }

    /// Tries the CJK fonts of `c` first; characters are looked for again.
    pub fn setLanguage(db: *Db, c: lang.Cjk) void {
        if (c == db.cjk) return;
        db.cjk = c;
        db.cjk_ready = false;
        db.found.clearRetainingCapacity();
    }

    /// A face that has `cp`, for text its font lacks.
    pub fn fallback(db: *Db, cp: u21, weight: u16) ?u32 {
        if (db.found.get(cp)) |f| return f;
        const f = db.findFallback(cp, weight);
        db.found.put(db.gpa, cp, f) catch {};
        return f;
    }

    fn findFallback(db: *Db, cp: u21, weight: u16) ?u32 {
        if (isCjk(cp)) if (db.findCjk(cp, weight)) |face| return face;
        for (fallbacks) |n| if (db.family(n, weight, false)) |face| {
            if (db.load(face)) |f| if (f.glyphIndex(cp) != 0) return face;
        };
        // Any face at all: the loaded first, then the rest.
        var it = db.loaded.iterator();
        while (it.next()) |e| if (e.value_ptr.*.font.glyphIndex(cp) != 0) return e.key_ptr.*;
        // Read, checked and let go unless it has it; a few dozen at most.
        var tries: usize = 0;
        for (0..db.faces.items.len) |i| {
            if (tries >= 48) break;
            if (db.loaded.contains(@intCast(i))) continue;
            if (i > 0 and std.mem.eql(u8, db.faces.items[i - 1].style.name(), db.faces.items[i].style.name())) continue;
            tries += 1;
            const face = db.faces.items[i];
            const data = std.Io.Dir.cwd().readFileAlloc(db.io, face.path, db.gpa, .limited(256 << 20)) catch continue;
            defer db.gpa.free(data);
            const f = font.Font.init(data, face.index) catch continue;
            if (f.glyphIndex(cp) != 0) return @intCast(i);
        }
        return null;
    }

    /// A CJK font that has `cp`: the language's families first, then the
    /// others' (their faces nearest `weight`, found once, and those that
    /// cannot be read dropped).
    fn findCjk(db: *Db, cp: u21, weight: u16) ?u32 {
        if (!db.cjk_ready or db.cjk_weight != weight) db.orderCjk(weight);
        // Kana are Japanese, hangul Korean, bopomofo Chinese (traditional),
        // whatever the language: their fonts first.
        const own = lang.scriptLang(cp);
        for (0..2) |pass| {
            if (pass == 0 and own == .none) continue;
            var i: usize = 0;
            while (i < db.cjk_faces.items.len) {
                const e = db.cjk_faces.items[i];
                if (pass == 0 and e.group != own) {
                    i += 1;
                    continue;
                }
                const f = db.load(e.face) orelse {
                    _ = db.cjk_faces.orderedRemove(i);
                    continue;
                };
                if (f.glyphIndex(cp) != 0) return e.face;
                i += 1;
            }
        }
        return null;
    }

    fn orderCjk(db: *Db, weight: u16) void {
        db.cjk_ready = true;
        db.cjk_weight = weight;
        db.cjk_faces.clearRetainingCapacity();
        const first: usize = switch (db.cjk) {
            .none, .ja => 0,
            .zh_hans => 1,
            .zh_hant => 2,
            .ko => 3,
        };
        for (0..cjk_families.len) |k| {
            const g = if (k == 0) first else if (k <= first) k - 1 else k;
            for (cjk_families[g]) |n| if (db.family(n, weight, false)) |face| {
                for (db.cjk_faces.items) |e| {
                    if (e.face == face) break;
                } else db.cjk_faces.append(db.gpa, .{ .face = face, .group = groups[g] }) catch return;
            };
        }
    }
};

/// Han, kana, hangul, bopomofo, CJK symbols and fullwidth forms.
fn isCjk(cp: u21) bool {
    return switch (cp) {
        0x1100...0x11ff, 0x2e80...0x9fff, 0xa960...0xa97f, 0xac00...0xd7ff, 0xf900...0xfaff, 0xfe30...0xfe4f, 0xff00...0xffef, 0x20000...0x3ffff => true,
        else => false,
    };
}

test "CJK families: the language's first" {
    var db = Db.init(std.testing.allocator, std.Io.Threaded.global_single_threaded.io());
    defer db.deinit();
    db.scanned = true;
    db.setLanguage(.ko);
    try std.testing.expectEqual(lang.Cjk.ko, db.cjk);
    // No fonts: none found, and nothing breaks.
    try std.testing.expect(db.fallback(0x65e5, 400) == null);
    try std.testing.expect(isCjk(0x65e5) and isCjk(0xac00) and !isCjk('a'));
}
