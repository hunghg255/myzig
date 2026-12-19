//! Native UI on Linux: a GtkGLArea whose frames OpenGL draws (`ui/gl.zig`,
//! through `ui/gl_gtk.zig`), or, without a GPU or GL, a GtkDrawingArea that
//! shows frames the CPU renderer draws (cairo puts them on screen, at the
//! monitor's scale), fed the pointer, the wheel, keys and an input method's
//! text. Frames run on input and while something animates (a tick
//! callback); idle, nothing runs.
const std = @import("std");
const gtk = @import("gtk.zig");
const ui = @import("../ui/ui.zig");
const types = @import("../ui/types.zig");
const gpu = @import("../ui/gpu.zig");
const gl_gtk = @import("../ui/gl_gtk.zig");
const damage = @import("../ui/damage.zig");
const text = @import("../ui/text.zig");
const frame_mod = @import("../ui/frame.zig");
const ctx_mod = @import("../ui/context.zig");
const clock = @import("../ui/clock.zig");
const Theme = @import("../ui/theme.zig").Theme;
const Context = ctx_mod.Context;
const Window = @import("window.zig").Window;
const surface_access = @import("surface_access.zig");
const surface_ime = @import("surface_ime.zig");
const ime_hooks = @import("../ui/ime.zig");
const options = @import("build_options");

/// `-Dvulkan=true`: frames are drawn with Vulkan where a driver exists
/// (`surface_vk.zig`); the default build does not reference it.
const use_vulkan = @hasDecl(options, "vulkan") and options.vulkan;
const surface_vk = if (use_vulkan) @import("surface_vk.zig") else struct {};
const VkState = if (use_vulkan) ?*surface_vk.State else void;

