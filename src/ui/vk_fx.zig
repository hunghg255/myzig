//! Backdrop effects and blurred layers on Vulkan: `gl_fx.zig`'s passes
//! (the CPU renderer's steps, `raster_fx.zig`) over textures, recorded
//! between the parts of a frame (`vk.zig`'s `applyFx`, which ends the
//! frame's render pass first and begins it again after). The frame and the
//! textures hold their rows from the top, as the CPU's pixels do, so
//! copies between them (blits of one size, nearest: exact) do not flip.
//!
//! Barriers: each texture remembers its last use (`Tex.use`) and rests
//! sampled after it is drawn or copied into; the frame is a color
//! attachment between parts (`Use.target`, as its render passes expect),
//! a copy's source or destination in between, and a color attachment
//! again when `apply` returns.
//!
//! Vulkan compiles no GLSL at run time: an effect's shader draws from its
//! SPIR-V (`effect.Shader.spirv`: a ZSL shader's made at compile time by
//! `shader/spirv.zig`, other GLSL compiled ahead of time through
//! `vk_effect.glsl`), a pipeline made when it first draws; one without
//! draws as the plain effect, its backdrop blurred but not changed. The
//! effect's params do not fit beside the push constants: they go in a
//! uniform buffer (`kit.Params`, set 1), a wide shader's eight vec4s as
//! the others' four.
const std = @import("std");
const vk = @import("vk_api.zig");
const mem = @import("vk_mem.zig");
const kit = @import("vk_fx_setup.zig");
const gpu = @import("gpu.zig");
const effect = @import("effect.zig");
const backdrop = @import("backdrop.zig");
const raster_fx = @import("raster_fx.zig");

const t = vk.types;
const p = vk.pipeline;
const Use = mem.Use;
const Tex = kit.Tex;
const Constants = kit.Constants;
const gpa = std.heap.page_allocator;

pub const Pool = kit.Pool;

/// The frame being drawn: its image (and how it was last used), its
/// framebuffer and the render pass that keeps what it holds, its size and
/// pixels a point.
pub const Frame = struct {
    image: t.Image,
    fb: t.Framebuffer,
    load_pass: t.RenderPass,
    w: u32,
    h: u32,
    scale: f32,
    use: Use = Use.target,

    fn to(f: *Frame, c: *const mem.Ctx, u: Use) void {
        f.use = kit.moveTo(c, f.image, f.use, u);
    }
};

const Saved = struct { tex: Tex, area: [4]usize };

const Bound = kit.Bound;

