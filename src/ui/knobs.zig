//! Knobs: values to tune while the app runs, after Rune's `rune-knobs`
//! (MIT). A knob is a named number in a range, a choice between labels or
//! a switch, with its default; the view reads it where it would have
//! written a constant, and Ctrl+Alt+Cmd+K on macOS (Ctrl+Alt+Shift+K
//! elsewhere) opens a panel at the window's right that changes it while
//! the app runs: a spring's stiffness, a gap, a color's lightness, tried
//! in place rather than rebuilt. Names group by what comes before their
//! first dot (`spring.stiffness` is `spring`'s); typing filters them.
//! Copy puts the values that differ from their defaults on the clipboard,
//! to write back into the code.
//!
//!     // In the app's state:
//!     knobs: ui.Knobs = .{},
//!     // Where a constant was:
//!     const stiffness = s.knobs.number("spring.stiffness", 300, .{ .min = 50, .max = 1000 });
//!     const dense = s.knobs.choice("list.density", &.{ "compact", "cozy" }, 1) == 0;
//!     // Last in the view:
//!     ui.knobsPanel(c, &s.knobs);
//!
//! The panel is in debug builds only, as the inspector (`inspector.enabled`):
//! elsewhere a knob is its default and the panel does nothing. Names are
//! kept, not copied: string literals.
const std = @import("std");
const builtin = @import("builtin");
const types = @import("types.zig");
const ctx_mod = @import("context.zig");
const widgets = @import("widgets.zig");
const direction = @import("direction.zig");
const textfield = @import("textfield.zig");
const insp = @import("inspector.zig");
const Context = ctx_mod.Context;

pub const enabled = insp.enabled;
/// Knobs one `Knobs` holds; more are their defaults.
pub const max = 128;

pub const Range = struct {
    min: f32 = 0,
    max: f32 = 1,
    /// Values snap to it (0: none); the panel shows as many decimals.
    step: f32 = 0,
};

pub const Knob = struct {
    name: []const u8,
    value: f32,
    default: f32,
    kind: union(enum) {
        number: Range,
        choice: []const []const u8,
        toggle,
    },

    fn group(k: *const Knob) []const u8 {
        return if (std.mem.indexOfScalar(u8, k.name, '.')) |d| k.name[0..d] else "";
    }
    fn short(k: *const Knob) []const u8 {
        return if (std.mem.indexOfScalar(u8, k.name, '.')) |d| k.name[d + 1 ..] else k.name;
    }
};

pub const Knobs = struct {
    open: bool = false,
    items: [max]Knob = undefined,
    len: usize = 0,
    filter: textfield.TextBuffer = .{},
    width: f32 = 300,

    fn find(s: *Knobs, name: []const u8) ?*Knob {
        for (s.items[0..s.len]) |*k| if (std.mem.eql(u8, k.name, name)) return k;
        return null;
    }

    fn get(s: *Knobs, name: []const u8, default: f32, kind: @FieldType(Knob, "kind")) f32 {
        if (comptime !enabled) return default;
        if (s.find(name)) |k| {
            // The code's default changed: the knob follows it.
            if (k.default != default) {
                k.default = default;
                k.value = default;
            }
            k.kind = kind;
            return k.value;
        }
        if (s.len == max) return default;
        s.items[s.len] = .{ .name = name, .value = default, .default = default, .kind = kind };
        s.len += 1;
        return default;
    }

    /// A number in `range`, `default` until the panel changes it.
    pub fn number(s: *Knobs, name: []const u8, default: f32, range: Range) f32 {
        return s.get(name, default, .{ .number = range });
    }

    /// One of `labels`, by index.
    pub fn choice(s: *Knobs, name: []const u8, labels: []const []const u8, default: usize) usize {
        const v = s.get(name, @floatFromInt(default), .{ .choice = labels });
        return @min(@as(usize, @intFromFloat(@max(0, v))), labels.len -| 1);
    }

    pub fn toggle(s: *Knobs, name: []const u8, default: bool) bool {
        return s.get(name, if (default) 1 else 0, .toggle) != 0;
    }

    /// Sets a knob as the panel would: tests, and an app's own controls.
    pub fn set(s: *Knobs, name: []const u8, value: f32) void {
        const k = s.find(name) orelse return;
        k.value = switch (k.kind) {
            .number => |r| snap(r, value),
            else => value,
        };
    }

    pub fn reset(s: *Knobs) void {
        for (s.items[0..s.len]) |*k| k.value = k.default;
    }

    /// The knobs that differ from their defaults, a line each
    /// (`spring.stiffness = 320`, `list.density = compact`).
    pub fn changed(s: *Knobs, gpa: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        for (s.items[0..s.len]) |*k| {
            if (k.value == k.default) continue;
            switch (k.kind) {
                .number => |r| try out.writer.print("{s} = {d}\n", .{ k.name, roundTo(r, k.value) }),
                .choice => |labels| try out.writer.print("{s} = {s}\n", .{ k.name, labels[@min(@as(usize, @intFromFloat(k.value)), labels.len - 1)] }),
                .toggle => try out.writer.print("{s} = {}\n", .{ k.name, k.value != 0 }),
            }
        }
        return out.toOwnedSlice();
    }
};

