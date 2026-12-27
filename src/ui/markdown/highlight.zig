//! A small highlighter for code blocks: keywords, strings, numbers,
//! comments, functions and types of Zig, JavaScript and TypeScript, Go,
//! Python, JSON and shell, a line at a time from the state the line
//! before left (in a block comment, in a multiline string), so that a
//! block streaming in highlights only its new lines.
const std = @import("std");
const types = @import("../types.zig");
const Color = types.Color;
const Span = types.Span;

pub const Language = struct {
    keywords: []const []const u8,
    /// Constants and builtin values (true, null, nil, None).
    constants: []const []const u8 = &.{},
    line_comment: []const u8 = "",
    block_comment: bool = false,
    /// Quotes of strings on one line; `multiline` quotes may go on.
    quotes: []const u8 = "\"'",
    multiline: u8 = 0,
    /// Python's triple quotes.
    triple: bool = false,
    /// Zig's @builtins, shell's $variables.
    sigil: u8 = 0,
    /// JSON: a string before a colon is a key.
    keys: bool = false,
    /// A block comment's delimiters other than C's `/*` and `*/`:
    /// Haskell's `{-` `-}`, OCaml's `(*` `*)`, Lua's `--[[` `]]`.
    block: ?[2][]const u8 = null,
    /// Tags and attributes (HTML, XML, Vue), Markdown's marks, or a
    /// diff's lines, rather than code (`highlight_markup.zig`).
    mode: enum { code, markup, markdown, diff } = .code,
    /// More line comments than `line_comment` (the fallback's `#`, `--`).
    more_comments: []const []const u8 = &.{},
    /// Backslash escapes in strings (`\n`, `\x41`, `\u{1F600}`).
    escapes: bool = true,
    /// What a string interpolates: `${x}` (JavaScript's backticks), `$x`
    /// and `${x}` (shell, Kotlin, Dart), `#{x}` (Ruby, Elixir); `{x}`,
    /// Python's f-strings', comes of their prefix.
    interp: enum { none, dollar_brace, dollar, hash_brace, brace } = .none,
    /// `@name` decorators and annotations (Python, TypeScript, Java).
    decorators: bool = false,
    /// `#include`, `#define` and `#[attr]` at a line's start.
    preproc: bool = false,
    /// Rust's lifetimes (`'a`), raw strings (`r#"…"#`) and macros (`name!`).
    rustlike: bool = false,
    /// Every heuristic at once: the fallback for languages without one.
    auto: bool = false,
};

/// A language's block comment delimiters, if it has block comments.
pub fn blockOf(lang: *const Language) ?[2][]const u8 {
    if (lang.block) |b| return b;
    return if (lang.block_comment) .{ "/*", "*/" } else null;
}

const zig: Language = .{
    .keywords = &.{ "const", "var", "fn", "pub", "return", "if", "else", "while", "for", "switch", "break", "continue", "defer", "errdefer", "try", "catch", "orelse", "and", "or", "struct", "enum", "union", "error", "comptime", "inline", "test", "unreachable", "extern", "export", "packed", "align", "noinline", "threadlocal", "usingnamespace", "anytype", "opaque", "suspend", "resume", "nosuspend", "volatile", "allowzero", "linksection", "callconv" },
    .constants = &.{ "true", "false", "null", "undefined", "void", "bool", "u8", "u16", "u32", "u64", "usize", "i8", "i16", "i32", "i64", "isize", "f32", "f64", "type", "anyerror", "noreturn" },
    .line_comment = "//",
    .sigil = '@',
};
const js: Language = .{
    .interp = .dollar_brace,
    .decorators = true,
    .keywords = &.{ "const", "let", "var", "function", "return", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "new", "delete", "typeof", "instanceof", "in", "of", "class", "extends", "super", "this", "import", "export", "from", "as", "async", "await", "yield", "try", "catch", "finally", "throw", "interface", "type", "enum", "implements", "private", "public", "protected", "readonly", "static", "declare", "namespace", "keyof", "satisfies" },
    .constants = &.{ "true", "false", "null", "undefined", "NaN", "Infinity", "string", "number", "boolean", "any", "unknown", "never", "void", "object" },
    .line_comment = "//",
    .block_comment = true,
    .multiline = '`',
};
const go: Language = .{
    .keywords = &.{ "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select", "struct", "switch", "type", "var" },
    .constants = &.{ "true", "false", "nil", "iota", "string", "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr", "byte", "rune", "float32", "float64", "bool", "error", "any" },
    .line_comment = "//",
    .block_comment = true,
    .multiline = '`',
};
const python: Language = .{
    .decorators = true,
    .keywords = &.{ "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield", "match", "case" },
    .constants = &.{ "True", "False", "None", "self", "int", "str", "float", "bool", "list", "dict", "set", "tuple" },
    .line_comment = "#",
    .triple = true,
};
const json: Language = .{ .keywords = &.{}, .constants = &.{ "true", "false", "null" }, .quotes = "\"", .keys = true };
const shell: Language = .{
    .interp = .dollar,
    .keywords = &.{ "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until", "case", "esac", "function", "return", "export", "local", "readonly", "source", "alias", "unset", "set" },
    .constants = &.{ "true", "false" },
    .line_comment = "#",
    .sigil = '$',
};