pub const Passes = struct {
    state: enum { unmade, made, failed } = .unmade,
    kit: kit.Kit = .{},
    layers: std.ArrayList(Saved) = .empty,
    pool: Pool = .{},
    params: kit.Params = .{},
    /// Effect shaders' pipelines by the shader's address (null: it failed,
    /// and draws as the plain effect), as `gl_fx.zig`'s programs.
    effects: std.AutoHashMapUnmanaged(usize, ?t.Pipeline) = .empty,

    /// A frame has run (its submission waited on): layers it left open
    /// give their textures back, and textures no frame used for a while go.
    pub fn endFrame(ps: *Passes, c: *const mem.Ctx) void {
        if (ps.state != .made) return;
        while (ps.layers.pop()) |l| {
            var x = l.tex;
            ps.pool.give(&x);
        }
        ps.pool.sweep(c);
        ps.params.reset(c);
    }

    pub fn deinit(ps: *Passes, c: *const mem.Ctx) void {
        for (ps.layers.items) |*l| l.tex.deinit(c);
        ps.layers.deinit(gpa);
        ps.pool.deinit(c);
        ps.params.deinit(c);
        var it = ps.effects.valueIterator();
        while (it.next()) |x| if (x.*) |pipe| c.d.vkDestroyPipeline(c.device, pipe, null);
        ps.effects.deinit(gpa);
        ps.kit.deinit(c);
        ps.* = .{};
    }

    fn make(ps: *Passes, c: *const mem.Ctx, sampler: t.Sampler) !void {
        if (ps.state == .made) return;
        if (ps.state == .failed) return error.Unavailable;
        errdefer ps.state = .failed;
        ps.kit = try kit.Kit.init(c, sampler);
        ps.state = .made;
    }

    /// `Kit.fixed`; one that cannot be made ends the passes: no frame
    /// tries again.
    fn fixed(ps: *Passes, c: *const mem.Ctx, comptime which: anytype) !t.Pipeline {
        errdefer ps.state = .failed;
        return ps.kit.fixed(c, which);
    }

    /// Records the effect or layer mark `i` between the parts of a frame,
    /// outside a render pass; the frame is a color attachment after.
    pub fn apply(ps: *Passes, c: *const mem.Ctx, sampler: t.Sampler, f: *Frame, i: *const gpu.Instance, rows: []const [4]f32) void {
        // Turned with their box, they are not drawn (as on the CPU).
        if (i.kind >= 16) return;
        ps.make(c, sampler) catch return;
        if (i.kind == gpu.Kind.effect) {
            ps.drawEffect(c, f, i, rows) catch |e| warn("effect", e);
        } else if (i.kind == gpu.Kind.layer) {
            ps.beginLayer(c, f, i) catch |e| warn("layer", e);
        } else ps.endLayer(c, f, i) catch |e| warn("layer", e);
        f.to(c, Use.target);
    }

    fn drawEffect(ps: *Passes, c: *const mem.Ctx, f: *Frame, i: *const gpu.Instance, rows: []const [4]f32) !void {
        const row: usize = @intFromFloat(i.uv[0]);
        _ = effect.blockOf(rows, row) orelse return;
        const a = raster_fx.area(f.w, f.h, i.rect, i.clip, f.scale) orelse return;
        const sc = f.scale;
        const shape: [4]f32 = .{ i.rect[0] * sc, i.rect[1] * sc, i.rect[2] * sc, i.rect[3] * sc };
        const b = backdrop.Backdrop.of(shape, rows[row][0] * sc, f.w, f.h);
        const size = b.texels();
        if (size[0] == 0) return;
        const tw: u32 = @intCast(size[0]);
        const th: u32 = @intCast(size[1]);
        const k = &ps.kit;
        var copy = try ps.pool.take(c, k, @intCast(b.x1 - b.x0), @intCast(b.y1 - b.y0));
        defer ps.pool.give(&copy);
        var t0 = try ps.pool.take(c, k, tw, th);
        defer ps.pool.give(&t0);
        var t1 = try ps.pool.take(c, k, tw, th);
        defer ps.pool.give(&t1);
        copyFrom(c, f, &copy, .{ b.x0, b.y0, b.x1, b.y1 });
        const down: f32 = @floatFromInt(b.down);
        const radius: f32 = @floatFromInt(b.radius);
        const whole: [4]f32 = .{ 0, 0, @floatFromInt(tw), @floatFromInt(th) };
        const info: [4]f32 = .{ down, b.sigma, radius, 0 };
        ps.pass(c, try ps.fixed(c, .down), &copy, &t0, .{ .area = whole, .info = info, .dir = .{ 0, 0, @floatFromInt(copy.w), @floatFromInt(copy.h) } });
        if (b.radius > 0) {
            ps.pass(c, try ps.fixed(c, .blur), &t0, &t1, .{ .area = whole, .info = info, .dir = .{ 1, 0, @floatFromInt(tw), @floatFromInt(th) } });
            ps.pass(c, try ps.fixed(c, .blur), &t1, &t0, .{ .area = whole, .info = info, .dir = .{ 0, 1, @floatFromInt(tw), @floatFromInt(th) } });
        }
        const params = try ps.params.put(c, k, effect.allParamsOf(rows, row));
        ps.passInto(c, f, try ps.pipelineFor(c, effect.shaderOf(rows, row)), &t0, a, params, .{
            .area = areaOf(a),
            .info = info,
            .shape = shape,
            .shape2 = .{ i.radius * sc, sc, i.clip_round, 0 },
            .clip = i.clip,
            .origin = .{ @floatFromInt(b.x0), @floatFromInt(b.y0), @floatFromInt(tw), @floatFromInt(th) },
        });
    }

    fn beginLayer(ps: *Passes, c: *const mem.Ctx, f: *Frame, i: *const gpu.Instance) !void {
        const a = raster_fx.area(f.w, f.h, i.rect, i.clip, f.scale) orelse [4]usize{ 0, 0, 0, 0 };
        var kept = try ps.pool.take(c, &ps.kit, @intCast(a[2] - a[0]), @intCast(a[3] - a[1]));
        errdefer ps.pool.give(&kept);
        if (a[2] > a[0] and a[3] > a[1]) {
            copyFrom(c, f, &kept, a);
            ps.passInto(c, f, try ps.fixed(c, .clear), null, a, null, .{ .area = areaOf(a) });
        }
        try ps.layers.append(gpa, .{ .tex = kept, .area = a });
    }

    fn endLayer(ps: *Passes, c: *const mem.Ctx, f: *Frame, i: *const gpu.Instance) !void {
        var l = ps.layers.pop() orelse return;
        defer ps.pool.give(&l.tex);
        const a = l.area;
        if (a[2] <= a[0] or a[3] <= a[1]) return;
        const aw: u32 = @intCast(a[2] - a[0]);
        const ah: u32 = @intCast(a[3] - a[1]);
        const k = &ps.kit;
        var layer = try ps.pool.take(c, k, aw, ah);
        defer ps.pool.give(&layer);
        copyFrom(c, f, &layer, a);
        const sigma = i.border_width * f.scale;
        var buf: [backdrop.max_radius + 1]f32 = undefined;
        const radius: f32 = @floatFromInt(raster_fx.layerWeights(sigma, &buf).len - 1);
        if (radius > 0) {
            var tmp = try ps.pool.take(c, k, aw, ah);
            defer ps.pool.give(&tmp);
            const whole: [4]f32 = .{ 0, 0, @floatFromInt(aw), @floatFromInt(ah) };
            const info: [4]f32 = .{ 1, sigma, radius, 1 };
            ps.pass(c, try ps.fixed(c, .blur), &layer, &tmp, .{ .area = whole, .info = info, .dir = .{ 1, 0, @floatFromInt(aw), @floatFromInt(ah) } });
            ps.pass(c, try ps.fixed(c, .blur), &tmp, &layer, .{ .area = whole, .info = info, .dir = .{ 0, 1, @floatFromInt(aw), @floatFromInt(ah) } });
        }
        // What was under it, then the layer over it.
        copyTo(c, f, &l.tex, a);
        ps.passInto(c, f, try ps.fixed(c, .layer), &layer, a, null, .{ .area = areaOf(a) });
    }

    /// The pipeline of an effect's shader, made the first time it draws.
    fn pipelineFor(ps: *Passes, c: *const mem.Ctx, s: ?*const effect.Shader) !t.Pipeline {
        const shader = s orelse return ps.fixed(c, .plain);
        if (shader.spirv.len == 0) return ps.fixed(c, .plain);
        const gop = ps.effects.getOrPut(gpa, @intFromPtr(shader)) catch return ps.fixed(c, .plain);
        if (!gop.found_existing) gop.value_ptr.* = ps.kit.effectPipeline(c, shader.spirv) catch |e| blk: {
            std.log.warn("myzig: Vulkan effect {s}: {s}", .{ shader.name, @errorName(e) });
            break :blk null;
        };
        return gop.value_ptr.* orelse ps.fixed(c, .plain);
    }

    /// A pass of `pipe` reading `src` into all of texture `dst`.
    fn pass(ps: *Passes, c: *const mem.Ctx, pipe: t.Pipeline, src: *Tex, dst: *Tex, k: Constants) void {
        src.to(c, Use.sampled);
        dst.to(c, Use.target);
        const all: t.Rect2D = .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = dst.w, .height = dst.h } };
        ps.run(c, pipe, src, null, ps.kit.tex_pass, dst.fb, dst.w, dst.h, all, k);
        dst.to(c, Use.sampled);
    }

    /// A pass of `pipe` reading `src` (none for `clear`) and an effect's
    /// `params` into pixels `a` of the frame, keeping the rest.
    fn passInto(ps: *Passes, c: *const mem.Ctx, f: *Frame, pipe: t.Pipeline, src: ?*Tex, a: [4]usize, params: ?Bound, k: Constants) void {
        if (src) |x| x.to(c, Use.sampled);
        f.to(c, Use.target);
        const area: t.Rect2D = .{ .offset = .{ .x = @intCast(a[0]), .y = @intCast(a[1]) }, .extent = .{ .width = @intCast(a[2] - a[0]), .height = @intCast(a[3] - a[1]) } };
        ps.run(c, pipe, src, params, f.load_pass, f.fb, f.w, f.h, area, k);
    }

    /// Records one render pass drawing the four vertices of `area` with
    /// `pipe` into a `w` × `h` framebuffer.
    fn run(ps: *Passes, c: *const mem.Ctx, pipe: t.Pipeline, src: ?*const Tex, params: ?Bound, render_pass: t.RenderPass, fb: t.Framebuffer, w: u32, h: u32, area: t.Rect2D, k_in: Constants) void {
        const d = &c.d;
        var k = k_in;
        k.target = .{ @floatFromInt(w), @floatFromInt(h), 0, 0 };
        const info: p.RenderPassBeginInfo = .{ .render_pass = render_pass, .framebuffer = fb, .render_area = area };
        d.vkCmdBeginRenderPass(c.cb, &info, .@"inline");
        // Rows from the top: positive height, no flip (`vk_fx.glsl`).
        const viewport: t.Viewport = .{ .x = 0, .y = 0, .width = @floatFromInt(w), .height = @floatFromInt(h), .min_depth = 0, .max_depth = 1 };
        d.vkCmdSetViewport(c.cb, 0, 1, @ptrCast(&viewport));
        d.vkCmdSetScissor(c.cb, 0, 1, @ptrCast(&area));
        d.vkCmdBindPipeline(c.cb, .graphics, pipe);
        if (src) |x| d.vkCmdBindDescriptorSets(c.cb, .graphics, ps.kit.layout, 0, 1, @ptrCast(&x.set), 0, null);
        if (params) |b| d.vkCmdBindDescriptorSets(c.cb, .graphics, ps.kit.layout, 1, 1, @ptrCast(&b.set), 1, @ptrCast(&b.offset));
        d.vkCmdPushConstants(c.cb, ps.kit.layout, t.ShaderStageFlags.vertex | t.ShaderStageFlags.fragment, 0, @sizeOf(Constants), &k);
        d.vkCmdDraw(c.cb, 4, 1, 0, 0);
        d.vkCmdEndRenderPass(c.cb);
    }
};

