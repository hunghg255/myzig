//! What native UI keeps between frames to draw the next one faster, let
//! go when the system is short of memory (`App.onMemoryPressure`, and
//! `Tester.trimCaches` to test it): shaped lines and their wraps, fonts
//! and the fast path's tables, the glyph atlas (back to its first size),
//! decoded pictures and their atlas, the lines layout holds per box, and
//! the glyphs paint replays. Everything is made again as frames need it:
//! the next frame looks the same and costs what a first one does.
//!
//! What the app keeps itself (a Markdown document's parsed blocks, its own
//! caches) is the app's to drop, in its handler.
const std = @import("std");
const Context = @import("context.zig").Context;
const text = @import("text.zig");

/// Lets go of `c`'s caches and those of its text system; the next frame
/// runs the view.
pub fn trimCaches(c: *Context) void {
    const ts = c.text;
    ts.dropFonts();
    if (text.portable) ts.atlas.shrink();
    dropPictures(&ts.images);
    c.layout_cache.deinit(c.gpa);
    c.layout_cache.held = .{};
    @import("paint_glyphs.zig").deinit(c.glyphs, c.gpa);
    c.glyphs = null;
    c.wantView();
}

/// Every decoded picture and the atlas they are packed in; those decoding
/// carry on. Pictures decode again from their bytes when next drawn.
fn dropPictures(im: anytype) void {
    for (im.decoded.values()) |d| if (d) |x| im.gpa.free(x.bgra);
    im.decoded.clearAndFree(im.gpa);
    im.kept_bytes = 0;
    im.entries.clearAndFree(im.gpa);
    if (im.pixels.len > 0) im.gpa.free(im.pixels);
    im.pixels = &.{};
    im.side = 0;
    im.shelf_x = 0;
    im.shelf_y = 0;
    im.shelf_h = 0;
    im.dirty = null;
    im.generation +%= 1;
}