/// The language of a fence's info string, if it is one of these.
pub fn language(name: []const u8) ?*const Language {
    const Entry = struct { []const u8, *const Language };
    const names = [_]Entry{
        .{ "zig", &zig },       .{ "js", &js },      .{ "javascript", &js }, .{ "jsx", &js },     .{ "ts", &js },     .{ "typescript", &js },
        .{ "tsx", &js },        .{ "mjs", &js },     .{ "go", &go },         .{ "golang", &go },  .{ "py", &python }, .{ "python", &python },
        .{ "json", &json },     .{ "jsonc", &json }, .{ "sh", &shell },      .{ "bash", &shell }, .{ "zsh", &shell }, .{ "shell", &shell },
        .{ "console", &shell },
    };
    for (names) |e| if (std.ascii.eqlIgnoreCase(e[0], name)) return e[1];
    return @import("highlight_langs.zig").language(name);
}

/// The language of a fence's info string: its own, the fallback's
/// (`highlight_langs.auto`) for any other name of code, or none for no
/// name and for text that isn't code (`text`, `log`, `csv`, `output`).
pub fn languageOrAuto(name_in: []const u8) ?*const Language {
    const name = std.mem.trim(u8, name_in, " \t");
    if (name.len == 0) return null;
    if (language(name)) |l| return l;
    const plain = [_][]const u8{ "text", "txt", "plain", "plaintext", "log", "logs", "csv", "tsv", "raw", "none", "output", "out", "ansi", "stdout", "stderr", "terminal", "math", "latex-output", "nohighlight", "no-highlight" };
    for (plain) |p| if (std.ascii.eqlIgnoreCase(p, name)) return null;
    return &@import("highlight_langs.zig").auto;
}

pub const Colors = struct {
    keyword: Color,
    string: Color,
    number: Color,
    comment: Color,
    function: Color,
    type: Color,
    key: Color,
    /// The parts that fall back to another's color when not given, as a
    /// theme's `string.escape` falls back to `string`: escapes in strings
    /// and the marks of interpolation, decorators and directives, and
    /// members after a dot.
    escape: ?Color = null,
    attribute: ?Color = null,
    property: ?Color = null,

    pub fn escapeColor(c: Colors) Color {
        return c.escape orelse c.string;
    }
    pub fn attributeColor(c: Colors) Color {
        return c.attribute orelse c.type;
    }
    pub fn propertyColor(c: Colors) Color {
        return c.property orelse c.key;
    }

    pub fn of(dark: bool) Colors {
        return if (dark) .{
            .keyword = .hex(0xc678dd),
            .string = .hex(0x98c379),
            .number = .hex(0xd19a66),
            .comment = .hex(0x7f848e),
            .function = .hex(0x61afef),
            .type = .hex(0xe5c07b),
            .key = .hex(0xe06c75),
            .escape = .hex(0x56b6c2),
            .attribute = .hex(0xe5c07b),
            .property = .hex(0xe06c75),
        } else .{
            .keyword = .hex(0xa626a4),
            .string = .hex(0x50a14f),
            .number = .hex(0x986801),
            .comment = .hex(0x8e8f96),
            .function = .hex(0x4078f2),
            .type = .hex(0xc18401),
            .key = .hex(0xe45649),
            .escape = .hex(0x0184bc),
            .attribute = .hex(0xc18401),
            .property = .hex(0xe45649),
        };
    }
};

