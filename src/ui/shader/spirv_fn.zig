//! A checked program's functions as SPIR-V (`spirv.zig` joins them to the
//! plain effect's module): what `emit.zig` writes as text, with the
//! control flow structured as Vulkan wants it. Every function takes the
//! pass's `EffectIn` first, by the pointer glslang's functions take it
//! (`effect_color`'s parameter, passed on); then its own parameters, by
//! value. Locals are variables, the parameters copied into theirs.
//!
//!     if:     SelectionMerge m; BranchConditional c, then, else (or m)
//!     while:  Branch h; h: LoopMerge m, k; Branch t
//!             t: BranchConditional c, body, m; body: ... Branch k
//!             k: the continue expression; Branch h
//!     for:    as while, the counter compared and stepped in t and k
//!
//! Statements after one that leaves (`return`, `break`, `continue`) are
//! not reached and not emitted; a merge block neither branch reaches is
//! `OpUnreachable`.
const std = @import("std");
const ir = @import("ir.zig");
const spirv = @import("spirv.zig");
const ex = @import("spirv_expr.zig");

const op = spirv.op;
const Module = spirv.Module;

pub const Loop = struct { merge: u32, cont: u32 };

/// The emitter's state, for a function at a time.
pub const Fn = struct {
    p: *const ir.Program,
    m: *Module,
    /// The functions' ids.
    fns: [ir.max_fns]u32 = @splat(0),
    /// Type ids: `ir.Type`'s, by its value (lit types as f32 and i32).
    types: [10]u32 = @splat(0),
    ptrs: [10]u32 = @splat(0),
    // The function being emitted.
    base: u16 = 0,
    vars: [ir.max_slots]u32 = @splat(0),
    /// `EffectIn`'s pointer, and a vec2 variable for `backdrop_at`.
    in: u32 = 0,
    tmp: u32 = 0,
    /// The current block's label, and whether it has ended.
    block_label: u32 = 0,
    done: bool = false,
    loops: [32]Loop = undefined,
    depth: usize = 0,

    pub fn ty(e: *const Fn, t: ir.Type) u32 {
        return e.types[@backingInt(t)];
    }

    pub fn ptr(e: *const Fn, t: ir.Type) u32 {
        return e.ptrs[@backingInt(t)];
    }

    pub fn label(e: *Fn, l: u32) void {
        e.m.inst(op.label, &.{l});
        e.block_label = l;
        e.done = false;
    }

    /// Ends the block with `code` (a branch, return or unreachable).
    pub fn leave(e: *Fn, code: u16, operands: []const u32) void {
        e.m.inst(code, operands);
        e.done = true;
    }

    fn block(e: *Fn, i: u16) spirv.Error!void {
        const n = e.p.nodes[i];
        for (e.p.args(&n)) |s| {
            if (e.done) break;
            try e.statement(s);
        }
    }

    fn statement(e: *Fn, i: u16) spirv.Error!void {
        const n = e.p.nodes[i];
        const m = e.m;
        switch (n.tag) {
            .block => try e.block(i),
            .decl => m.inst(op.store, &.{ e.vars[e.base + n.a], try ex.expr(e, n.b) }),
            .assign => try e.assign(n),
            .if_ => try e.ifElse(n),
            .loop => {
                const head = m.id();
                const test_ = m.id();
                const body = m.id();
                const cont = m.id();
                const merge = m.id();
                e.leave(op.branch, &.{head});
                e.label(head);
                m.inst(op.loop_merge, &.{ merge, cont, 0 });
                e.leave(op.branch, &.{test_});
                e.label(test_);
                const c = try ex.expr(e, n.a);
                e.leave(op.branch_conditional, &.{ c, body, merge });
                e.label(body);
                try e.loopBody(n.c, merge, cont);
                e.label(cont);
                if (n.b != 0) try e.assign(e.p.nodes[n.b]);
                e.leave(op.branch, &.{head});
                e.label(merge);
            },
            .range => {
                const v = e.vars[e.base + n.a];
                const i32_ = e.ty(.i32);
                m.inst(op.store, &.{ v, try ex.expr(e, n.b) });
                const end = try ex.expr(e, n.c);
                const head = m.id();
                const test_ = m.id();
                const body = m.id();
                const cont = m.id();
                const merge = m.id();
                e.leave(op.branch, &.{head});
                e.label(head);
                m.inst(op.loop_merge, &.{ merge, cont, 0 });
                e.leave(op.branch, &.{test_});
                e.label(test_);
                const at = m.result(op.load, i32_, &.{v});
                const c = m.result(op.s_less_than, e.ty(.bool), &.{ at, end });
                e.leave(op.branch_conditional, &.{ c, body, merge });
                e.label(body);
                try e.loopBody(n.d, merge, cont);
                e.label(cont);
                const now = m.result(op.load, i32_, &.{v});
                m.inst(op.store, &.{ v, m.result(op.i_add, i32_, &.{ now, ex.int(e, .i32, 1) }) });
                e.leave(op.branch, &.{head});
                e.label(merge);
            },
            .break_ => e.leave(op.branch, &.{e.loops[e.depth - 1].merge}),
            .continue_ => e.leave(op.branch, &.{e.loops[e.depth - 1].cont}),
            .ret => if (n.a == 0) e.leave(op.@"return", &.{}) else {
                const v = try ex.expr(e, n.a);
                e.leave(op.return_value, &.{v});
            },
            .expr_stmt => _ = try ex.expr(e, n.a),
            else => unreachable,
        }
    }

    fn loopBody(e: *Fn, body: u16, merge: u32, cont: u32) spirv.Error!void {
        if (e.depth == e.loops.len) return error.Spirv;
        e.loops[e.depth] = .{ .merge = merge, .cont = cont };
        e.depth += 1;
        try e.block(body);
        e.depth -= 1;
        if (!e.done) e.leave(op.branch, &.{cont});
    }

    fn ifElse(e: *Fn, n: ir.Node) spirv.Error!void {
        const m = e.m;
        const c = try ex.expr(e, n.a);
        const then = m.id();
        const merge = m.id();
        const other = if (n.c != 0) m.id() else merge;
        m.inst(op.selection_merge, &.{ merge, 0 });
        e.leave(op.branch_conditional, &.{ c, then, other });
        e.label(then);
        try e.block(n.b);
        var both = e.done and n.c != 0;
        if (!e.done) e.leave(op.branch, &.{merge});
        if (n.c != 0) {
            e.label(other);
            try e.statement(n.c);
            both = both and e.done;
            if (!e.done) e.leave(op.branch, &.{merge});
        }
        e.label(merge);
        if (both) e.leave(op.@"unreachable", &.{});
    }

    fn assign(e: *Fn, n: ir.Node) spirv.Error!void {
        const m = e.m;
        const t = e.p.nodes[n.a];
        const value_ty = e.p.nodes[n.b].ty;
        const value = try ex.expr(e, n.b);
        if (t.tag == .local) {
            const v = e.vars[e.base + t.a];
            const new = if (n.op == .none) value else ex.arith(e, n.op, t.ty, m.result(op.load, e.ty(t.ty), &.{v}), value_ty, value);
            m.inst(op.store, &.{ v, new });
            return;
        }
        // Components of a vector: the whole read, the part replaced.
        const base = e.p.nodes[t.a];
        const v = e.vars[e.base + base.a];
        const whole_ty = base.ty;
        const whole = m.result(op.load, e.ty(whole_ty), &.{v});
        const part = if (n.op == .none) value else ex.arith(e, n.op, t.ty, ex.swizzle(e, t, whole), value_ty, value);
        var new: u32 = undefined;
        if (t.d == 1) {
            new = m.result(op.composite_insert, e.ty(whole_ty), &.{ part, whole, t.c & 3 });
        } else {
            var lanes: [6]u32 = undefined;
            lanes[0] = e.ty(whole_ty);
            lanes[1] = m.id();
            lanes[2] = whole;
            lanes[3] = part;
            const w = whole_ty.width();
            var sel: [4]u32 = .{ 0, 1, 2, 3 };
            for (0..t.d) |k| sel[(t.c >> @intCast(2 * k)) & 3] = @intCast(w + k);
            m.code.one(@as(u32, @intCast(5 + w)) << 16 | op.vector_shuffle);
            m.code.put(lanes[0..4]);
            m.code.put(sel[0..w]);
            new = lanes[1];
        }
        m.inst(op.store, &.{ v, new });
    }

    fn function(e: *Fn, fi: usize) spirv.Error!void {
        const f = e.p.fns[fi];
        const m = e.m;
        var sig: [ir.max_params + 2]u32 = undefined;
        sig[0] = e.ty(f.ret);
        sig[1] = m.effect_ptr;
        for (0..f.n_params) |k| sig[2 + k] = e.ty(f.params[k]);
        const fty = m.global(op.type_function, sig[0 .. 2 + f.n_params]);
        m.inst(op.function, &.{ sig[0], e.fns[fi], 0, fty });
        e.in = m.result(op.function_parameter, m.effect_ptr, &.{});
        var params: [ir.max_params]u32 = undefined;
        for (0..f.n_params) |k| params[k] = m.result(op.function_parameter, sig[2 + k], &.{});
        e.label(m.id());
        e.base = f.slot0;
        for (f.slot0..f.slot0 + f.n_slots) |s| {
            e.vars[s] = m.result(op.variable, e.ptr(e.p.slots[s]), &.{spirv.storage_function});
        }
        e.tmp = m.result(op.variable, e.ptr(.vec2), &.{spirv.storage_function});
        for (0..f.n_params) |k| m.inst(op.store, &.{ e.vars[f.slot0 + k], params[k] });
        e.depth = 0;
        try e.block(f.body);
        if (!e.done) {
            if (f.ret == .void) e.leave(op.@"return", &.{}) else e.leave(op.return_value, &.{m.global(spirv.op.constant_null, &.{sig[0]})});
        }
        m.inst(op.function_end, &.{});
    }

    /// The new `effect_color`: `emit.zig`'s entry, the fragment drawn
    /// over the backdrop.
    fn entry(e: *Fn) void {
        const m = e.m;
        const f = e.p.fns[e.p.entry];
        const v2 = e.ty(.vec2);
        const v3 = e.ty(.vec3);
        const v4 = e.ty(.vec4);
        const f32_ = e.ty(.f32);
        m.inst(op.function, &.{ if (e.p.over) v4 else v3, m.color, 0, m.color_type });
        m.inst(op.function_parameter, &.{ m.effect_ptr, m.color_param });
        e.in = m.color_param;
        e.label(m.id());
        e.tmp = m.result(op.variable, e.ptr(.vec2), &.{spirv.storage_function});
        const p = ex.field(e, 0, .vec2);
        var c: u32 = undefined;
        if (f.n_params == 1) {
            const r = ex.field(e, 1, .vec4);
            const corner = m.result(op.vector_shuffle, v2, &.{ r, r, 0, 1 });
            const d = m.result(op.f_sub, v2, &.{ p, corner });
            const pos = m.result(op.f_div, v2, &.{ d, ex.splat(e, .vec2, ex.scale(e)) });
            c = m.result(op.function_call, v4, &.{ e.fns[e.p.entry], e.in, pos });
        } else c = m.result(op.function_call, v4, &.{ e.fns[e.p.entry], e.in });
        if (e.p.over) {
            // `effect_rgba`: the fragment as it is.
            e.leave(op.return_value, &.{c});
            return m.inst(op.function_end, &.{});
        }
        const rgb = m.result(op.vector_shuffle, v3, &.{ c, c, 0, 1, 2 });
        const a = m.result(op.composite_extract, f32_, &.{ c, 3 });
        const b = ex.backdropAt(e, p);
        const keep = m.result(op.f_sub, f32_, &.{ ex.float(e, 1), a });
        const under = m.result(op.vector_times_scalar, v3, &.{ b, keep });
        e.leave(op.return_value, &.{m.result(op.f_add, v3, &.{ rgb, under })});
        m.inst(op.function_end, &.{});
    }
};

