//! A frame with backdrop effects, drawn on the CPU as one job the cores
//! share (`raster_pool.zig`), rather than part by part with every core
//! waiting at each effect (`raster.draw`).
//!
//! The frame is cut into stages in paint order: each part between effects
//! (its bands of rows), and each effect's steps (`raster_effect.Step`, with
//! buffers of its own). A stage's tasks go over its rows top to bottom,
//! and are numbered in the order one thread would do them. A thread takes
//! the next number and waits, before doing it, until every earlier task
//! it depends on is done:
//!
//! - an earlier stage that writes pixels it reads or writes, or reads
//!   pixels it writes: that stage's tasks over the task's rows and above;
//! - its effect's earlier steps: those it reads (`columns` the rows of
//!   texels around its own, `shade` all).
//!
//! So each pixel is read and written in the order drawing the frame part
//! by part does, and comes out the same.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu.zig");
const raster = @import("raster.zig");
const pool = @import("raster_pool.zig");
const fx = @import("raster_fx.zig");
const damage = @import("damage.zig");
const re = @import("raster_effect.zig");
const raster_effects = @import("raster_effects.zig");
const raster_shadow = @import("raster_shadow.zig");
const raster_lanes = @import("raster_lanes.zig");
const effect_mod = @import("effect.zig");

/// Rows of a band of a part, with few instances and with many (each band
/// goes over all of them).
const band_rows = 16;
const band_rows_many = 64;
/// About this much work (`raster.work`, `Plan.rowsOf`) is worth a core.
const seg_per_core = 1 << 18;
const fx_per_core = 1 << 16;
/// Stages at most (their waits are found pair by pair).
const max_stages = 256;

const Kind = enum { band, read, cols, columns, shade };

/// `draw`, as `Shader.cpu_frame` holds it: a frame drawn as one job, or
/// false to draw it part by part.
pub const OneJob = @TypeOf(draw);

/// What `raster.Frame.fast` draws: a shadow, a quad and its edges along
/// a row, and the clear. The bands of a frame drawn here take the faster ways, to the same
/// pixels (`raster_lanes.zig`, `raster_shadow.zig`).
pub const Fast = struct {
    shadow: *const @TypeOf(raster_shadow.shadow),
    edges: *const @TypeOf(raster_lanes.quadEdges),
    quad: *const @TypeOf(raster.quadFast),
    clear: *const @TypeOf(raster.Frame.clearRowsFast),
};

pub const fast: Fast = .{ .shadow = &raster_shadow.shadowMirrored, .edges = &raster_lanes.quadEdgesFlat, .quad = &raster.quadFast, .clear = &raster.Frame.clearRowsFast };

const Stage = struct {
    kind: Kind,
    /// A part's frame (bands), or an effect's plan.
    frame: raster.Frame = undefined,
    plan: u32 = 0,
    /// Its tasks: rows [r0, r1) (texels for `read` and `columns`), `per`
    /// a task, numbered from `start`.
    r0: usize,
    r1: usize,
    per: usize,
    n: usize,
    start: usize = 0,
    /// The pixels it reads or writes (x0, y0, x1, y1), when it does, and
    /// whether it writes them.
    area: ?[4]usize,
    writes: bool,
    /// The earlier stages it waits on: `deps[d0..d1]`.
    d0: usize = 0,
    d1: usize = 0,
    /// Its tasks done, all of them before it.
    frontier: std.atomic.Value(usize) = .init(0),
};

const Dep = struct {
    stage: u32,
    how: enum { pixels, texels, all },
};

