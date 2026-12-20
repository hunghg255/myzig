//! Audit rules over what assistive technology sees, after Rune's
//! `rune-runtime-a11y` audit (MIT) and axe's rules: run in tests
//! (`Tester.audit`, `Tester.expectAccessible`), they find what a screen
//! reader or a keyboard can't use before a person does.
//!
//! - `unnamed`: a control with nothing to call it ("button, unnamed").
//! - `unlabeled_field`: a text field with only a placeholder, which goes
//!   once something is typed.
//! - `image_unnamed`: a picture with no description.
//! - `keyboard_unreachable`: a control the pointer presses that the keyboard
//!   can't focus.
//! - `range`: a slider or progress whose value lies outside its range, or
//!   whose range is empty.
//! - `small_target`: a control smaller than 24 × 24 points (WCAG 2.5.8).
//! - `heading_order`: headings that skip a level (a 1 then a 3).
//! - `contrast`: text whose contrast with what is under it is under 4.5:1,
//!   3:1 when large (WCAG 1.4.3); disabled controls' text is exempt.
//!
//! Errors keep people out; warnings make it harder.
const std = @import("std");
const types = @import("types.zig");
const access = @import("access.zig");
const Tree = @import("access_tree.zig").Tree;
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const Role = access.Role;
const Color = types.Color;

pub const Rule = enum { unnamed, unlabeled_field, image_unnamed, keyboard_unreachable, range, small_target, heading_order, contrast };
pub const Severity = enum { warning, @"error" };

pub const Finding = struct {
    rule: Rule,
    severity: Severity,
    /// The box's id (the element's).
    id: u64,
    role: Role,
    name: []const u8,
    rect: types.Rect,
    detail: []const u8,

    pub fn format(f: Finding, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("{s} {s}: {s} \"{s}\" at {d:.0},{d:.0} {d:.0}×{d:.0}: {s}", .{
            @tagName(f.severity), @tagName(f.rule), @tagName(f.role), f.name, f.rect.x, f.rect.y, f.rect.w, f.rect.h, f.detail,
        });
    }
};

pub const Options = struct {
    /// Rules not to run.
    ignore: []const Rule = &.{},
    min_target: f32 = 24,
    min_contrast: f32 = 4.5,
    large_contrast: f32 = 3,
};

fn interactive(r: Role) bool {
    return switch (r) {
        .button, .link, .checkbox, .radio, .switch_, .slider, .text_field, .popup_button, .combo_box, .tab, .menu_item, .menu_item_checkbox, .menu_item_radio, .toggle_button, .disclosure, .stepper, .color_well, .menu_button, .tree_item => true,
        else => false,
    };
}

fn blank(s: []const u8) bool {
    return std.mem.trim(u8, s, " \t\r\n\u{a0}").len == 0;
}

/// WCAG's relative luminance of an sRGB color.
pub fn luminance(c: Color) f64 {
    const ch = struct {
        fn lin(v: f32) f64 {
            const x: f64 = std.math.clamp(v, 0, 1);
            return if (x <= 0.04045) x / 12.92 else std.math.pow(f64, (x + 0.055) / 1.055, 2.4);
        }
    };
    return 0.2126 * ch.lin(c.r) + 0.7152 * ch.lin(c.g) + 0.0722 * ch.lin(c.b);
}

/// WCAG's contrast ratio of two opaque colors: 1 to 21.
pub fn contrast(a: Color, b: Color) f64 {
    const la = luminance(a);
    const lb = luminance(b);
    return (@max(la, lb) + 0.05) / (@min(la, lb) + 0.05);
}

/// `top` over `under`, by its alpha.
fn over(top: Color, under: Color) Color {
    const a = std.math.clamp(top.a, 0, 1);
    return .{ .r = top.r * a + under.r * (1 - a), .g = top.g * a + under.g * (1 - a), .b = top.b * a + under.b * (1 - a), .a = 1 };
}

const Audit = struct {
    gpa: std.mem.Allocator,
    opts: Options,
    out: std.ArrayList(Finding) = .empty,

    fn on(a: *const Audit, r: Rule) bool {
        return std.mem.indexOfScalar(Rule, a.opts.ignore, r) == null;
    }

    fn add(a: *Audit, rule: Rule, sev: Severity, n: anytype, detail: []const u8) !void {
        if (!a.on(rule)) return;
        // The tree goes; the findings stay.
        try a.out.append(a.gpa, .{ .rule = rule, .severity = sev, .id = n.id, .role = n.role, .name = try a.gpa.dupe(u8, n.name), .rect = n.rect, .detail = detail });
    }
};

/// Whether the keyboard reaches `n` another way: an element around it
/// takes the focus for it (a tab list, a radio group), or a sibling of its
/// role holds the one tab stop of a group the arrows move through (a
/// pager's buttons, a toolbar's).
fn inFocusable(tree: *const Tree, n: *const @import("access_tree.zig").Node) bool {
    const none = @import("access_tree.zig").none;
    var p = n.parent;
    while (p != none) : (p = tree.nodes.items[p].parent) {
        if (tree.nodes.items[p].states.focusable) return true;
    }
    if (n.parent == none) return false;
    switch (tree.nodes.items[n.parent].role) {
        .group, .toolbar, .radio_group, .tab_list, .menu, .menu_bar, .list, .tree => {},
        else => return false,
    }
    var ch = tree.firstChild(n.parent);
    while (ch != none) : (ch = tree.nodes.items[ch].next_sibling) {
        const sib = &tree.nodes.items[ch];
        if (sib != n and sib.role == n.role and sib.states.focusable) return true;
    }
    return false;
}

