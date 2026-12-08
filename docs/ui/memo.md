# Kept parts

`ui.memo` keeps a part of an immediate view while what it shows stays
the same. The part's code does not run, and its boxes are kept. Use it
for rows or cards of a view that change one at a time.

```zig
for (s.items, 0..) |*it, i| {
    c.keyed(it.id);
    ui.memo(c, .{ .width = .fill }, .{ it.done, it.title, i == s.hovered }, Row{ .s = s, .i = i }, Row.view);
}

const Row = struct {
    s: *State,
    i: usize,

    fn view(r: Row, c: *ui.Context) void {
        const it = &r.s.items[r.i];
        ui.row(c, .{ .height = .{ .px = 28 }, .gap = 8 });
        defer ui.end(c);
        ui.text(c, it.title, .{ .size = 13 });
        if (ui.button(c, if (it.done) "Undo" else "Done", .{}).clicked) it.done = !it.done;
    }
};
```

The view is the same code as before. Only the call that holds it
changes.

| Argument | |
|---|---|
| `style` | the style of the box that holds the part, read every frame |
| `deps` | what the part shows: a value, a struct or a tuple |
| `ctx` | what `view` gets; it may hold pointers |
| `view` | `fn (@TypeOf(ctx), *ui.Context) void` |

## When the part runs

Its code runs again, and the part is built anew, when:

- `deps` differ from the last frame's;
- the pointer is over, presses or leaves one of its widgets;
- one of its widgets has the focus;
- it asked for a frame, such as an animation;
- assistive technology is on;
- it was not shown for more than 8 frames.

`deps` are compared by value:

| Type | Compared by |
|---|---|
| numbers, bools, enums | value; floats by their bits |
| structs, tuples, arrays, optionals, tagged unions | what they hold |
| slices and pointers | address and length, as signals compare them |

A text whose bytes change in place keeps its address. Put a version
number in `deps` for it.

## Behavior

- A part is kept from its third frame alike. The first frame runs it as
  any view; the second builds it to keep.
- A part built and dropped before it was kept waits a frame longer next
  time. Rows that come and go every frame then run as plain code.
- A built part hidden for up to 8 frames keeps its boxes. Rows a search
  or a filter hides and shows again come back kept.
- Its widgets answer the pointer, clicks, keys and Tab as in any view.
- Kept, its boxes keep their places while its box and size stay the same.
- What the part shows is what the same view built each frame shows. Tests
  compare them instance for instance.
- A part that opens an overlay, such as a menu or a popover, is never
  kept. Its code runs every frame.
- A part not shown for 120 frames is forgotten.
- Its key is its box's id. In a loop, give each part `c.keyed(id)`, so a
  part follows its item when items move. Without a key, a part is found
  by its place, and shows another item's boxes when items move.

## Limits

- What the part shows must come from `deps` and `ctx`. It must not read
  the time, a scroll offset or other state outside `deps`.
- Grids in the part are kept. A grid inside a [retained list](retained.md#keyed-lists)
  row is not.
- A write to its boxes from outside the part (`c.node`) may not be
  painted.

## Cost

hillclimb's 3,000 rows (`memo_*` against `rows_*`), medians per frame in
milliseconds on Linux, an Intel Xeon at 2.10 GHz:

| scene | built every frame | `ui.memo` | |
|---|---:|---:|---:|
| one row's look | 2.13 | 0.88 | 2.4× faster |
| the rows move a page | 2.72 | 1.04 | 2.6× faster |
| sorted, every row moves | 2.33 | 1.58 | 1.5× faster |
| filtered, 2,000 rows go or come | 2.28 | 1.31 | 1.7× faster |
| searched, letter by letter | 2.08 | 0.98 | 2.1× faster |

- A part that stays costs little. A part that changes costs a run and a
  lookup.
- Rows a filter or a search hides come back kept, within 8 frames.
- Where most rows change every frame, build them plainly or use
  [an island](retained.md).
- The pixels are the same frame for frame (`--hash`).

## Memo, island or neither

| | Immediate view | `ui.memo` | [Retained island](retained.md) |
|---|---|---|---|
| The code | a view | the same view | a view run once, and bindings |
| A change reaches the screen by | the view running | `deps` changing | a signal and its binding |
| Widgets | all | all | boxes, text and form widgets |
| Best for | most views | rows or cards changing one at a time | thousands of rows that stay |