const Run = struct {
    stages: []Stage,
    deps: []const Dep,
    plans: []const re.Plan,
    bufs: []const re.Bufs,
    out: gpu.Pixels,
    done: []std.atomic.Value(u8),
    total: usize,
    owns: []f32,
    own: usize,
    next: std.atomic.Value(usize) = .init(0),
    slots: std.atomic.Value(usize) = .init(0),

    fn shared(ctx: *anyopaque) void {
        work(@ptrCast(@alignCast(ctx)));
    }

    fn work(r: *Run) void {
        const slot = r.slots.fetchAdd(1, .monotonic);
        if (slot >= pool.max) return;
        const mine = r.owns[slot * r.own ..][0..r.own];
        var g: usize = 0;
        while (true) {
            const t = r.next.fetchAdd(1, .monotonic);
            if (t >= r.total) return;
            while (t >= r.stages[g].start + r.stages[g].n) g += 1;
            const st = &r.stages[g];
            const k = t - st.start;
            for (r.deps[st.d0..st.d1]) |d| r.wait(&r.stages[d.stage], r.need(st, k, d));
            r.task(st, k, mine);
            r.complete(st, t);
        }
    }

    /// Tasks of `d.stage` task `k` of `st` waits for.
    fn need(r: *const Run, st: *const Stage, k: usize, d: Dep) usize {
        const s = &r.stages[d.stage];
        return switch (d.how) {
            .all => s.n,
            .pixels => r.before(s, r.rowsOf(st, k)[1]),
            .texels => blk: {
                // Rows of `columns` blur the rows of `read` up to the
                // radius below their own.
                const p = &r.plans[st.plan];
                const end = @min(@min(st.r0 + (k + 1) * st.per, st.r1) + p.st.nw - 1, p.b.h);
                break :blk chunksBefore(s, end);
            },
        };
    }

    /// The pixel rows task `k` of `st` reads or writes.
    fn rowsOf(r: *const Run, st: *const Stage, k: usize) [2]usize {
        const a = st.r0 + k * st.per;
        const b = @min(a + st.per, st.r1);
        if (st.kind != .read) return .{ a, b };
        const p = &r.plans[st.plan];
        return .{ @min(p.b.y0 + a * p.b.down, p.b.y1 - 1), @min(p.b.y0 + b * p.b.down, p.b.y1) };
    }

    /// Tasks of `s` whose pixel rows start before row `y`.
    fn before(r: *const Run, s: *const Stage, y: usize) usize {
        if (s.kind != .read) return chunksBefore(s, y);
        const p = &r.plans[s.plan];
        // Rows of texels whose first row of pixels is above `y`.
        const rows = if (y + 1 > p.b.y1) p.b.h else if (y <= p.b.y0) 0 else (y - p.b.y0 + p.b.down - 1) / p.b.down;
        return chunksBefore(s, rows);
    }

    fn wait(r: *const Run, s: *const Stage, n: usize) void {
        _ = r;
        var spins: usize = 0;
        while (s.frontier.load(.acquire) < n) : (spins += 1) {
            if (builtin.single_threaded) unreachable;
            if (spins < 4096) std.atomic.spinLoopHint() else std.Thread.yield() catch {};
        }
    }

    fn task(r: *const Run, st: *const Stage, k: usize, mine: []f32) void {
        const a = st.r0 + k * st.per;
        const b = @min(a + st.per, st.r1);
        if (st.kind == .band) return st.frame.bandRows(a, b);
        const p = &r.plans[st.plan];
        const step: re.Step = switch (st.kind) {
            .read => .read,
            .cols => .cols,
            .columns => .columns,
            .shade => .shade,
            .band => unreachable,
        };
        if (step == .shade) if (p.shader) |sh| if (sh.cpu_coarse) |c| return c.shade(p, r.out, a, b, mine);
        p.run(step, &r.bufs[st.plan], r.out, a, b, p.own(mine));
    }

    /// Notes task `t` of `st` done, and moves the stage's frontier past
    /// the tasks done in a row from it.
    fn complete(r: *Run, st: *Stage, t: usize) void {
        r.done[t].store(1, .seq_cst);
        while (true) {
            const f = st.frontier.load(.seq_cst);
            if (f >= st.n or r.done[st.start + f].load(.seq_cst) == 0) return;
            _ = st.frontier.cmpxchgWeak(f, f + 1, .seq_cst, .seq_cst);
        }
    }
};

/// Tasks of `s` whose rows start before row `y` (its own rows).
fn chunksBefore(s: *const Stage, y: usize) usize {
    if (y <= s.r0) return 0;
    return @min(s.n, (y - s.r0 + s.per - 1) / s.per);
}

fn overlaps(a: [4]usize, b: [4]usize) bool {
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3];
}

/// Whether `draw` draws `instances`: it has an effect, and no blurred
/// layer (`fx.apply` draws those apart).
pub fn handles(instances: []const gpu.Instance) bool {
    var effects = false;
    for (instances) |*i| {
        if (i.kind == gpu.Kind.layer or i.kind == gpu.Kind.layer_end) return false;
        if (i.kind == gpu.Kind.effect) effects = true;
    }
    return effects;
}

