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
const controls = @import("controls.zig");
const pieces = @import("pieces.zig");
const menus = @import("menus.zig");
const panels = @import("panels.zig");
const accordion_mod = @import("accordion.zig");
const input = @import("input.zig");
const search_mod = @import("search.zig");
const reel_mod = @import("reel.zig");
const action = @import("action.zig");
const select_mod = @import("select.zig");
const gather_mod = @import("gather.zig");

/// One body of several shapes: droplets and necks (`melt.zig`).
pub const melt = @import("melt.zig");
/// The kit's controls' shadow and press light.
pub const studio = @import("studio.zig");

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

pub const Tokens = controls.Tokens;
pub const knob = controls.knob;
pub const lens = controls.lens;
pub const pointerLight = controls.pointerLight;
pub const SwitchOptions = controls.SwitchOptions;
pub const switchControl = controls.switchControl;
pub const SliderOptions = controls.SliderOptions;
pub const slider = controls.slider;
pub const CheckboxOptions = controls.CheckboxOptions;
pub const checkbox = controls.checkbox;

pub const pill = pieces.pill;
pub const TabsOptions = pieces.TabsOptions;
pub const tabs = pieces.tabs;
pub const ActionState = action.ActionState;
pub const ActionOptions = action.ActionOptions;
pub const actionButton = action.actionButton;
/// The kit's turn for an action that turns the page, and where it leaves from.
pub const action_sweep = action.sweep_tune;
pub const sweepFrom = action.sweepFrom;
pub const SlideState = pieces.SlideState;
pub const SlideOptions = pieces.SlideOptions;
pub const slideToConfirm = pieces.slideToConfirm;
pub const GroupItem = pieces.GroupItem;
pub const ButtonGroupOptions = pieces.ButtonGroupOptions;
pub const buttonGroup = pieces.buttonGroup;

pub const PopupState = menus.PopupState;
pub const Trigger = menus.Trigger;
pub const PopupOptions = menus.PopupOptions;
pub const Panel = menus.Panel;
pub const popup = menus.popup;
pub const MenuItem = menus.Item;
pub const menuItem = menus.item;
pub const menuSeparator = menus.separator;
pub const quietButton = menus.quiet;
pub const menu = menus.menu;
pub const MenuPick = menus.Pick;
/// The numbers of a popup whose trigger's glass grows into it (the kit's MENU).
pub const grow_tune = @import("grow.zig").tune;
/// The springs and numbers of a popup that opens over its trigger.
pub const MorphSprings = @import("morph.zig").Springs;
pub const morph_tune = @import("morph.zig").tune;

pub const SelectState = select_mod.SelectState;
pub const SelectOptions = select_mod.SelectOptions;
pub const select = select_mod.select;

pub const Tone = panels.Tone;
pub const AccordionItem = accordion_mod.AccordionItem;
pub const AccordionOptions = accordion_mod.AccordionOptions;
pub const accordion = accordion_mod.accordion;
pub const DialogOptions = panels.DialogOptions;
pub const dialog = panels.dialog;
pub const ToastState = panels.ToastState;
pub const ToastNews = panels.ToastNews;
pub const ToastOptions = panels.ToastOptions;
pub const toastRect = panels.toastRect;
pub const toast = panels.toast;
pub const FieldOptions = input.FieldOptions;
pub const field = input.field;
pub const SearchLayer = search_mod.SearchLayer;
pub const SearchPick = search_mod.SearchPick;
pub const SearchState = search_mod.SearchState;
pub const SearchOptions = search_mod.SearchOptions;
pub const search = search_mod.search;

pub const ReelOptions = reel_mod.ReelOptions;
pub const Wheel = reel_mod.Wheel;
pub const ReelState = reel_mod.ReelState;
pub const reel = reel_mod.reel;

pub const Sweep = sweep_mod.Sweep;
pub const SweepOptions = sweep_mod.Options;
pub const SweepWave = sweep_mod.Wave;
/// How a turn behind the wave draws its pages (`sweep_wave.zig`).
pub const sweep_wave = @import("sweep_wave.zig");
pub const SweepTune = sweep_mod.Tune;
pub const SweepPalette = sweep_mod.Palette;
pub const SweepSide = sweep_mod.Side;
pub const sweep_lean = sweep_mod.lean_shader;

/// Distortion Waves' timeline (Jakub Antalik, MIT): the wave a `Sweep`
/// turns a page behind, and its particles.
pub const wave_model = @import("wave_model.zig");
/// The wave's shaders, palettes and screen (`wave.zig`).
pub const wave = @import("wave.zig");
pub const wave_dots = @import("wave_dots.zig");

pub const Gather = gather_mod.Gather;
pub const GatherTune = gather_mod.Tune;
pub const GatherKeep = gather_mod.Keep;
pub const GatherLean = gather_mod.Lean;
pub const gatherAt = gather_mod.at;
pub const toast_haze = gather_mod.toast_haze;

test {
    _ = material;
    _ = melt;
    _ = input;
    _ = search_mod;
    _ = sweep_mod;
    _ = gather_mod;
    _ = @import("morph.zig");
    _ = @import("grow.zig");
    _ = @import("glow.zig");
    _ = @import("studio.zig");
    _ = @import("reel_motion.zig");
}
