//! The wave's timeline against the kit's own (glass-wave-model.ts, run
//! under Node): the front, three particles and the rim's lumps at given
//! progress, for each type, on a 732 × 457 point screen.
const std = @import("std");
const testing = std.testing;
const wm = @import("liquid").wave_model;
const dots = @import("liquid").wave_dots;

const Case = struct { type: wm.WaveType, p: f64, f: [13]f64, dots: [3][3]f64 };

// Printed by the kit's model under Node (waveFront, then particleAt for
// particles 3, 17 and 40); the vertical wave leans to a press at (500, 0).
const cases = [_]Case{
    .{ .type = .vertical, .p = 0.05, .f = .{ 366, 457, 0, 322, 59.297655936, 1, 0, 0, 7.158147456, 0.04921226376, -322.6790999349583, -323, 0 }, .dots = .{ .{ 476.9921864658245, 386.6385141753381, 0.41801974132896136 }, .{ 510.8112619550375, 347.2865831499495, 0.8408081404949087 }, .{ 399.12134660899756, 360.9192083667996, 0.623182009125767 } } },
    .{ .type = .vertical, .p = 0.2, .f = .{ 433, 457, 0.0881578947368421, 13.200669629601766, 405.51634162253663, 1.3545820200321739, 1, 22, 0, 1, -205.0507114728589, -319.2755211822719, 0.8192516995782778 }, .dots = .{ .{ 125.80099057840845, 187.51336718366323, 0.42131497493107545 }, .{ 534.644484250319, 68.75876644819073, 0.8786598591330361 }, .{ 768.8896040664081, 184.5501450531503, 0.8728156939087676 } } },
    .{ .type = .vertical, .p = 0.4, .f = .{ 433, 457, 0.0881578947368421, 0, 923.7124589997652, 1.4, 0.32835367292106643, 22, 0, 0.32835367292106643, 287.6242604017357, -67.61138094575492, 0.82 }, .dots = .{ .{ 145.54643138744467, -136.7099599441292, 0.4617822524308456 }, .{ 574.4541211878982, -442.92145395914025, 0.6730415765366545 }, .{ 815.0387986115483, -213.30929424498254, 0.7272712235611299 } } },
    .{ .type = .horizontal, .p = 0.3, .f = .{ 0, 228.5, 1.5707963267948966, 0, 790.6781510950049, 1.4, 0.929030385588282, 22, 0, 0.929030385588282, 1.6825842923919367, -243.68980890847885, 0.82 }, .dots = .{ .{ 474.0691460239201, 25.75231106655812, 0.42387406582715065 }, .{ 773.7938763359966, 271.06999953758435, 0.8116402227691238 }, .{ 591.3972695184539, 417.4215459195508, 0.8435780714775852 } } },
    .{ .type = .center, .p = 0.1, .f = .{ 329, 229, 0, 0, 157.17631008078124, 1, 0.9987675203359144, 10.399309313039673, 2.0331804658151778, 0.783632551112469, -101.95052065967823, -176.8, 0.290817601509575 }, .dots = .{ .{ 422.9620135486077, 235.6552425352098, 0.4169985310753024 }, .{ 237.41947336437966, 166.5383807801111, 0.6806577162341887 }, .{ 432.61681131866476, 200.6762753883609, 0.8156336106576645 } } },
    .{ .type = .center, .p = 0.35, .f = .{ 329, 229, 0, 0, 566.4878876782413, 1, 0.5910700401050082, 13.2, 0, 0.5910700401050082, 427.9174393718462, -105.90453764239315, 0.6 }, .dots = .{ .{ 645.1092643307248, 262.873064485507, 0.4912949869346663 }, .{ 3.0091575771968655, 37.702311278492154, 0.6628834576883365 }, .{ 677.6863839892072, 103.01024006210214, 0.8241163908002734 } } },
};

fn near(want: f64, got: f64) !void {
    try testing.expectApproxEqAbs(want, got, 1e-9 * @max(1, @abs(want)));
}

test "the wave's front and particles are where the kit's are" {
    for (cases) |k| {
        const st = wm.defaultStyle(k.type);
        const src: wm.Rect = switch (k.type) {
            .center => .{ .x = 300, .y = 200, .w = 58, .h = 58 },
            .horizontal => .{ .x = -20, .y = 24, .w = 40, .h = 409 },
            .vertical => .{ .x = 24, .y = 437, .w = 684, .h = 40 },
        };
        const f = wm.waveFront(k.p, src, 732, 457, st, if (k.type == .vertical) .{ .x = 500, .y = 0 } else null);
        const got = [13]f64{ f.ox, f.oy, f.tilt, f.spine, f.radius, f.squash, f.energy, f.swell, f.gravity, f.glow, f.clearRadius, f.hairClearRadius, f.rim };
        for (k.f, got) |a, b| try near(a, b);
        var ps: [dots.most]dots.Particle = undefined;
        _ = dots.makeParticles(st, &ps);
        for ([_]usize{ 3, 17, 40 }, k.dots) |i, want| {
            const s = dots.particleAt(ps[i], f, src, st);
            try near(want[0], s.x);
            try near(want[1], s.y);
            try near(want[2], s.a);
        }
    }
}

test "the rim's lumps, the palette in OKLab and the ring's duration are the kit's" {
    // (The kit keeps the lumps in a Float32Array.)
    const want = [_]f32{ 92.94420623779297, 112.2627944946289, 0.6901864409446716, 432.5373229980469, 77.63148498535156, 1.672999620437622, 715.4154052734375, 90.7806396484375, 1.2843390703201294, 1097.5911865234375, 91.23859405517578, 1.0131791830062866, 1401.6463623046875, 126.091796875, 1.7321289777755737, 1758.1937255859375, 127.23493194580078, 3.1961615085601807, 2069.854736328125, 125.22782135009766, 1.3809149265289307 };
    const got = wm.rimLumps(1.3, 732, 457, 0, 0.6);
    for (0..wm.LUMPS) |i| for (0..3) |j| try testing.expectEqual(want[i * 3 + j], @as(f32, @floatCast(got[i][j])));
    const lab = dots.oklab(.{ 255, 201, 21 });
    try near(0.8597145842549917, lab[0]);
    try near(0.0043406756269129265, lab[1]);
    try near(0.172722238702817, lab[2]);
    try near(4.18, wm.duration(wm.defaultStyle(.center)));
    try near(3.62, wm.duration(wm.lightStyle(wm.defaultStyle(.vertical))));
    try testing.expect(wm.lightStyle(wm.defaultStyle(.vertical)).palette == &wm.light_palettes.colorful);
}
