//! `ui.memo`: a part of an immediate view kept from frame to frame while
//! what it shows is the same. The view gives what the part depends on
//! (`deps`); while that and nothing else changes, its boxes are kept, as
//! a retained island's are (`retained.zig`), and its code does not run.
//!
//!     for (rows, 0..) |r, i| {
//!         c.keyed(r.id);
//!         ui.memo(c, .{ .width = .fill }, .{ r.id, r.done, i == s.hovered }, Row{ .s = s, .i = i }, Row.view);
//!     }
//!
//! Its code runs again, and the part is built anew, when:
//!
//! - `deps` differ from the last frame's, compared by value (slices and
//!   pointers by address, as signals compare them);
//! - the pointer is over, presses or leaves one of its widgets, or one of
//!   them has the focus: its widgets answer as they do in any view;
//! - it asked for a frame (an animation), or assistive technology is on;
//! - it was not shown for more than 8 frames (`Island.linger`): one
//!   hidden fewer, as by a search, keeps its boxes.
//!
//! A part is kept from its third frame alike: the first runs its code as
//! any view does, the second builds it to keep. One built and let go
//! before it was kept (shown two frames, then hidden) waits a frame
//! longer the next time.
//!
//! A part that opens an overlay (a menu, a popover) is not kept: its code
//! runs every frame. What the part shows must come from `deps` and
//! `ctx`; it must not read the time or scroll offsets.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const retained = @import("retained.zig");
const Island = retained.Island;
const track = @import("motion_track.zig");

/// Memos by their boxes' ids, which are hashes already.
pub const Map = std.HashMapUnmanaged(u64, *Entry, struct {
    pub fn hash(_: @This(), k: u64) u64 {
        return k;
    }
    pub fn eql(_: @This(), a: u64, b: u64) bool {
        return a == b;
    }
}, 80);

/// What a context keeps of a memo, by its box's id.
pub const Entry = struct {
    isl: Island,
    /// The hash of the `deps` it was built with.
    deps: u64 = 0,
    /// The frame that last showed it.
    used: u64 = 0,
    /// Its boxes that answer the pointer or the keys, as last built.
    ids: std.ArrayList(u64) = .empty,
    /// Those of them that take the focus, in the order Tab reaches them.
    focus: std.ArrayList(u64) = .empty,
    /// One of `ids` was under the pointer, pressed or focused when built.
    touched: bool = false,
    /// It asked for another frame: it runs again in the next.
    moving: bool = false,
    /// It ran before: `deps` holds what it showed.
    known: bool = false,
    /// Frames running it has shown the same, this one counted.
    streak: u8 = 0,
    /// Frames alike it waits for before it is built to keep.
    need: u8 = 2,
    /// Built, and not kept since.
    trial: bool = false,
    /// It opened an overlay: it is never kept.
    plain: bool = false,
    wants: Wants = .{},
    /// The tracks its boxes use, from its first box (`motion_track.zig`).
    tracks: std.ArrayList(track.Use) = .empty,

    fn deinit(e: *Entry, gpa: std.mem.Allocator) void {
        e.isl.deinit();
        e.tracks.deinit(gpa);
        e.ids.deinit(gpa);
        e.focus.deinit(gpa);
    }
};

/// What the part asked of the window while built: asked again each frame.
const Wants = packed struct { moves: bool = false, wheel: bool = false, keys: bool = false };

