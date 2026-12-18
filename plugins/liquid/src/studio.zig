//! The drop shadow of the kit's canvas controls (switch, slider,
//! checkbox): drawn around their glass by a shader of its own
//! (`studio.zsl`), the kit's shape and not a Gaussian, and not seen
//! through the glass. Also their pointer light, and the slider's
//! squash and stretch.
const std = @import("std");
const ui = @import("myzig").ui;
const material = @import("material.zig");

pub const shader = ui.shader.compileWith("liquid.studio", @embedFile("studio.zsl"), .{ .over = true });

/// A shadow, in points: its strength, softness and offset down, and the
/// design unit of the control that casts it.
pub const Shadow = struct {
    opacity: f32,
    soft: f32,
    offset: f32,
    unit: f32,

    /// The kit's (`pressedLens`): its optics' 0.12, 34 and 22 design
    /// units scaled by `k`, softer, closer and fainter at rest, cast as
    /// much as the glass is `clear`.
    pub fn kit(press: f32, clear: f32, k: f32, unit: f32) Shadow {
        const p = std.math.clamp(press, 0, 1);
        return .{
            .opacity = 0.12 * (0.55 + 0.45 * p) * clear,
            .soft = 34 * k * (0.6 + 0.4 * p) * unit,
            .offset = 22 * k * (0.5 + 0.5 * p) * unit,
            .unit = unit,
        };
    }
};

/// Draws shadow `s` of a glass box at `x`, `y` (its top left, in its
/// parent's points) `w` by `h`, corners `radius`, within the kit's
/// canvas `canvas` (left, top, right, bottom, likewise): an absolute box
/// under the glass, so open it before the glass's.
pub fn shadow(c: *ui.Context, x: f32, y: f32, w: f32, h: f32, radius: f32, s: Shadow, canvas: [4]f32) void {
    if (s.opacity <= 0.001) return;
    const side = s.soft * 1.5 + 2;
    const x0 = @max(x - side, canvas[0]);
    const y0 = @max(y - @max(s.soft * 1.5 - s.offset, 2), canvas[1]);
    const x1 = @min(x + w + side, canvas[2]);
    const y1 = @min(y + h + s.offset * 1.6 + s.soft * 1.5 + 2, canvas[3]);
    if (x1 <= x0 or y1 <= y0) return;
    const i = c.leaf(.{
        .absolute = true,
        .offset = .{ .x = x0, .y = y0 },
        .width = .{ .px = x1 - x0 },
        .height = .{ .px = y1 - y0 },
    }, .none, "liquid.shadow");
    c.node(i).style.effect = ui.shaderEffect(c, &shader, .{
        .lens = [4]f32{ x - x0 + w / 2, y - y0 + h / 2, w / 2, h / 2 },
        .radius = radius,
        .shadow = [4]f32{ s.opacity, s.soft, s.offset, s.unit },
        .canvas = [4]f32{ canvas[0] - x0, canvas[1] - y0, canvas[2] - x0, canvas[3] - y0 },
    }, null, .{});
}

/// The kit's pointer light (LIGHT in engine.ts) on glass box `index`,
/// `w` by `h` points, its control `held` or not: a held pointer that is,
/// or comes, over the glass lights it where it is, and the light stays
/// at that point of the glass until it lets go. It comes up in about 0.24 s, overshooting a
/// little (ω 2π/0.24, ζ 0.8), and sinks back in 0.42 s (ω 2π/0.42),
/// `strength` white at most, reaching 0.9 × the glass's longer side,
/// 36 to 180 points. Sets `s`'s press for `Material.studio`.
pub fn light(c: *ui.Context, index: u32, w: f32, h: f32, held: bool, strength: f32, s: *material.State) void {
    const id = c.node(index).id;
    const r = c.rects.get(id) orelse return;
    const m = c.input.mouse;
    // (Each channel is looked up anew: looking up another may move it.)
    const was = (ui.motion.channel(c, id, "liquid.lit", 0) orelse return)[0].value != 0;
    var on = was and held;
    if (held and !was and @abs(m.x - (r.x + r.w / 2)) <= r.w / 2 and @abs(m.y - (r.y + r.h / 2)) <= r.h / 2) {
        on = true;
        (ui.motion.channel(c, id, "liquid.lit_x", 0) orelse return)[0].value = m.x - (r.x + r.w / 2);
        (ui.motion.channel(c, id, "liquid.lit_y", 0) orelse return)[0].value = m.y - (r.y + r.h / 2);
    }
    (ui.motion.channel(c, id, "liquid.lit", 0) orelse return)[0].value = if (on) 1 else 0;
    const lx: f32 = @floatCast((ui.motion.channel(c, id, "liquid.lit_x", 0) orelse return)[0].value);
    const ly: f32 = @floatCast((ui.motion.channel(c, id, "liquid.lit_y", 0) orelse return)[0].value);
    const tau = 2 * std.math.pi;
    const glow = ui.motion.animateTo(c, id, "liquid.light", if (on) 1 else 0, if (on) material.spring(tau / 0.24, 0.8) else material.spring(tau / 0.42, 1));
    const shine = std.math.clamp(glow, 0, 1);
    if (shine <= 0) return;
    // Where it landed stays put on the glass as the glass swells.
    s.press = shine * strength;
    s.press_at = .{ w / 2 + lx, h / 2 + ly };
    s.press_reach = std.math.clamp(0.9 * @max(w, h), 36, 180);
}

test "the shadow is an over shader that reads nothing under it" {
    try std.testing.expect(shader.effect.over);
    try std.testing.expect(!shader.effect.reads);
}

/// Value `key` of box `id` eased toward `target` as the kit's canvases
/// do it, `v += (target - v) · min(1, dt · rate)` each frame; asks for
/// frames until it is there.
pub fn follow(c: *ui.Context, id: u64, key: []const u8, target: f32, rate: f32) f32 {
    const got = ui.motion.channel(c, id, key, target) orelse return target;
    const ch = got[0];
    if (got[1]) return target;
    const dt: f64 = @min(0.05, @max(0, c.time - ch.at));
    ch.at = c.time;
    ch.value += (target - ch.value) * @min(1, dt * rate);
    if (@abs(ch.value - target) > 1e-4) c.animationFrame() else ch.value = target;
    return @floatCast(ch.value);
}

/// The kit's slider squash and stretch: its lens `1 + |s|` as wide and
/// `1 - 0.45|s|` as tall, what shows through `-60 s` units aside, `s`
/// following the thumb's speed (`speed`, design units a second).
pub fn stretch(c: *ui.Context, id: u64, speed: f32) f32 {
    const want = std.math.clamp(speed * 3e-5 * 3, -0.04, 0.04);
    return follow(c, id, "liquid.stretch", if (ui.motion.reduced(c)) 0 else want, 18);
}
