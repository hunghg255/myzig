//! Signals for native UI: the graph of `plugins/signals` (alien-signals
//! 3.2.1 in Zig), one module that `ui` and the plugin share, so that an
//! app's signals and its retained views (`retained.zig`) are one graph.
//! Signals, computeds and effects belong to the main thread.
const signals = @import("signals");

pub const Signal = signals.Signal;
pub const Computed = signals.Computed;
pub const Effect = signals.Effect;
/// Many readers asking whether a source equals their key; a change wakes
/// only those whose answer changed.
pub const Selector = signals.Selector;
pub const effect = signals.effect;
pub const effectWith = signals.effectWith;
pub const effectScope = signals.effectScope;
pub const effectScopeWith = signals.effectScopeWith;
pub const onCleanup = signals.onCleanup;
pub const onCleanupWith = signals.onCleanupWith;
pub const startBatch = signals.startBatch;
pub const endBatch = signals.endBatch;
pub const getActiveSub = signals.getActiveSub;
pub const setActiveSub = signals.setActiveSub;

/// The graph itself, for what the names above leave out (its allocator).
pub const graph = signals;

test "ui's signals are the graph an app writes" {
    const std = @import("std");
    var n = Signal(i32).init(1);
    const Seen = struct {
        var last: i32 = 0;
        fn run(s: *Signal(i32)) void {
            last = s.get();
        }
    };
    const e = effectWith(&n, Seen.run);
    defer e.dispose();
    n.set(5);
    try std.testing.expectEqual(@as(i32, 5), Seen.last);
}
