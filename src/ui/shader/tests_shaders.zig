//! Shaders the GPU tests draw (`tests_gpu.zig`): between them every part
//! of the language, hashes of uints, noise, loops that break, branches,
//! uniforms of every type and the backdrop, read where the box is and
//! around.
const shader = @import("shader.zig");

/// Rings that move with time, a gradient across, translucent over the backdrop.
pub const rings = shader.compile("test-rings",
    \\uniform time: f32;
    \\uniform tint: vec4;
    \\uniform center: vec2;
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const d = distance(pos, center * size());
    \\    const v = 0.5 + 0.5 * sin(d / 3 - time * 2);
    \\    const c = mix(tint.rgb, vec3(1, 0.8, 0.2), pos.x / size().x);
    \\    const a = clamp(v * tint.a, 0, 1);
    \\    return vec4(c * a, a);
    \\}
);

/// Value noise of hashed uints, a loop of octaves, a seed and a count.
pub const noise = shader.compile("test-noise",
    \\uniform seed: u32;
    \\uniform octaves: i32;
    \\uniform scale: f32;
    \\fn pcg(v: u32) u32 {
    \\    const s = v * 747796405 + 2891336453;
    \\    const w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737;
    \\    return (w >> 22) ^ w;
    \\}
    \\fn hash(p: vec2) f32 {
    \\    const h = pcg(u32(i32(p.x)) ^ pcg(u32(i32(p.y)) ^ seed));
    \\    return f32(h >> 8) * (1.0 / 16777216.0);
    \\}
    \\fn value(p: vec2) f32 {
    \\    const i = floor(p);
    \\    var f = fract(p);
    \\    f = f * f * (3 - 2 * f);
    \\    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
    \\}
    \\pub fn fragment(pos: vec2) vec4 {
    \\    var p = pos / scale + 100;
    \\    var s = 0.0;
    \\    var a = 0.5;
    \\    var i: i32 = 0;
    \\    while (true) : (i += 1) {
    \\        if (i >= octaves) {
    \\            break;
    \\        }
    \\        s += a * value(p);
    \\        p = p * 2.03 + 17.1;
    \\        a *= 0.5;
    \\    }
    \\    const g = smoothstep(0.3, 0.7, s);
    \\    return vec4(g * 0.9, g * g * 0.6 + 0.1, 1 - g * 0.8, 1);
    \\}
);

/// The backdrop, bent as by a lens and tinted: what a pane of glass does.
pub const lens = shader.compile("test-lens",
    \\uniform strength: f32;
    \\uniform tint: vec3;
    \\uniform frosted: bool;
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const mid = size() * 0.5;
    \\    const q = (pos - mid) / mid;
    \\    const r = length(q);
    \\    var at = pos;
    \\    if (r < 1) {
    \\        at = mid + (pos - mid) * (1 - strength * (1 - r * r));
    \\    }
    \\    var c = backdrop(at).rgb;
    \\    if (frosted) {
    \\        c = mix(c, tint, 0.25);
    \\    }
    \\    // Darker toward the edge, a rim of light.
    \\    c *= 1 - 0.3 * smoothstep(0.6, 1.0, r);
    \\    c += vec3(0.15) * exp(-abs(r - 0.95) * 30);
    \\    return vec4(c, 1);
    \\}
);

/// A chat ring, after mygo's chat-glow: a rounded rectangle's outline
/// glowing outward, its colors flowing around (the palette in branches).
pub const ring = shader.compile("test-ring",
    \\uniform time: f32;
    \\uniform strength: f32;
    \\uniform pad: f32;
    \\uniform radius: f32;
    \\fn palette(x0: f32) vec3 {
    \\    const x = fract(x0) * 3;
    \\    if (x < 1) {
    \\        return mix(vec3(0.74, 0.51, 0.95), vec3(0.96, 0.73, 0.92), x);
    \\    } else if (x < 2) {
    \\        return mix(vec3(0.96, 0.73, 0.92), vec3(0.55, 0.62, 1), x - 1);
    \\    }
    \\    return mix(vec3(0.55, 0.62, 1), vec3(0.74, 0.51, 0.95), x - 2);
    \\}
    \\fn round_rect(p: vec2, half: vec2, r: f32) f32 {
    \\    const q = abs(p) - half + r;
    \\    return length(max(q, 0)) + min(max(q.x, q.y), 0) - r;
    \\}
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const box = size();
    \\    const p = pos - 0.5 * box;
    \\    const d = round_rect(p, 0.5 * box - pad, radius) - 0.6;
    \\    const a0 = atan2(p.y / box.y, p.x / box.x) / 6.2831853 + 0.5;
    \\    const line = exp(-abs(d) / 0.9);
    \\    var glow = 0.0;
    \\    if (d > 0) {
    \\        glow = (exp(-d / 6) * 0.55 + exp(-d / 16) * 0.25) * smoothstep(pad, pad * 0.3, d);
    \\    }
    \\    const alpha = clamp(line * (0.5 + 0.5 * strength) + glow * strength, 0, 1);
    \\    const col = mix(palette(a0 + time * 0.12), palette(a0 + time * 0.12 + 0.2), glow / (line + glow + 0.0001));
    \\    return vec4(col * alpha, alpha);
    \\}
);