pub const Surface = struct {
    gpa: std.mem.Allocator,
    window: *Window,
    area: *gtk.Widget,
    im: *anyopaque,
    text: text.TextSystem,
    ctx: Context,
    /// Keys down, by code: GTK repeats presses while a key is held.
    held: [16]u21 = @splat(0),
    view: ui.View,
    instances: std.ArrayList(gpu.Instance) = .empty,
    pixels: []u8 = &.{},
    pixel_w: usize = 0,
    pixel_h: usize = 0,
    /// Instances changed since the pixels were drawn.
    stale: bool = true,
    /// What changed since the pixels were drawn on the CPU (`damage.zig`).
    cpu_damage: ?damage.Differ = null,
    /// The area is a GtkGLArea: frames are drawn in its render signal.
    gl_area: bool = false,
    gpu: gl_gtk.Gpu = .{},
    size: types.Size = .{},
    scale: f32 = 1,
    last_frame_time: f64 = 0,
    start_time: f64,
    tick: c_uint = 0,
    idle: c_uint = 0,
    /// A frame asked for later (`frameIn`).
    later: c_uint = 0,
    theme_override: ?Theme = null,
    cursor: ctx_mod.Cursor = .arrow,
    /// Text the input method committed during this key event.
    committed: std.ArrayList(u8) = .empty,
    ime: surface_ime.State = .{},
    /// The press that started a double or triple click was already sent.
    pressed: bool = false,
    zoom: @import("surface_zoom.zig").State = .{},
    /// AT-SPI's view of the frames, while assistive technology is on.
    access: ?*@import("atspi.zig").Link = null,
    access_tried: bool = false,
    /// The Vulkan renderer, when this surface draws with it.
    vkr: VkState = if (use_vulkan) null else {},

    pub fn create(window: *Window, view: ui.View, theme_override: ?Theme) !*Surface {
        const gpa = window.app.gpa;
        const self = try gpa.create(Surface);
        errdefer gpa.destroy(self);
        const g = &gtk.api;
        const vkr: VkState = if (use_vulkan) surface_vk.State.create(gpa, window.app.options.name) else {};
        const have_vk = if (use_vulkan) vkr != null else false;
        const gl_area = if (have_vk) null else gl_gtk.newArea();
        const area = gl_area orelse g.gtk_drawing_area_new();
        self.* = .{
            .gpa = gpa,
            .window = window,
            .area = area,
            .gl_area = gl_area != null,
            .vkr = vkr,
            .im = g.gtk_im_multicontext_new(),
            .text = .init(gpa),
            .ctx = undefined,
            .view = view,
            .theme_override = theme_override,
            .start_time = clock.now(),
        };
        self.ctx = .init(gpa, &self.text);
        self.ctx.host = window;
        g.gtk_widget_set_can_focus(area, 1);
        g.gtk_widget_add_events(area, gtk.pointer_motion_mask | gtk.button_press_mask | gtk.button_release_mask | gtk.key_press_mask | gtk.key_release_mask | gtk.leave_notify_mask | gtk.focus_change_mask | gtk.scroll_mask | gtk.smooth_scroll_mask);
        gtk.connect(area, "draw", @ptrCast(&onDraw), self);
        gtk.connect(area, "size-allocate", @ptrCast(&onSize), self);
        gtk.connect(area, "button-press-event", @ptrCast(&onPress), self);
        gtk.connect(area, "button-release-event", @ptrCast(&onRelease), self);
        gtk.connect(area, "motion-notify-event", @ptrCast(&onMotion), self);
        gtk.connect(area, "leave-notify-event", @ptrCast(&onLeave), self);
        gtk.connect(area, "scroll-event", @ptrCast(&onScroll), self);
        @import("surface_zoom.zig").install(self);
        gtk.connect(area, "key-press-event", @ptrCast(&onKey), self);
        gtk.connect(area, "key-release-event", @ptrCast(&onKeyRelease), self);
        gtk.connect(area, "focus-in-event", @ptrCast(&onFocusIn), self);
        gtk.connect(area, "focus-out-event", @ptrCast(&onFocusOut), self);
        gtk.connect(area, "realize", @ptrCast(&onRealize), self);
        if (gl_area != null) {
            gtk.connect(area, "render", @ptrCast(&onRender), self);
            gtk.connect(area, "unrealize", @ptrCast(&onUnrealize), self);
        }
        gtk.connect(self.im, "commit", @ptrCast(&surface_ime.onCommit), self);
        g.gtk_container_add(window.gtkwindow.?, area);
        return self;
    }

    pub fn destroy(self: *Surface) void {
        @import("surface_zoom.zig").destroy(self);
        surface_access.destroy(self);
        const g = &gtk.api;
        if (self.tick != 0) g.gtk_widget_remove_tick_callback(self.area, self.tick);
        if (self.idle != 0) _ = g.g_source_remove(self.idle);
        if (self.later != 0) _ = g.g_source_remove(self.later);
        if (self.gl_area) {
            // The area outlives the surface a little: it is unrealized later.
            self.gpu.release(self.gpa, self.area);
            gl_gtk.disconnect(self.area, self);
        }
        if (use_vulkan) if (self.vkr) |v| v.destroy(self.gpa);
        g.g_object_unref(self.im);
        if (self.cpu_damage) |*d| d.deinit();
        self.instances.deinit(self.gpa);
        self.committed.deinit(self.gpa);
        self.gpa.free(self.pixels);
        self.ctx.deinit();
        self.text.deinit();
        self.gpa.destroy(self);
    }

    fn theme(self: *Surface) Theme {
        if (self.theme_override) |t| return t;
        return if (@import("desktop.zig").isDark()) Theme.dark_theme else Theme.light;
    }

    /// Builds, lays out and paints a frame; it is drawn when GTK draws.
    pub fn frame(self: *Surface) void {
        if (self.size.w <= 0 or self.size.h <= 0) return;
        const c = &self.ctx;
        const now = clock.now();
        const dt: f32 = if (self.last_frame_time > 0) @floatCast(@min(now - self.last_frame_time, 0.1)) else 1.0 / 60.0;
        self.last_frame_time = now;
        const r = frame_mod.run(c, self.view, &self.text, &self.instances, self.size, self.scale, self.theme(), dt, now - self.start_time);
        surface_access.afterFrame(self);
        if (ime_hooks.hooks) |h| h.after_frame(self);
        self.stale = true;
        gtk.api.gtk_widget_queue_draw(self.area);
        self.updateCursor();
        const more = c.animating or r.hot_changed;
        if (more and self.tick == 0) {
            self.tick = gtk.api.gtk_widget_add_tick_callback(self.area, onTick, self, null);
        } else if (!more and self.later == 0) if (c.frame_in) |s| {
            // Something changes now and then: one frame, that much later.
            self.later = gtk.api.g_timeout_add(@intFromFloat(@max(1, s * 1000)), onLater, self);
        };
        if (!c.animating) self.last_frame_time = 0;
    }

    /// A frame soon, for changes from outside the view (a process's output).
    pub fn requestFrame(self: *Surface) void {
        self.ctx.wantView();
        if (self.idle == 0) self.idle = gtk.api.g_idle_add(onIdle, self);
    }

    fn onLater(data: ?*anyopaque) callconv(.c) c_int {
        const self: *Surface = @ptrCast(@alignCast(data));
        self.later = 0;
        self.frame();
        return 0;
    }

    fn onIdle(data: ?*anyopaque) callconv(.c) c_int {
        const self: *Surface = @ptrCast(@alignCast(data));
        self.idle = 0;
        self.frame();
        return 0;
    }

    fn onTick(_: *gtk.Widget, _: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
        const self: *Surface = @ptrCast(@alignCast(data));
        self.frame();
        if (self.ctx.animating) return 1;
        self.tick = 0;
        return 0;
    }

    /// What draws this surface's frames: "vulkan <device>", "opengl" or "cpu".
    pub fn rendererName(self: *const Surface) []const u8 {
        if (use_vulkan) if (self.vkr) |v| return v.name();
        return if (self.gl_area and gl_gtk.hasContext(self.area)) "opengl" else "cpu";
    }

    /// Draws the frame into the pixels now, for tests.
    pub fn drawNow(self: *Surface) void {
        self.render();
    }

    /// Draws the instances into the pixels, sized to the widget.
    fn render(self: *Surface) void {
        if (use_vulkan) if (self.vkr) |v| if (surface_vk.renderInto(v, self)) return;
        const w: usize = @intFromFloat(@max(1, @round(self.size.w * self.scale)));
        const h: usize = @intFromFloat(@max(1, @round(self.size.h * self.scale)));
        if (w != self.pixel_w or h != self.pixel_h) {
            const px = self.gpa.alloc(u8, w * h * 4) catch return;
            self.gpa.free(self.pixels);
            self.pixels = px;
            self.pixel_w = w;
            self.pixel_h = h;
            if (self.cpu_damage) |*d| d.invalidate();
        }
        if (self.cpu_damage == null) self.cpu_damage = .init(self.gpa);
        const d = &self.cpu_damage.?;
        const out: gpu.Pixels = .{ .bytes = self.pixels, .width = w, .height = h };
        const f: damage.Frame = .{ .instances = self.instances.items, .width = @intCast(w), .height = @intCast(h), .scale = self.scale, .clear = self.ctx.theme.background, .atlas = damage.atlasKey(&self.text.atlas), .images = self.text.images.generation };
        _ = damage.drawCpu(d, out, f, self.text.atlas.mask(), self.text.images.pictures(), false);
        self.stale = false;
    }

    fn updateCursor(self: *Surface) void {
        const want: ctx_mod.Cursor = self.ctx.cursor orelse if (self.ctx.cursor_text) .text else if (self.ctx.cursor_hand) .hand else .arrow;
        if (want == self.cursor) return;
        self.cursor = want;
        const g = &gtk.api;
        const win = g.gtk_widget_get_window(self.area) orelse return;
        const name: [*:0]const u8 = switch (want) {
            .arrow => "default",
            .hand => "pointer",
            .text => "text",
            .resize_left_right => "col-resize",
            .resize_up_down => "row-resize",
        };
        g.gdk_window_set_cursor(win, g.gdk_cursor_new_from_name(g.gdk_display_get_default(), name));
    }

    fn setMouse(self: *Surface, e: *gtk.Event) void {
        const g = &gtk.api;
        var x: f64 = 0;
        var y: f64 = 0;
        _ = g.gdk_event_get_coords(e, &x, &y);
        self.ctx.input.mouse = .{ .x = @floatCast(x), .y = @floatCast(y) };
        var state: c_uint = 0;
        _ = g.gdk_event_get_state(e, &state);
        self.ctx.input.shift = state & gtk.shift_mask != 0;
        self.ctx.input.cmd = false;
        self.ctx.input.ctrl = state & gtk.control_mask != 0;
    }
};

