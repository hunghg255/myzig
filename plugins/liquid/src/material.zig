//! The material of liquid glass (`liquid.zsl`): what it bends, blurs,
//! tints and lights, as presets, and panes of it in a view.
const std = @import("std");
const ui = @import("myzig").ui;

pub const shader = ui.shader.compile("liquid", @embedFile("liquid.zsl"));

/// What a pane of liquid glass is made of. Lengths are in points; `bend`
/// and `band` are fractions of the pane's short side, capped.
pub const Material = struct {
    /// Laid over what shows through: its alpha is how much.
    tint: ui.Color = .{ .r = 1, .g = 1, .b = 1, .a = 0.14 },
    /// How much what is under it blurs (a standard deviation).
    blur: f32 = 10,
    /// How far the rim bends what is under it toward the middle: a
    /// fraction of the short side, at most `bend_max`.
    bend: f32 = 0.22,
    bend_max: f32 = 26,
    /// How wide the band at the rim that bends: likewise.
    band: f32 = 0.16,
    band_max: f32 = 26,
    /// How far the colours split at the rim (0 none).
    dispersion: f32 = 0.08,
    /// The light across the top (0 to 1).
    sheen: f32 = 0.10,
    /// The rim line's width and strength.
    rim: f32 = 1,
    rim_light: f32 = 0.6,
    /// The shade just inside the rim.
    shade: f32 = 0.10,
    /// Colour of what shows through: 1 as it is, more is richer.
    saturation: f32 = 1.3,
    /// Where light comes from, from the middle (y down): upper left.
    light: [2]f32 = .{ -0.6, -0.8 },
    /// The hover glow's colour.
    glow_color: ui.Color = .white,
    /// The kit's canvas controls' glass (switch, slider, checkbox), whose
    /// design unit is this many points: their rim, lit from the right,
    /// with its faint fresnel; their top reflection in place of the
    /// sheen; a bend only near the rim; their three bands of shade; and
    /// their frost, `tint` in the middle and `frost_edge` toward the rim
    /// (`liquid.zsl`). Their shadow is drawn apart (`studio.shadow`). 0:
    /// this plugin's glass.
    studio: f32 = 0,
    frost_edge: ui.Color = .hex(0xe9ebef),
    /// The drop shadow under it, or none.
    shadow: ?ui.Shadow = .{ .color = .{ .a = 0.22 }, .blur = 28, .y = 10 },

    /// Frosted: blurred, lightened, the rim bent.
    pub const frost: Material = .{};
    /// Clear: no blur, a lens that bends and splits more.
    pub const clear: Material = .{
        .tint = .{ .r = 1, .g = 1, .b = 1, .a = 0.02 },
        .blur = 0,
        .bend = 0.3,
        .bend_max = 26,
        .band = 0.18,
        .dispersion = 0.14,
        .sheen = 0.06,
        .saturation = 1.08,
        .shadow = .{ .color = .{ .a = 0.14 }, .blur = 24, .y = 8 },
    };
    /// Smoke: dark and frosted, for text on a busy page.
    pub const smoke: Material = .{
        .tint = .{ .r = 0.05, .g = 0.07, .b = 0.12, .a = 0.42 },
        .blur = 14,
        .sheen = 0.05,
        .rim_light = 0.4,
        .shade = 0.06,
        .saturation = 1.15,
        .shadow = .{ .color = .{ .a = 0.3 }, .blur = 32, .y = 12 },
    };

    /// Glass of a colour: frosted a little, the colour over it.
    pub fn tinted(color: ui.Color) Material {
        var m: Material = .{};
        m.tint = .{ .r = color.r, .g = color.g, .b = color.b, .a = 0.5 * (if (color.a > 0) color.a else 1) };
        m.blur = 6;
        m.glow_color = color;
        m.saturation = 1.15;
        return m;
    }
};

