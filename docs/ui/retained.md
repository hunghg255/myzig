# Retained islands

A retained island is a box whose children a view makes once and keeps.
Signals change them through bindings; the view never runs again. Use one
for a large part of a window that changes little, such as a table of
thousands of rows.

```zig
const Table = struct {
    isl: ui.Island,
    hovered: [3000]ui.reactive.Signal(bool) = @splat(.init(false)),

    fn view(s: *Table, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .clip = true });
        defer ui.end(c);
        ui.retained(c, &s.isl, .{ .width = .fill }, s, rows);
    }

    fn rows(s: *Table, c: *ui.Context, isl: *ui.Island) void {
        for (0..3000) |i| {
            const row = c.open(.{ .direction = .row, .height = .{ .px = 28 } }, null);
            isl.bind(row, .paint, &s.hovered[i], struct {
                fn f(h: *ui.reactive.Signal(bool), n: *ui.Node) void {
                    n.style.background = if (h.get()) ui.Color.hex(0xe8f0fe) else ui.Color.white;
                }
            }.f);
            ui.textf(c, .{ .size = 12 }, "Row {d}", .{i});
            c.end();
        }
    }
};
```

Make the island with `ui.Island.init(gpa)` and free it with `deinit`.

Use an island only where an immediate view is too slow. See
[Immediate or retained](performance.md#immediate-or-retained).

| Function | |
|---|---|
| `ui.retained(c, &isl, style, state, view)` | a box of `style` holding the island |
| `isl.bind(index, change, ctx, f)` | runs `f` on box `index` now and when a signal it read changes |
| `isl.bindText(index, ctx, f)` | binds a text box's text to what `f` returns |
| `isl.offsetTo(rel, offset)` | moves box `rel` (`index - isl.base`) and what it holds to `offset`, without arranging the island |

`change` is `.paint` for how a box looks, `.layout` for its size or place.

## A complete app

![A table of 2,000 invoices kept in an island, sorted by amount, unpaid only.](../images/ui/retained-invoices.png)

2,000 invoices in an island, with an immediate toolbar above it:

- the search field, the switch and the checkbox are `ui.*` widgets. They set signals.
- `items` reads those signals. When one changes, the rows follow.
- Each row is made once. Its "Paid" button sets the row's own signal, and a binding paints the row.

The source is [examples/retained/main.zig](../../examples/retained/main.zig). Build it with `zig build` and run `zig-out/bin/retained`.

```zig
const std = @import("std");
const myzig = @import("myzig");
const ui = myzig.ui;
const Signal = ui.reactive.Signal;

const count = 2000;
const names = [_][]const u8{ "Ada", "Grace", "Linus", "Margaret", "Alan", "Barbara", "Ken", "Edsger" };

const Invoices = struct {
    isl: ?ui.Island = null,
    search: ui.TextBuffer = .{},
    only_open: bool = false,
    by_amount: bool = false,
    // What the island reads. When one changes, its rows follow.
    query: Signal(u64) = .init(0),
    open_only: Signal(bool) = .init(false),
    sorted: Signal(bool) = .init(false),
    paid: [count]Signal(bool) = @splat(.init(false)),
    shown: [count]u32 = undefined,
    shown_len: usize = count,

    fn name(i: u32) []const u8 {
        return names[i % names.len];
    }

    fn amount(i: u32) u32 {
        return (i * 7919) % 10_000;
    }

    pub fn view(s: *Invoices, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
        defer ui.end(c);
        // The toolbar runs every frame, as any view does.
        ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center });
        if (ui.textField(c, &s.search, .{ .placeholder = "Name starts with", .label = "Search", .width = .{ .px = 180 } }).changed)
            s.query.set(s.search.gen);
        if (ui.toggle(c, "Unpaid only", &s.only_open)) s.open_only.set(s.only_open);
        if (ui.checkbox(c, "Largest first", &s.by_amount)) s.sorted.set(s.by_amount);
        ui.spacer(c);
        ui.textf(c, .{ .color = c.theme.muted }, "{d} invoices", .{s.shown_len});
        ui.end(c);
        // The rows are made once, in the island.
        ui.scroll(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);
        if (s.isl == null) s.isl = .init(c.gpa);
        ui.retained(c, &s.isl.?, .{ .width = .fill, .direction = .column }, s, island);
    }

    fn island(s: *Invoices, c: *ui.Context, isl: *ui.Island) void {
        _ = isl.each(c, u32, .{ .width = .fill, .direction = .column }, s, items, key, row);
    }

    /// The invoices shown. It reads signals, so the list follows them.
    fn items(s: *Invoices) []const u32 {
        _ = s.query.get();
        const only = s.open_only.get();
        const q = s.search.text();
        var n: usize = 0;
        for (0..count) |k| {
            const i: u32 = @intCast(k);
            if (only and s.paid[i].get()) continue;
            if (q.len > 0 and !std.ascii.startsWithIgnoreCase(name(i), q)) continue;
            s.shown[n] = i;
            n += 1;
        }
        const list = s.shown[0..n];
        if (s.sorted.get()) std.mem.sort(u32, list, {}, struct {
            fn more(_: void, a: u32, b: u32) bool {
                return amount(a) > amount(b) or (amount(a) == amount(b) and a < b);
            }
        }.more);
        s.shown_len = n;
        return list;
    }

    fn key(_: *Invoices, i: u32) u64 {
        return i;
    }

    /// One row, made once for its invoice.
    fn row(s: *Invoices, c: *ui.Context, isl: *ui.Island, i: u32) void {
        const box = c.open(.{ .direction = .row, .width = .fill, .height = .{ .px = 32 }, .gap = 12, .align_items = .center, .padding = .xy(8, 0) }, null);
        defer c.end();
        // Paid, the row is green: only this box is written again.
        isl.bind(box, .paint, &s.paid[i], struct {
            fn f(p: *Signal(bool), n: *ui.Node) void {
                n.style.background = if (p.get()) ui.Color.hex(0xe6f4ea) else null;
            }
        }.f);
        _ = c.open(.{ .width = .{ .px = 48 } }, null);
        ui.textf(c, .{ .size = 13, .color = c.theme.muted }, "#{d:0>4}", .{i});
        c.end();
        ui.text(c, name(i), .{ .size = 13 });
        ui.spacer(c);
        ui.textf(c, .{ .size = 13 }, "${d}.{d:0>2}", .{ amount(i) / 100, amount(i) % 100 });
        _ = ui.island.button(c, isl, "Paid", .{ .size = 12 }, &s.paid[i], struct {
            fn f(p: *Signal(bool)) void {
                p.set(!p.peek());
            }
        }.f);
    }
};

pub fn main(init: std.process.Init) !void {
    const app = try myzig.App.create(init, .{ .name = "Invoices" });
    defer app.destroy();
    var state: Invoices = .{};
    defer if (state.isl) |*isl| isl.deinit();
    _ = try app.newWindow(.{
        .title = "Invoices",
        .width = 600,
        .height = 480,
        .content = .{ .view = .init(&state, Invoices.view) },
    });
    try app.run();
}
```

## Buttons and events

```zig
_ = ui.island.button(c, isl, "Save", .{ .variant = .primary }, s, struct {
    fn f(x: *Table) void {
        x.saved.set(x.saved.peek() + 1);
    }
}.f);
```

| Function | |
|---|---|
| `ui.island.button(c, isl, title, opts, ctx, on_click)` | `ui.button` in an island; returns its box |
| `isl.on(index, opts, ctx, f)` | `f` gets the box's `Interaction` when it may have changed |

- An island's button looks as `ui.button` looks, frame for frame: hover, press, focus ring.
- Enter and Space click a focused button. A disabled one takes no click.
- Tab reaches an island's buttons in their place in the tree.
- A frame answers only the boxes under the pointer, pressed or focused, those that were last frame, and those whose signals changed.
- It answers them in their order in the tree, as an immediate view runs its widgets.
- With assistive technology on, every box is answered and described.

## Text fields

```zig
_ = ui.island.textField(c, isl, &s.query, .{ .placeholder = "Search" }, s, struct {
    fn f(x: *Table, r: ui.island.FieldResult) void {
        // The list reads `query.text()` and this signal.
        if (r.changed) x.typed.set(x.query.gen);
    }
}.f);
```

| Function | |
|---|---|
| `ui.island.textField(c, isl, buffer, opts, ctx, on_edit)` | `ui.textField` in an island; returns its box |

- It looks and edits as `ui.textField` does, frame for frame: typing, selection, input methods, the suggestion, passwords, scrolling to the caret.
- `on_edit` runs when the text changed, Return was pressed or the suggestion was taken.
- It shows what `buffer`'s functions do (`set`, `select`, `clear`, `replace`) in the next frame. Bytes written to the buffer directly are not seen.
- A frame answers it while it is under the pointer or focused, or when its buffer changed.

## Form controls

```zig
_ = ui.island.checkbox(c, isl, "Agree", &s.agree);
_ = ui.island.toggle(c, isl, "Dark", &s.dark);
_ = ui.island.radio(c, isl, Size, &s.size, .small, "Small");
_ = ui.island.slider(c, isl, &s.volume, .{ .label = "Volume" });
```

| Function | Signal |
|---|---|
| `ui.island.checkbox(c, isl, title, value)` | `bool` |
| `ui.island.toggle(c, isl, title, value)` | `bool` |
| `ui.island.radio(c, isl, T, selected, value, title)` | `T` |
| `ui.island.slider(c, isl, value, opts)` | `f32` |

- Each looks and answers as its immediate twin does, frame for frame: hover, clicks, Tab, Enter and Space, the arrows, a drag.
- A click or a drag sets the signal. Setting it from elsewhere changes the control in the next frame, easing as the twin does.
- Each returns its box.

## Selects

```zig
_ = ui.island.select(c, isl, &s.plan, &plans, &s.plan_state, .{ .label = "Plan" });
```

| Function | |
|---|---|
| `ui.island.select(c, isl, selected, options, state, opts)` | `ui.select` in an island over a `usize` signal; returns its box |

- Its box is made once. Its popup is an overlay, built each frame it shows by `ui.select`'s own code, while the select is answered.
- It opens, chooses and closes as `ui.select` does: a click, the arrows, Enter, Escape, a press outside.
- `options` and `state` live as long as the island.

## Menus and popovers

```zig
_ = ui.island.menuButton(c, isl, "File", &s.file, .{}, s, struct {
    fn f(x: *State, m: *ui.MenuPanel) void {
        if (m.item("New", .{})) x.made.set(x.made.peek() + 1);
    }
}.f);
const more = ui.island.button(c, isl, "More", .{}, s, struct {
    fn f(x: *State) void {
        x.more.toggle();
    }
}.f);
ui.island.popover(isl, more, &s.more, .{}, s, struct {
    fn f(x: *State, cx: *ui.Context) void {
        if (ui.button(cx, "Rename", .{}).clicked) x.more.close();
    }
}.f);
```

| Function | |
|---|---|
| `ui.island.menuButton(c, isl, title, menu, opts, ctx, items)` | `ui.menuButton` in an island; `items` builds the open menu |
| `ui.island.popover(isl, anchor, state, opts, ctx, content)` | a popover beside box `anchor` while `state` is open |

- The button is made once. The menu or the popover is built each frame it shows by the immediate code, and its items or content are an immediate view.
- They open, choose and close as their immediate twins do: the pointer, the arrows, Enter, Escape, a press outside.
- A box that asks for another build while answered is answered again in it.

## Keyed lists

```zig
fn island(s: *Table, c: *ui.Context, isl: *ui.Island) void {
    _ = isl.each(c, u32, .{ .width = .fill }, s, items, key, row);
}

fn items(s: *Table) []const u32 {
    // Reads signals: when they change, the list changes.
    const only = s.only_active.get();
    var n: usize = 0;
    for (s.all) |id| if (!only or s.active(id)) {
        s.shown[n] = id;
        n += 1;
    };
    return s.shown[0..n];
}

fn key(_: *Table, id: u32) u64 {
    return id;
}

fn row(s: *Table, c: *ui.Context, isl: *ui.Island, id: u32) void {
    ui.row(c, .{ .height = .{ .px = 28 } });
    defer ui.end(c);
    ui.textf(c, .{ .size = 12 }, "Row {d}", .{id});
    _ = ui.island.button(c, isl, "Open", .{}, &s.opened[id], open);
}
```

| Function | |
|---|---|
| `isl.each(c, T, style, ctx, items, key, row)` | a box of `style` with a row per item; returns the box |

- `items` reads signals. When one changes, the list follows `items` again.
- A row is made once for its key. Rows that stay move; none is made again.
- A key that goes takes its row with it: its boxes, bindings and buttons.
- Rows' ids are `c.keyed(key)`'s, so the focus and animations follow a row.
- Changed while the view builds, the list shows the change in that frame: the frame is built again.
- The boxes of rows that went are taken out once they outnumber the others.
- Rows that went keep their memory for the rows to come.

## Selected rows

A selector wakes only the rows whose answer changed. When the hover moves
from row 4 to row 5, two bindings run, not 3,000.

```zig
const Table = struct {
    isl: ui.Island,
    hovered: ui.reactive.Signal(u32) = .init(0),
    sel: ui.reactive.Selector(u32) = undefined,

    fn init(t: *Table, gpa: std.mem.Allocator) void {
        t.* = .{ .isl = .init(gpa) };
        t.sel = .init(&t.hovered);
    }

    fn rows(t: *Table, c: *ui.Context, isl: *ui.Island) void {
        for (0..3000) |i| {
            const row = c.open(.{ .direction = .row, .height = .{ .px = 28 } }, null);
            isl.bind(row, .paint, t.sel.of(@intCast(i)), paintHover);
            c.end();
        }
    }
};
```

| Function | |
|---|---|
| `Selector(K).init(source)` | a selector of a `*Signal(K)` or `*Computed(K)`, which must outlive it |
| `sel.is(key)` | whether the source equals `key`; what reads it depends on that answer only |
| `sel.of(key)` | the `*Signal(bool)` behind `is(key)`, for a binding |
| `sel.deinit()` | stops following the source and frees the keys' signals |

It is the [signals plugin](../plugins/signals.md)'s `Selector`, after
Solid's `createSelector` and mygo's `Selector`.

## Tables

`ui.island.table` is [`ui.table`](lists.md#tables) in an island. Its header and
rows are made once. Its rows are a keyed list over the app's items.

```zig
const Files = struct {
    isl: ui.Island,
    table: ui.island.TableState = .{},
    files: []const File,
    sorted: []File,

    fn island(s: *Files, c: *ui.Context, isl: *ui.Island) void {
        _ = ui.island.table(c, isl, File, &s.table, &columns, .{}, s, items, key, cell);
    }

    fn items(s: *Files) []const File {
        // Reads the sort: a header click sorts the rows again.
        @memcpy(s.sorted, s.files);
        if (s.table.sort.get()) |by| sortFiles(s.sorted, by);
        return s.sorted;
    }

    fn key(_: *Files, f: File) u64 {
        return f.id;
    }

    fn cell(_: *Files, c: *ui.Context, _: *ui.Island, f: File, col: usize) void {
        switch (col) {
            0 => ui.text(c, f.name, .{}),
            else => ui.textf(c, .{}, "{d} KB", .{f.size}),
        }
    }
};
```

| Function | |
|---|---|
| `ui.island.table(c, isl, T, state, columns, opts, ctx, items, key, cell)` | a header for `columns` and a row per item; returns the table's box |

| `TableState` field | |
|---|---|
| `selected` | `Signal(?u64)`: the chosen row's key; with `multiple`, the cursor's row |
| `sort` | `Signal(?Sort)`: set by a sortable column's header; `items` reads it |
| `submitted` | `Signal(u32)`: counts Enter and double clicks on a row |
| `rows` | `KeySet`: with `multiple`, the keys of the rows chosen |
| `anchor` | `?u64`: the row Shift extends from |
| `resized` | `Signal(u32)`: counts the widths a grip changed |
| `cols` | `Signal(?[2]usize)`: with `cells`, the run of columns chosen |
| `cell_menu`, `menu_cell` | the cells' menu, and the cell it is for (`MenuCell`: `key`, `col`) |
| `menu_keeps_selection` | a right-click outside the choice keeps it, rather than choosing its row |

`TableOptions` has `row_height`, `header_height`, `width`, `height` and
`striped`, as `ui.table`'s options, and:

| Option | |
|---|---|
| `multiple` | rows chosen as a set, as `ui.table`'s with a selection |
| `drag_select` | a drag over the rows chooses them; it makes the table `multiple` |
| `column_widths` | `?[]f32`: the columns' widths, the app's, as `ui.table`'s; 0 shares the room |
| `sideways` | columns wider than the table scroll sideways inside it |
| `frozen` | the first `frozen` columns (hidden ones count) stay as the others scroll; it makes the table `sideways` |
| `cell_menu` | `?TableCellMenu`: a context menu over each cell |
| `cells` | chooses blocks of cells as a spreadsheet does; it makes the table `multiple` and `drag_select` |

- It looks as `ui.table` does, frame for frame: hover, the chosen row, stripes and the header's arrows.
- A click chooses a row and focuses the table. The arrows, Page Up and Down, Home and End move the choice; the row is scrolled into view.
- The choice is a key, so it follows its row when the rows are sorted or filtered.
- A selector tells each row whether it is chosen: a new choice paints two rows.
- Sorted, the rows move; none is made again. Stripes follow the rows' places.
- Only the rows in view have rows made, and 4 beyond each edge, as `ui.table` builds them. Scrolled, the rows that come into view are made and those that leave are let go of; the others stay.
- The keys and the count reach every item, made or not.
- A sortable column's `tooltip` shows over its header, as `ui.table`'s.
- `columns` lives as long as the island. Call `state.deinit()` after the island's.

### Several rows

With `multiple`, the rows chosen are a set of keys, `state.rows`:

| Action | |
|---|---|
| a click | chooses the row alone; a click inside the choice does it at the release |
| Cmd-click (Ctrl off macOS) | adds the row, or takes it out |
| Shift-click | chooses the rows from the anchor to the row |
| Shift and a key | extends from the anchor; a key alone chooses one row |
| Cmd+A | chooses every item, rows made or not |
| a drag (`drag_select`) | chooses the rows it passes over, and scrolls at the edges |

| `KeySet` | |
|---|---|
| `has(key)`, `count()`, `iterator()` | what is chosen |
| `add(key)`, `remove(key)`, `clear()` | changes it from the app |
| `changes` | `Signal(u32)`: counts the changes, for what follows the set |

- Each row asks the set about its own key: a change paints the rows it changed.
- The set holds keys, so it follows its rows through sorts and filters. A key whose item went stays in the set until the app takes it out.

### Column widths

With `column_widths`, each header has a grip at its trailing edge, as
`ui.table`'s:

| Action | |
|---|---|
| a drag on the grip | gives the column the width the pointer leaves it |
| Left and Right, grip focused | 10 points narrower or wider (mirrored right to left) |
| Home and End | the column's `min_width` and `max_width` |

```zig
widths: [3]f32 = .{ 0, 90, 100 }, // in the app's state

_ = ui.island.table(c, isl, File, &s.table, &columns, .{ .column_widths = &s.widths }, s, items, key, cell);
```

- A grip writes the app's slice, and `state.resized` counts it.
- The new width goes to the header and to that column's cell in each row made; they are measured again, and nothing is built again. Rows made later read the slice.
- The table reads the slice when it is built: to set widths itself, the app builds the island again (`isl.drop()`).

### Sideways and frozen columns

With `sideways`, the columns keep their widths and the table scrolls
sideways; those that share the room get at least their `min_width`.
With `frozen`, the first columns stay in view, as a spreadsheet's do.

- The columns that scroll past the frozen ones are in a box of their own in each row, made once.
- When the table's width or its sideways offset changes, the widths and offsets go to the header and the rows made. Nothing is built again.
- A table too narrow to show any other column scrolls the frozen ones with the others, as `ui.table` does.
- Right to left, the frozen columns stay on the right.

### Cell menus

`cell_menu` builds a menu for the cell right-clicked:

```zig
fn menu(ctx: *anyopaque, m: *ui.MenuPanel, key: u64, col: usize) void {
    const s: *Files = @ptrCast(@alignCast(ctx));
    if (m.item("Copy", .{})) s.copy(key, col);
}

_ = ui.island.table(c, isl, File, &s.table, &columns, .{ .cell_menu = .{ .ctx = s, .build = menu } }, s, items, key, cell);
```

- `ui.table`'s menu gets a row's place; the island's gets the item's key.
- A right-click over a cell opens it at the pointer, unless what the cell holds takes the click. A frozen cell's menu wins over a cell scrolled under it.
- A menu built without items does not open.
- With `multiple`, a right-click outside the choice chooses its row (or cell) first, unless `menu_keeps_selection` is set.

### Choosing cells

With `cells`, the choice is the rows in `state.rows` times the run of
columns in `state.cols`:

| Action | |
|---|---|
| a click | chooses the cell |
| Shift-click | extends the rows and the columns from the anchor |
| Cmd-click (Ctrl off macOS) | adds the row, or takes it out; the columns stay |
| Left and Right | move the column, skipping hidden ones; Shift extends the run |
| Up, Down and the other keys | move the row; without Shift, one row and one column |
| a drag | chooses the cells it passes over, and scrolls at the edges, sideways too |
| Cmd+A | chooses every row and column |

- A column with `row_header` chooses whole rows. A click on its header chooses every cell.
- A column brought in by the keys comes out from under the frozen ones.
- The cells chosen show in `theme.surface_hover`, not the rows. Each row paints its own cells when the choice changes.

A frame, in milliseconds (`ui.table` / island, CPU renderer, ReleaseFast):

| rows | hover | a key | sorted | the wheel |
|---:|---:|---:|---:|---:|
| 200 | 0.08 / 0.02 | 0.08 / 0.02 | 0.18 / 0.17 | 0.08 / 0.05 |
| 2,000 | 0.08 / 0.02 | 0.08 / 0.02 | 0.34 / 0.18 | 0.08 / 0.05 |
| 20,000 | 0.10 / 0.02 | 0.16 / 0.02 | 4.1 / 0.95 | 0.13 / 0.05 |

A frame costs the rows in view, however many items there are. Sorted,
most of the time is the app's own sort.

## Several islands

A window may hold several islands, such as a list and a side panel.

- Each is built once and kept, as one alone is.
- The first shown keeps every fast path in [Behavior](#behavior): kept
  places, kept lines and kept ink.
- The others keep their boxes. They are laid out and painted each frame,
  as an immediate view is.
- An island not shown for a frame is let go of. Its room is taken back.

## Behavior

- The view runs once, the first frame that shows the island.
- A binding writes only its own box. Nothing is diffed.
- The island's style comes from the frame, so the outer view may move it each frame.
- A `.layout` binding marks its box and the boxes it is in. Only those are measured again.
- Its boxes keep their places while its box, its view and their sizes stay the same.
- When only its box moves (a page scrolled by an offset), its boxes move with it. They are not arranged again. Boxes that come into view are arranged. Moves on a grid of 1/16 point land where arranging would put them; other moves arrange the island again.
- Rows out of view are not laid out or painted, as in an immediate view.
- While its boxes stay where they were, their places in `Context.rects` stay too. A frame does not write them again.
- While its boxes stay where they were, a line of text paints what it painted last frame if nothing that paints it changed. Its words, style, color, place, clip, opacity, scale and fonts are compared.
- When a line moved with its island, or as a box inside it scrolled, it takes its glyphs from last frame. They are placed again as painting would place them, to the bit.
- A line moved sideways paints anew when a glyph falls otherwise between pixels (it takes another picture), or when the clip cuts it at the right.
- While its boxes stay or move, a box nothing wrote since last frame, painting only a background, a border and a line, takes the instance it made then, placed where it is now. Its style is not read again. A box written, at another opacity, or painting more (a shadow, a gradient, a picture) is painted anew.
- A scrolling box inside it keeps the island's places while its offset stays.
- When a box inside it scrolls, or `offsetTo` moves a box, its boxes move. They are not arranged again. One walk moves each box once, by the sum of what moves it. A frozen cell scrolls with its row and is offset back, so it stays.
- Moved this way, the boxes keep their places in `Context.rects` and their inks, moved as far. Moves off the 1/16 grid arrange the island again.
- While its boxes stay or move with its box, what each box may paint (its ink) is kept, not found again each frame. A binding or handler that writes a box finds its ink again, and that of the boxes it is in.
- While its boxes stay where they were, the island takes what it painted last frame. Only the boxes its bindings and handlers reached are painted again, in place. A box that paints more or fewer instances, or that was not painted, has the island painted whole.
- An island not shown for a frame is let go of, with its bindings. It is built again when shown.
- Text a binding returns must live while it shows: state's, or static.
- What an island shows is what the same view built each frame shows. Tests compare them instance for instance.

## Limits

This is phase 5 of [the retained UI RFC](../../rfc/retained-ui.md):

- Boxes, text, buttons, text fields, checkboxes, switches, radio buttons, sliders, selects, menu buttons, popovers and tables: no other widgets.
- Wrapping text and grids are kept. A grid inside a list's row is not.
- A list's row is one box, and a list is not inside another list's row.
- The items `items` returns must live until the list changes again.
- An island's boxes are written by its bindings, its handlers or `isl.node`. A write from elsewhere (`c.node` in the outer view) may not be painted.
- A frame after a signal changes comes as it does today: from input, or a request to redraw.

For a part of an immediate view that changes rarely, [`ui.memo`](memo.md)
keeps it with no bindings.

## Cost

hillclimb's 3,000 rows (`kept_*` against `rows_*`), the work of a frame
counted by callgrind:

| scene | immediate | island |
|---|---:|---:|
| one row's look | 32.9 M instructions | 1.6 M |
| the rows move a page | 33.0 M | 2.4 M |
| sorted, every row moves | 40.0 M | 2.8 M |
| filtered, 2,000 rows go or come | 24.5 M | 16.7 M |
| searched, letter by letter | 19.9 M | 19.0 M |

A row made costs about what a row built each frame costs. A list gains
most when its rows stay.

The pixels are the same frame for frame (`--hash`). Painting asks for
the ink of the boxes it reaches only, in islands and immediate views.
