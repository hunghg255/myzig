//! The CPU twin (`cpu.zig`) for eight pixels at once: the same program
//! turned into Zig code, each value eight lanes (`ops_lanes.zig`). Lanes
//! that go different ways go each their own: a branch runs for the lanes
//! that take it (none: it is skipped), a loop until none is left in it,
//! and a variable is assigned only in the lanes that assign it. `return`, `break` and
//! `continue` take lanes out, as `cpu.zig`'s flow takes out a pixel. Each
//! lane computes what `cpu.zig` computes for its pixel, to the bit
//! (`tests_lanes.zig`).
const std = @import("std");
const ir = @import("ir.zig");
const ops = @import("ops.zig");
const lo = @import("ops_lanes.zig");
const effect = @import("../effect.zig");

const W = lo.W;
const L = lo.L;
const LF = lo.LF;
const Mask = lo.Mask;
const none: Mask = 0;
/// Inlined, the program is one function the compiler optimizes whole.
/// A Debug build keeps every inlined value's own stack slot, which is
/// more than a raster worker's stack for a large shader: there it calls.
const cc: std.builtin.CallingConvention = if (@import("builtin").mode == .debug) .auto else .@"inline";

comptime {
    std.debug.assert(lo.n == effect.lanes);
}

pub fn Twin(comptime p: *const ir.Program) type {
    return struct {
        const State = struct {
            slots: [@max(p.n_slots, 1)]W,
            ret: W,
            /// The lanes that left the loop they are in by `break`, and
            /// those that went round by `continue`.
            brk: Mask = none,
            cont: Mask = none,
            in: *const effect.Lanes,
        };

        /// `cpu.zig`'s `color` at the pixels of `in.active`; others 0.
        pub fn color(in: *const effect.Lanes) [3]LF {
            // The program, inlined whole (`cc`): its locals stay in registers.
            @setEvalBranchQuota(1_000_000);
            const zero: L = @splat(0);
            var s: State = .{ .slots = undefined, .ret = .{ zero, zero, zero, zero }, .in = in };
            const f = comptime p.fns[p.entry];
            const k: LF = @splat(param(in, comptime p.scaleAt()));
            if (f.n_params == 1) {
                const z: LF = @splat(0);
                s.slots[f.slot0] = .{ lo.u((in.x - @as(LF, @splat(in.rect[0]))) / k), lo.u((@as(LF, @splat(in.y)) - @as(LF, @splat(in.rect[1]))) / k), lo.u(z), lo.u(z) };
            }
            _ = block(f.body, f.slot0, &s, in.active);
            const c: [4]LF = .{ lo.f(s.ret[0]), lo.f(s.ret[1]), lo.f(s.ret[2]), lo.f(s.ret[3]) };
            const one: LF = @splat(1);
            const rest = one - c[3];
            // Opaque: what is under adds 0 (+0 or -0, rounded alike).
            const opaque_ = @reduce(.And, @select(bool, lo.bools(in.active), c[3] == one, @as(@Vector(lo.n, bool), @splat(true))));
            var out: [3]LF = undefined;
            const b: [3]LF = if (opaque_) .{ @splat(0), @splat(0), @splat(0) } else in.backdrop.sampleLanes(lo.n, in.x, @splat(in.y));
            inline for (0..3) |i| {
                const v = if (opaque_) c[i] else c[i] + b[i] * rest;
                const sat = @min(@max(v, @as(LF, @splat(0))), one);
                const q = @floor(sat * @as(LF, @splat(255)) + @as(LF, @splat(0.5))) / @as(LF, @splat(255));
                out[i] = @select(f32, lo.bools(in.active), q, @as(LF, @splat(0)));
            }
            return out;
        }

        /// The fragment itself at the pixels of `in.active` (others 0),
        /// as the effect entry draws it (`Shader.over`): its color not
        /// premultiplied, clamped and rounded to 8 bits, and its alpha
        /// to `in.alpha`.
        pub fn over(in: *const effect.Lanes) [3]LF {
            @setEvalBranchQuota(1_000_000);
            const zero: L = @splat(0);
            var s: State = .{ .slots = undefined, .ret = .{ zero, zero, zero, zero }, .in = in };
            const f = comptime p.fns[p.entry];
            const k: LF = @splat(param(in, comptime p.scaleAt()));
            if (f.n_params == 1) {
                const z: LF = @splat(0);
                s.slots[f.slot0] = .{ lo.u((in.x - @as(LF, @splat(in.rect[0]))) / k), lo.u((@as(LF, @splat(in.y)) - @as(LF, @splat(in.rect[1]))) / k), lo.u(z), lo.u(z) };
            }
            _ = block(f.body, f.slot0, &s, in.active);
            const zf: LF = @splat(0);
            const a = lo.f(s.ret[3]);
            const on = lo.bools(in.active) & (a > zf);
            var out: [3]LF = undefined;
            inline for (0..3) |i| {
                const sat = @min(@max(lo.f(s.ret[i]) / @select(f32, on, a, @as(LF, @splat(1))), zf), @as(LF, @splat(1)));
                const q = @floor(sat * @as(LF, @splat(255)) + @as(LF, @splat(0.5))) / @as(LF, @splat(255));
                out[i] = @select(f32, on, q, zf);
            }
            if (in.alpha) |to| to.* = @select(f32, on, @min(a, @as(LF, @splat(1))), zf);
            return out;
        }

        /// Runs block `n` for lanes `m`: the lanes that come out of it
        /// at its end.
        fn block(comptime n: u16, comptime base: u16, s: *State, m_in: Mask) callconv(cc) Mask {
            const node = comptime p.nodes[n];
            const items = comptime p.list[node.a..][0..node.b].*;
            var m = m_in;
            inline for (items) |st| {
                if (m == none) return none;
                m = stmt(st, base, s, m);
            }
            return m;
        }

        fn set(slot: *W, m: Mask, v: W) callconv(cc) void {
            slot.* = if (m == lo.all) v else lo.select(m, v, slot.*);
        }

        fn stmt(comptime n: u16, comptime base: u16, s: *State, m: Mask) callconv(cc) Mask {
            const node = comptime p.nodes[n];
            switch (node.tag) {
                .block => return block(n, base, s, m),
                // Each local has its own slot, which only the lanes that
                // declare it read: set in all of them.
                .decl => s.slots[base + node.a] = expr(node.b, base, s, m),
                .assign => assign(node, base, s, m),
                .if_ => {
                    const c = lo.truth(expr(node.a, base, s, m)) & m;
                    var out: Mask = none;
                    if (c != none) out |= block(node.b, base, s, c);
                    const e = m & ~c;
                    if (e != none) out |= if (node.c != 0) stmt(node.c, base, s, e) else e;
                    return out;
                },
                .loop => {
                    const ob = s.brk;
                    const oc = s.cont;
                    defer {
                        s.brk = ob;
                        s.cont = oc;
                    }
                    var live = m;
                    var exit: Mask = none;
                    while (true) {
                        const c = lo.truth(expr(node.a, base, s, live)) & live;
                        exit |= live & ~c;
                        live = c;
                        if (live == none) break;
                        s.brk = none;
                        s.cont = none;
                        live = block(node.c, base, s, live);
                        exit |= s.brk;
                        live |= s.cont;
                        if (node.b != 0 and live != none) assign(p.nodes[node.b], base, s, live);
                    }
                    return exit;
                },
                .range => {
                    const ob = s.brk;
                    const oc = s.cont;
                    defer {
                        s.brk = ob;
                        s.cont = oc;
                    }
                    var i: @Vector(lo.n, i32) = @bitCast(expr(node.b, base, s, m)[0]);
                    const hi: @Vector(lo.n, i32) = @bitCast(expr(node.c, base, s, m)[0]);
                    var live = m;
                    var exit: Mask = none;
                    while (true) {
                        const c = lo.maskOf(i < hi) & live;
                        exit |= live & ~c;
                        live = c;
                        if (live == none) break;
                        const iv: L = @bitCast(i);
                        set(&s.slots[base + node.a], live, .{ iv, iv, iv, iv });
                        s.brk = none;
                        s.cont = none;
                        live = block(node.d, base, s, live);
                        exit |= s.brk;
                        live |= s.cont;
                        i +%= @splat(1);
                    }
                    return exit;
                },
                .break_ => {
                    s.brk |= m;
                    return none;
                },
                .continue_ => {
                    s.cont |= m;
                    return none;
                },
                .ret => {
                    if (node.a != 0) set(&s.ret, m, expr(node.a, base, s, m));
                    return none;
                },
                .expr_stmt => _ = expr(node.a, base, s, m),
                else => unreachable,
            }
            return m;
        }

        fn assign(comptime node: ir.Node, comptime base: u16, s: *State, m: Mask) callconv(cc) void {
            const t = comptime p.nodes[node.a];
            const value = expr(node.b, base, s, m);
            const slot = comptime base + (if (t.tag == .local) t.a else p.nodes[t.a].a);
            if (t.tag == .local) {
                const ty = comptime p.nodes[node.a].ty;
                set(&s.slots[slot], m, if (node.op == .none) value else lo.binary(node.op, ty, comptime p.nodes[node.b].ty, s.slots[slot], value));
                return;
            }
            // Components of a vector.
            const whole = s.slots[slot];
            const cur = swizzle(t, whole);
            const v = if (node.op == .none) value else lo.binary(node.op, comptime t.ty, comptime p.nodes[node.b].ty, cur, value);
            var out = whole;
            inline for (0..t.d) |k| out[(t.c >> (2 * k)) & 3] = v[k];
            set(&s.slots[slot], m, out);
        }

        fn swizzle(comptime t: ir.Node, v: W) callconv(cc) W {
            const zero: L = @splat(0);
            var r: W = .{ zero, zero, zero, zero };
            inline for (0..t.d) |k| r[k] = v[(t.c >> (2 * k)) & 3];
            return r;
        }

        fn expr(comptime n: u16, comptime base: u16, s: *State, m: Mask) callconv(cc) W {
            const node = comptime p.nodes[n];
            switch (node.tag) {
                .lit => return lo.uniform(comptime literal(node)),
                .local => return s.slots[base + node.a],
                .uniform => return lo.uniform(uniform(comptime p.uniforms[node.a], s.in)),
                .unary => return lo.unary(node.op, node.ty, expr(node.a, base, s, m)),
                .binary => {
                    const ta = comptime p.nodes[node.a].ty;
                    if (node.op == .@"and" or node.op == .@"or") {
                        // The right side only for the lanes that need it.
                        const a = expr(node.a, base, s, m);
                        const t = lo.truth(a) & m;
                        const need = if (node.op == .@"and") t else m & ~t;
                        const b = if (need != none) expr(node.b, base, s, need) else a;
                        return if (node.op == .@"and")
                            lo.select(t, b, lo.boolean(none))
                        else
                            lo.select(t, lo.boolean(lo.all), b);
                    }
                    return lo.binary(node.op, ta, comptime p.nodes[node.b].ty, expr(node.a, base, s, m), expr(node.b, base, s, m));
                },
                .swizzle => return swizzle(node, expr(node.a, base, s, m)),
                .splat => return lo.splat(expr(node.a, base, s, m)),
                .convert => return lo.convert(comptime p.nodes[node.a].ty, node.ty, expr(node.a, base, s, m)),
                .construct => {
                    const args = comptime p.list[node.a..][0..node.b].*;
                    if (args.len == 1 and p.nodes[args[0]].ty == .f32) return lo.splat(expr(args[0], base, s, m));
                    const zero: L = @splat(0);
                    var r: W = .{ zero, zero, zero, zero };
                    comptime var at = 0;
                    inline for (args) |a| {
                        const v = expr(a, base, s, m);
                        inline for (0..comptime p.nodes[a].ty.width()) |k| r[at + k] = v[k];
                        at += comptime p.nodes[a].ty.width();
                    }
                    return r;
                },
                .user_call => return call(node, base, s, m),
                .builtin => return builtin(node, base, s, m),
                else => unreachable,
            }
        }

        fn call(comptime node: ir.Node, comptime base: u16, s: *State, m: Mask) callconv(cc) W {
            const f = comptime p.fns[node.c];
            const args = comptime p.list[node.a..][0..node.b].*;
            var tmp: [args.len]W = undefined;
            inline for (args, 0..) |a, k| tmp[k] = expr(a, base, s, m);
            inline for (0..args.len) |k| s.slots[f.slot0 + k] = tmp[k];
            _ = block(f.body, f.slot0, s, m);
            return s.ret;
        }

        fn builtin(comptime node: ir.Node, comptime base: u16, s: *State, m: Mask) callconv(cc) W {
            const b: ir.Builtin = comptime @fromBackingInt(@intCast(node.c));
            const in = s.in;
            const k = param(in, comptime p.scaleAt());
            switch (b) {
                .size => return lo.uniform(ops.fromF(.{ in.rect[2] / k, in.rect[3] / k, 0, 0 })),
                .pixel_scale => return lo.uniform(ops.scalar(k)),
                .pixel => {
                    const zero: L = @splat(0);
                    return .{ lo.u(in.x), lo.u(@splat(in.y)), zero, zero };
                },
                .backdrop => {
                    const at = expr(comptime p.list[node.a], base, s, m);
                    const kv: LF = @splat(k);
                    const x = @as(LF, @splat(in.rect[0])) + lo.f(at[0]) * kv;
                    const y = @as(LF, @splat(in.rect[1])) + lo.f(at[1]) * kv;
                    const c = in.backdrop.sampleLanes(lo.n, x, y);
                    return .{ lo.u(c[0]), lo.u(c[1]), lo.u(c[2]), lo.u(@splat(1)) };
                },
                else => {},
            }
            const args = comptime p.list[node.a..][0..node.b].*;
            var vals: [args.len]W = undefined;
            inline for (args, 0..) |a, i| vals[i] = expr(a, base, s, m);
            return lo.math(b, comptime p.nodes[args[0]].ty, &vals);
        }

        fn literal(comptime node: ir.Node) ops.V {
            const text = p.text(node.str);
            return switch (node.ty) {
                .bool => ops.boolean(text[0] == 't'),
                .f32 => ops.scalar(if (std.mem.indexOfAny(u8, text, ".eE") != null and !(text.len > 1 and (text[1] == 'x' or text[1] == 'X')))
                    std.fmt.parseFloat(f32, text) catch unreachable
                else
                    @floatFromInt(@import("lex.zig").intValue(text).?)),
                .i32, .u32 => @splat(@intCast(@import("lex.zig").intValue(text).?)),
                else => unreachable,
            };
        }

        fn uniform(comptime u: ir.Uniform, in: *const effect.Lanes) callconv(cc) ops.V {
            var r: ops.V = @splat(0);
            inline for (0..comptime u.ty.width()) |k| r[k] = @bitCast(param(in, u.offset + k));
            return switch (u.ty) {
                .i32, .u32 => @splat(@as(u32, @bitCast(param(in, u.offset)))),
                .bool => ops.boolean(param(in, u.offset) != 0),
                else => r,
            };
        }

        fn param(in: *const effect.Lanes, comptime at: usize) callconv(cc) f32 {
            if (at < 16) return in.params[at / 4][at % 4];
            return in.more[(at - 16) / 4][at % 4];
        }
    };
}