/// What changes a pane frame to frame: hovered, pressed, swollen.
pub const State = struct {
    /// The hover glow, 0 to 1.
    glow: f32 = 0,
    /// The press flash, 0 to 1, and where it was pressed in the box.
    press: f32 = 0,
    press_at: [2]f32 = .{ 0, 0 },
    /// With a reach (points), the press is the kit's GLOW (its amount:
    /// 3.55 for one press), fading as exp(-d²/reach²), with no white.
    /// With `Material.studio`, the press is the kit's LIGHT instead: white
    /// laid over as much as `press`, fading evenly to nothing at the
    /// reach (`studio.light`).
    press_reach: f32 = 0,
    /// The rim bends this many times as far (a swelling button's).
    swell: f32 = 1,
    /// The light's direction, when not the material's (the pointer's).
    light: ?[2]f32 = null,
    /// With `Material.studio`: how far its rim turns toward `light`
    /// (the kit's 0.4 while the pointer is on the page).
    lean: f32 = 0,
    /// With `Material.studio`: what shows through is taken this many
    /// points to the side (the kit's shiftX, as a slider's lens runs).
    /// It rides in the `glow` uniform, which studio glass leaves unused.
    shift: f32 = 0,
};

/// The effect that draws `m` in `s`, for a box of corner `radius`,
/// allocated for this frame.
pub fn effect(c: *ui.Context, m: Material, s: State, radius: f32) *const ui.Effect {
    const l = unit(s.light orelse m.light);
    return ui.shaderEffect(c, &shader, .{
        .radius = radius,
        .tint = [4]f32{ m.tint.r, m.tint.g, m.tint.b, m.tint.a },
        .glow_color = [3]f32{ m.glow_color.r, m.glow_color.g, m.glow_color.b },
        .glow = if (m.studio > 0) s.shift else s.glow,
        .light = l,
        .bend = [2]f32{ m.bend * s.swell, m.bend_max * s.swell },
        .band = [2]f32{ m.band, m.band_max },
        .dispersion = m.dispersion,
        .sheen = m.sheen,
        .rim = [2]f32{ m.rim, m.rim_light },
        .shade = m.shade,
        .saturation = m.saturation,
        .press = s.press,
        .press_at = s.press_at,
        .press_reach = s.press_reach,
        .studio = [2]f32{ m.studio, s.lean },
        .frost_edge = [3]f32{ m.frost_edge.r, m.frost_edge.g, m.frost_edge.b },
    }, null, .{ .blur = m.blur });
}

fn unit(v: [2]f32) [2]f32 {
    const len = @sqrt(v[0] * v[0] + v[1] * v[1]);
    return if (len > 1e-6) .{ v[0] / len, v[1] / len } else .{ 0, -1 };
}

/// Makes box `index` a pane of `m`: its effect, and its shadow unless
/// it has one.
pub fn apply(c: *ui.Context, index: u32, m: Material, s: State) void {
    const st = &c.node(index).style;
    if (st.shadow == null) st.shadow = m.shadow;
    st.effect = effect(c, m, s, st.radius);
}

/// Opens a pane of glass styled by `style`; close it with `c.end()`.
pub fn pane(c: *ui.Context, style: ui.Style, m: Material, key: ?[]const u8) u32 {
    const i = c.open(style, key);
    apply(c, i, m, .{});
    return i;
}

/// A spring of angular frequency `omega` (radians a second) and damping
/// ratio `zeta`, as the kit gives them: stiffness ω², damping 2ζω.
pub fn spring(omega: f32, zeta: f32) ui.motion.Animation {
    return .{ .spring = .{ .stiffness = omega * omega, .damping = 2 * zeta * omega } };
}

test "springs take the kit's angular frequency and damping ratio" {
    const s = spring(16, 0.6).spring;
    try std.testing.expectApproxEqAbs(@as(f32, 256), s.stiffness.?, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 19.2), s.damping.?, 1e-4);
}