fn areaOf(a: [4]usize) [4]f32 {
    return .{ @floatFromInt(a[0]), @floatFromInt(a[1]), @floatFromInt(a[2] - a[0]), @floatFromInt(a[3] - a[1]) };
}

/// Copies pixels `a` (x0, y0, x1, y1, rows from the top) of the frame into
/// `dst`, from its corner.
fn copyFrom(c: *const mem.Ctx, f: *Frame, dst: *Tex, a: [4]usize) void {
    f.to(c, Use.copy_from);
    dst.to(c, Use.copy_to);
    blit(c, f.image, .{ a[0], a[1] }, dst.image.image, .{ 0, 0 }, a[2] - a[0], a[3] - a[1]);
    dst.to(c, Use.sampled);
}

/// Copies `src` back into pixels `a` of the frame.
fn copyTo(c: *const mem.Ctx, f: *Frame, src: *Tex, a: [4]usize) void {
    src.to(c, Use.copy_from);
    f.to(c, Use.copy_to);
    blit(c, src.image.image, .{ 0, 0 }, f.image, .{ a[0], a[1] }, a[2] - a[0], a[3] - a[1]);
    src.to(c, Use.sampled);
}

/// A `w` × `h` copy between images of one format (a blit of one size,
/// nearest, copies texels as they are).
fn blit(c: *const mem.Ctx, src: t.Image, from: [2]usize, dst: t.Image, at: [2]usize, w: usize, h: usize) void {
    const layers: t.ImageSubresourceLayers = .{ .aspect_mask = t.ImageAspectFlags.color, .mip_level = 0, .base_array_layer = 0, .layer_count = 1 };
    const corner = struct {
        fn of(x: usize, y: usize) t.Offset3D {
            return .{ .x = @intCast(x), .y = @intCast(y), .z = 0 };
        }
    }.of;
    const region: t.ImageBlit = .{
        .src_subresource = layers,
        .src_offsets = .{ corner(from[0], from[1]), .{ .x = @intCast(from[0] + w), .y = @intCast(from[1] + h), .z = 1 } },
        .dst_subresource = layers,
        .dst_offsets = .{ corner(at[0], at[1]), .{ .x = @intCast(at[0] + w), .y = @intCast(at[1] + h), .z = 1 } },
    };
    c.d.vkCmdBlitImage(c.cb, src, .transfer_src_optimal, dst, .transfer_dst_optimal, 1, @ptrCast(&region), .nearest);
}

fn warn(what: []const u8, e: anyerror) void {
    std.log.warn("myzig: Vulkan {s}: {s}", .{ what, @errorName(e) });
}
