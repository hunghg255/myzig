//! `Context.shortcut`: whether this event is a key combination the view
//! takes.
const input = @import("input.zig");
const Context = @import("context.zig").Context;
const Shortcut = input.Shortcut;

/// Whether this event is the key combination `want`, which the view then
/// takes: `if (c.shortcut(.{ .key = 'k', .cmd = true })) clear();`
pub fn shortcut(c: *Context, want_in: Shortcut) bool {
    // Command shortcuts are Control ones where there is no Command key.
    const want = want_in.native();
    const s = (c.input.shortcut orelse return plainKey(c, want)).native();
    if (s.key != want.key or s.cmd != want.cmd or s.ctrl != want.ctrl or s.alt != want.alt or s.shift != want.shift) return false;
    c.shortcut_taken = true;
    c.changed = true;
    c.input.shortcut = null;
    return true;
}

/// Delete and the like without a modifier come as keys on every
/// backend: `shortcut` takes them as such, unless a text field had the
/// keyboard (they edit its text).
fn plainKey(c: *Context, want: Shortcut) bool {
    const k = want.plainKey() orelse return false;
    const held = c.input.shift or c.input.cmd or c.input.ctrl;
    if (c.text_had_keys or held or c.input.key != k) return false;
    c.shortcut_taken = true;
    c.changed = true;
    c.input.key = null;
    return true;
}
