//! The CPU renderer's backdrop effects that follow one another in paint
//! order with nothing drawn between them, as sibling panes do: drawn one
//! after another, each in steps over rows (`raster_effect.Plan`) that the
//! cores share (`raster_pool.zig`).
//!
//! The steps of all the effects are numbered in the order one thread
//! would do them, in chunks of rows. A thread takes the next number and
//! waits, before it does that chunk, until every chunk numbered before
//! its step is done: an effect reads the frame only once the effects
//! before it have drawn, and each step what the one before it made. So
//! each pixel is what drawing the effects one at a time gives.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu.zig");
const pool = @import("raster_pool.zig");
const fx = @import("raster_fx.zig");
const damage = @import("damage.zig");
const re = @import("raster_effect.zig");

/// About this much work (`Plan.rowsOf`) is worth a core.
const work_per_core = 1 << 16;

/// What effects keep from one run to the next: one block of memory,
/// grown as needed.
pub const Scratch = struct {
    mem: []align(64) u8 = &.{},

    pub fn deinit(s: *Scratch, gpa: std.mem.Allocator) void {
        gpa.free(s.mem);
        s.mem = &.{};
    }

    pub fn take(s: *Scratch, gpa: std.mem.Allocator, n: usize) ![]align(64) u8 {
        if (s.mem.len < n) {
            gpa.free(s.mem);
            s.mem = &.{};
            s.mem = try gpa.alignedAlloc(u8, .@"64", n);
        }
        return s.mem;
    }
};

/// `n` of `T` from `mem` at `at`, which it moves past them.
fn carve(comptime T: type, mem: []align(64) u8, at: *usize, n: usize) []T {
    const from = std.mem.alignForward(usize, at.*, 64);
    at.* = from + n * @sizeOf(T);
    return @alignCast(std.mem.bytesAsSlice(T, mem[from..at.*]));
}

/// A step of an effect, in `chunks` chunks of `per` rows from `r0`,
/// numbered from `start`; it waits until `wait` chunks are done.
const Task = struct {
    plan: usize,
    step: re.Step,
    r0: usize,
    r1: usize,
    per: usize,
    start: usize,
    chunks: usize,
    wait: usize,
};

const Run = struct {
    plans: []const re.Plan,
    tasks: []const Task,
    total: usize,
    bufs: re.Bufs,
    out: gpu.Pixels,
    /// Each thread's own buffers, `own` floats apart.
    owns: []f32,
    own: usize,
    next: std.atomic.Value(usize) = .init(0),
    done: std.atomic.Value(usize) = .init(0),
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
            while (t >= r.tasks[g].start + r.tasks[g].chunks) g += 1;
            const task = &r.tasks[g];
            var spins: usize = 0;
            while (r.done.load(.acquire) < task.wait) : (spins += 1) {
                if (builtin.single_threaded or spins < 4096) std.atomic.spinLoopHint() else std.Thread.yield() catch {};
            }
            const r0 = task.r0 + (t - task.start) * task.per;
            const p = &r.plans[task.plan];
            p.run(task.step, &r.bufs, r.out, r0, @min(r0 + task.per, task.r1), p.own(mine));
            _ = r.done.fetchAdd(1, .acq_rel);
        }
    }
};

fn planOf(out: gpu.Pixels, i: *const gpu.Instance, rows: []const [4]f32, scale: f32, markers: *damage.Markers) ?re.Plan {
    if (!markers.draws(i, @intCast(out.width), @intCast(out.height), scale)) return null;
    const a = fx.area(out.width, out.height, i.rect, i.clip, scale) orelse return null;
    return re.Plan.of(out, i, rows, scale, a);
}

/// Draws the effects of `list` (all `gpu.Kind.effect`) that `markers`
/// draws, in its order.
pub fn draw(gpa: std.mem.Allocator, s: *Scratch, out: gpu.Pixels, list: []const gpu.Instance, rows: []const [4]f32, scale: f32, markers: *damage.Markers) void {
    // What each effect needs, then the memory for all, then the plans.
    var n: usize = 0;
    var pix: usize = 0;
    var tmp: usize = 0;
    var cols: usize = 0;
    var own: usize = 0;
    for (list) |*i| {
        const p = planOf(out, i, rows, scale, markers) orelse continue;
        const z = p.sizes();
        n += 1;
        pix = @max(pix, z.pix);
        tmp = @max(tmp, z.tmp);
        cols = @max(cols, z.cols);
        own = @max(own, z.own);
    }
    if (n == 0) return;
    const steps = std.enums.values(re.Step);
    const floats = pix + tmp + own * pool.max;
    const bytes = n * @sizeOf(re.Plan) + n * steps.len * @sizeOf(Task) + cols * @sizeOf(re.Col) + floats * 4 + 4 * 64;
    const mem = s.take(gpa, bytes) catch return;
    var at: usize = 0;
    const plans = carve(re.Plan, mem, &at, n);
    const tasks = carve(Task, mem, &at, n * steps.len);
    const f = carve(f32, mem, &at, floats);
    const bufs: re.Bufs = .{
        .img = .{ .bytes = out.bytes, .width = out.width, .height = out.height },
        .pix = f[0..pix],
        .tmp = f[pix..][0..tmp],
        .cols = carve(re.Col, mem, &at, cols),
    };
    var k: usize = 0;
    for (list) |*i| {
        const p = planOf(out, i, rows, scale, markers) orelse continue;
        plans[k] = p;
        // Its texels, then its copies (`sizes().pix` floats, or more).
        plans[k].b.pix = bufs.pix;
        k += 1;
    }
    // The steps, numbered.
    var nt: usize = 0;
    var total: usize = 0;
    var work: usize = 0;
    for (plans, 0..) |*p, pk| {
        const first = total;
        for (steps) |step| {
            const rr = p.rowsOf(step);
            if (rr.r1 <= rr.r0) continue;
            const chunks = (rr.r1 - rr.r0 + rr.per - 1) / rr.per;
            // Reading the backdrop needs only the effect before drawn.
            const wait = if (step == .read or step == .cols) first else total;
            tasks[nt] = .{ .plan = pk, .step = step, .r0 = rr.r0, .r1 = rr.r1, .per = rr.per, .start = total, .chunks = chunks, .wait = wait };
            nt += 1;
            total += chunks;
            work += (rr.r1 - rr.r0) * rr.work;
        }
    }
    var run: Run = .{ .plans = plans, .tasks = tasks[0..nt], .total = total, .bufs = bufs, .out = out, .owns = f[pix + tmp ..], .own = own };
    if (builtin.single_threaded) return run.work();
    const cores = std.Thread.getCpuCount() catch 1;
    const workers = @min(cores, pool.max, @max(1, work / work_per_core));
    if (workers > 1 and pool.share(workers - 1, Run.shared, &run)) return;
    run.work();
}
