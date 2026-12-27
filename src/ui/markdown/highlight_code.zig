//! The highlighter's code, a line at a time from the state the line before
//! left: comments, strings (their escapes and interpolations), numbers,
//! keywords, constants, functions, types, members after a dot, decorators
//! and directives, and Rust's lifetimes, raw strings and macros.
//!
//! With `auto`, the heuristics of every language at once, for code in a
//! language without a lexer of its own: after the fallback lexer of Pierre's
//! Highlights (`rune-highlights`' `auto.rs`, MIT): `//`, `#` and `--`
//! comments where they can only be comments, `#include` and `#[attr]`
//! rather than comments, `#fff` a color, `'a` a lifetime unless a quote
//! closes it.
//!
//! Every scan is linear in the line: a search that finds no closing brace
//! is not made again from further on (`Watermark`).
const std = @import("std");
const hl = @import("highlight.zig");
const Language = hl.Language;
const State = hl.State;
const H = hl.H;
const Interp = @FieldType(Language, "interp");

fn identStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 0x80;
}

fn identChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80;
}

/// Whether `w` is one of `list`. Every identifier of a line is looked up
/// in the language's keywords and constants (some 60 words), so the length
/// and first byte are compared before the rest: a call of `mem.eql` for
/// each word took most of the time of tokenizing a long file.
fn contains(list: []const []const u8, w: []const u8) bool {
    if (w.len == 0) return false;
    for (list) |k| {
        if (k.len == w.len and k[0] == w[0] and std.mem.eql(u8, k[1..], w[1..])) return true;
    }
    return false;
}

/// Where a search for a closing byte found none: one from as far or further
/// finds none either.
const Watermark = struct {
    none_from: [2]usize = @splat(std.math.maxInt(usize)),

    fn find(w: *Watermark, s: []const u8, from: usize, close: u8) ?usize {
        const k: usize = if (close == '}') 0 else 1;
        if (from >= w.none_from[k]) return null;
        var depth: usize = 0;
        var j = from;
        while (j < s.len) : (j += 1) {
            if (close == '}' and s[j] == '{') depth += 1;
            if (s[j] == close) {
                if (depth == 0) return j;
                depth -= 1;
            }
        }
        w.none_from[k] = from;
        return null;
    }
};

/// The bytes of the escape at `j` (a backslash), whole code points.
fn escapeLen(s: []const u8, j: usize) usize {
    if (j + 1 >= s.len) return 1;
    const n = s[j + 1];
    var k = j + 2;
    switch (n) {
        'x' => {
            while (k < s.len and k < j + 4 and std.ascii.isHex(s[k])) k += 1;
        },
        'u', 'U' => if (k < s.len and s[k] == '{') {
            while (k < s.len and s[k] != '}' and k < j + 14) k += 1;
            if (k < s.len and s[k] == '}') k += 1;
        } else {
            const most: usize = if (n == 'u') 4 else 8;
            while (k < s.len and k < j + 2 + most and std.ascii.isHex(s[k])) k += 1;
        },
        '0'...'7' => {
            while (k < s.len and k < j + 4 and s[k] >= '0' and s[k] <= '7') k += 1;
        },
        0x80...0xff => k = @min(s.len, j + 1 + (std.unicode.utf8ByteSequenceLength(n) catch 1)),
        else => {},
    }
    return k - j;
}