/// Counts of what `draw` builds.
const Counts = struct {
    stages: usize = 0,
    tasks: usize = 0,
    plans: usize = 0,
    pix: usize = 0,
    cols: usize = 0,
    own: usize = 0,
};

/// Draws the frame `fr` into `part` of `out`, as `raster.drawPart` draws
/// it part by part. False, having drawn nothing, when it has no effect, a
/// blurred layer (`handles`), or more stages than it takes, or could not
/// take the memory.
pub fn draw(out: gpu.Pixels, fr: gpu.Frame, mask: raster.Mask, pictures: raster.Pictures, scale: f32, clear: u32, part: [4]usize, markers: *damage.Markers, s: *raster_effects.Scratch) bool {
    if (!handles(fr.instances)) return false;
    const gpa = std.heap.page_allocator;
    // What there is, then the memory for all of it.
    var c: Counts = .{};
    var mk = markers.*;
    walk(out, fr, scale, part, &mk, &c, null);
    // Each stage may wait on each before it: more than so many, drawn
    // part by part.
    if (c.stages > max_stages) return false;
    const max_deps = c.stages * c.stages;
    const floats = c.pix + c.own * pool.max;
    const bytes = c.stages * @sizeOf(Stage) + max_deps * @sizeOf(Dep) + c.plans * (@sizeOf(re.Plan) + @sizeOf(re.Bufs)) + c.cols * @sizeOf(re.Col) + floats * 4 + c.tasks + 8 * 64;
    const mem = s.take(gpa, bytes) catch return false;
    var at: usize = 0;
    const b: Build = .{
        .stages = carve(Stage, mem, &at, c.stages),
        .deps = carve(Dep, mem, &at, max_deps),
        .plans = carve(re.Plan, mem, &at, c.plans),
        .bufs = carve(re.Bufs, mem, &at, c.plans),
        .cols = carve(re.Col, mem, &at, c.cols),
        .floats = carve(f32, mem, &at, floats),
        .done = carve(std.atomic.Value(u8), mem, &at, c.tasks),
        .mask = mask,
        .pictures = pictures,
        .clear = clear,
    };
    var built: Counts = .{};
    walk(out, fr, scale, part, markers, &built, &b);
    std.debug.assert(built.stages == c.stages and built.tasks == c.tasks);
    @memset(std.mem.sliceAsBytes(b.done), 0);
    // Each stage's waits, and the tasks numbered.
    var nd: usize = 0;
    var total: usize = 0;
    var seg_work: usize = 0;
    var fx_work: usize = 0;
    for (b.stages[0..built.stages], 0..) |*t, ti| {
        t.start = total;
        total += t.n;
        t.d0 = nd;
        for (b.stages[0..ti], 0..) |*e, ei| {
            const same = t.kind != .band and e.kind != .band and e.plan == t.plan;
            if (same) {
                // The effect's own steps it reads.
                const how: ?@FieldType(Dep, "how") = switch (t.kind) {
                    .columns => if (e.kind == .read) .texels else null,
                    .shade => .all,
                    else => null,
                };
                if (how) |h| {
                    b.deps[nd] = .{ .stage = @intCast(ei), .how = h };
                    nd += 1;
                }
                continue;
            }
            const ea = e.area orelse continue;
            const ta = t.area orelse continue;
            if (!(e.writes or t.writes) or !overlaps(ea, ta)) continue;
            b.deps[nd] = .{ .stage = @intCast(ei), .how = .pixels };
            nd += 1;
        }
        t.d1 = nd;
        if (t.kind == .band) {
            seg_work += raster.work(out, t.frame.instances, t.frame.rows, scale, t.frame.part);
        } else if (t.kind != .cols) {
            const p = &b.plans[t.plan];
            const rr = p.rowsOf(switch (t.kind) {
                .read => .read,
                .columns => .columns,
                else => .shade,
            });
            fx_work += (rr.r1 - rr.r0) * rr.work;
        }
    }
    var run: Run = .{
        .stages = b.stages[0..built.stages],
        .deps = b.deps[0..nd],
        .plans = b.plans[0..built.plans],
        .bufs = b.bufs[0..built.plans],
        .out = out,
        .done = b.done,
        .total = total,
        .owns = b.floats[c.pix..],
        .own = c.own,
    };
    if (builtin.single_threaded) {
        run.work();
        return true;
    }
    const cores = std.Thread.getCpuCount() catch 1;
    const workers = @min(cores, pool.max, @max(1, seg_work / seg_per_core + fx_work / fx_per_core));
    if (workers > 1 and pool.share(workers - 1, Run.shared, &run)) return true;
    run.work();
    return true;
}