/// A box of `style` holding what `view(ctx, c)` builds, kept while `deps`
/// are as they were (see above).
pub fn memo(c: *Context, style: types.Style, deps: anytype, ctx: anytype, comptime view: fn (@TypeOf(ctx), *Context) void) void {
    const id = c.peekId(null);
    c.island.fns = &retained.fns;
    const h = hashOf(deps);
    const gpa = c.gpa;
    const gop = c.island.memos.getOrPut(gpa, id) catch @panic("OOM");
    if (!gop.found_existing) {
        const e = gpa.create(Entry) catch @panic("OOM");
        e.* = .{ .isl = .init(gpa) };
        e.isl.memo = true;
        e.isl.linger = 8;
        gop.value_ptr.* = e;
    }
    const e = gop.value_ptr.*;
    const shown = e.used + 1 >= c.frame;
    e.used = c.frame;
    if (e.plain) {
        _ = c.open(style, null);
        defer c.end();
        return view(ctx, c);
    }
    // Built only once it shows the same thing in two frames running: a
    // part that changes (or comes and goes) every frame runs as plainly
    // as code outside a memo.
    // Hidden a few frames, a built part kept its boxes (`Island.linger`).
    const same = e.known and (shown or e.isl.built) and e.deps == h and !e.moving and !touched(c, e) and !c.access.enabled;
    e.streak = if (same) e.streak +| 1 else 1;
    if (same and e.isl.built) {
        e.trial = false;
        // Kept: what its widgets asked of the window is asked again.
        c.focus_order.appendSlice(gpa, e.focus.items) catch {};
        if (e.wants.moves) c.wants_moves = true;
        if (e.wants.wheel) c.wants_wheel = true;
        if (e.wants.keys) c.wants_keys = true;
        retained.retained(c, &e.isl, style, &e.isl, keep);
        if (e.tracks.items.len > 0) track.replay(c, e.tracks.items, e.isl.base);
        return;
    }
    // Built and let go before it was ever kept: it waits a frame longer
    // before it is built again.
    if (e.trial) e.need = @min(e.need + 1, 8);
    e.trial = false;
    if (e.isl.built) {
        @import("retained_prefix.zig").blank(c, &e.isl);
        e.isl.drop();
    }
    e.deps = h;
    e.known = true;
    const build = e.streak >= e.need;
    const focus0 = c.focus_order.items.len;
    const animating = c.animating;
    const frame_in = c.frame_in;
    const before: Wants = .{ .moves = c.wants_moves, .wheel = c.wants_wheel, .keys = c.wants_keys };
    c.wants_moves = false;
    c.wants_wheel = false;
    c.wants_keys = false;
    var first: u32 = undefined;
    const uses = track.mark(c);
    if (build) {
        e.trial = true;
        const Run = struct {
            ctx: @TypeOf(ctx),
            fn island(r: *const @This(), cx: *Context, _: *Island) void {
                view(r.ctx, cx);
            }
        };
        const run: Run = .{ .ctx = ctx };
        retained.retained(c, &e.isl, style, &run, Run.island);
        first = e.isl.base;
        track.keep(c, &e.tracks, uses, first);
    } else {
        first = c.open(style, null);
        view(ctx, c);
        c.end();
    }
    const last: u32 = if (build) e.isl.base + e.isl.len else @intCast(c.nodes.items.len);
    e.wants = .{ .moves = c.wants_moves, .wheel = c.wants_wheel, .keys = c.wants_keys };
    c.wants_moves = c.wants_moves or before.moves;
    c.wants_wheel = c.wants_wheel or before.wheel;
    c.wants_keys = c.wants_keys or before.keys;
    e.moving = (c.animating and !animating) or !std.meta.eql(c.frame_in, frame_in);
    e.focus.clearRetainingCapacity();
    e.focus.appendSlice(gpa, c.focus_order.items[focus0..]) catch {};
    // Only a kept part answers from `ids`; one run plainly answered as it ran.
    e.ids.clearRetainingCapacity();
    e.touched = false;
    for (c.nodes.items[first..last]) |n| if (n.interactive) {
        if (build) e.ids.append(gpa, n.id) catch {};
        if (!e.touched) e.touched = touchedId(c, n.id);
    };
    if (e.isl.once) e.plain = true;
}

/// A kept part's view, which never runs.
fn keep(_: *Island, _: *Context, _: *Island) void {}

/// Whether a widget of the part is, or was when it was built, under the
/// pointer, pressed or focused: it answers by running again.
fn touched(c: *const Context, e: *const Entry) bool {
    return e.touched or touchedNow(c, e);
}