fn snap(r: Range, v: f32) f32 {
    const clamped = std.math.clamp(v, @min(r.min, r.max), @max(r.min, r.max));
    if (r.step <= 0) return clamped;
    return r.min + @round((clamped - r.min) / r.step) * r.step;
}

fn decimals(r: Range) usize {
    if (r.step <= 0) return if (@abs(r.max - r.min) > 50) 0 else 2;
    var d: usize = 0;
    var s = r.step;
    while (d < 4 and @abs(s - @round(s)) > 1e-4) : (d += 1) s *= 10;
    return d;
}

fn roundTo(r: Range, v: f32) f32 {
    const p = std.math.pow(f32, 10, @floatFromInt(decimals(r)));
    return @round(v * p) / p;
}

pub const keys: ctx_mod.Shortcut = if (builtin.os.tag == .macos)
    .{ .key = 'k', .cmd = true, .ctrl = true, .alt = true }
else
    .{ .key = 'k', .ctrl = true, .alt = true, .shift = true };

/// The panel over the view: call it last in the view.
pub fn knobsPanel(c: *Context, s: *Knobs) void {
    if (comptime enabled) run(c, s);
}

fn run(c: *Context, s: *Knobs) void {
    if (c.shortcut(keys)) {
        s.open = !s.open;
    }
    if (!s.open) return;
    const th = c.theme;
    c.node(0).style.padding.right += s.width;
    const box = c.openOverlay(.{
        .absolute = true,
        .offset = .{ .x = c.size.w - s.width },
        .width = .{ .px = s.width },
        .height = .fill,
        .background = th.surface,
        .border = th.border,
        .direction = .column,
        .clip = true,
    }, "myzig.knobs");
    direction.scope(c, box, .ltr);
    _ = c.interact(box, .{});
    defer c.end();
    // Its toolbar.
    {
        _ = c.open(.{ .direction = .row, .width = .fill, .padding = .xy(8, 6), .gap = 4, .align_items = .center }, null);
        defer c.end();
        widgets.text(c, "Knobs", .{ .size = 12, .weight = .semibold });
        widgets.spacer(c);
        if (widgets.button(c, "Copy", .{ .size = 11, .variant = .ghost }).clicked) {
            if (s.changed(c.alloc())) |text| c.clipboard.write(c.clipboard.ctx, text) else |_| {}
        }
        if (widgets.button(c, "Reset", .{ .size = 11, .variant = .ghost }).clicked) {
            s.reset();
            c.changed = true;
        }
        if (widgets.button(c, "Close", .{ .size = 11, .variant = .ghost }).clicked) s.open = false;
    }
    {
        _ = c.open(.{ .width = .fill, .padding = .xy(8, 2) }, null);
        defer c.end();
        _ = textfield.textField(c, &s.filter, .{ .placeholder = "Filter", .width = .fill, .size = 12, .label = "Filter knobs" });
    }
    widgets.scroll(c, .{ .width = .fill, .height = .fill, .padding = .xy(8, 6), .gap = 6 });
    defer c.end();
    const filter = s.filter.text();
    if (s.len == 0) widgets.text(c, "No knobs: s.knobs.number(\"name\", default, range) adds one.", .{ .size = 11, .color = th.muted, .wrap = true });
    // By group, in the order they came; the knobs of a group in theirs.
    var shown_groups: [max][]const u8 = undefined;
    var groups: usize = 0;
    for (s.items[0..s.len]) |*first| {
        const g = first.group();
        const seen = for (shown_groups[0..groups]) |x| {
            if (std.mem.eql(u8, x, g)) break true;
        } else false;
        if (seen) continue;
        shown_groups[groups] = g;
        groups += 1;
        var header = false;
        for (s.items[0..s.len]) |*k| {
            if (!std.mem.eql(u8, k.group(), g)) continue;
            if (filter.len > 0 and std.ascii.findIgnoreCase(k.name, filter) == null) continue;
            if (!header and g.len > 0) {
                widgets.text(c, g, .{ .size = 11, .weight = .semibold, .color = th.muted });
                header = true;
            }
            row(c, k);
        }
    }
}

