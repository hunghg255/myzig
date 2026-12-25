//! Tracks (`rfc/motion-frames.md`): properties of a box animated below
//! the view. A view gives a box's property its target; the value lives
//! in a track, kept by the box's id, and is written into the box just
//! before paint, at the frame's time. The view never reads it, so a frame
//! only tracks ask for keeps the last tree and paints it again with the
//! values of its time (`frame_motion.zig`): no view, no layout.
//!
//!     const card = c.open(.{ .radius = 12, .background = th.surface }, "card");
//!     ui.motion.track(c, card, .opacity, if (s.open) 1 else 0, .snappy);
//!     ui.motion.trackColor(c, card, .background, if (hovered) th.hover else th.surface, .approach(20));
//!     ui.motion.spin(c, icon, 1.0);
//!
//! Writing a tracked property after tracking it is lost: the track writes
//! it last. `opacity` multiplies the box's own; `x`, `y`, `scale` and
//! `rotation` follow its own transform, in the order tracked. A track is
//! forgotten 120 frames after the view last gave it a target.
const std = @import("std");
const types = @import("types.zig");
const curve = @import("motion_curve.zig");
const motion = @import("motion.zig");
const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const cull = @import("layout_cull.zig");
const apply_mod = @import("motion_track_apply.zig");

/// What a track writes.
pub const Prop = enum(u8) {
    /// Multiplies the box's opacity.
    opacity,
    /// Moves, scales (1 is its size) and turns (degrees) it after its own
    /// transform: paint only, layout keeps its place.
    x,
    y,
    scale,
    rotation,
    background,
    border,
    /// The color of its text or icon.
    color,
    /// Its width and height in points, and how much it grows: laid out,
    /// so a motion frame that moves them lays the kept tree out again.
    width,
    height,
    grow,

    pub fn layout(p: Prop) bool {
        return p == .width or p == .height or p == .grow;
    }

    pub fn moves(p: Prop) bool {
        return switch (p) {
            .x, .y, .scale, .rotation => true,
            else => false,
        };
    }
};

/// What `trackWith`'s and `clockWith`'s data may hold, in bytes.
pub const data_max = 64;

/// `channel`: a value of `motion`'s store (`Context.motion`), which the
/// view steers but does not read (`trackWith`, a transition's enter).
pub const Kind = enum(u8) { value, color, clock, channel };

/// A track as kept across frames, by its box's id and what it writes.
pub const Track = struct {
    ch: curve.Channel,
    /// A color's: from what it showed when its target changed, to it (`ch`
    /// goes from 0 to 1).
    from: types.Color = .{},
    to: types.Color = .{},
    /// The frame that last gave it a target.
    frame: u64 = 0,
};

/// A track used by a box of this frame's tree.
pub const Use = struct {
    index: u32,
    kind: Kind,
    prop: Prop = .opacity,
    /// A clock's: its period, and how many steps it takes in one (0: it
    /// turns smoothly).
    steps: u16 = 0,
    period: f64 = 0,
    key: u64 = 0,
    /// A size's value as last written: a motion frame lays out again only
    /// when one changed.
    last: f32 = std.math.nan(f32),
    /// Writes its value into its box (`motion_track_apply.zig`).
    run: *const fn (c: *Context, t: *Table, u: *Use, n: *Node) apply_mod.Step,
    apply: ?*const fn (data: *const anyopaque, t: f32, n: *Node) void = null,
    data: [data_max]u8 align(16) = undefined,
};

/// A context's tracks (`Context.tracks`), made by the first one.
pub const Table = struct {
    gpa: std.mem.Allocator,
    fns: *const Fns,
    tracks: std.AutoHashMapUnmanaged(u64, Track) = .empty,
    /// The uses of the frame's tree, in the order given.
    uses: std.ArrayList(Use) = .empty,
    /// What applying them overwrote, undone at the start of the next frame.
    saved: std.ArrayList(apply_mod.Saved) = .empty,
    nodes: std.ArrayList(Node) = .empty,
    /// A motion frame's paint memory: the frame's arena holds the tree.
    scratch: std.heap.ArenaAllocator,
    /// `Context.nodes` holds a full frame's tree: a motion frame may paint it.
    kept: bool = false,
    /// Motion frames happen (`MYZIG_MOTION_FRAMES=0`: never).
    on: bool = true,
    /// Each motion frame is followed by a full one at its time, compared
    /// (tests; `MYZIG_MOTION_CHECK=1` in Debug builds).
    check: bool = false,
    swept: u64 = 0,
};