/// A wide shader (`effect.Shader.wide`): twenty-four floats of uniforms,
/// a vec2 across the sixteenth, ints and a bool past it, the box's size
/// and the backdrop (the pixels a point are then the 32nd float).
pub const wide = shader.compile("test-wide",
    \\uniform a: vec4;
    \\uniform b: vec4;
    \\uniform c: vec3;
    \\uniform d: vec4;
    \\uniform e: vec2;
    \\uniform f: vec4;
    \\uniform g: f32;
    \\uniform n: i32;
    \\uniform on: bool;
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const t = pos / size();
    \\    var col = mix(a.rgb, b.rgb, t.x) * c + d.xyz * t.y;
    \\    col = col * (0.5 + 0.5 * e.x) + f.rgb * e.y;
    \\    if (on) {
    \\        col = col.bgr;
    \\    }
    \\    col += vec3(f32(n) * 0.01 * pixel_scale());
    \\    const under = backdrop(pos * 0.5).rgb;
    \\    const alpha = clamp(a.a * g + f.a * t.y + d.w * under.g, 0, 1);
    \\    return vec4(col * alpha, alpha);
    \\}
);

/// The wide test shader's values: every uniform set, past the sixteenth float.
pub const wide_values = .{
    .a = [4]f32{ 0.9, 0.2, 0.1, 0.6 },
    .b = [4]f32{ 0.1, 0.3, 0.95, 1 },
    .c = [3]f32{ 0.8, 0.9, 0.7 },
    .d = [4]f32{ 0.05, 0.2, 0.1, 0.3 },
    .e = [2]f32{ 0.5, 0.25 },
    .f = [4]f32{ 0.3, 0.6, 0.2, 0.2 },
    .g = 0.9,
    .n = 7,
    .on = true,
};

/// An over shader (`effect.Shader.over`): two drops melted into one body
/// (a polynomial smooth minimum), the blurred backdrop tinted inside, a
/// soft shadow and a halo past it, translucent over the sharp frame.
pub const melt = shader.compileWith("test-melt",
    \\uniform k: f32;
    \\uniform gap: f32;
    \\uniform tint: vec4;
    \\fn smin(a: f32, b: f32, s: f32) f32 {
    \\    const h = clamp(0.5 + 0.5 * (a - b) / s, 0, 1);
    \\    return mix(a, b, h) - s * h * (1 - h);
    \\}
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const m = size() * 0.5;
    \\    const r = m.y * 0.55;
    \\    const a = length(pos - vec2(m.x - gap, m.y)) - r;
    \\    const b = length(pos - vec2(m.x + gap, m.y)) - r * 0.7;
    \\    const d = smin(a, b, k);
    \\    if (d > 12) {
    \\        return vec4(0);
    \\    }
    \\    const body = clamp(0.5 - d, 0, 1);
    \\    const glass = mix(backdrop(pos - normalize(pos - m + 0.001) * 3).rgb, tint.rgb, tint.a);
    \\    const shade = 0.35 * exp(-max(d, 0) / 4) * (1 - body);
    \\    return vec4(glass * body, body + shade);
    \\}
, .{ .over = true });

/// Integer divisions, one a band: by zero, the least integer by -1, of
/// negatives, as operators and as assignments. Languages leave most of
/// them undefined; every backend gives Direct3D's results.
pub const divide = shader.compile("test-divide",
    \\uniform zero: i32;
    \\uniform one: i32;
    \\pub fn fragment(pos: vec2) vec4 {
    \\    const b = i32(pos.x / 20);
    \\    const least = one << 31;
    \\    var i: i32 = 7 + zero;
    \\    var u: u32 = u32(7 + zero);
    \\    if (b == 0) { i = i / zero; }
    \\    if (b == 1) { i = i % zero; }
    \\    if (b == 2) { i = least / (zero - one); }
    \\    if (b == 3) { i = least % (zero - one); }
    \\    if (b == 4) { i = -i / 2; }
    \\    if (b == 5) { i = -i % 4; }
    \\    if (b == 6) { i = -i / (zero - 3); }
    \\    if (b == 7) { i = -i % (zero - 4); }
    \\    if (b == 8) { i /= zero; }
    \\    if (b == 9) { i %= zero - 4; }
    \\    if (b == 10) { i = i32(u / u32(zero)); }
    \\    if (b == 11) { u %= u32(zero); i = i32(u); }
    \\    if (b == 12) { i = i32(u / u32(one + 1)); }
    \\    if (b == 13) { i = i32(u % 4); }
    \\    const v = u32(i);
    \\    return vec4(f32(v >> 24) / 255, f32((v >> 12) & 255) / 255, f32(v & 255) / 255, 1);
    \\}
);

pub const all = [_]*const shader.Shader{ &rings, &noise, &lens, &ring, &wide, &melt, &divide };
