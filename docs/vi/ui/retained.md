<a id="retained-islands"></a>

# Retained island

Retained island là một box có các phần tử con do view tạo một lần rồi giữ lại.
Signal đổi chúng qua binding; view không chạy lại. Dùng nó cho phần lớn
của cửa sổ mà ít thay đổi, như bảng hàng nghìn dòng.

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

Tạo island bằng `ui.Island.init(gpa)` và giải phóng bằng `deinit`.

Chỉ dùng island ở chỗ view immediate quá chậm. Xem [Immediate hay retained](performance.md#immediate-or-retained).

| Hàm | |
|---|---|
| `ui.retained(c, &isl, style, state, view)` | một box theo `style` chứa island |
| `isl.bind(index, change, ctx, f)` | chạy `f` trên box `index` ngay, và lại khi signal nó đọc thay đổi |
| `isl.bindText(index, ctx, f)` | gắn chữ của box chữ với giá trị `f` trả về |
| `isl.offsetTo(rel, offset)` | dời box `rel` (`index - isl.base`) và những gì nó chứa tới `offset`, không sắp xếp lại island |

`change` là `.paint` cho dáng vẻ của box, `.layout` cho kích thước hay vị trí.

<a id="a-complete-app"></a>

## Một app hoàn chỉnh

![Bảng 2.000 hóa đơn giữ trong một island, sắp theo số tiền, chỉ hóa đơn chưa trả.](../../images/ui/retained-invoices.png)

2.000 hóa đơn trong một island, phía trên là thanh công cụ immediate:

- ô tìm kiếm, switch và checkbox là widget `ui.*`. Chúng đặt signal.
- `items` đọc các signal đó. Khi một signal đổi, các dòng đi theo.
- Mỗi dòng chỉ được tạo một lần. Nút "Paid" đặt signal riêng của dòng, và một binding tô lại dòng đó.

Mã nguồn nằm ở [examples/retained/main.zig](../../../examples/retained/main.zig). Build bằng `zig build` rồi chạy `zig-out/bin/retained`.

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

<a id="buttons-and-events"></a>

## Nút và sự kiện

```zig
_ = ui.island.button(c, isl, "Save", .{ .variant = .primary }, s, struct {
    fn f(x: *Table) void {
        x.saved.set(x.saved.peek() + 1);
    }
}.f);
```

| Hàm | |
|---|---|
| `ui.island.button(c, isl, title, opts, ctx, on_click)` | `ui.button` trong island; trả về box của nút |
| `isl.on(index, opts, ctx, f)` | `f` nhận `Interaction` của box khi nó có thể đã đổi |

- Nút trong island trông như `ui.button`, từng frame: hover, nhấn, viền focus.
- Enter và Space click nút đang có focus. Nút bị tắt không nhận click.
- Tab đi tới nút của island đúng vị trí của chúng trong cây.
- Mỗi frame chỉ trả lời box dưới con trỏ, đang nhấn hay có focus, những box như vậy ở frame trước, và những box có signal vừa đổi.
- Island trả lời chúng theo thứ tự trong cây, như view immediate chạy các widget.
- Khi bật công cụ trợ năng, mọi box đều được trả lời và mô tả.

<a id="text-fields"></a>

## Ô nhập chữ

```zig
_ = ui.island.textField(c, isl, &s.query, .{ .placeholder = "Search" }, s, struct {
    fn f(x: *Table, r: ui.island.FieldResult) void {
        // Danh sách đọc `query.text()` và signal này.
        if (r.changed) x.typed.set(x.query.gen);
    }
}.f);
```

| Hàm | |
|---|---|
| `ui.island.textField(c, isl, buffer, opts, ctx, on_edit)` | `ui.textField` trong island; trả về box của nó |

- Nó trông và sửa chữ như `ui.textField`, từng frame: gõ, chọn, bộ gõ, gợi ý, mật khẩu, cuộn theo caret.
- `on_edit` chạy khi chữ đổi, khi nhấn Return hay khi nhận gợi ý.
- Nó hiện những gì các hàm của `buffer` làm (`set`, `select`, `clear`, `replace`) ở frame sau. Byte ghi thẳng vào buffer thì không được thấy.
- Mỗi frame trả lời nó khi con trỏ ở trên nó, khi nó có focus, hoặc khi buffer của nó đổi.

<a id="form-controls"></a>

## Điều khiển form

```zig
_ = ui.island.checkbox(c, isl, "Agree", &s.agree);
_ = ui.island.toggle(c, isl, "Dark", &s.dark);
_ = ui.island.radio(c, isl, Size, &s.size, .small, "Small");
_ = ui.island.slider(c, isl, &s.volume, .{ .label = "Volume" });
```

| Hàm | Signal |
|---|---|
| `ui.island.checkbox(c, isl, title, value)` | `bool` |
| `ui.island.toggle(c, isl, title, value)` | `bool` |
| `ui.island.radio(c, isl, T, selected, value, title)` | `T` |
| `ui.island.slider(c, isl, value, opts)` | `f32` |

- Mỗi điều khiển trông và trả lời như bản immediate, từng frame: hover, click, Tab, Enter và Space, phím mũi tên, kéo.
- Click hay kéo đặt signal. Đặt signal từ nơi khác thì điều khiển đổi ở frame sau, chuyển dần như bản immediate.
- Mỗi hàm trả về box của điều khiển.

<a id="selects"></a>

## Select

```zig
_ = ui.island.select(c, isl, &s.plan, &plans, &s.plan_state, .{ .label = "Plan" });
```

| Hàm | |
|---|---|
| `ui.island.select(c, isl, selected, options, state, opts)` | `ui.select` trong island, trên một signal `usize`; trả về box của nó |

- Box của nó tạo một lần. Popup là một overlay, dựng lại mỗi frame nó hiện bằng chính code của `ui.select`, trong lúc select được trả lời.
- Nó mở, chọn và đóng như `ui.select`: click, phím mũi tên, Enter, Escape, nhấn ra ngoài.
- `options` và `state` phải sống lâu bằng island.

<a id="menus-and-popovers"></a>

## Menu và popover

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

| Hàm | |
|---|---|
| `ui.island.menuButton(c, isl, title, menu, opts, ctx, items)` | `ui.menuButton` trong island; `items` dựng menu đang mở |
| `ui.island.popover(isl, anchor, state, opts, ctx, content)` | một popover cạnh box `anchor` khi `state` mở |

- Nút được tạo một lần. Menu hay popover được dựng mỗi frame nó hiện bằng code immediate, và các mục hay nội dung của nó là một view immediate.
- Chúng mở, chọn và đóng như bản immediate: con trỏ, phím mũi tên, Enter, Escape, nhấn ra ngoài.
- Box nào yêu cầu dựng lại trong lúc được trả lời thì được trả lời lại ở lượt dựng đó.

<a id="keyed-lists"></a>

## Danh sách theo key

```zig
fn island(s: *Table, c: *ui.Context, isl: *ui.Island) void {
    _ = isl.each(c, u32, .{ .width = .fill }, s, items, key, row);
}

fn items(s: *Table) []const u32 {
    // Đọc signal: signal đổi thì danh sách đổi.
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

| Hàm | |
|---|---|
| `isl.each(c, T, style, ctx, items, key, row)` | một box theo `style`, mỗi item một dòng; trả về box đó |

- `items` đọc signal. Khi một signal đổi, danh sách theo lại `items`.
- Mỗi key có một dòng, tạo một lần. Dòng còn lại thì dời chỗ, không tạo lại.
- Key mất đi thì dòng của nó đi theo: box, binding và nút.
- Id của dòng là id của `c.keyed(key)`, nên focus và animation đi theo dòng.
- Đổi trong lúc view đang dựng, danh sách hiện thay đổi ngay frame đó: frame được dựng lại.
- Box của các dòng đã mất được dọn đi khi chúng nhiều hơn các box còn lại.
- Dòng đã mất giữ lại bộ nhớ cho những dòng sắp tới.

<a id="selected-rows"></a>

## Dòng được chọn

Selector chỉ đánh thức những dòng có câu trả lời thay đổi. Khi hover dời từ dòng 4 sang dòng 5, hai binding chạy, không phải 3.000.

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

| Hàm | |
|---|---|
| `Selector(K).init(source)` | selector của một `*Signal(K)` hoặc `*Computed(K)`, nguồn phải sống lâu hơn nó |
| `sel.is(key)` | nguồn có bằng `key` không; thứ đọc nó chỉ phụ thuộc vào câu trả lời đó |
| `sel.of(key)` | `*Signal(bool)` đứng sau `is(key)`, dùng cho binding |
| `sel.deinit()` | ngừng theo dõi nguồn và giải phóng signal của các key |

Đây là `Selector` của [plugin signals](../plugins/signals.md), theo `createSelector` của Solid và `Selector` của mygo.

<a id="tables"></a>

## Bảng

`ui.island.table` là [`ui.table`](lists.md#tables) trong island. Header và
các dòng được tạo một lần. Các dòng là một danh sách theo key trên item của app.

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
        // Đọc thứ tự sắp xếp: click vào header thì các dòng được sắp lại.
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

| Hàm | |
|---|---|
| `ui.island.table(c, isl, T, state, columns, opts, ctx, items, key, cell)` | header cho `columns` và một dòng cho mỗi item; trả về box của bảng |

| Field của `TableState` | |
|---|---|
| `selected` | `Signal(?u64)`: key của dòng được chọn; với `multiple`, đó là dòng con trỏ |
| `sort` | `Signal(?Sort)`: header của cột sắp xếp được sẽ đặt nó; `items` đọc nó |
| `submitted` | `Signal(u32)`: đếm số lần Enter và double click vào một dòng |
| `rows` | `KeySet`: với `multiple`, key của các dòng được chọn |
| `anchor` | `?u64`: dòng mà Shift mở rộng từ đó |
| `resized` | `Signal(u32)`: đếm số lần grip đổi độ rộng |
| `cols` | `Signal(?[2]usize)`: với `cells`, dải cột được chọn |
| `cell_menu`, `menu_cell` | menu của ô, và ô mà menu dành cho (`MenuCell`: `key`, `col`) |
| `menu_keeps_selection` | right-click ngoài lựa chọn vẫn giữ lựa chọn, thay vì chọn dòng đó |

`TableOptions` có `row_height`, `header_height`, `width`, `height` và
`striped`, như option của `ui.table`, và:

| Option | |
|---|---|
| `multiple` | chọn các dòng thành một tập, như `ui.table` khi có selection |
| `drag_select` | kéo qua các dòng để chọn chúng; option này bật cả `multiple` |
| `column_widths` | `?[]f32`: độ rộng các cột, của app, như của `ui.table`; 0 là chia phần chỗ còn lại |
| `sideways` | các cột rộng hơn bảng thì cuộn ngang trong bảng |
| `frozen` | `frozen` cột đầu (tính cả cột ẩn) đứng yên khi các cột khác cuộn; option này bật cả `sideways` |
| `cell_menu` | `?TableCellMenu`: menu chuột phải trên mỗi ô |
| `cells` | chọn khối ô như bảng tính; option này bật cả `multiple` và `drag_select` |

- Bảng trông giống `ui.table` từng frame: hover, dòng được chọn, sọc và mũi tên ở header.
- Click chọn một dòng và focus vào bảng. Phím mũi tên, Page Up và Page Down, Home và End dời lựa chọn; dòng đó được cuộn vào vùng nhìn.
- Lựa chọn là một key, nên nó đi theo dòng của nó khi các dòng được sắp xếp hay lọc.
- Một selector cho mỗi dòng biết nó có được chọn không: chọn dòng mới thì chỉ hai dòng được vẽ lại.
- Khi sắp xếp, các dòng dời chỗ; không dòng nào được tạo lại. Sọc đi theo vị trí của dòng.
- Chỉ các dòng trong vùng nhìn được tạo, thêm 4 dòng ở mỗi phía, như `ui.table` dựng. Khi cuộn, dòng lọt vào vùng nhìn được tạo, dòng rời đi được bỏ; các dòng khác giữ nguyên.
- Phím và số dòng tính trên mọi item, dù đã tạo dòng hay chưa.
- `tooltip` của cột sắp xếp được hiện trên header, như của `ui.table`.
- `columns` phải sống lâu bằng island. Gọi `state.deinit()` sau khi island deinit.

<a id="several-rows"></a>

### Nhiều dòng

Với `multiple`, các dòng được chọn là một tập key, `state.rows`:

| Thao tác | |
|---|---|
| click | chỉ chọn dòng đó; click vào trong lựa chọn thì chọn lúc nhả chuột |
| Cmd-click (Ctrl ngoài macOS) | thêm dòng, hoặc bỏ dòng ra |
| Shift-click | chọn các dòng từ anchor tới dòng đó |
| Shift và một phím | mở rộng từ anchor; phím không kèm Shift chỉ chọn một dòng |
| Cmd+A | chọn mọi item, dù đã tạo dòng hay chưa |
| kéo (`drag_select`) | chọn các dòng kéo qua, và cuộn khi tới mép |

| `KeySet` | |
|---|---|
| `has(key)`, `count()`, `iterator()` | đọc những gì đang được chọn |
| `add(key)`, `remove(key)`, `clear()` | app đổi lựa chọn |
| `changes` | `Signal(u32)`: đếm số lần đổi, cho những gì cần theo dõi tập |

- Mỗi dòng chỉ hỏi tập về key của nó: lựa chọn đổi thì chỉ các dòng bị đổi được vẽ lại.
- Tập giữ key, nên nó đi theo dòng khi sắp xếp hay lọc. Key của item đã mất vẫn ở trong tập cho tới khi app bỏ nó ra.

<a id="column-widths"></a>

### Độ rộng cột

Với `column_widths`, mỗi header có một grip ở mép cuối, như của
`ui.table`:

| Thao tác | |
|---|---|
| kéo grip | cột rộng theo chỗ con trỏ dừng |
| Left và Right khi grip có focus | hẹp hoặc rộng thêm 10 point (đảo chiều khi viết từ phải sang trái) |
| Home và End | `min_width` và `max_width` của cột |

```zig
widths: [3]f32 = .{ 0, 90, 100 }, // trong state của app

_ = ui.island.table(c, isl, File, &s.table, &columns, .{ .column_widths = &s.widths }, s, items, key, cell);
```

- Grip ghi vào slice của app, và `state.resized` đếm số lần đổi.
- Độ rộng mới được ghi vào header và vào ô của cột đó ở mỗi dòng đã tạo; chúng được đo lại, không có gì phải dựng lại. Các dòng tạo sau đọc slice.
- Bảng đọc slice khi được dựng: muốn tự đặt độ rộng, app dựng lại island (`isl.drop()`).

<a id="sideways-and-frozen-columns"></a>

### Cuộn ngang và cột cố định

Với `sideways`, các cột giữ độ rộng của mình và bảng cuộn ngang; cột
dùng chung chỗ còn lại thì rộng ít nhất bằng `min_width`. Với `frozen`,
các cột đầu luôn nằm trong vùng nhìn, như bảng tính.

- Các cột cuộn qua cột cố định nằm trong một box riêng ở mỗi dòng, chỉ tạo một lần.
- Khi độ rộng của bảng hay độ dời ngang thay đổi, độ rộng và độ dời được ghi vào header và các dòng đã tạo. Không có gì phải dựng lại.
- Bảng hẹp tới mức không còn chỗ cho cột nào khác thì cột cố định cuộn cùng các cột khác, như `ui.table`.
- Khi viết từ phải sang trái, cột cố định nằm bên phải.

<a id="cell-menus"></a>

### Menu của ô

`cell_menu` dựng menu cho ô được right-click:

```zig
fn menu(ctx: *anyopaque, m: *ui.MenuPanel, key: u64, col: usize) void {
    const s: *Files = @ptrCast(@alignCast(ctx));
    if (m.item("Copy", .{})) s.copy(key, col);
}

_ = ui.island.table(c, isl, File, &s.table, &columns, .{ .cell_menu = .{ .ctx = s, .build = menu } }, s, items, key, cell);
```

- Menu của `ui.table` nhận vị trí dòng; menu của island nhận key của item.
- Right-click trên một ô mở menu tại con trỏ, trừ khi nội dung của ô đã nhận click đó. Ô cố định thắng ô bị cuộn nằm dưới nó.
- Menu dựng mà không có item nào thì không mở.
- Với `multiple`, right-click ngoài lựa chọn sẽ chọn dòng (hoặc ô) đó trước, trừ khi bật `menu_keeps_selection`.

<a id="choosing-cells"></a>

### Chọn ô

Với `cells`, lựa chọn là các dòng trong `state.rows` nhân với dải cột
trong `state.cols`:

| Thao tác | |
|---|---|
| click | chọn ô đó |
| Shift-click | mở rộng dòng và cột từ anchor |
| Cmd-click (Ctrl ngoài macOS) | thêm dòng, hoặc bỏ dòng ra; cột giữ nguyên |
| Left và Right | dời cột, bỏ qua cột ẩn; Shift mở rộng dải cột |
| Up, Down và các phím khác | dời dòng; không kèm Shift thì chỉ một dòng và một cột |
| kéo | chọn các ô kéo qua, và cuộn khi tới mép, cả theo chiều ngang |
| Cmd+A | chọn mọi dòng và mọi cột |

- Cột có `row_header` chọn nguyên dòng. Click vào header của nó chọn mọi ô.
- Cột được phím đưa tới sẽ ló ra khỏi phần bị cột cố định che.
- Ô được chọn hiện bằng `theme.surface_hover`, không phải cả dòng. Khi lựa chọn đổi, mỗi dòng tự vẽ lại các ô của nó.

Thời gian một frame, tính bằng mili giây (`ui.table` / island, renderer CPU, ReleaseFast):

| số dòng | hover | một phím | sắp xếp | cuộn chuột |
|---:|---:|---:|---:|---:|
| 200 | 0.08 / 0.02 | 0.08 / 0.02 | 0.18 / 0.17 | 0.08 / 0.05 |
| 2,000 | 0.08 / 0.02 | 0.08 / 0.02 | 0.34 / 0.18 | 0.08 / 0.05 |
| 20,000 | 0.10 / 0.02 | 0.16 / 0.02 | 4.1 / 0.95 | 0.13 / 0.05 |

Chi phí một frame tính theo các dòng trong vùng nhìn, dù có bao nhiêu
item. Khi sắp xếp, phần lớn thời gian là bước sắp xếp của chính app.

<a id="several-islands"></a>

## Nhiều island

Một cửa sổ có thể có nhiều island, ví dụ một danh sách và một panel bên.

- Mỗi island được dựng một lần rồi giữ lại, như khi chỉ có một.
- Island hiện đầu tiên có mọi đường đi nhanh trong [Hành vi](#behavior): giữ vị trí, giữ dòng chữ và giữ ink.
- Các island khác giữ box của chúng. Chúng được layout và vẽ mỗi frame, như view immediate.
- Island không hiện trong một frame thì bị bỏ. Chỗ của nó được lấy lại.

<a id="behavior"></a>

## Hành vi

- View chạy một lần, ở frame đầu tiên hiện island.
- Binding chỉ ghi vào box của nó. Không có bước so sánh nào.
- Style của island lấy từ frame, nên view bên ngoài có thể dời nó mỗi frame.
- Binding `.layout` đánh dấu box của nó và các box chứa nó. Chỉ những box đó được đo lại.
- Các box giữ nguyên vị trí khi box island, vùng nhìn và kích thước của chúng không đổi.
- Khi chỉ box island dời chỗ (một trang cuộn bằng offset), các box dời theo. Chúng không được sắp xếp lại. Box nào lọt vào vùng nhìn thì được sắp xếp. Bước dời trên lưới 1/16 point cho đúng vị trí mà sắp xếp lại sẽ cho; bước dời khác thì island được sắp xếp lại.
- Dòng ngoài màn hình không được layout hay vẽ, như view immediate.
- Khi các box của island không dời chỗ, vị trí của chúng trong `Context.rects` cũng được giữ. Frame không ghi lại chúng.
- Khi các box của island không dời chỗ, một dòng chữ vẽ lại đúng những gì nó vẽ ở frame trước nếu không có gì quyết định nét vẽ của nó thay đổi. Chữ, style, màu, vị trí, vùng cắt, độ mờ, tỉ lệ và font đều được so sánh.
- Khi một dòng chữ dời theo island, hoặc theo một box cuộn bên trong, nó lấy lại glyph của frame trước. Chúng được đặt lại đúng như lúc vẽ, không lệch một bit.
- Dòng chữ dời ngang được vẽ lại khi một glyph rơi vào vị trí khác giữa các pixel (nó cần hình khác), hoặc khi vùng cắt cắt nó ở bên phải.
- Khi các box giữ chỗ hoặc dời đi, box nào không bị ghi từ frame trước, chỉ vẽ nền, viền và một dòng chữ, thì lấy lại instance nó đã vẽ, đặt vào chỗ mới. Style của nó không được đọc lại. Box bị ghi, có độ mờ khác, hoặc vẽ thêm (bóng, gradient, hình ảnh) thì được vẽ lại.
- Box cuộn bên trong island giữ vị trí của island khi offset của nó không đổi.
- Khi một box bên trong cuộn, hoặc `offsetTo` dời một box, các box dời theo. Chúng không được sắp xếp lại. Một lượt duyệt dời mỗi box một lần, bằng tổng những gì dời nó. Ô cố định cuộn theo dòng của nó rồi được offset trở lại, nên đứng yên.
- Dời kiểu này, các box giữ vị trí trong `Context.rects` và ink của chúng, dời đi bấy nhiêu. Bước dời ngoài lưới 1/16 khiến island được sắp xếp lại.
- Khi các box giữ chỗ hoặc dời theo box island, vùng mỗi box có thể vẽ (ink) được giữ lại, không phải tính lại mỗi frame. Binding hay handler nào ghi vào một box thì ink của box đó và của các box chứa nó được tính lại.
- Khi các box của island không dời chỗ, island lấy lại những gì nó vẽ ở frame trước. Chỉ các box mà binding và handler chạm tới được vẽ lại, tại chỗ. Box vẽ nhiều hoặc ít instance hơn, hoặc box trước đó chưa được vẽ, khiến cả island được vẽ lại.
- Island không hiện trong một frame thì bị bỏ, cùng các binding. Nó được dựng lại khi hiện.
- Chữ mà binding trả về phải sống trong lúc hiện: của state, hoặc tĩnh.
- Island hiện đúng những gì cùng view dựng lại mỗi frame hiện. Test so sánh từng instance.

<a id="limits"></a>

## Giới hạn

Đây là giai đoạn 5 của [RFC về UI retained](../../../rfc/retained-ui.md):

- Box, chữ, nút, ô nhập chữ, checkbox, switch, radio, slider, select, menu button, popover và bảng: chưa có widget khác.
- Chữ xuống dòng và grid được giữ. Grid trong dòng của danh sách thì không.
- Mỗi dòng của danh sách là một box, và danh sách không nằm trong dòng của danh sách khác.
- Các item mà `items` trả về phải sống tới khi danh sách đổi lần nữa.
- Box của island được ghi bởi binding, handler hoặc `isl.node` của nó. Ghi từ chỗ khác (`c.node` trong view bên ngoài) có thể không được vẽ.
- Frame sau khi signal đổi vẫn đến như hiện nay: từ input, hoặc yêu cầu vẽ lại.

Với một phần của view immediate ít khi đổi, [`ui.memo`](memo.md) giữ nó mà không cần binding.

<a id="cost"></a>

## Chi phí

3.000 dòng của hillclimb (`kept_*` so với `rows_*`), phần việc của một
frame do callgrind đếm:

| cảnh | immediate | island |
|---|---:|---:|
| dáng vẻ một dòng | 32,9 M lệnh | 1,6 M |
| các dòng dời một trang | 33,0 M | 2,4 M |
| sắp xếp, mọi dòng dời chỗ | 40,0 M | 2,8 M |
| lọc, 2.000 dòng đi hoặc đến | 24,5 M | 16,7 M |
| tìm, từng chữ | 19,9 M | 19,0 M |

Tạo một dòng tốn khoảng bằng dựng một dòng mỗi frame. Danh sách lợi
nhất khi các dòng của nó ở lại.

Điểm ảnh giống hệt từng frame (`--hash`). Khi vẽ, chỉ những box được vẽ
tới mới cần tính ink, cả trong island lẫn view immediate.