fn of(data: ?*anyopaque) *Surface {
    return @ptrCast(@alignCast(data));
}

fn onRealize(_: *gtk.Widget, data: ?*anyopaque) callconv(.c) void {
    const s = of(data);
    gtk.api.gtk_im_context_set_client_window(s.im, gtk.api.gtk_widget_get_window(s.area));
}

fn onDraw(_: *gtk.Widget, cr: *anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    const g = &gtk.api;
    // A GtkGLArea with a context draws in its render signal; without one,
    // it draws with cairo, as a drawing area.
    if (s.gl_area and gl_gtk.hasContext(s.area)) return 0;
    if (s.stale or s.pixels.len == 0) s.render();
    if (s.pixels.len == 0) return 0;
    // ARGB32 on a little-endian machine is BGRA: the renderer's order.
    const surf = g.cairo_image_surface_create_for_data(s.pixels.ptr, 0, @intCast(s.pixel_w), @intCast(s.pixel_h), @intCast(s.pixel_w * 4));
    defer g.cairo_surface_destroy(surf);
    g.cairo_surface_set_device_scale(surf, s.scale, s.scale);
    g.cairo_set_source_surface(cr, surf, 0, 0);
    g.cairo_paint(cr);
    return 1;
}

/// The GtkGLArea's frame, into the framebuffer GTK bound, its size: drawn
/// by OpenGL, or drawn on the CPU and copied in when OpenGL can't.
fn onRender(area: *gtk.Widget, _: *anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    const g = &gtk.api;
    const scale = @max(1, g.gtk_widget_get_scale_factor(area));
    const w: u32 = @intCast(@max(1, g.gtk_widget_get_allocated_width(area) * scale));
    const h: u32 = @intCast(@max(1, g.gtk_widget_get_allocated_height(area) * scale));
    if (s.gpu.render(s.gpa, &s.text, s.instances.items, s.scale, w, h, s.ctx.theme.background)) return 1;
    if (s.stale or s.pixels.len == 0) s.render();
    if (s.pixel_w == w and s.pixel_h == h) s.gpu.present(s.gpa, s.pixels, w, h);
    return 1;
}

