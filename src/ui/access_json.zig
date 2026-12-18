//! The tree assistive technology sees (`access_tree.zig`), written as
//! JSON: what `--myzig-tree` and `Tester.tree` give tools and agents to
//! check a view's structure without its pixels.
//!
//!     {"width":480,"height":360,"focus":"…","nodes":[
//!       {"id":"9f2c…","role":"button","name":"Save","rect":[12,40,62,28],
//!        "states":["focusable"],"actions":["press","focus"]},
//!       {"id":"…","role":"checkbox","name":"Remember me","states":["checked",…]},
//!       {"id":"…","role":"group","rect":[…],"children":[…]}]}
//!
//! Ids are the boxes' ids in hexadecimal (`c.id(...)` keys), stable from
//! frame to frame. Rectangles are in points from the content's top left,
//! clipped to what shows. Empty fields are left out.
const std = @import("std");
const access = @import("access.zig");
const tree_mod = @import("access_tree.zig");
const Tree = tree_mod.Tree;
const Node = tree_mod.Node;
const none = tree_mod.none;
const Writer = std.Io.Writer;

/// Writes `t`, of a `width` × `height` window, as one JSON object.
pub fn write(t: *const Tree, width: f32, height: f32, w: *Writer) Writer.Error!void {
    try w.print("{{\"width\":{d},\"height\":{d},\"focus\":", .{ width, height });
    if (t.focus != 0) try w.print("\"{x}\"", .{t.focus}) else try w.writeAll("null");
    try w.writeAll(",\"nodes\":");
    try children(t, t.firstChild(none), w);
    if (t.announcements.len > 0) {
        try w.writeAll(",\"announcements\":[");
        for (t.announcements, 0..) |a, k| {
            if (k > 0) try w.writeByte(',');
            try string(a, w);
        }
        try w.writeByte(']');
    }
    try w.writeAll("}\n");
}

fn children(t: *const Tree, first: u32, w: *Writer) Writer.Error!void {
    try w.writeByte('[');
    var i = first;
    var k: usize = 0;
    while (i != none) : ({
        i = t.nodes.items[i].next_sibling;
        k += 1;
    }) {
        if (k > 0) try w.writeByte(',');
        try node(t, i, w);
    }
    try w.writeByte(']');
}

fn node(t: *const Tree, i: u32, w: *Writer) Writer.Error!void {
    const n = &t.nodes.items[i];
    try w.print("{{\"id\":\"{x}\",\"role\":\"{s}\"", .{ n.id, roleName(n.role) });
    inline for (.{ "name", "value", "description", "placeholder" }) |f| if (@field(n, f).len > 0) {
        try w.writeAll(",\"" ++ f ++ "\":");
        try string(@field(n, f), w);
    };
    try w.print(",\"rect\":[{d},{d},{d},{d}]", .{ round(n.rect.x), round(n.rect.y), round(n.rect.w), round(n.rect.h) });
    try flags(access.States, n.states, "states", w);
    try flags(access.Actions, n.actions, "actions", w);
    if (n.role.ranged()) try w.print(",\"range\":{{\"min\":{d},\"max\":{d},\"now\":{d}}}", .{ narrow(n.range.min), narrow(n.range.max), narrow(n.range.now) });
    if (n.level != 0) try w.print(",\"level\":{d}", .{n.level});
    if (n.set_size != 0) try w.print(",\"pos_in_set\":{d},\"set_size\":{d}", .{ n.pos_in_set, n.set_size });
    if (n.role == .text_field or n.role == .combo_box) try w.print(",\"selection\":[{d},{d}]", .{ n.sel_start, n.sel_end });
    if (n.first_child != none) {
        try w.writeAll(",\"children\":");
        try children(t, n.first_child, w);
    }
    try w.writeByte('}');
}

/// A role as ARIA-like JSON says it: `switch_` is "switch".
fn roleName(r: access.Role) []const u8 {
    const s = @tagName(r);
    return if (s[s.len - 1] == '_') s[0 .. s.len - 1] else s;
}

/// Points to a hundredth: layout's fractions without float noise. Floats
/// are written as f32, which every app formats already (`dev.snapshot`).
fn round(v: f32) f32 {
    return @round(v * 100) / 100;
}

fn narrow(v: f64) f32 {
    return @floatCast(v);
}

/// The fields of a packed struct of flags that are set, as names.
fn flags(comptime T: type, v: T, comptime key: []const u8, w: *Writer) Writer.Error!void {
    var k: usize = 0;
    const info = @typeInfo(T).@"struct";
    inline for (info.field_names, info.field_types) |name, F| if (F == bool and @field(v, name)) {
        try w.writeAll(if (k == 0) ",\"" ++ key ++ "\":[\"" ++ name ++ "\"" else ",\"" ++ name ++ "\"");
        k += 1;
    };
    if (k > 0) try w.writeByte(']');
}

fn string(s: []const u8, w: *Writer) Writer.Error!void {
    try std.json.Stringify.encodeJsonString(s, .{}, w);
}