/// Emits `effect_color` and the functions `fragment` reaches into `m`.
pub fn emit(p: *const ir.Program, m: *Module) spirv.Error!void {
    var e: Fn = .{ .p = p, .m = m };
    const f32_ = m.global(op.type_float, &.{32});
    const i32_ = m.global(op.type_int, &.{ 32, 1 });
    const u32_ = m.global(op.type_int, &.{ 32, 0 });
    const scalars = [_]struct { ir.Type, u32 }{
        .{ .void, m.global(op.type_void, &.{}) },
        .{ .bool, m.global(op.type_bool, &.{}) },
        .{ .i32, i32_ },
        .{ .u32, u32_ },
        .{ .f32, f32_ },
        .{ .vec2, m.global(op.type_vector, &.{ f32_, 2 }) },
        .{ .vec3, m.global(op.type_vector, &.{ f32_, 3 }) },
        .{ .vec4, m.global(op.type_vector, &.{ f32_, 4 }) },
        .{ .lit_int, i32_ },
        .{ .lit_float, f32_ },
    };
    for (scalars) |s| {
        e.types[@backingInt(s[0])] = s[1];
        if (s[0] != .void) e.ptrs[@backingInt(s[0])] = m.pointer(s[1]);
    }
    for (p.fns[0..p.n_fns], 0..) |f, k| {
        if (f.reached) e.fns[k] = m.id();
    }
    e.entry();
    var k: u8 = 0;
    while (k < p.n_fns) : (k += 1) {
        for (p.fns[0..p.n_fns], 0..) |f, fi| {
            if (f.reached and f.order == k) try e.function(fi);
        }
    }
    if (m.err.len > 0) return error.Spirv;
}
