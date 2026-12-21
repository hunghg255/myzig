//! A browser's automatic table layout (`table-layout: auto`), as Rune
//! solves it (`measure.rs`): columns at their widest text when it all
//! fits; when only their narrowest (their longest words) does, the widest
//! shrink first, down to a common cap each stops at its narrowest above
//! (CSS Flexbox's freeze loop); else at their narrowest, the table wider
//! than the page.
const std = @import("std");

/// Columns' widths in `out`, from their widest (`natural`) and narrowest
/// (`fit`) widths, in `avail` points.
pub fn widths(natural: []const f32, fit: []const f32, avail: f32, out: []f32) void {
    var widest: f32 = 0;
    var narrowest: f32 = 0;
    for (natural, fit) |w, f| {
        widest += w;
        narrowest += @min(f, w);
    }
    if (widest <= avail) return @memcpy(out, natural);
    if (narrowest >= avail) {
        for (out, natural, fit) |*o, w, f| o.* = @min(f, w);
        return;
    }
    widestFirst(natural, fit, avail, out);
}

/// The cap `t` with each column at `t` clamped to its narrowest and
/// widest, the columns summing to `avail`.
fn widestFirst(natural: []const f32, fit: []const f32, avail: f32, out: []f32) void {
    const n = natural.len;
    var frozen: [64]bool = @splat(false);
    var rem_avail = avail;
    var rem = n;
    while (rem > 0) {
        const share = rem_avail / @as(f32, @floatFromInt(rem));
        var under: f32 = 0;
        var over: f32 = 0;
        for (0..n) |j| if (!frozen[j]) {
            const lo = @min(fit[j], natural[j]);
            const hi = natural[j];
            if (share < lo) under += lo - share else if (share > hi) over += share - hi;
        };
        const net = under - over;
        var changed = false;
        for (0..n) |j| if (!frozen[j]) {
            const lo = @min(fit[j], natural[j]);
            const hi = natural[j];
            const w: ?f32 = if (net > 0)
                (if (share < lo) lo else null)
            else if (net < 0)
                (if (share > hi) hi else null)
            else if (share <= lo or share >= hi) std.math.clamp(share, lo, hi) else null;
            if (w) |x| {
                out[j] = x;
                frozen[j] = true;
                rem_avail -= x;
                rem -= 1;
                changed = true;
            }
        };
        if (!changed) {
            for (0..n) |j| if (!frozen[j]) {
                out[j] = share;
            };
            return;
        }
    }
}

test "fits: natural widths" {
    var out: [2]f32 = undefined;
    widths(&.{ 100, 50 }, &.{ 40, 20 }, 400, &out);
    try std.testing.expectEqualSlices(f32, &.{ 100, 50 }, &out);
}

test "too narrow for the words: narrowest widths, wider than the page" {
    var out: [2]f32 = undefined;
    widths(&.{ 300, 200 }, &.{ 80, 60 }, 100, &out);
    try std.testing.expectEqualSlices(f32, &.{ 80, 60 }, &out);
}

test "between: the widest shrinks first" {
    var out: [3]f32 = undefined;
    // A short column keeps its width; the two long ones share the rest.
    widths(&.{ 50, 600, 400 }, &.{ 30, 80, 80 }, 450, &out);
    try std.testing.expectApproxEqAbs(@as(f32, 50), out[0], 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), out[1], 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), out[2], 0.01);
    // One long word holds its column at its narrowest.
    widths(&.{ 600, 600 }, &.{ 300, 40 }, 400, out[0..2]);
    try std.testing.expectApproxEqAbs(@as(f32, 300), out[0], 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), out[1], 0.01);
}