/// What frames do with tracks: linked by the first track only.
pub const Fns = struct {
    deinit: *const fn (c: *Context) void,
    restore: *const fn (c: *Context) void,
    /// Writes the sizes, before layout: whether one changed.
    layout: *const fn (c: *Context) bool,
    /// Lays a motion frame's kept tree out again.
    relayout: *const fn (c: *Context, size: types.Size) void,
    apply: *const fn (c: *Context) void,
    /// Runs this frame as a motion frame if it may (`frame_motion.zig`):
    /// whether the box under the pointer changed, or null for a full frame.
    motion: *const fn (m: *const @import("frame_motion.zig").Args) ?bool,
};

const fns: Fns = .{
    .deinit = deinit,
    .restore = apply_mod.restore,
    .layout = noSizes,
    .relayout = noLayout,
    .apply = apply_mod.apply,
    .motion = @import("frame_motion.zig").run,
};

/// Once a size is tracked: linked by `track` and `trackFrom` only.
const sized_fns: Fns = blk: {
    var f = fns;
    f.layout = apply_mod.applyLayout;
    f.relayout = relayout;
    break :blk f;
};

fn sized(t: *Table, prop: Prop) void {
    if (prop.layout()) t.fns = &sized_fns;
}

fn noSizes(c: *Context) bool {
    if (c.tracks) |t| {
        t.saved.clearRetainingCapacity();
        t.nodes.clearRetainingCapacity();
    }
    return false;
}

fn noLayout(c: *Context, size: types.Size) void {
    _ = c;
    _ = size;
}

fn relayout(c: *Context, size: types.Size) void {
    @import("frame.zig").layoutTree(c, size);
}

fn envFlag(name: [*:0]const u8, default: bool) bool {
    const os = @import("builtin").os.tag;
    if (os == .wasi or os == .freestanding) return default;
    const v = std.c.getenv(name) orelse return default;
    return v[0] != '0';
}

/// The context's tracks, made at the first.
pub fn table(c: *Context) ?*Table {
    if (c.tracks) |t| return t;
    const t = c.gpa.create(Table) catch return null;
    t.* = .{
        .gpa = c.gpa,
        .fns = &fns,
        .scratch = .init(c.gpa),
        .on = envFlag("MYZIG_MOTION_FRAMES", true),
        .check = @import("frame_motion.zig").checks and envFlag("MYZIG_MOTION_CHECK", @import("builtin").is_test),
    };
    c.tracks = t;
    return t;
}

fn deinit(c: *Context) void {
    const t = c.tracks orelse return;
    t.tracks.deinit(t.gpa);
    t.uses.deinit(t.gpa);
    t.saved.deinit(t.gpa);
    t.nodes.deinit(t.gpa);
    t.scratch.deinit();
    t.gpa.destroy(t);
    c.tracks = null;
}

fn keyOf(id: u64, what: []const u8) u64 {
    var h = std.hash.Wyhash.init(id);
    h.update("track.");
    h.update(what);
    return h.final();
}

/// The track `key`, made at `value` (and whether it was made).
fn get(c: *Context, t: *Table, key: u64, value: f64) ?struct { *Track, bool } {
    sweep(c, t);
    const gop = t.tracks.getOrPut(t.gpa, key) catch return null;
    if (!gop.found_existing) gop.value_ptr.* = .{ .ch = .init(value, c.time) };
    gop.value_ptr.frame = c.frame;
    return .{ gop.value_ptr, !gop.found_existing };
}

/// Forgets, now and then, the tracks no view asked for in 120 frames.
fn sweep(c: *Context, t: *Table) void {
    if (c.frame < t.swept + 120) return;
    t.swept = c.frame;
    var stale: [64]u64 = undefined;
    var n: usize = 0;
    var it = t.tracks.iterator();
    while (it.next()) |e| {
        if (n == stale.len) break;
        if (c.frame > e.value_ptr.frame + 120) {
            stale[n] = e.key_ptr.*;
            n += 1;
        }
    }
    for (stale[0..n]) |k| _ = t.tracks.remove(k);
}