const Lexer = struct {
    h: *H,
    lang: *const Language,
    s: []const u8,
    marks: Watermark = .{},
    /// Interpolations in interpolations: as deep as `max_depth`, then text.
    depth: u8 = 0,

    /// The string from `start` (its opening quote and prefix) whose body
    /// begins at `from`, to its `close`: its escapes, if `escapes`, and its
    /// interpolations. The end past `close`, or null when the line ends first.
    fn body(l: *Lexer, start: usize, from: usize, close: []const u8, escapes: bool, interp: Interp) ?usize {
        const s = l.s;
        const c = l.h.colors;
        var run = start;
        var j = from;
        while (j < s.len) {
            if (std.mem.startsWith(u8, s[j..], close)) {
                l.h.span(run, j + close.len, c.string, false);
                return j + close.len;
            }
            const ch = s[j];
            if (ch == '\\') {
                const n = escapeLen(s, j);
                if (escapes) {
                    l.h.span(run, j, c.string, false);
                    l.h.span(j, j + n, c.escapeColor(), false);
                    run = j + n;
                }
                j += n;
                continue;
            }
            const opens: usize = switch (interp) {
                .none => 0,
                .dollar_brace, .dollar => if (ch == '$' and j + 1 < s.len and s[j + 1] == '{') 2 else 0,
                .hash_brace => if (ch == '#' and j + 1 < s.len and s[j + 1] == '{') 2 else 0,
                .brace => if (ch == '{' and j + 1 < s.len and s[j + 1] == '{') {
                    j += 2;
                    continue;
                } else if (ch == '{') 1 else 0,
            };
            if (opens > 0) {
                l.h.span(run, j, c.string, false);
                const inner = j + opens;
                // One that never closes, or too deep: the rest is text.
                const after = (if (l.depth < max_depth) l.marks.find(s, inner, '}') else null) orelse {
                    l.h.span(j, s.len, c.string, false);
                    return null;
                };
                l.h.span(j, inner, c.escapeColor(), false);
                // The code between, in the language: Python's `{x!r:>10}` too.
                var sub: H = l.h.*;
                sub.base += inner;
                _ = lineAt(&sub, l.lang, s[inner..after], .none, l.depth + 1);
                l.h.span(after, after + 1, c.escapeColor(), false);
                j = after + 1;
                run = j;
                continue;
            }
            if (interp == .dollar and ch == '$' and j + 1 < s.len and identStart(s[j + 1])) {
                var k = j + 1;
                while (k < s.len and identChar(s[k])) k += 1;
                l.h.span(run, j, c.string, false);
                l.h.span(j, k, c.key, false);
                j = k;
                run = k;
                continue;
            }
            j += 1;
        }
        l.h.span(run, s.len, c.string, false);
        return null;
    }

    /// A Rust raw string from `start`, its `hashes` after the `r`: where it
    /// ends, or the state that goes on.
    fn raw(l: *Lexer, start: usize, from: usize, hashes: usize) union(enum) { end: usize, open: State } {
        var close: [5]u8 = @splat('#');
        close[0] = '"';
        const n = @min(hashes, 3);
        const e = std.mem.indexOfPos(u8, l.s, from, close[0 .. n + 1]) orelse {
            l.h.span(start, l.s.len, l.h.colors.string, false);
            return .{ .open = @fromBackingInt(@intCast(@backingInt(State.raw0) + n)) };
        };
        l.h.span(start, e + n + 1, l.h.colors.string, false);
        return .{ .end = e + n + 1 };
    }
};

fn lineCommentAt(m: []const u8, s: []const u8, i: usize, strict: bool) bool {
    // The first byte first: this runs at every token of every line.
    if (m.len == 0 or s[i] != m[0] or !std.mem.startsWith(u8, s[i..], m)) return false;
    if (m[0] == '#') return i == 0 or s[i - 1] == ' ' or s[i - 1] == '\t';
    // `x--` and `--flag` aren't comments.
    if (strict and m[0] == '-') {
        if (i > 0 and (identChar(s[i - 1]) or s[i - 1] == ')' or s[i - 1] == ']')) return false;
        return i + 2 >= s.len or std.mem.indexOfScalar(u8, " \t-!|", s[i + 2]) != null;
    }
    return true;
}

/// A directive at `i`: `#include`, `#[derive(…)]`, `#![…]`; its end.
fn directive(s: []const u8, i: usize) ?usize {
    for (s[0..i]) |b| if (b != ' ' and b != '\t') return null;
    var j = i + 1;
    if (j < s.len and s[j] == '!') j += 1;
    if (j < s.len and s[j] == '[') {
        var depth: usize = 0;
        while (j < s.len) : (j += 1) {
            if (s[j] == '[') depth += 1;
            if (s[j] == ']') {
                depth -= 1;
                if (depth == 0) return j + 1;
            }
        }
        return s.len;
    }
    j = i + 1;
    while (j < s.len and s[j] == ' ') j += 1;
    const w0 = j;
    while (j < s.len and std.ascii.isAlphabetic(s[j])) j += 1;
    const words = [_][]const u8{ "include", "define", "undef", "if", "ifdef", "ifndef", "elif", "else", "endif", "pragma", "error", "warning", "import", "region", "endregion", "line", "available" };
    return if (contains(&words, s[w0..j])) j else null;
}