/// The area's context goes: so does what it held.
fn onUnrealize(area: *gtk.Widget, data: ?*anyopaque) callconv(.c) void {
    const s = of(data);
    s.gpu.release(s.gpa, area);
}

fn onSize(w: *gtk.Widget, _: *anyopaque, data: ?*anyopaque) callconv(.c) void {
    const s = of(data);
    const g = &gtk.api;
    // GTK makes a GtkGLArea's buffers anew as it allocates it.
    s.gpu.invalidate();
    const size: types.Size = .{ .w = @floatFromInt(g.gtk_widget_get_allocated_width(w)), .h = @floatFromInt(g.gtk_widget_get_allocated_height(w)) };
    const scale: f32 = @floatFromInt(@max(1, g.gtk_widget_get_scale_factor(w)));
    if (size.w == s.size.w and size.h == s.size.h and scale == s.scale) return;
    s.size = size;
    s.scale = scale;
    s.text.setScale(scale);
    s.frame();
}

fn onPress(w: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    const g = &gtk.api;
    g.gtk_widget_grab_focus(w);
    var button: c_uint = 0;
    _ = g.gdk_event_get_button(e, &button);
    if (button == 3 or button == 2) {
        s.setMouse(e);
        s.ctx.updateHot();
        if (button == 3) s.ctx.input.right_pressed = true else s.ctx.input.middle_pressed = true;
        s.frame();
        return 1;
    }
    if (button != 1) return 0;
    s.setMouse(e);
    var count: c_uint = 1;
    _ = g.gdk_event_get_click_count(e, &count);
    const kind = g.gdk_event_get_event_type(e);
    s.ctx.input.click_count = count;
    // The empty title bar of a hidden or frameless window moves it.
    if (kind != gtk.triple_press and s.window.pressAt(e, s.ctx.input.mouse.x, s.ctx.input.mouse.y, if (kind == gtk.double_press) 2 else 1)) return 1;
    // GTK sends a press for each click and then one more for a double
    // or triple click: that one only tells the count.
    if (kind == gtk.double_press or kind == gtk.triple_press) {
        s.ctx.input.pressed = true;
        s.frame();
        return 1;
    }
    s.ctx.updateHot();
    s.ctx.pointerDown();
    s.frame();
    return 1;
}

fn onRelease(_: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    var button: c_uint = 0;
    _ = gtk.api.gdk_event_get_button(e, &button);
    if (button != 1) return 0;
    s.setMouse(e);
    s.ctx.updateHot();
    s.ctx.pointerUp();
    s.frame();
    return 1;
}

fn onMotion(_: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    s.setMouse(e);
    const before = s.ctx.hot;
    s.ctx.updateHot();
    if (s.ctx.input.down or s.ctx.hot != before or s.ctx.wants_moves) {
        s.frame();
    } else if (s.ctx.pointerOverText() != s.ctx.cursor_text) {
        // Onto or off text that selects: the cursor only.
        s.ctx.cursor_text = !s.ctx.cursor_text;
        s.updateCursor();
    }
    return 1;
}