/// The findings of tree `tree` (and, for contrast, the boxes of `c`, the
/// frame the tree was built of), in `gpa` (an arena: details are printed
/// into it).
pub fn run(gpa: std.mem.Allocator, tree: *const Tree, c: ?*const Context, opts: Options) ![]Finding {
    var a: Audit = .{ .gpa = gpa, .opts = opts };
    var last_level: u32 = 0;
    for (tree.nodes.items) |*n| {
        const st = n.states;
        const live = !st.disabled and !st.offscreen;
        if (interactive(n.role) and blank(n.name)) {
            if (n.role == .text_field and !blank(n.placeholder)) {
                try a.add(.unlabeled_field, .warning, n, try std.fmt.allocPrint(gpa, "only a placeholder (\"{s}\") names it: give it a label", .{n.placeholder}));
            } else try a.add(.unnamed, .@"error", n, "nothing names it: give it a label or text");
        }
        if (n.role == .image and blank(n.name)) try a.add(.image_unnamed, .warning, n, "a picture with no description: describe it, or leave it out (role none)");
        if (live and n.actions.press and !st.focusable and interactive(n.role) and !inFocusable(tree, n))
            try a.add(.keyboard_unreachable, .@"error", n, "the pointer presses it, the keyboard can't focus it");
        if (n.role.ranged()) {
            const r = n.range;
            if (!(r.max > r.min)) {
                try a.add(.range, .@"error", n, try std.fmt.allocPrint(gpa, "empty range {d}…{d}", .{ r.min, r.max }));
            } else if (r.now < r.min or r.now > r.max) try a.add(.range, .@"error", n, try std.fmt.allocPrint(gpa, "{d} outside {d}…{d}", .{ r.now, r.min, r.max }));
        }
        if (live and interactive(n.role) and n.rect.w > 0 and n.rect.h > 0 and (n.rect.w < opts.min_target or n.rect.h < opts.min_target))
            try a.add(.small_target, .warning, n, try std.fmt.allocPrint(gpa, "{d:.0}×{d:.0} points, under {d:.0}×{d:.0}", .{ n.rect.w, n.rect.h, opts.min_target, opts.min_target }));
        if (n.role == .heading and n.level > 0) {
            if (n.level > last_level + 1) try a.add(.heading_order, .warning, n, try std.fmt.allocPrint(gpa, "level {d} after level {d}", .{ n.level, last_level }));
            last_level = n.level;
        }
    }
    if (c) |ctx| if (a.on(.contrast)) try contrastOf(&a, tree, ctx);
    return a.out.toOwnedSlice(gpa);
}

fn contrastOf(a: *Audit, tree: *const Tree, c: *const Context) !void {
    const nodes = c.nodes.items;
    for (nodes, 0..) |*n, i| {
        const tx = switch (n.content) {
            .text => |t| t,
            else => continue,
        };
        if (blank(tx.str) or tx.color.a < 0.05 or n.culled or n.rect.w <= 0 or n.rect.h <= 0) continue;
        // What is under it, and whether a disabled control holds it.
        var under: [64]Color = undefined;
        var count: usize = 0;
        var disabled = false;
        var opaque_found = false;
        var p: u32 = @intCast(i);
        while (true) {
            const box = &nodes[p];
            if (tree.find(box.id)) |e| if (e.states.disabled) {
                disabled = true;
            };
            if (!opaque_found) if (box.style.background) |bg| if (bg.a > 0.01 and count < under.len) {
                under[count] = bg;
                count += 1;
                if (bg.a >= 0.999) opaque_found = true;
            };
            if (box.parent == @import("node.zig").none) break;
            p = box.parent;
        }
        if (disabled) continue;
        var bg = c.theme.background;
        bg.a = 1;
        var k = count;
        while (k > 0) {
            k -= 1;
            bg = over(under[k], bg);
        }
        const fg = over(tx.color, bg);
        const ratio = contrast(fg, bg);
        const large = tx.style.size >= 24 or (tx.style.size >= 18.66 and (tx.style.weight == .bold or tx.style.weight == .semibold));
        const want = if (large) a.opts.large_contrast else a.opts.min_contrast;
        if (ratio + 1e-6 < want) {
            const shown = try a.gpa.dupe(u8, if (tx.str.len > 40) tx.str[0..40] else tx.str);
            try a.out.append(a.gpa, .{ .rule = .contrast, .severity = .warning, .id = n.id, .role = .text, .name = shown, .rect = n.rect, .detail = try std.fmt.allocPrint(a.gpa, "contrast {d:.2}:1, under {d:.1}:1", .{ ratio, want }) });
        }
    }
}

test contrast {
    const t = std.testing;
    try t.expectApproxEqAbs(@as(f64, 21), contrast(.hex(0x000000), .hex(0xffffff)), 0.01);
    try t.expectApproxEqAbs(@as(f64, 1), contrast(.hex(0x777777), .hex(0x777777)), 0.001);
    // #767676 on white: the lightest gray that passes, 4.54:1.
    try t.expectApproxEqAbs(@as(f64, 4.54), contrast(.hex(0x767676), .hex(0xffffff)), 0.01);
    const half = over(Color.hex(0x000000).alpha(0.5), .hex(0xffffff));
    try t.expectApproxEqAbs(@as(f32, 0.5), half.r, 0.001);
}
