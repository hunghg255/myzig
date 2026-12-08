//! Nodes added under the open box (`Context.open`, `leaf`), each made
//! where it lies in the tree: a node is large (its style above all), and
//! views add thousands a frame, so what is not given is not copied.
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const none = node_mod.none;
const cull = @import("layout_cull.zig");

/// A node of `style` showing `content`.
pub fn add(c: *Context, id: u64, noalias style: *const types.Style, content: node_mod.Content) u32 {
    const parent = c.stack.items[c.stack.items.len - 1];
    const index: u32 = @intCast(c.nodes.items.len);
    const n = grow(c);
    n.* = .{ .id = id, .style = undefined, .parent = parent };
    copy(types.Style, &n.style, style);
    // A box shows nothing: its content is not copied.
    switch (content) {
        .none => {},
        .text => |t| {
            n.content = content;
            if (t.style.wrap) wraps(c, n);
        },
        else => n.content = content,
    }
    return link(c, n, index, parent);
}

/// A leaf of text `str` of `width`, in `style` and `color`, with `spans`.
pub fn text(c: *Context, id: u64, width: types.Length, str: []const u8, noalias style: *const types.TextStyle, color: types.Color, spans: []const types.Span) u32 {
    const parent = c.stack.items[c.stack.items.len - 1];
    const index: u32 = @intCast(c.nodes.items.len);
    const n = grow(c);
    n.* = .{
        .id = id,
        .style = .{ .width = width },
        .content = .{ .text = .{ .str = str, .style = style.*, .color = color, .spans = spans } },
        .parent = parent,
    };
    if (style.wrap) wraps(c, n);
    // Of its style only its width is given: only the focus pins it.
    if (id == c.focus and id != 0) {
        n.pinned = true;
        cull.pinOpen(c);
    }
    return attach(c, index, parent);
}

/// `from` copied to `to` sixteen bytes at a time: a style is copied for
/// every box, and a call to copy it took several times as long.
inline fn copy(comptime T: type, noalias to: *T, noalias from: *const T) void {
    const V = @Vector(16, u8);
    const n = @sizeOf(T) / 16;
    const d: *align(@alignOf(T)) [n]V = @ptrCast(to);
    const s: *align(@alignOf(T)) const [n]V = @ptrCast(from);
    inline for (0..n) |i| d[i] = s[i];
    const tail = @sizeOf(T) % 16;
    if (tail != 0) {
        const db: *[@sizeOf(T)]u8 = @ptrCast(to);
        const sb: *const [@sizeOf(T)]u8 = @ptrCast(from);
        db[n * 16 ..].* = sb[n * 16 ..].*;
    }
}

/// Room for one more node: where there is, without a call.
inline fn grow(c: *Context) *Node {
    const l = &c.nodes;
    if (l.items.len < l.capacity) {
        l.items.len += 1;
        return &l.items[l.items.len - 1];
    }
    return l.addOne(c.gpa) catch @panic("OOM");
}

/// Node `n` holds wrapping text: so do the open boxes around it.
fn wraps(c: *Context, n: *Node) void {
    n.wraps = true;
    var i = c.stack.items.len;
    while (i > 0) {
        i -= 1;
        const p = &c.nodes.items[c.stack.items[i]];
        if (p.wraps) return;
        p.wraps = true;
    }
}

/// Links node `n`, at `index`, as the last child of `parent`.
fn link(c: *Context, n: *Node, index: u32, parent: u32) u32 {
    cull.pinNew(c, n);
    return attach(c, index, parent);
}

/// Links node `index` as the last child of `parent`.
inline fn attach(c: *Context, index: u32, parent: u32) u32 {
    const p = &c.nodes.items[parent];
    if (p.last_child == none) p.first_child = index else c.nodes.items[p.last_child].next = index;
    p.last_child = index;
    p.child_count += 1;
    return index;
}