/// Heads `ch` for `target` as `a` says, from where it is at the frame's time.
fn steer(c: *Context, ch: *curve.Channel, target: f64, a: curve.Animation, at_once: bool) void {
    ch.advance(c.time);
    if (at_once or c.motion.instant == c.frame) {
        ch.* = .init(target, c.time);
        return;
    }
    if (target == ch.goal()) return;
    if (a.delay > 0) {
        ch.pending = true;
        ch.pending_to = target;
        ch.pending_at = c.time + a.delay;
        ch.pending_anim = a;
        ch.pending_anim.delay = 0;
    } else {
        ch.pending = false;
        ch.retarget(target, a);
    }
}

fn use(c: *Context, t: *Table, u: Use) void {
    // A box moved by a transform is laid out wherever it is.
    if (u.kind == .clock or u.prop.moves()) {
        c.node(u.index).pinned = true;
        cull.pinOpen(c);
    }
    t.uses.append(t.gpa, u) catch {};
}

/// Animates property `prop` of box `index` (open or built) toward
/// `target`, as `a` says. While the desktop asks for less motion, boxes
/// move at once; fades still fade.
pub fn track(c: *Context, index: u32, prop: Prop, target: f32, a: curve.Animation) void {
    if (!std.math.isFinite(target)) return;
    const t = table(c) orelse return;
    const key = keyOf(c.node(index).id, @tagName(prop));
    const got = get(c, t, key, target) orelse return;
    if (!got[1]) steer(c, &got[0].ch, target, a, (prop.moves() or prop.layout()) and motion.reduced(c));
    sized(t, prop);
    use(c, t, .{ .index = index, .kind = .value, .prop = prop, .key = key, .run = apply_mod.runValue });
}

/// Animates color `prop` of box `index` toward `target`, mixed
/// premultiplied (a color fading from transparent keeps its hue).
pub fn trackColor(c: *Context, index: u32, prop: Prop, target: types.Color, a: curve.Animation) void {
    std.debug.assert(prop == .background or prop == .border or prop == .color);
    const t = table(c) orelse return;
    const key = keyOf(c.node(index).id, @tagName(prop));
    const got = get(c, t, key, 1) orelse return;
    const tr = got[0];
    if (got[1]) {
        tr.from = target;
        tr.to = target;
    } else if (!std.meta.eql(tr.to, target)) {
        tr.ch.advance(c.time);
        tr.from = apply_mod.colorOf(tr);
        tr.to = target;
        tr.ch = .init(0, c.time);
        steer(c, &tr.ch, 1, a, false);
    }
    use(c, t, .{ .index = index, .kind = .color, .prop = prop, .key = key, .run = apply_mod.runColor });
}

/// Sets track `prop` of box `index` to `value` at once, at rest: where a
/// fade starts over (a panel opening).
pub fn setTrack(c: *Context, index: u32, prop: Prop, value: f32) void {
    const t = table(c) orelse return;
    const got = get(c, t, keyOf(c.node(index).id, @tagName(prop)), value) orelse return;
    got[0].ch = .init(value, c.time);
}

/// Moves track `prop` of box `index` from `from` toward `target` as `a`
/// says, as if it set out a frame ago (`c.dt`): a panel fading in from its
/// first frame shows the first step of its fade.
pub fn trackFrom(c: *Context, index: u32, prop: Prop, from: f32, target: f32, a: curve.Animation) void {
    const t = table(c) orelse return;
    const key = keyOf(c.node(index).id, @tagName(prop));
    const got = get(c, t, key, from) orelse return;
    got[0].ch = .init(from, c.time - c.dt);
    if (from != target) got[0].ch.retarget(target, a);
    sized(t, prop);
    use(c, t, .{ .index = index, .kind = .value, .prop = prop, .key = key, .run = apply_mod.runValue });
}

/// Turns box `index` round once every `seconds`, on the clock: a spinner.
pub fn spin(c: *Context, index: u32, seconds: f64) void {
    if (!(seconds > 0)) return;
    const t = table(c) orelse return;
    use(c, t, .{ .index = index, .kind = .clock, .prop = .rotation, .period = seconds, .run = apply_mod.runSpin });
}

/// `spin` in `steps` steps a turn: a frame only at each step, not at every
/// display refresh. A spinner of 0.8 s in 12 steps asks 15 frames a
/// second where a smooth one asks 60 or 120, and looks as busy: twenty of
/// them in a list cost a quarter of the frames, or less. 0 turns smoothly.
pub fn spinSteps(c: *Context, index: u32, seconds: f64, steps: u16) void {
    if (!(seconds > 0)) return;
    const t = table(c) orelse return;
    use(c, t, .{ .index = index, .kind = .clock, .prop = .rotation, .period = seconds, .steps = steps, .run = apply_mod.runSpin });
}

