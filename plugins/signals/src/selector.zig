//! A selector, as Solid's `createSelector` and mygo's `Selector`: many
//! readers ask whether a source equals their key, and a change of the
//! source wakes only the readers whose answer changed. When a list's
//! selection moves from row 4 to row 5, two rows run again, not all.
//!
//!     var hovered = signals.Signal(u32).init(4);
//!     var sel = signals.Selector(u32).init(&hovered);
//!     defer sel.deinit();
//!     // In row i's binding: sel.is(i), or bind to sel.of(i).
const std = @import("std");
const api = @import("signals.zig");
const values = @import("values.zig");
const core = @import("core.zig");

/// A selector of a source of `K` values: a `*Signal(K)` or `*Computed(K)`.
pub fn Selector(comptime K: type) type {
    return struct {
        ctx: *anyopaque,
        read: *const fn (*anyopaque) K,
        /// One signal per key asked for: whether the source equals it.
        keys: std.AutoHashMapUnmanaged(K, *values.Signal(bool)) = .empty,
        /// The source as the selector last told its keys.
        last: ?K = null,
        watch: ?*core.Effect = null,

        const Self = @This();

        /// A selector of `source`, which must outlive it. It starts
        /// following the source the first time a key is asked for.
        pub fn init(source: anytype) Self {
            const P = @TypeOf(source);
            return .{ .ctx = @ptrCast(source), .read = &struct {
                fn get(p: *anyopaque) K {
                    return @as(P, @ptrCast(@alignCast(p))).get();
                }
            }.get };
        }

        /// Whether the source equals `key`, making what reads it depend
        /// on that answer only.
        pub fn is(s: *Self, key: K) bool {
            return s.of(key).get();
        }

        /// The signal telling whether the source equals `key`: for a
        /// binding that takes a signal. It lives as long as the selector.
        pub fn of(s: *Self, key: K) *values.Signal(bool) {
            s.follow();
            const g = s.keys.getOrPut(api.allocator, key) catch core.oom();
            if (!g.found_existing) {
                const sig = api.allocator.create(values.Signal(bool)) catch core.oom();
                sig.* = .init(s.last != null and std.meta.eql(s.last.?, key));
                g.value_ptr.* = sig;
            }
            return g.value_ptr.*;
        }

        /// Stops following the source and frees the keys' signals. What
        /// reads them must have let go.
        pub fn deinit(s: *Self) void {
            if (s.watch) |w| w.dispose();
            s.watch = null;
            var it = s.keys.valueIterator();
            while (it.next()) |sig| api.allocator.destroy(sig.*);
            s.keys.deinit(api.allocator);
            s.* = .{ .ctx = s.ctx, .read = s.read };
        }

        fn follow(s: *Self) void {
            if (s.watch != null) return;
            // Made outside whatever is running, so that it outlives it.
            const prev = core.setActiveSub(null);
            defer core.active_sub = prev;
            s.watch = api.effectWith(s, changed);
        }

        /// The source changed: the old key and the new one are told.
        fn changed(s: *Self) void {
            const now = s.read(s.ctx);
            const prev = core.setActiveSub(null);
            defer core.active_sub = prev;
            if (s.last) |old| {
                if (std.meta.eql(old, now)) return;
                if (s.keys.get(old)) |sig| sig.set(false);
            }
            s.last = now;
            if (s.keys.get(now)) |sig| sig.set(true);
        }
    };
}
