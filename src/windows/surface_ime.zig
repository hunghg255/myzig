//! Input methods in native UI on Windows (IMM32, which TSF input methods
//! also speak): while a text field has the focus, the composition string
//! shows in it as its marked text (`GCS_COMPSTR`, with the IME's cursor),
//! the result string replaces it (`GCS_RESULTSTR`), and the composition
//! and candidate windows are placed at the caret. Handling
//! `WM_IME_COMPOSITION` here, not passing it to `DefWindowProc`, keeps the
//! result from also arriving as `WM_CHAR`. imm32.dll is loaded when a
//! composition first starts. Without a focused field, messages go to the
//! default (the system's own composition window). Linked only by apps with
//! text fields, through `ui/ime.zig`'s hooks. A composition whose
//! field loses the focus (a click elsewhere) is cancelled in the IME, so
//! that it does not go on in the next field.
const std = @import("std");
const w = @import("win32.zig");
const ctx_mod = @import("../ui/context.zig");
const Surface = @import("surface.zig").Surface;

pub const hooks: @import("../ui/ime.zig").Hooks = .{ .after_frame = afterFrame, .message = message };

fn message(p: *anyopaque, h: *anyopaque, msg: u32, wp: usize, lp: isize) ?isize {
    return handle(@ptrCast(@alignCast(p)), @ptrCast(h), msg, wp, lp);
}

const WM_IME_STARTCOMPOSITION = 0x010D;
const WM_IME_ENDCOMPOSITION = 0x010E;
const WM_IME_COMPOSITION = 0x010F;
const WM_IME_SETCONTEXT = 0x0281;
const GCS_COMPSTR = 0x0008;
const GCS_CURSORPOS = 0x0080;
const GCS_RESULTSTR = 0x0800;
const ISC_SHOWUICOMPOSITIONWINDOW: usize = 0x80000000;
const CFS_POINT = 0x0002;
const CFS_EXCLUDE = 0x0080;
const NI_COMPOSITIONSTR = 0x0015;
const CPS_CANCEL = 0x0004;

const COMPOSITIONFORM = extern struct { style: u32, pos: w.POINT, area: w.RECT };
const CANDIDATEFORM = extern struct { index: u32, style: u32, pos: w.POINT, area: w.RECT };

const Imm = struct {
    ImmGetContext: *const fn (h: w.HWND) callconv(.winapi) ?*anyopaque,
    ImmReleaseContext: *const fn (h: w.HWND, imc: *anyopaque) callconv(.winapi) w.BOOL,
    ImmGetCompositionStringW: *const fn (imc: *anyopaque, index: u32, buf: ?*anyopaque, len: u32) callconv(.winapi) i32,
    ImmSetCompositionWindow: *const fn (imc: *anyopaque, form: *const COMPOSITIONFORM) callconv(.winapi) w.BOOL,
    ImmSetCandidateWindow: *const fn (imc: *anyopaque, form: *const CANDIDATEFORM) callconv(.winapi) w.BOOL,
    ImmNotifyIME: *const fn (imc: *anyopaque, action: u32, index: u32, value: u32) callconv(.winapi) w.BOOL,
};

/// The field being composed in, and its surface: one at a time, as the
/// keyboard's focus is.
var composing: ?struct { s: *Surface, field: u64 } = null;