fn dataOf(data: anytype, comptime apply: fn (@TypeOf(data), f32, *Node) void, u: *Use) void {
    const D = @TypeOf(data);
    comptime std.debug.assert(@sizeOf(D) <= data_max and @alignOf(D) <= 16);
    const W = struct {
        fn f(p: *const anyopaque, v: f32, n: *Node) void {
            const d: *const D = @ptrCast(@alignCast(p));
            apply(d.*, v, n);
        }
    };
    u.apply = W.f;
    @memcpy(u.data[0..@sizeOf(D)], std.mem.asBytes(&data));
}

/// A track whose value `apply(data, value, node)` turns into how box
/// `index` looks, at paint time: for a look that is a function of one
/// value (a hover's fade mixed into colors). `data` is copied (at most
/// `data_max` bytes). `apply` writes only the node given, from `data` and
/// the value alone, and allocates nothing. Its value is kept in `motion`'s
/// store, as `"track." ++ name` of the box.
pub fn trackWith(c: *Context, index: u32, comptime name: []const u8, target: f32, a: curve.Animation, data: anytype, comptime apply: fn (@TypeOf(data), f32, *Node) void) void {
    var u: Use = .{ .index = index, .kind = .channel, .run = apply_mod.runChannel };
    dataOf(data, apply, &u);
    with(c, &u, "track." ++ name, target, a);
}

// Not inlined into each caller of `trackWith`.
noinline fn with(c: *Context, u: *Use, name: []const u8, target: f32, a: curve.Animation) void {
    if (!std.math.isFinite(target)) return;
    const t = table(c) orelse return;
    u.key = @import("motion_store.zig").keyOf(c.node(u.index).id, name);
    const got = motion.channelOf(c, u.key, target) orelse return;
    if (!got[1]) steer(c, got[0], target, a, false);
    use(c, t, u.*);
}

/// A clock of period `seconds` in `steps` steps (0: smoothly) that
/// `apply(data, value, node)` turns into how box `index` looks: `value`
/// is the step, from 0 to `steps - 1` (or the part of the period, from 0
/// to 1). Frames are asked for only at each step.
pub fn clockWith(c: *Context, index: u32, seconds: f64, steps: u16, data: anytype, comptime apply: fn (@TypeOf(data), f32, *Node) void) void {
    if (!(seconds > 0)) return;
    const t = table(c) orelse return;
    var u: Use = .{ .index = index, .kind = .clock, .period = seconds, .steps = steps, .run = apply_mod.runClock };
    dataOf(data, apply, &u);
    t.uses.append(t.gpa, u) catch {};
}

/// `trackWith` for a value of `motion`'s store, by its key
/// (`motion_store.keyOf`), which the view steers: what a transition's
/// enter pose is.
pub fn channelWith(c: *Context, index: u32, key: u64, data: anytype, comptime apply: fn (@TypeOf(data), f32, *Node) void) void {
    const t = table(c) orelse return;
    var u: Use = .{ .index = index, .kind = .channel, .key = key, .run = apply_mod.runChannel };
    dataOf(data, apply, &u);
    t.uses.append(t.gpa, u) catch {};
}

/// How many uses the tree has now: where a part of it (`ui.memo`) starts.
pub fn mark(c: *const Context) usize {
    const t = c.tracks orelse return 0;
    return t.uses.items.len;
}

/// Copies the uses from `from` on into `out`, their boxes from `base`:
/// what a kept part uses again.
pub fn keep(c: *const Context, out: *std.ArrayList(Use), from: usize, base: u32) void {
    out.clearRetainingCapacity();
    const t = c.tracks orelse return;
    for (t.uses.items[from..]) |u| {
        var k = u;
        k.index -%= base;
        out.append(t.gpa, k) catch return;
    }
}

/// Uses again what a kept part used, its boxes now from `base`.
pub fn replay(c: *Context, uses: []const Use, base: u32) void {
    const t = c.tracks orelse return;
    for (uses) |u| {
        var k = u;
        k.index +%= base;
        if (k.kind == .channel) {
            if (c.motion.channels.getPtr(k.key)) |ch| ch.frame = c.frame;
        } else if (t.tracks.getPtr(k.key)) |tr| tr.frame = c.frame;
        t.uses.append(t.gpa, k) catch return;
    }
}
