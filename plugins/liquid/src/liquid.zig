//! Liquid glass for myzig's native UI, after the liquid-glass kit (MIT,
//! Bilal Abdullah Gürşen): panes that bend what is under them at their
//! rims, split it into colours there, tint and light it; buttons that
//! swell on springs and flash where pressed; a lens that slides between
//! choices. One ZSL shader (`liquid.zsl`) draws it all, so every renderer
//! and its CPU twin draw the same pixels.
//!
//!     const liquid = @import("liquid");
//!     _ = liquid.pane(c, .{ .width = .{ .px = 320 }, .height = .{ .px = 180 }, .radius = 28 }, .frost, "card");
//!     c.end();
//!     if (liquid.button(c, "Play", .{}).clicked) play();
//!
//! Glass at rest asks for no frames: only its springs do, while they move.
const material = @import("material.zig");
const button_mod = @import("button.zig");
const widgets = @import("widgets.zig");
const sweep_mod = @import("sweep.zig");

pub const Material = material.Material;
pub const State = material.State;
pub const shader = material.shader;
pub const effect = material.effect;
pub const apply = material.apply;
pub const pane = material.pane;
pub const spring = material.spring;

pub const Button = button_mod.Button;
pub const ButtonOptions = button_mod.Options;
pub const button = button_mod.button;
pub const press_spring = button_mod.press_spring;
pub const wobble_x = button_mod.wobble_x;
pub const wobble_y = button_mod.wobble_y;
pub const hover_scale = button_mod.hover_scale;
pub const press_scale = button_mod.press_scale;
/// The material buttons have unless told otherwise.
pub const button_glass = button_mod.glass;

pub const CardOptions = widgets.CardOptions;
pub const card = widgets.card;
pub const BadgeOptions = widgets.BadgeOptions;
pub const badge = widgets.badge;
pub const GroupOptions = widgets.GroupOptions;
pub const group = widgets.group;
pub const slide_spring = widgets.slide_spring;

pub const Sweep = sweep_mod.Sweep;
pub const SweepOptions = sweep_mod.Options;
pub const SweepTune = sweep_mod.Tune;
pub const SweepPalette = sweep_mod.Palette;
pub const SweepSide = sweep_mod.Side;
pub const sweep_band = sweep_mod.band_shader;
pub const sweep_lean = sweep_mod.lean_shader;

test {
    _ = material;
    _ = sweep_mod;
}