/// What a line leaves open for the next: nothing, a block comment, or a
/// string going on (in backticks, or Python's triple quotes); in markup,
/// a comment, a tag's attributes, a script or a style (and what their
/// code leaves open); in Markdown, a fenced block of code.
pub const State = enum(u8) {
    none,
    comment,
    backtick,
    triple_double,
    triple_single,
    markup_comment,
    markup_tag,
    markup_script,
    markup_script_comment,
    markup_script_backtick,
    markup_style,
    markup_style_comment,
    md_fence,
    /// Rust's raw strings going on, closed by `"` and that many `#`s.
    raw0,
    raw1,
    raw2,
    raw3,
};

pub const H = struct {
    gpa: std.mem.Allocator,
    out: *std.ArrayList(Span),
    base: usize,
    colors: Colors,
    /// Only the state the line leaves is wanted (`lineState`): no spans,
    /// and words are not looked up.
    state_only: bool = false,

    pub fn span(h: *H, a: usize, b: usize, color: Color, italic: bool) void {
        if (b <= a or h.state_only) return;
        h.out.append(h.gpa, .{ .start = @intCast(h.base + a), .end = @intCast(h.base + b), .color = color, .italic = italic }) catch {};
    }
};

/// Highlights one line, its spans offset by `base`; returns the state it leaves.
pub fn line(gpa: std.mem.Allocator, lang: *const Language, s: []const u8, state_in: State, base: usize, colors: Colors, out: *std.ArrayList(Span)) State {
    var h: H = .{ .gpa = gpa, .out = out, .base = base, .colors = colors };
    return switch (lang.mode) {
        .code => @import("highlight_code.zig").line(&h, lang, s, state_in),
        else => @import("highlight_markup.zig").line(gpa, lang, s, state_in, base, colors, out),
    };
}

/// The state one line leaves, as `line` returns it, without its spans:
/// what the code editor finds for the lines before those it shows. Of code
/// only the strings and comments are followed, not what the words are.
pub fn lineState(gpa: std.mem.Allocator, lang: *const Language, s: []const u8, state_in: State, colors: Colors, scratch: *std.ArrayList(Span)) State {
    if (lang.mode != .code) return line(gpa, lang, s, state_in, 0, colors, scratch);
    var h: H = .{ .gpa = gpa, .out = scratch, .base = 0, .colors = colors, .state_only = true };
    return @import("highlight_code.zig").line(&h, lang, s, state_in);
}

/// Highlights `code`, a line at a time, from `state`; returns what its
/// last line leaves open.
pub fn highlight(gpa: std.mem.Allocator, lang: *const Language, code: []const u8, state_in: State, base: usize, colors: Colors, out: *std.ArrayList(Span)) State {
    var state = state_in;
    var start: usize = 0;
    while (start <= code.len) {
        const e = std.mem.indexOfScalarPos(u8, code, start, '\n') orelse code.len;
        state = line(gpa, lang, code[start..e], state, base + start, colors, out);
        start = e + 1;
    }
    return state;
}

test "highlight" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(Span) = .empty;
    defer out.deinit(gpa);
    const colors = Colors.of(false);
    const st = highlight(gpa, language("zig").?, "const x = @import(\"std\"); // hi\nfn f() u8 { return 42; }", .none, 0, colors, &out);
    try std.testing.expectEqual(State.none, st);
    try std.testing.expect(out.items.len >= 7);
    try std.testing.expectEqual(colors.keyword, out.items[0].color.?);
    try std.testing.expectEqual(@as(u32, 5), out.items[0].end);
    out.clearRetainingCapacity();
    try std.testing.expectEqual(State.comment, highlight(gpa, language("go").?, "x /* a", .none, 0, colors, &out));
    out.clearRetainingCapacity();
    try std.testing.expectEqual(State.triple_double, highlight(gpa, language("python").?, "s = \"\"\"doc", .none, 0, colors, &out));
    out.clearRetainingCapacity();
    _ = highlight(gpa, language("json").?, "{\"a\": 1}", .none, 0, colors, &out);
    try std.testing.expectEqual(colors.key, out.items[0].color.?);
    try std.testing.expect(language("rust") != null); // highlight_langs.zig
    try std.testing.expect(language("cobol") == null);
}