fn touchedNow(c: *const Context, e: *const Entry) bool {
    for (e.ids.items) |id| if (touchedId(c, id)) return true;
    return false;
}

fn touchedId(c: *const Context, id: u64) bool {
    if (id == c.hot or id == c.active or id == c.focus) return true;
    return std.mem.indexOfScalar(u64, c.hot_path.items, id) != null;
}

pub fn hashOf(deps: anytype) u64 {
    var m: Mix = .{};
    feed(&m, deps);
    return m.final();
}

/// A word-at-a-time hash: deps are a few numbers, hashed every frame.
const Mix = struct {
    h: u64 = 0x6d656d6f,

    fn word(m: *Mix, x: u64) void {
        m.h = (m.h ^ x) *% 0x9e3779b97f4a7c15;
        m.h ^= m.h >> 29;
    }

    fn final(m: Mix) u64 {
        var h = m.h *% 0xbf58476d1ce4e5b9;
        h ^= h >> 32;
        return h;
    }
};

/// Hashes `v` by value: numbers (floats by their bits), structs, arrays
/// and optionals by what they hold, pointers and slices by address.
fn feed(m: *Mix, v: anytype) void {
    const T = @TypeOf(v);
    switch (@typeInfo(T)) {
        .int => |i| {
            const u: @Int(.unsigned, i.bits) = @bitCast(v);
            if (i.bits <= 64) return m.word(u);
            var x = u;
            inline for (0..(i.bits + 63) / 64) |_| {
                m.word(@truncate(x));
                x >>= 64;
            }
        },
        .bool => m.word(@intFromBool(v)),
        .@"enum" => feed(m, @intFromEnum(v)),
        .comptime_int => m.word(@bitCast(@as(i64, v))),
        .float => |f| feed(m, @as(@Int(.unsigned, f.bits), @bitCast(v))),
        .comptime_float => feed(m, @as(f64, v)),
        .pointer => |p| switch (p.size) {
            .slice => {
                m.word(@intFromPtr(v.ptr));
                m.word(v.len);
            },
            else => m.word(@intFromPtr(v)),
        },
        .optional => if (v) |x| {
            m.word(1);
            feed(m, x);
        } else m.word(0),
        .array => for (v) |x| feed(m, x),
        .@"struct" => |st| inline for (st.field_names) |name| feed(m, @field(v, name)),
        .@"union" => |u| {
            if (u.tag_type == null) @compileError("ui.memo: deps of untagged union " ++ @typeName(T));
            feed(m, std.meta.activeTag(v));
            switch (v) {
                inline else => |x| feed(m, x),
            }
        },
        .void, .null => {},
        else => @compileError("ui.memo: deps of type " ++ @typeName(T)),
    }
}

/// Frames a part may go unshown and keep its entry: one that comes back
/// soon (a filter undone) is not made anew.
const linger = 120;

/// Lets go of the parts not shown for `linger` frames, looking every
/// `linger / 2`. (Those not shown in the last frame lost their boxes.)
pub fn sweep(c: *Context) void {
    const memos = &c.island.memos;
    if (memos.count() == 0 or c.frame % (linger / 2) != 0) return;
    while (true) {
        var buf: [64]u64 = undefined;
        var n: usize = 0;
        var it = memos.iterator();
        while (it.next()) |kv| if (kv.value_ptr.*.used + linger < c.frame) {
            buf[n] = kv.key_ptr.*;
            n += 1;
            if (n == buf.len) break;
        };
        for (buf[0..n]) |k| if (memos.fetchRemove(k)) |kv| {
            kv.value.deinit(c.gpa);
            c.gpa.destroy(kv.value);
        };
        if (n < buf.len) return;
    }
}

/// Frees every part (the context's end).
pub fn deinit(c: *Context) void {
    var it = c.island.memos.valueIterator();
    while (it.next()) |e| {
        e.*.deinit(c.gpa);
        c.gpa.destroy(e.*);
    }
    c.island.memos.deinit(c.gpa);
}