fn row(c: *Context, k: *Knob) void {
    const th = c.theme;
    _ = c.open(.{ .width = .fill, .gap = 2 }, null);
    defer c.end();
    {
        _ = c.open(.{ .direction = .row, .width = .fill, .gap = 6, .align_items = .center }, null);
        defer c.end();
        // A switch says its own name.
        if (k.kind == .toggle) {
            var on = k.value != 0;
            if (widgets.toggle(c, k.short(), &on)) k.value = if (on) 1 else 0;
        } else widgets.text(c, k.short(), .{ .size = 12 });
        widgets.spacer(c);
        if (k.kind == .number) widgets.text(c, c.print("{d}", .{roundTo(k.kind.number, k.value)}), .{ .size = 11, .mono = true, .color = th.muted });
        if (k.value != k.default and widgets.button(c, "↺", .{ .size = 11, .variant = .ghost }).clicked) {
            k.value = k.default;
            c.changed = true;
        }
    }
    switch (k.kind) {
        .number => |r| {
            var v = k.value;
            if (widgets.slider(c, &v, .{ .min = r.min, .max = r.max, .width = .fill, .label = k.name })) {
                k.value = snap(r, v);
                c.changed = true;
            }
        },
        .choice => |labels| {
            var sel: usize = @min(@as(usize, @intFromFloat(@max(0, k.value))), labels.len -| 1);
            if (widgets.segmented(c, labels, &sel)) {
                k.value = @floatFromInt(sel);
                c.changed = true;
            }
        },
        .toggle => {},
    }
}

const testing = std.testing;

test "a knob is its default until set; snaps to its step; follows a new default" {
    if (!enabled) return error.SkipZigTest;
    var s: Knobs = .{};
    try testing.expectEqual(@as(f32, 300), s.number("spring.stiffness", 300, .{ .min = 50, .max = 1000, .step = 10 }));
    s.set("spring.stiffness", 323);
    try testing.expectEqual(@as(f32, 320), s.number("spring.stiffness", 300, .{ .min = 50, .max = 1000, .step = 10 }));
    s.set("spring.stiffness", 5000);
    try testing.expectEqual(@as(f32, 1000), s.number("spring.stiffness", 300, .{ .min = 50, .max = 1000, .step = 10 }));
    try testing.expectEqual(@as(usize, 1), s.choice("list.density", &.{ "compact", "cozy" }, 1));
    s.set("list.density", 0);
    try testing.expectEqual(@as(usize, 0), s.choice("list.density", &.{ "compact", "cozy" }, 1));
    try testing.expect(!s.toggle("debug.outlines", false));
    s.set("spring.stiffness", 320);
    const text = try s.changed(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("spring.stiffness = 320\nlist.density = compact\n", text);
    // The code's default moved: the knob takes it.
    try testing.expectEqual(@as(f32, 400), s.number("spring.stiffness", 400, .{ .min = 50, .max = 1000, .step = 10 }));
    s.reset();
    try testing.expectEqual(@as(usize, 1), s.choice("list.density", &.{ "compact", "cozy" }, 1));
    try testing.expectEqual(@as(usize, 2), decimals(.{ .step = 0.05 }));
    try testing.expectEqual(@as(usize, 0), decimals(.{ .step = 10 }));
}