/// Where `walk` puts what it builds.
const Build = struct {
    stages: []Stage,
    deps: []Dep,
    plans: []re.Plan,
    bufs: []re.Bufs,
    cols: []re.Col,
    floats: []f32,
    done: []std.atomic.Value(u8),
    mask: raster.Mask,
    pictures: raster.Pictures,
    clear: u32,
};

/// Goes over the frame's parts and effects in paint order: counts them
/// into `c`, and with `b`, builds their stages.
fn walk(out: gpu.Pixels, fr: gpu.Frame, scale: f32, part: [4]usize, markers: *damage.Markers, c: *Counts, b: ?*const Build) void {
    const list = fr.instances;
    var start: usize = 0;
    var first = true;
    var k: usize = 0;
    while (k <= list.len) {
        if (k < list.len and !fx.marker(list[k].kind)) {
            k += 1;
            continue;
        }
        segment(out, fr, list[start..k], scale, part, first, c, b);
        first = false;
        if (k == list.len) break;
        // An effect, or a marker that draws nothing (a turned layer's).
        if (list[k].kind == gpu.Kind.effect) effect(out, fr, &list[k], scale, markers, c, b) else _ = markers.draws(&list[k], @intCast(out.width), @intCast(out.height), scale);
        k += 1;
        start = k;
    }
}

fn segment(out: gpu.Pixels, fr: gpu.Frame, instances: []const gpu.Instance, scale: f32, part: [4]usize, first: bool, c: *Counts, b: ?*const Build) void {
    if (!first and instances.len == 0) return;
    // The pixels it draws: the part when it clears, else its instances'.
    var area: [4]usize = .{ part[2], part[3], part[0], part[1] };
    if (first) area = part;
    for (instances) |*i| {
        const ib = boundsIn(out, i, fr.rows, scale, part) orelse continue;
        area = .{ @min(area[0], ib[0]), @min(area[1], ib[1]), @max(area[2], ib[2]), @max(area[3], ib[3]) };
    }
    if (area[2] <= area[0] or area[3] <= area[1]) return;
    const per: usize = if (instances.len > 64) band_rows_many else band_rows;
    const n = (area[3] - area[1] + per - 1) / per;
    defer {
        c.stages += 1;
        c.tasks += n;
    }
    const bb = b orelse return;
    bb.stages[c.stages] = .{
        .kind = .band,
        .frame = .{ .out = out, .instances = instances, .rows = fr.rows, .mask = bb.mask, .pictures = bb.pictures, .scale = scale, .clear = if (first) bb.clear else null, .part = part, .fast = &fast },
        .r0 = area[1],
        .r1 = area[3],
        .per = per,
        .n = n,
        .area = area,
        .writes = true,
    };
}