fn onLeave(_: *gtk.Widget, _: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    s.ctx.input.mouse = .{ .x = -1e6, .y = -1e6 };
    if (s.ctx.hot != 0) {
        s.ctx.updateHot();
        s.frame();
    }
    return 0;
}

fn onScroll(_: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    const g = &gtk.api;
    s.setMouse(e);
    var dx: f64 = 0;
    var dy: f64 = 0;
    var delta: f32 = 0;
    // A wheel's notches (whole lines) glide (`ui/wheel.zig`); a touchpad's
    // fractions follow the fingers.
    var notch = true;
    const precise = g.gdk_event_get_scroll_deltas(e, &dx, &dy) != 0;
    if (precise) {
        // Smooth deltas are in lines of about 40 pixels; up is negative.
        delta = @floatCast(-dy * 40);
        notch = dy != 0 and dy == @round(dy);
    } else {
        var dir: c_int = 0;
        _ = g.gdk_event_get_scroll_direction(e, &dir);
        delta = if (dir == 0) 48 else if (dir == 1) -48 else 0;
    }
    if (@import("../ui/gesture.zig").deliver(&s.ctx, .{ .kind = .scroll, .dx = @floatCast(dx * 40), .dy = -delta, .precise = precise })) {
        s.frame();
        return 1;
    }
    if (if (notch) s.ctx.applyWheel(delta) else s.ctx.applyScroll(delta)) {
        s.frame();
        s.ctx.updateHot();
    } else if (s.ctx.wants_wheel) {
        s.ctx.input.scroll = .{ .y = delta };
        s.ctx.input.scroll_notch = notch;
        s.frame();
    }
    return 1;
}

fn onFocusIn(_: *gtk.Widget, _: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    gtk.api.gtk_im_context_focus_in(of(data).im);
    return 0;
}

fn onFocusOut(_: *gtk.Widget, _: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    gtk.api.gtk_im_context_focus_out(of(data).im);
    return 0;
}

/// GDK key values of the keys that are not text.
fn keyOf(keyval: c_uint) ?ctx_mod.Key {
    return switch (keyval) {
        0xff08 => .backspace,
        0xffff => .delete,
        0xff51 => .left,
        0xff52 => .up,
        0xff53 => .right,
        0xff54 => .down,
        0xff50 => .home,
        0xff57 => .end,
        0xff0d, 0xff8d => .enter,
        0xff09, 0xfe20 => .tab,
        0xff1b => .escape,
        0xff55 => .page_up,
        0xff56 => .page_down,
        0xffbe...0xffc9 => @fromBackingInt(@intCast(@backingInt(ctx_mod.Key.f1) + (keyval - 0xffbe))),
        else => null,
    };
}

/// A key as views see it (`Input.key_down`): characters lowercase, other
/// keys as `Shortcut.up` and the like.
fn codeOf(keyval: c_uint) u21 {
    const S = ui.Shortcut;
    return switch (keyval) {
        0xff52 => S.up,
        0xff54 => S.down,
        0xff51 => S.left,
        0xff53 => S.right,
        0xff09, 0xfe20 => S.tab,
        0xff1b => S.escape,
        0xff0d, 0xff8d => S.enter,
        0xffe1, 0xffe2 => 0xF710, // shift
        0xffe3, 0xffe4 => 0xF711, // control
        0xffe9, 0xffea => 0xF712, // alt
        else => blk: {
            const cp: u21 = @intCast(gtk.api.gdk_keyval_to_unicode(keyval));
            break :blk if (cp < 128) std.ascii.toLower(@intCast(cp)) else cp;
        },
    };
}

fn onKey(w: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    if (s.ctx.wants_keys) {
        var keyval: c_uint = 0;
        _ = gtk.api.gdk_event_get_keyval(e, &keyval);
        const code = codeOf(keyval);
        // A repeat while held is no new edge.
        if (code != 0 and std.mem.indexOfScalar(u21, &s.held, code) == null) {
            if (std.mem.indexOfScalar(u21, &s.held, 0)) |free| s.held[free] = code;
            s.ctx.input.key_down = code;
            s.ctx.input.key_down_code = @import("keycode_gdk.zig").of(e);
        }
    }
    const taken = onKeyPress(w, e, data);
    if (s.ctx.input.key_down != null) s.frame();
    return taken;
}

