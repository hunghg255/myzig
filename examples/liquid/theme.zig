//! The showcase's two looks, the liquid-glass kit's site colours
//! (its styles.css): a near-white page and a near-black one.
const ui = @import("myzig").ui;

pub const Look = enum { light, dark };

pub const Colors = struct {
    background: ui.Color,
    foreground: ui.Color,
    muted: ui.Color,
    muted_fg: ui.Color,
    faint: ui.Color,
    border: ui.Color,
    border_strong: ui.Color,
    /// The preview's panel, where a demo stands.
    stage: ui.Color,
    surface: ui.Color,
    /// The grid lines on the stage.
    rail: ui.Color,
    improved: ui.Color,
    brand: ui.Color,
};

pub const light: Colors = .{
    .background = .hex(0xfbfbfc),
    .foreground = .hex(0x0b0b0c),
    .muted = .hex(0xf3f3f5),
    .muted_fg = .hex(0x66666e),
    .faint = .hex(0x6e6e75),
    .border = .{ .a = 0.08 },
    .border_strong = .{ .a = 0.14 },
    .stage = .hex(0xececee),
    .surface = .hex(0xffffff),
    .rail = .{ .r = 10.0 / 255.0, .g = 20.0 / 255.0, .b = 40.0 / 255.0, .a = 0.075 },
    .improved = .hex(0x1b5bcc),
    .brand = .hex(0x3291ff),
};

pub const dark: Colors = .{
    .background = .hex(0x08090a),
    .foreground = .hex(0xf4f4f5),
    .muted = .hex(0x131416),
    .muted_fg = .hex(0x8e8f98),
    .faint = .hex(0x7c7d85),
    .border = .{ .r = 1, .g = 1, .b = 1, .a = 0.075 },
    .border_strong = .{ .r = 1, .g = 1, .b = 1, .a = 0.14 },
    .stage = .hex(0x121315),
    .surface = .hex(0x0d0e10),
    .rail = .{ .r = 220.0 / 255.0, .g = 230.0 / 255.0, .b = 1, .a = 0.08 },
    .improved = .hex(0x7cb0ff),
    .brand = .hex(0x3291ff),
};

pub fn of(l: Look) *const Colors {
    return if (l == .dark) &dark else &light;
}
