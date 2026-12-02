//! Dialogs on Windows: message boxes and the common file dialogs (the
//! Explorer's open dialog, `filedialog.zig`, first), modal
//! on the main thread.
const std = @import("std");
const w = @import("win32.zig");
const dialog_types = @import("../dialog_types.zig");

pub const OpenOptions = dialog_types.OpenOptions;
pub const SaveOptions = dialog_types.SaveOptions;
pub const MessageKind = dialog_types.MessageKind;
pub const MessageOptions = dialog_types.MessageOptions;
pub const MessageResult = dialog_types.MessageResult;
pub const freePaths = dialog_types.freePaths;

const BROWSEINFOW = extern struct {
    hwndOwner: ?*anyopaque = null,
    pidlRoot: ?*anyopaque = null,
    pszDisplayName: ?[*]u16 = null,
    lpszTitle: ?[*:0]const u16 = null,
    ulFlags: u32 = 0,
    lpfn: ?*anyopaque = null,
    lParam: isize = 0,
    iImage: i32 = 0,
};
extern "shell32" fn SHBrowseForFolderW(bi: *BROWSEINFOW) callconv(.winapi) ?*anyopaque;
extern "shell32" fn SHGetPathFromIDListW(pidl: ?*anyopaque, path: [*]u16) callconv(.winapi) i32;
extern "ole32" fn CoTaskMemFree(p: ?*anyopaque) callconv(.winapi) void;
extern "user32" fn GetActiveWindow() callconv(.winapi) ?*anyopaque;

/// A folder, with the shell's folder browser (folders only, an edit box,
/// a New Folder button).
fn openFolder(gpa: std.mem.Allocator, opts: OpenOptions) !?[][]u8 {
    var name: [260]u16 = @splat(0);
    var title: [256]u16 = undefined;
    var bi: BROWSEINFOW = .{
        .hwndOwner = GetActiveWindow(),
        .pszDisplayName = &name,
        .lpszTitle = if (opts.title.len > 0) w.wide(&title, opts.title) else null,
        // Only file system folders, an edit box, the new dialog style.
        .ulFlags = 0x0001 | 0x0010 | 0x0040,
    };
    const pidl = SHBrowseForFolderW(&bi) orelse return null;
    defer CoTaskMemFree(pidl);
    var path: [1024]u16 = @splat(0);
    if (SHGetPathFromIDListW(pidl, &path) == 0) return null;
    const out = try gpa.alloc([]u8, 1);
    errdefer gpa.free(out);
    out[0] = try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&path, 0));
    return out;
}

pub fn open(gpa: std.mem.Allocator, opts: OpenOptions) !?[][]u8 {
    // The Explorer's dialog; the older ones where COM can't make it.
    switch (try @import("filedialog.zig").open(gpa, opts)) {
        .chosen => |paths| return paths,
        .cancelled => return null,
        .unavailable => {},
    }
    if (opts.directories and !opts.files) return openFolder(gpa, opts);
    var file: [4096]u16 = @splat(0);
    var title: [256]u16 = undefined;
    var ofn: w.OPENFILENAMEW = .{ .lpstrFile = &file, .nMaxFile = file.len, .lpstrTitle = if (opts.title.len > 0) w.wide(&title, opts.title) else null, .Flags = 0x00080000 | 0x00001000 }; // explorer, file must exist
    if (w.GetOpenFileNameW(&ofn) == 0) return null;
    const out = try gpa.alloc([]u8, 1);
    errdefer gpa.free(out);
    out[0] = try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&file, 0));
    return out;
}

pub fn save(gpa: std.mem.Allocator, opts: SaveOptions) !?[]u8 {
    var file: [4096]u16 = @splat(0);
    _ = w.wide(&file, opts.name);
    var title: [256]u16 = undefined;
    var ofn: w.OPENFILENAMEW = .{ .lpstrFile = &file, .nMaxFile = file.len, .lpstrTitle = if (opts.title.len > 0) w.wide(&title, opts.title) else null, .Flags = 0x00080000 | 0x00000002 }; // explorer, ask to overwrite
    if (w.GetSaveFileNameW(&ofn) == 0) return null;
    return try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&file, 0));
}