/// `#fff`, `#ff8800`, `#ff880080`: a color, not a comment; its end.
fn hexColor(s: []const u8, i: usize) ?usize {
    var j = i + 1;
    while (j < s.len and std.ascii.isHex(s[j])) j += 1;
    const n = j - i - 1;
    if (j < s.len and identChar(s[j])) return null;
    return if (n == 3 or n == 4 or n == 6 or n == 8) j else null;
}

fn number(s: []const u8, i: usize) usize {
    var j = i + 1;
    if (s[i] == '0' and j < s.len and std.mem.indexOfScalar(u8, "xXbBoO", s[j]) != null) {
        j += 1;
        while (j < s.len and (std.ascii.isHex(s[j]) or s[j] == '_')) j += 1;
    } else {
        while (j < s.len and (std.ascii.isDigit(s[j]) or s[j] == '_')) j += 1;
        // A fraction: not `1..10`, not `x.0.y`'s method.
        if (j + 1 < s.len and s[j] == '.' and std.ascii.isDigit(s[j + 1])) {
            j += 1;
            while (j < s.len and (std.ascii.isDigit(s[j]) or s[j] == '_')) j += 1;
        }
        if (j + 1 < s.len and (s[j] == 'e' or s[j] == 'E')) {
            const sign: usize = if (s[j + 1] == '+' or s[j + 1] == '-') 1 else 0;
            if (j + 1 + sign < s.len and std.ascii.isDigit(s[j + 1 + sign])) {
                j += 1 + sign;
                while (j < s.len and std.ascii.isDigit(s[j])) j += 1;
            }
        }
    }
    // Its suffix: `u32`, `f`, `L`, `n`.
    while (j < s.len and identChar(s[j])) j += 1;
    return j;
}

fn allCaps(w: []const u8) bool {
    if (w.len < 2) return false;
    var letter = false;
    for (w) |b| {
        if (std.ascii.isLower(b) or b >= 0x80) return false;
        if (std.ascii.isUpper(b)) letter = true;
    }
    return letter;
}

const max_depth = 4;

/// Highlights one line of code from `state_in`; returns the state it leaves.
pub fn line(h: *H, lang: *const Language, s: []const u8, state_in: State) State {
    return lineAt(h, lang, s, state_in, 0);
}

