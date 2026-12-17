//! The kit's text field (`glass-input.tsx`): frosted glass whose clear
//! button is a droplet of it, pinched off the field's end while there is
//! text and melted back in as the text goes. A value that fails its
//! check shakes the field from side to side, and its message rises in
//! under it as a pill, then goes up and out two seconds later (Lué
//! Studio's numbers, `INPUT_SHAKE` and `INPUT_ERROR`).
const std = @import("std");
const ui = @import("myzig").ui;
const melt = @import("melt.zig");
const action = @import("action.zig");
const panels = @import("panels.zig");

/// Apart, the body ends this far from the host's end, × its height (the
/// droplet and the gap); the text's room closes by it.
const apart: f32 = 1.25;
/// The room and the cross: 300 ms on this ease; the cross waits 150 ms
/// for the droplet to pinch off, and goes in 150 ms.
const ease: ui.motion.Easing = .cubicBezier(0.2, 0.8, 0.2, 1);
const cross_wait: f32 = 0.15;
/// The shake: these steps of x in 0.2 s, each on easeIn.
const shake_x = [_]f32{ 0, -2, 2, -2, 2, 0 };
const shake_time: f32 = 0.2;
const shake_ease: ui.motion.Easing = .cubicBezier(0.42, 0, 1, 1);
/// The message: in from 20 below at 0.9 on a spring (bounce 0.2, visual
/// duration 0.2 s), there `hide_after`, then up 20 at 1.4 in 0.3 s.
const hide_after: f32 = 2;
const leave_time: f32 = 0.3;
const leave_ease: ui.motion.Easing = .cubicBezier(0, 0, 0.58, 1);

pub const FieldOptions = struct {
    look: panels.Tone = .{},
    width: f32 = 320,
    height: f32 = 40,
    placeholder: []const u8 = "",
    /// An SVG document at its start: `ui.lucide.svg("search")`.
    icon: ?[]const u8 = null,
    /// A clear button that pinches off the end while there is text.
    clearable: bool = true,
    /// When its value last failed its check (`c.time`, say on a submit):
    /// the field shakes, and `message` rises in under it for a while.
    invalid_at: ?f64 = null,
    message: []const u8 = "",
    key: []const u8 = "liquid.field",
};

/// A text field of frosted glass whose clear button is a droplet of it.
pub fn field(c: *ui.Context, buffer: *ui.TextBuffer, opts: FieldOptions) ui.TextFieldResult {
    const t = opts.look.tokens;
    const h = opts.height;
    const pad = @round(h * 0.4);
    const calm = ui.motion.reduced(c);
    const since: f32 = if (opts.invalid_at) |at| @floatCast(c.time - at) else 99;
    const box = c.open(.{ .direction = .row, .width = .{ .px = opts.width }, .height = .{ .px = h }, .padding = .xy(pad, 0), .align_items = .center, .transform = .translation(if (calm) 0 else shake(since), 0) }, opts.key);
    const it = c.interact(box, .{});
    const id = it.id;
    const out = opts.clearable and buffer.len > 0;
    if (!calm and since >= 0 and since < hide_after + leave_time) c.animationFrame();

    // The droplet: apart on the kit's slow spring, in on its quick one,
    // its bridge held flat while it closes.
    const d = ui.motion.animateTo(c, id, "liquid.drop", if (out) 1 else 0, if (out) action.droplet_out else action.droplet_in);
    var closing: f32 = if (out) 0 else 1;
    if (ui.motion.channel(c, id, "liquid.closing", 0)) |ch| {
        const was: f32 = @floatCast(ch[0].value);
        if (!calm) closing = std.math.clamp(was + @min(c.dt, 0.1) * (if (out) @as(f32, -12) else 12), 0, 1);
        ch[0].value = closing;
        if (closing != was) c.animationFrame();
    }
    const lit = melt.pressLight(c, id, it.pressed, h);
    if (it.rect) |r| {
        var shapes = melt.pill(r.w, h, std.math.clamp(d, 0, 1.06), closing, 1, 0, 0, 0);
        shapes[0].x -= pad;
        shapes[1].x -= pad;
        const p = melt.pressPoint(c, it, r);
        melt.drops(c, shapes[0], &.{shapes[1]}, .{
            .tint = if (opts.look.dark) .{ .r = 0.09, .g = 0.09, .b = 0.1, .a = 0.74 } else .{ .r = 1, .g = 1, .b = 1, .a = 0.74 },
            .blur = 3.5,
            .bend = 6,
            .band = 8,
            .sheen = if (opts.look.dark) 0.05 else 0.1,
            .shadow = 0.2,
            .flash = lit[0],
            .reach = lit[1],
            .flash_at = .{ p[0] - pad, p[1] },
        });
    } else c.animationFrame();

    if (opts.icon) |svg| {
        _ = ui.svg(c, svg, .{ .width = 16, .height = 16, .crisp = true, .color = t.text.alpha(0.6) });
        _ = c.leaf(.{ .width = .{ .px = 8 } }, .none, "gap");
    }
    _ = c.open(.{ .grow = 1 }, "text");
    const res = ui.textField(c, buffer, .{ .placeholder = opts.placeholder, .bare = true, .width = .fill, .size = 14, .label = opts.placeholder });
    c.end();
    // The text's room closes as the body pulls back from the droplet.
    const room = ui.motion.animateTo(c, id, "liquid.room", if (out) h * apart - pad / 2 else 0, .curve(0.3, ease));
    _ = c.leaf(.{ .width = .{ .px = room } }, .none, "room");

    if (opts.clearable) {
        // The cross comes in once the droplet has pinched off.
        var waited = true;
        // (One channel at a time: making one may move the others.)
        var flipped = false;
        if (ui.motion.channel(c, id, "liquid.out", 0)) |shown| if ((shown[0].value > 0.5) != out) {
            shown[0].value = if (out) 1 else 0;
            flipped = true;
        };
        if (ui.motion.channel(c, id, "liquid.out_at", -10)) |flip| {
            if (flipped) flip[0].value = c.time;
            waited = calm or c.time - flip[0].value >= cross_wait;
        }
        if (out and !waited) c.animationFrame();
        const a = ui.motion.animateTo(c, id, "liquid.cross", if (out and waited) 1 else 0, .curve(if (out) 0.3 else 0.15, ease));
        const x = c.open(.{ .absolute = true, .offset = .{ .x = (if (it.rect) |r| r.w else opts.width) - h - pad, .y = 0 }, .width = .{ .px = h }, .height = .{ .px = h }, .align_items = .center, .justify = .center, .control = out, .opacity = 0.7 * a, .transform = if (calm) .identity else .scaling(0.4 + 0.6 * a, 0.4 + 0.6 * a) }, "clear");
        const xi = c.interact(x, .{ .focusable = out, .keys = true });
        if (out and xi.hovered) c.cursor = .hand;
        if (out and xi.clicked) {
            buffer.clear();
            c.changed = true;
        }
        _ = ui.svg(c, ui.lucide.svg("x"), .{ .width = 16, .height = 16, .crisp = true, .color = t.text });
        c.end();
    }
    if (opts.message.len > 0 and since >= 0 and since < hide_after + leave_time) message(c, opts, since, calm, pad);
    c.end();
    return res;
}