/// A message box: OK, OK/Cancel or Yes/No/Cancel for one to three buttons
/// (the labels are the system's).
pub fn message(opts: MessageOptions) MessageResult {
    var text: [2048]u16 = undefined;
    var buf: [1024]u8 = undefined;
    const body = if (opts.detail.len > 0) std.fmt.bufPrint(&buf, "{s}\n\n{s}", .{ opts.title, opts.detail }) catch opts.title else opts.title;
    const icon: u32 = switch (opts.kind) {
        .info => 0x40,
        .warning => 0x30,
        .critical => 0x10,
    };
    const n = opts.buttons.len;
    // MB_OK, MB_OKCANCEL, MB_YESNOCANCEL: their buttons take the labels (`relabel`).
    const kind: u32 = if (n >= 3) 3 else if (n == 2) 1 else 0;
    const ids: []const i32 = if (n >= 3) &.{ 6, 7, 2 } else if (n == 2) &.{ 1, 2 } else &.{1};
    const def: u32 = @intCast(@min(opts.default, ids.len - 1));
    labels = .{ .ids = ids, .buttons = opts.buttons };
    hook = SetWindowsHookExW(5, relabel, null, GetCurrentThreadId()); // WH_CBT
    defer if (hook) |h| {
        _ = UnhookWindowsHookEx(h);
        hook = null;
    };
    var cap: [256]u16 = undefined;
    const caption = if (opts.caption.len > 0) w.wide(&cap, opts.caption) else std.unicode.utf8ToUtf16LeStringLiteral("myzig");
    const owner: ?w.HWND = if (opts.owner) |o| @as(*@import("window.zig").Window, @ptrCast(@alignCast(o))).hwnd else @ptrCast(GetActiveWindow());
    // MB_TASKMODAL without an owner: the app's windows wait for it.
    const modal: u32 = if (owner == null) 0x2000 else 0;
    const r = w.MessageBoxW(owner, w.wide(&text, body), caption, kind | icon | (def << 8) | modal);
    for (ids, 0..) |id, i| if (id == r) return .{ .button = i };
    return .{ .button = ids.len - 1 };
}

/// The labels the message box about to show takes (one at a time, the main thread's).
var labels: struct { ids: []const i32 = &.{}, buttons: []const []const u8 = &.{} } = .{};
var hook: ?*anyopaque = null;
extern "user32" fn SetWindowsHookExW(id: i32, proc: *const fn (i32, usize, isize) callconv(.winapi) isize, inst: ?*anyopaque, thread: u32) callconv(.winapi) ?*anyopaque;
extern "user32" fn UnhookWindowsHookEx(h: *anyopaque) callconv(.winapi) i32;
extern "user32" fn CallNextHookEx(h: ?*anyopaque, code: i32, wp: usize, lp: isize) callconv(.winapi) isize;
extern "user32" fn SetDlgItemTextW(dlg: *anyopaque, id: i32, text: [*:0]const u16) callconv(.winapi) i32;
extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;

/// As the box activates (HCBT_ACTIVATE), its buttons take the app's labels.
fn relabel(code: i32, wp: usize, lp: isize) callconv(.winapi) isize {
    if (code == 5) if (@as(?*anyopaque, @ptrFromInt(wp))) |dlg| {
        for (labels.ids, 0..) |id, i| if (i < labels.buttons.len) {
            var t: [128]u16 = undefined;
            _ = SetDlgItemTextW(dlg, id, w.wide(&t, labels.buttons[i]));
        };
        if (hook) |h| _ = UnhookWindowsHookEx(h);
        hook = null;
    };
    return CallNextHookEx(null, code, wp, lp);
}