fn effect(out: gpu.Pixels, fr: gpu.Frame, i: *const gpu.Instance, scale: f32, markers: *damage.Markers, c: *Counts, b: ?*const Build) void {
    if (!markers.draws(i, @intCast(out.width), @intCast(out.height), scale)) return;
    const a = fx.area(out.width, out.height, i.rect, i.clip, scale) orelse return;
    var p = re.Plan.of(out, i, fr.rows, scale, a) orelse return;
    var z = p.sizes();
    // An over shader that reads nothing under it (`Shader.reads`) has no
    // texels to read; a coarse one (`Shader.cpu_coarse`) a grid to draw.
    const sh = p.shader;
    const reads = if (sh) |x| x.reads else true;
    const coarse = if (sh) |x| x.cpu_coarse else null;
    if (!reads) z.pix = 0;
    if (coarse) |k| z.own = @max(z.own, k.floats(a[2] - a[0]));
    const pix_at = c.pix;
    const cols_at = c.cols;
    c.pix += z.pix + z.tmp + 16;
    c.cols += z.cols;
    c.own = @max(c.own, z.own);
    const pk = c.plans;
    c.plans += 1;
    const bb = b orelse {
        for (std.enums.values(re.Step)) |step| {
            const rr = rowsOf(&p, step, reads, coarse);
            if (rr.r1 <= rr.r0) continue;
            c.stages += 1;
            c.tasks += (rr.r1 - rr.r0 + rr.per - 1) / rr.per;
        }
        return;
    };
    const pix = bb.floats[pix_at..][0..z.pix];
    p.b.pix = pix;
    bb.plans[pk] = p;
    bb.bufs[pk] = .{
        .img = .{ .bytes = out.bytes, .width = out.width, .height = out.height },
        .pix = pix,
        .tmp = bb.floats[pix_at + z.pix ..][0..z.tmp],
        .cols = bb.cols[cols_at..][0..z.cols],
    };
    const pp = &bb.plans[pk];
    for (std.enums.values(re.Step)) |step| {
        const rr = rowsOf(pp, step, reads, coarse);
        if (rr.r1 <= rr.r0) continue;
        const kind: Kind = switch (step) {
            .read => .read,
            .cols => .cols,
            .columns => .columns,
            .shade => .shade,
        };
        bb.stages[c.stages] = .{
            .kind = kind,
            .plan = @intCast(pk),
            .r0 = rr.r0,
            .r1 = rr.r1,
            .per = rr.per,
            .n = (rr.r1 - rr.r0 + rr.per - 1) / rr.per,
            .area = switch (step) {
                .read => readArea(pp),
                .shade => pp.a,
                else => null,
            },
            .writes = step == .shade,
        };
        c.stages += 1;
        c.tasks += bb.stages[c.stages - 1].n;
    }
}

/// `Plan.rowsOf`, without the steps that read the backdrop where its
/// shader reads none of it, and in chunks of at least `Coarse.rows` rows
/// for a coarse shader.
fn rowsOf(p: *const re.Plan, step: re.Step, reads: bool, coarse: ?*const effect_mod.Coarse) @TypeOf(p.rowsOf(step)) {
    var rr = p.rowsOf(step);
    if (!reads and (step == .read or step == .columns)) rr.r1 = rr.r0;
    if (step == .shade) if (coarse) |k| {
        rr.per = @max(rr.per, k.rows);
    };
    return rr;
}

/// The pixels an effect's `read` step reads.
fn readArea(p: *const re.Plan) [4]usize {
    const d = p.st.down;
    const k = p.b.down;
    return .{
        p.b.x0 + d.c0 * k,
        @min(p.b.y0 + d.r0 * k, p.b.y1 - 1),
        @min(p.b.x0 + d.c1 * k, p.b.x1),
        @min(p.b.y0 + d.r1 * k, p.b.y1),
    };
}

/// `n` of `T` from `mem` at `at`, which it moves past them.
fn carve(comptime T: type, mem: []align(64) u8, at: *usize, n: usize) []T {
    const from = std.mem.alignForward(usize, at.*, 64);
    at.* = from + n * @sizeOf(T);
    return @alignCast(std.mem.bytesAsSlice(T, mem[from..at.*]));
}

/// The pixels of `part` an instance covers, whichever path draws it.
fn boundsIn(out: gpu.Pixels, i: *const gpu.Instance, rows: []const [4]f32, scale: f32, part: [4]usize) ?[4]usize {
    const b = raster.boundsOf(out, i, rows, scale) orelse return null;
    const c: [4]usize = .{ @max(b[0], part[0]), @max(b[1], part[1]), @min(b[2], part[2]), @min(b[3], part[3]) };
    if (c[2] <= c[0] or c[3] <= c[1]) return null;
    return c;
}

/// Draws `instances` (no effects) over the whole of `out`, in one band,
/// as the bands of a frame drawn here are drawn (`fast`): for tests.
pub fn drawFast(out: gpu.Pixels, instances: []const gpu.Instance, scale: f32) void {
    const f: raster.Frame = .{ .out = out, .instances = instances, .rows = &.{}, .mask = .{ .pixels = &.{}, .size = 0 }, .pictures = .{}, .scale = scale, .clear = 0xff336699, .part = .{ 0, 0, out.width, out.height }, .fast = &fast };
    f.bandRows(0, out.height);
}