fn onKeyRelease(_: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    var keyval: c_uint = 0;
    _ = gtk.api.gdk_event_get_keyval(e, &keyval);
    const code = codeOf(keyval);
    if (std.mem.indexOfScalar(u21, &s.held, code)) |i| s.held[i] = 0;
    if (!s.ctx.wants_keys or code == 0) return 0;
    s.ctx.input.key_up = code;
    s.ctx.input.key_up_code = @import("keycode_gdk.zig").of(e);
    s.frame();
    return 1;
}

fn onKeyPress(_: *gtk.Widget, e: *gtk.Event, data: ?*anyopaque) callconv(.c) c_int {
    const s = of(data);
    const g = &gtk.api;
    var keyval: c_uint = 0;
    var state: c_uint = 0;
    _ = g.gdk_event_get_keyval(e, &keyval);
    _ = g.gdk_event_get_state(e, &state);
    const in = &s.ctx.input;
    in.shift = state & gtk.shift_mask != 0;
    in.cmd = false;
    if (ime_hooks.hooks) |h| if (h.key(s, e)) return 1;
    const ctrl = state & gtk.control_mask != 0;
    in.ctrl = ctrl;
    const alt = state & gtk.alt_mask != 0;
    const key = keyOf(keyval);
    // Key combinations go to the menus' accelerators, then the view.
    const special: ?u21 = if (key) |k| switch (k) {
        .up => ui.Shortcut.up,
        .down => ui.Shortcut.down,
        .left => ui.Shortcut.left,
        .right => ui.Shortcut.right,
        .tab => ui.Shortcut.tab,
        .escape => ui.Shortcut.escape,
        .enter => ui.Shortcut.enter,
        else => null,
    } else null;
    const cp: u21 = @intCast(g.gdk_keyval_to_unicode(keyval));
    const base: u21 = special orelse if (cp < 128) std.ascii.toLower(@intCast(cp)) else cp;
    if (base != 0 and (ctrl or alt or (special != null and (base == ui.Shortcut.up or base == ui.Shortcut.down or base == ui.Shortcut.tab or base == ui.Shortcut.escape)))) {
        const sc: ui.Shortcut = .{ .key = base, .ctrl = ctrl, .alt = alt, .shift = in.shift };
        const first = s.ctx.keys_first;
        if (!first and s.window.app.accelerator(sc)) return 1;
        if (ctrl and s.ctx.focused_text != null and editShortcut(s, base)) return 1;
        s.ctx.shortcut_taken = false;
        in.shortcut = sc;
        s.frame();
        in.shortcut = null;
        if (s.ctx.shortcut_taken) return 1;
        if (first and s.window.app.accelerator(sc)) return 1;
    }
    if (key) |k| {
        in.key = k;
        s.frame();
        return 1;
    }
    if (ctrl) return 0;
    s.committed.clearRetainingCapacity();
    if (surface_ime.filter(s, e) == 0 and cp >= 0x20 and cp != 0x7f) {
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch return 0;
        s.committed.appendSlice(s.gpa, buf[0..n]) catch {};
    }
    if (s.committed.items.len == 0) return 1;
    in.chars = s.committed.items;
    s.frame();
    return 1;
}

/// Ctrl+C, X, V and A in a text field: copy, cut, paste, select all.
fn editShortcut(s: *Surface, key: u21) bool {
    const op: ctx_mod.TextOp = switch (key) {
        'c' => .{ .command = .copy },
        'x' => .{ .command = .cut },
        'a' => .{ .command = .select_all },
        'v' => {
            const pasted = @import("desktop.zig").clipboard.readText(s.gpa) catch return true;
            // No text: the view may take Ctrl+V for something else (an image).
            const t = pasted orelse return false;
            defer s.gpa.free(t);
            const multiline = if (s.ctx.focused_text) |f| f.multiline else false;
            var ops = [1]ctx_mod.TextOp{.{ .insert = ctx_mod.pasteText(t, multiline) }};
            s.ctx.input.ops = &ops;
            s.frame();
            s.ctx.input.ops = &.{};
            return true;
        },
        else => return false,
    };
    var ops = [1]ctx_mod.TextOp{op};
    s.ctx.input.ops = &ops;
    s.frame();
    s.ctx.input.ops = &.{};
    return true;
}
