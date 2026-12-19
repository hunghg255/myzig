//! Input methods' glue to the platform (`src/linux/surface_ime.zig`,
//! `src/windows/surface_ime.zig`), linked only by apps that have text
//! input: `textField` and `textArea` call `use`, which sets `hooks`, and a
//! surface calls through them when they are set. An app without a text
//! field references none of it. macOS (`textinput.zig`, an
//! `NSTextInputClient`) and browsers (the page's text area) take input
//! methods their own way.
const builtin = @import("builtin");

/// A surface's input method calls; each takes the platform's surface.
pub const Hooks = struct {
    /// After a frame: the candidate window at the caret, and a composition
    /// whose field lost the focus dropped.
    after_frame: *const fn (surface: *anyopaque) void,
    /// Linux: a key press while composing, to the input method first; true
    /// if it took it.
    key: *const fn (surface: *anyopaque, event: *anyopaque) bool = noKey,
    /// Linux: text the input method committed outside a key press.
    commit: *const fn (surface: *anyopaque, text: []const u8) void = noCommit,
    /// Windows: the window procedure's part for input methods (null: the
    /// default's).
    message: *const fn (surface: *anyopaque, hwnd: *anyopaque, msg: u32, wp: usize, lp: isize) ?isize = noMessage,
};

fn noKey(_: *anyopaque, _: *anyopaque) bool {
    return false;
}

fn noCommit(_: *anyopaque, _: []const u8) void {}

fn noMessage(_: *anyopaque, _: *anyopaque, _: u32, _: usize, _: isize) ?isize {
    return null;
}

pub var hooks: ?*const Hooks = null;

const platform = switch (builtin.os.tag) {
    .linux => @import("../linux/surface_ime.zig"),
    .windows => @import("../windows/surface_ime.zig"),
    else => struct {},
};

/// A text field is shown: the platform's input methods are wanted.
pub fn use() void {
    if (@hasDecl(platform, "hooks")) hooks = &platform.hooks;
}