extern "kernel32" fn LoadLibraryW(name: [*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(module: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*const anyopaque;

var imm: ?Imm = null;
var imm_tried = false;

fn load() ?*const Imm {
    if (imm_tried) return if (imm) |*i| i else null;
    imm_tried = true;
    const lib = LoadLibraryW(std.unicode.utf8ToUtf16LeStringLiteral("imm32.dll")) orelse return null;
    var out: Imm = undefined;
    inline for (@typeInfo(Imm).@"struct".field_names) |name| {
        @field(out, name) = @ptrCast(@alignCast(GetProcAddress(lib, name) orelse return null));
    }
    imm = out;
    return &imm.?;
}

/// The window procedure's part for input methods; null for the default.
fn handle(s: *Surface, h: w.HWND, msg: u32, wp: w.WPARAM, lp: w.LPARAM) ?w.LRESULT {
    switch (msg) {
        // myzig draws the composition: not the system's window for it.
        WM_IME_SETCONTEXT => return w.DefWindowProcW(h, msg, wp, @bitCast(@as(usize, @bitCast(lp)) & ~ISC_SHOWUICOMPOSITIONWINDOW)),
        WM_IME_STARTCOMPOSITION => {
            if (s.ctx.focused_text == null) return null;
            place(s, h);
            return 0;
        },
        WM_IME_COMPOSITION => {
            if (s.ctx.focused_text == null) return null;
            const i = load() orelse return null;
            const imc = i.ImmGetContext(h) orelse return null;
            defer _ = i.ImmReleaseContext(h, imc);
            const flags: usize = @bitCast(lp);
            if (flags & GCS_RESULTSTR != 0) if (string(s, i, imc, GCS_RESULTSTR)) |t| {
                defer s.gpa.free(t);
                run(s, .{ .insert = t });
            };
            if (flags & GCS_COMPSTR != 0) {
                const t = string(s, i, imc, GCS_COMPSTR) orelse return 0;
                defer s.gpa.free(t);
                const cursor = i.ImmGetCompositionStringW(imc, GCS_CURSORPOS, null, 0);
                run(s, .{ .set_marked = .{ .text = t, .sel_start = byteOf(t, cursor), .sel_len = 0 } });
                composing = if (t.len > 0) if (s.ctx.focused_text) |f| .{ .s = s, .field = f.id } else null else null;
            } else {
                composing = null;
                if (flags & GCS_RESULTSTR == 0) cancel(s);
            }
            place(s, h);
            return 0;
        },
        WM_IME_ENDCOMPOSITION => {
            composing = null;
            if (s.ctx.focused_text == null) return null;
            cancel(s);
            return 0;
        },
        else => return null,
    }
}

/// After a frame: a composition whose field lost the focus is cancelled.
fn afterFrame(p: *anyopaque) void {
    const s: *Surface = @ptrCast(@alignCast(p));
    const c = composing orelse return;
    if (c.s != s) return;
    if (s.ctx.focused_text) |f| if (f.id == c.field) return;
    composing = null;
    const h = s.window.hwnd orelse return;
    const i = load() orelse return;
    const imc = i.ImmGetContext(h) orelse return;
    defer _ = i.ImmReleaseContext(h, imc);
    _ = i.ImmNotifyIME(imc, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
}

/// A composition ended without a result: its text goes.
fn cancel(s: *Surface) void {
    const f = s.ctx.focused_text orelse return;
    if (f.marked != null) run(s, .{ .set_marked = .{ .text = "", .sel_start = 0, .sel_len = 0 } });
}

fn run(s: *Surface, op: ctx_mod.TextOp) void {
    var ops = [1]ctx_mod.TextOp{op};
    s.ctx.input.ops = &ops;
    s.frame();
    s.ctx.input.ops = &.{};
}

/// One of the composition's strings, in UTF-8 (the caller's).
fn string(s: *Surface, i: *const Imm, imc: *anyopaque, which: u32) ?[]u8 {
    const bytes = i.ImmGetCompositionStringW(imc, which, null, 0);
    if (bytes < 0) return null;
    const units = s.gpa.alloc(u16, @intCast(@divTrunc(bytes, 2))) catch return null;
    defer s.gpa.free(units);
    if (units.len > 0) _ = i.ImmGetCompositionStringW(imc, which, units.ptr, @intCast(units.len * 2));
    return std.unicode.utf16LeToUtf8Alloc(s.gpa, units) catch null;
}

/// The byte of `t` (UTF-8) at UTF-16 unit `units`.
fn byteOf(t: []const u8, units: i32) usize {
    var i: usize = 0;
    var n: i32 = 0;
    while (i < t.len and n < units) {
        const len = @import("../ui/utf8.zig").seqLen(t[i]);
        n += if (len == 4) 2 else 1;
        i += len;
    }
    return @min(i, t.len);
}

/// The composition window at the caret, the candidates beside it.
fn place(s: *Surface, h: w.HWND) void {
    const f = s.ctx.focused_text orelse return;
    const i = load() orelse return;
    const imc = i.ImmGetContext(h) orelse return;
    defer _ = i.ImmReleaseContext(h, imc);
    const r = f.caret_rect;
    const rect: w.RECT = .{ .left = px(r.x, s.scale), .top = px(r.y, s.scale), .right = px(r.x + @max(1, r.w), s.scale), .bottom = px(r.y + r.h, s.scale) };
    const at: w.POINT = .{ .x = rect.left, .y = rect.top };
    _ = i.ImmSetCompositionWindow(imc, &.{ .style = CFS_POINT, .pos = at, .area = rect });
    _ = i.ImmSetCandidateWindow(imc, &.{ .index = 0, .style = CFS_EXCLUDE, .pos = at, .area = rect });
}

fn px(v: f32, scale: f32) i32 {
    const x = v * scale;
    if (!std.math.isFinite(x)) return 0;
    return @intFromFloat(@round(std.math.clamp(x, -1e6, 1e6)));
}

test byteOf {
    try std.testing.expectEqual(@as(usize, 6), byteOf("にほん", 2));
    try std.testing.expectEqual(@as(usize, 5), byteOf("a😀b", 3));
    try std.testing.expectEqual(@as(usize, 0), byteOf("x", -1));
}