/// The shake's x, `since` seconds after the value failed.
pub fn shake(since: f32) f32 {
    if (since < 0 or since >= shake_time) return 0;
    const steps: f32 = shake_x.len - 1;
    const f = since / shake_time * steps;
    const k: usize = @intFromFloat(@floor(f));
    return melt.lerp(shake_x[k], shake_x[k + 1], shake_ease.at(f - @floor(f)));
}

/// How far the message has come in, `since` seconds after it came: the
/// kit's spring (stiffness (2π / 1.2 × 0.2)², ζ 0.8), overshooting a little.
pub fn arrival(since: f32) f32 {
    const omega = 2 * std.math.pi / (0.2 * 1.2);
    const zeta: f32 = 0.8;
    const wd = omega * @sqrt(1 - zeta * zeta);
    const e = @exp(-zeta * omega * since);
    return 1 - e * (@cos(wd * since) + zeta * omega / wd * @sin(wd * since));
}

fn message(c: *ui.Context, opts: FieldOptions, since: f32, calm: bool, pad: f32) void {
    const p = if (calm) std.math.clamp(since / 0.15, 0, 1) else arrival(since);
    const gone = if (since < hide_after) 0 else leave_ease.at(std.math.clamp((since - hide_after) / (if (calm) 0.15 else leave_time), 0, 1));
    const y = if (calm) 0 else melt.lerp(20 * (1 - p), -20, gone);
    const s = if (calm) 1 else melt.lerp(0.9 + 0.1 * p, 1.4, gone);
    // A pill under the field, taking no room.
    _ = c.open(.{ .absolute = true, .offset = .{ .x = -pad, .y = opts.height + 4 }, .width = .{ .px = opts.width }, .align_items = .center }, "message");
    _ = c.open(.{ .padding = .xy(14, 6), .radius = 999, .background = if (opts.look.dark) .{ .r = 1, .g = 0.36, .b = 0.42, .a = 0.16 } else .{ .r = 0.81, .g = 0.17, .b = 0.24, .a = 0.12 }, .opacity = std.math.clamp(p, 0, 1) * (1 - gone), .transform = Pose.of(y, s) }, "pill");
    ui.text(c, opts.message, .{ .size = 14, .color = if (opts.look.dark) .hex(0xffa3ac) else .hex(0xa12d39) });
    c.end();
    c.end();
}

const Pose = struct {
    fn of(y: f32, s: f32) ui.Affine {
        return ui.Affine.scaling(s, s).then(.translation(0, y));
    }
};

test "the shake goes left and right two points, and is still after 0.2 s" {
    try std.testing.expectEqual(@as(f32, 0), shake(0));
    try std.testing.expectApproxEqAbs(@as(f32, -2), shake(0.04), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2), shake(0.08), 1e-4);
    try std.testing.expectEqual(@as(f32, 0), shake(0.2));
}

test "the message comes in on a spring that overshoots a little" {
    try std.testing.expectEqual(@as(f32, 0), arrival(0));
    var top: f32 = 0;
    var k: f32 = 0;
    while (k < 1) : (k += 0.005) top = @max(top, arrival(k));
    try std.testing.expect(top > 1.005 and top < 1.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1), arrival(1), 1e-3);
}
