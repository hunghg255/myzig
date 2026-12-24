//! Native UI's frames drawn with Vulkan on Linux (`-Dvulkan=true`): GTK has
//! no Vulkan surface to draw into, so a surface keeps a GtkDrawingArea,
//! draws each frame with `ui/vk.zig` into a target of the area's size,
//! reads it back, and shows the pixels through cairo as it shows those of
//! the CPU renderer (premultiplied BGRA is cairo's ARGB32 on a
//! little-endian machine). Where there is no Vulkan driver, `create`
//! returns null and the surface draws as it does without the option.
//!
//! Frames draw in part: the target keeps the last frame, and only what
//! changed since (`damage.zig`, one rectangle) is drawn over it and read
//! back, by one submission, into the surface's pixels; a frame that
//! changed nothing is not drawn or read back.
//!
//! `MYZIG_RENDERER=cpu` or `=gl` keeps Vulkan out of it.
const std = @import("std");
const vk = @import("../ui/vk.zig");
const damage = @import("../ui/damage.zig");
const text_mod = @import("../ui/text.zig");
const types = @import("../ui/types.zig");

pub const State = struct {
    renderer: vk.Renderer,
    target: ?vk.Renderer.Target = null,
    differ: ?damage.Differ = null,
    /// The target holds the last frame drawn.
    held: bool = false,

    /// What a frame came to.
    pub const Result = enum {
        /// The pixels are the frame: drawn, or right already.
        shown,
        /// Vulkan failed: the caller draws on the CPU from now on.
        failed,
    };

    /// A Vulkan renderer for a surface, or null: asked not to (`MYZIG_RENDERER`)
    /// or no driver or device. Its pipeline cache is kept in the cache
    /// directory of the app named `app_name` (`vk_cache.zig`).
    pub fn create(gpa: std.mem.Allocator, app_name: []const u8) ?*State {
        if (std.c.getenv("MYZIG_RENDERER")) |v| if (v[0] == 'c' or v[0] == 'g') return null;
        const self = gpa.create(State) catch return null;
        // Tests touch no file outside their temporary directories.
        const dir = if (@import("builtin").is_test) null else @import("../paths.zig").appPath(gpa, .cache, app_name) catch null;
        defer if (dir) |d| gpa.free(d);
        const path = if (dir) |d| std.fs.path.join(gpa, &.{ d, "vulkan-pipelines.bin" }) catch null else null;
        defer if (path) |p| gpa.free(p);
        self.* = .{ .renderer = vk.Renderer.initWith(gpa, .{ .pipeline_cache = path }) catch |e| {
            std.log.info("myzig: no Vulkan renderer ({s}): frames are drawn another way", .{@errorName(e)});
            gpa.destroy(self);
            return null;
        } };
        std.log.info("myzig: native UI is drawn with Vulkan on {s}", .{self.renderer.name()});
        return self;
    }

    pub fn destroy(self: *State, gpa: std.mem.Allocator) void {
        if (self.target) |*t| self.renderer.freeTarget(t);
        if (self.differ) |*d| d.deinit();
        self.renderer.deinit();
        gpa.destroy(self);
    }

    pub fn name(self: *const State) []const u8 {
        return self.renderer.name();
    }

    /// The area was allocated again, or its pixels are gone: draw whole.
    pub fn invalidate(self: *State) void {
        self.held = false;
    }

    /// Draws a frame, whole or in part, into `out`, which holds the last
    /// one, or anything after `invalidate`.
    pub fn render(self: *State, gpa: std.mem.Allocator, text: *text_mod.TextSystem, instances: []const vk.Instance, scale: f32, out: vk.Pixels, clear: types.Color) Result {
        const w: u32 = @intCast(out.width);
        const h: u32 = @intCast(out.height);
        const r = &self.renderer;
        if (self.target) |t| if (t.w != w or t.h != h) {
            r.freeTarget(&self.target.?);
            self.target = null;
            self.held = false;
        };
        if (self.target == null) {
            self.target = r.newTarget(w, h) catch |e| return fail("target", e);
            self.held = false;
        }
        r.syncAtlas(text.atlas.mask(), text.atlas.generation, text.atlas.takeDirty());
        r.syncImages(&text.images);
        if (self.differ == null) self.differ = .init(gpa);
        const d = &self.differ.?;
        const f: damage.Frame = .{ .instances = instances, .width = w, .height = h, .scale = scale, .clear = clear, .atlas = damage.atlasKey(&text.atlas), .images = text.images.generation };
        var part: ?damage.Box = null;
        if (damage.enabled()) {
            const since = d.diff(f);
            if (self.held) if (d.planOne(f, since)) |p| {
                if (damage.empty(p)) return .shown;
                part = p;
            };
        }
        self.held = false;
        const tg = self.target.?;
        r.drawInto(tg, out, d.visible(f, part), scale, clear, part) catch |e| return fail("draw", e);
        d.remember(f);
        self.held = true;
        return .shown;
    }

    fn fail(what: []const u8, e: anyerror) Result {
        std.log.warn("myzig: Vulkan failed ({s}: {s}): frames are drawn on the CPU", .{ what, @errorName(e) });
        return .failed;
    }
};

/// Draws surface `s`'s frame with `st` into its pixels (`pixel_w`, `pixel_h`,
/// `pixels`, `stale`), which cairo shows. False when Vulkan failed: it is
/// let go (`s.vkr` null) and the caller draws on the CPU.
pub fn renderInto(st: *State, s: anytype) bool {
    const w: usize = @intFromFloat(@max(1, @round(s.size.w * s.scale)));
    const h: usize = @intFromFloat(@max(1, @round(s.size.h * s.scale)));
    if (w != s.pixel_w or h != s.pixel_h) {
        const px = s.gpa.alloc(u8, w * h * 4) catch return true;
        s.gpa.free(s.pixels);
        s.pixels = px;
        s.pixel_w = w;
        s.pixel_h = h;
        st.invalidate();
    }
    switch (st.render(s.gpa, &s.text, s.instances.items, s.scale, .{ .bytes = s.pixels, .width = w, .height = h }, s.ctx.theme.background)) {
        .shown => {},
        .failed => {
            st.destroy(s.gpa);
            s.vkr = null;
            return false;
        },
    }
    s.stale = false;
    return true;
}