fn lineAt(h: *H, lang: *const Language, s: []const u8, state_in: State, depth: u8) State {
    const c = h.colors;
    var l: Lexer = .{ .h = h, .lang = lang, .s = s, .depth = depth };
    var i: usize = 0;
    var state = state_in;
    const auto = lang.auto;
    const block: ?[2][]const u8 = hl.blockOf(lang);
    const rustlike = lang.rustlike or auto;
    const backtick_escapes = lang.interp == .dollar_brace;
    const triple_escapes = lang.interp != .dollar;
    const triple_interp: Interp = if (lang.interp == .dollar) .dollar else .none;
    // What the line before left open.
    switch (state) {
        .none => {},
        .comment => {
            const close = if (block) |b| b[1] else "*/";
            const e = std.mem.indexOf(u8, s, close) orelse {
                h.span(0, s.len, c.comment, true);
                return state;
            };
            h.span(0, e + close.len, c.comment, true);
            i = e + close.len;
            state = .none;
        },
        .backtick => {
            i = l.body(0, 0, "`", backtick_escapes, if (backtick_escapes) lang.interp else .none) orelse return state;
            state = .none;
        },
        .triple_double, .triple_single => {
            const close = if (state == .triple_double) "\"\"\"" else "'''";
            i = l.body(0, 0, close, triple_escapes, triple_interp) orelse return state;
            state = .none;
        },
        .raw0, .raw1, .raw2, .raw3 => switch (l.raw(0, 0, @backingInt(state) - @backingInt(State.raw0))) {
            .end => |e| {
                i = e;
                state = .none;
            },
            .open => |st| return st,
        },
        // A state of markup's, given to code: begun afresh.
        else => state = .none,
    }
    // The token before: a declaring keyword (`fn`), a member's dot.
    var after_fn = false;
    while (i < s.len) {
        const ch = s[i];
        const rest = s[i..];
        if (ch == ' ' or ch == '\t') {
            i += 1;
            continue;
        }
        const was_fn = after_fn;
        after_fn = false;
        if (ch == '#' and (lang.preproc or auto)) {
            if (directive(s, i)) |e| {
                h.span(i, e, c.attributeColor(), false);
                i = e;
                continue;
            }
            if (auto) if (hexColor(s, i)) |e| {
                h.span(i, e, c.number, false);
                i = e;
                continue;
            };
        }
        if (lang.line_comment.len > 0 and lineCommentAt(lang.line_comment, s, i, false)) {
            h.span(i, s.len, c.comment, true);
            return state;
        }
        for (lang.more_comments) |m| if (lineCommentAt(m, s, i, true)) {
            h.span(i, s.len, c.comment, true);
            return state;
        };
        if (block) |b| if (b[0].len > 0 and ch == b[0][0] and std.mem.startsWith(u8, rest, b[0])) {
            const e = std.mem.indexOfPos(u8, s, i + b[0].len, b[1]) orelse {
                h.span(i, s.len, c.comment, true);
                return .comment;
            };
            h.span(i, e + b[1].len, c.comment, true);
            i = e + b[1].len;
            continue;
        };
        if (lang.triple and (ch == '"' or ch == '\'') and (std.mem.startsWith(u8, rest, "\"\"\"") or std.mem.startsWith(u8, rest, "'''"))) {
            i = l.body(i, i + 3, rest[0..3], triple_escapes, triple_interp) orelse
                return if (ch == '"') .triple_double else .triple_single;
            continue;
        }
        if (lang.multiline != 0 and ch == lang.multiline) {
            i = l.body(i, i + 1, rest[0..1], backtick_escapes, if (backtick_escapes) lang.interp else .none) orelse return .backtick;
            continue;
        }
        // Rust's lifetimes and labels: `'a` that no quote closes.
        if (ch == '\'' and rustlike and i + 1 < s.len and identStart(s[i + 1])) {
            var j = i + 1;
            while (j < s.len and identChar(s[j])) j += 1;
            if (j >= s.len or s[j] != '\'') {
                h.span(i, j, c.attributeColor(), false);
                i = j;
                continue;
            }
        }
        if (std.mem.indexOfScalar(u8, lang.quotes, ch) != null) {
            const single = ch == '\'' and lang.sigil == '$';
            if (lang.keys) {
                var j = i + 1;
                while (j < s.len and s[j] != ch) : (j += 1) {
                    if (s[j] == '\\') j += 1;
                }
                const e = @min(s.len, j + 1);
                var k = e;
                while (k < s.len and s[k] == ' ') k += 1;
                if (k < s.len and s[k] == ':') {
                    h.span(i, e, c.key, false);
                    i = e;
                    continue;
                }
            }
            const interp: Interp = if (ch == '"') switch (lang.interp) {
                .dollar_brace => .none,
                else => |x| x,
            } else .none;
            i = l.body(i, i + 1, rest[0..1], lang.escapes and !single, interp) orelse s.len;
            continue;
        }
        // Zig's multiline strings: \\ to the end of the line.
        if (lang.sigil == '@' and std.mem.startsWith(u8, rest, "\\\\")) {
            h.span(i, s.len, c.string, false);
            return state;
        }
        if (std.ascii.isDigit(ch) and (i == 0 or !identChar(s[i - 1]))) {
            const j = number(s, i);
            h.span(i, j, c.number, false);
            i = j;
            continue;
        }
        if (lang.sigil != 0 and ch == lang.sigil and i + 1 < s.len and (identStart(s[i + 1]) or s[i + 1] == '{')) {
            var j = i + 1;
            if (s[j] == '{') {
                j = (std.mem.indexOfScalarPos(u8, s, j, '}') orelse s.len - 1) + 1;
            } else while (j < s.len and identChar(s[j])) j += 1;
            h.span(i, j, if (lang.sigil == '@') c.function else c.key, false);
            i = j;
            continue;
        }
        if (ch == '@' and (lang.decorators or auto) and i + 1 < s.len and identStart(s[i + 1])) {
            var j = i + 1;
            while (j < s.len and (identChar(s[j]) or (s[j] == '.' and j + 1 < s.len and identStart(s[j + 1])))) j += 1;
            h.span(i, j, c.attributeColor(), false);
            i = j;
            continue;
        }
        if (identStart(ch)) {
            var j = i + 1;
            while (j < s.len and identChar(s[j])) j += 1;
            const w = s[i..j];
            // A string's prefix: Python's f"…" r"…", Rust's r#"…"# b"…".
            if (j < s.len and (s[j] == '"' or s[j] == '\'' or s[j] == '#') and w.len <= 2) {
                var lower: [2]u8 = undefined;
                const p = std.ascii.lowerString(&lower, w);
                const is_raw = std.mem.indexOfScalar(u8, p, 'r') != null;
                const fmt = std.mem.indexOfScalar(u8, p, 'f') != null;
                const known = for (p) |b| {
                    if (std.mem.indexOfScalar(u8, "frbu", b) == null) break false;
                } else true;
                if (known and rustlike and s[j] != '\'' and (is_raw or s[j] == '"')) {
                    var k = j;
                    while (k < s.len and s[k] == '#') k += 1;
                    if (k < s.len and s[k] == '"' and (is_raw or k == j)) {
                        if (!is_raw) {
                            i = l.body(i, k + 1, "\"", true, .none) orelse s.len;
                            continue;
                        }
                        switch (l.raw(i, k + 1, k - j)) {
                            .end => |e| i = e,
                            .open => |st| return st,
                        }
                        continue;
                    }
                } else if (known and lang.triple and s[j] != '#') {
                    const q = s[j .. j + 1];
                    const tq = j + 3 <= s.len and std.mem.eql(u8, s[j .. j + 3], if (q[0] == '"') "\"\"\"" else "'''");
                    const interp: Interp = if (fmt) .brace else .none;
                    if (tq) {
                        i = l.body(i, j + 3, s[j .. j + 3], !is_raw, interp) orelse
                            return if (q[0] == '"') .triple_double else .triple_single;
                    } else i = l.body(i, j + 1, q, !is_raw, interp) orelse s.len;
                    continue;
                }
            }
            // What a word is doesn't change the state the line leaves.
            if (h.state_only) {
                i = j;
                continue;
            }
            var k = j;
            while (k < s.len and s[k] == ' ') k += 1;
            const member = i > 0 and s[i - 1] == '.' and (i < 2 or s[i - 2] != '.') and
                i >= 2 and (identChar(s[i - 2]) or s[i - 2] == ')' or s[i - 2] == ']');
            if (contains(lang.keywords, w)) {
                h.span(i, j, c.keyword, false);
                after_fn = contains(&.{ "fn", "func", "function", "def", "fun", "proc", "sub", "defp", "method" }, w);
            } else if (contains(lang.constants, w)) {
                h.span(i, j, c.number, false);
            } else if (rustlike and j + 1 < s.len and s[j] == '!' and std.mem.indexOfScalar(u8, "([{", s[j + 1]) != null) {
                // A macro: `println!(`, `vec![`.
                h.span(i, j + 1, c.function, false);
                j += 1;
            } else if (was_fn or (k < s.len and s[k] == '(')) {
                h.span(i, j, c.function, false);
            } else if (member and !lang.keys and lang.sigil != '$') {
                h.span(i, j, c.propertyColor(), false);
            } else if (std.ascii.isUpper(w[0]) and !lang.keys and lang.sigil != '$') {
                h.span(i, j, if (allCaps(w)) c.number else c.type, false);
            }
            i = j;
            continue;
        }
        i += 1;
    }
    return state;
}
