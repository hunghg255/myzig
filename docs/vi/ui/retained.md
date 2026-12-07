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

| Hàm | |
|---|---|
| `ui.retained(c, &isl, style, state, view)` | một box theo `style` chứa island |
| `isl.bind(index, change, ctx, f)` | chạy `f` trên box `index` ngay, và lại khi signal nó đọc thay đổi |
| `isl.bindText(index, ctx, f)` | gắn chữ của box chữ với giá trị `f` trả về |

`change` là `.paint` cho dáng vẻ của box, `.layout` cho kích thước hay vị trí.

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
- Mỗi frame chỉ trả lời box dưới con trỏ, đang nhấn hay có focus, và những box như vậy ở frame trước.
- Khi bật công cụ trợ năng, mọi box đều được trả lời và mô tả.

<a id="behavior"></a>

## Hành vi

- View chạy một lần, ở frame đầu tiên hiện island.
- Binding chỉ ghi vào box của nó. Không có bước so sánh nào.
- Style của island lấy từ frame, nên view bên ngoài có thể dời nó mỗi frame.
- Binding `.layout` đánh dấu box của nó và các box chứa nó. Chỉ những box đó được đo lại.
- Các box giữ nguyên vị trí khi box island, vùng nhìn và kích thước của chúng không đổi.
- Dòng ngoài màn hình không được layout hay vẽ, như view immediate.
- Island không hiện trong một frame thì bị bỏ, cùng các binding. Nó được dựng lại khi hiện.
- Chữ mà binding trả về phải sống trong lúc hiện: của state, hoặc tĩnh.
- Island hiện đúng những gì cùng view dựng lại mỗi frame hiện. Test so sánh từng instance.

<a id="limits"></a>

## Giới hạn

Đây là giai đoạn 5 của [RFC về UI retained](../../../rfc/retained-ui.md):

- Một island mỗi cửa sổ.
- Box, chữ và nút: chưa có widget khác, không chữ xuống dòng, không grid, không overlay.
- Chưa có danh sách theo key: không thêm, bớt hay đổi chỗ dòng.
- Frame sau khi signal đổi vẫn đến như hiện nay: từ input, hoặc yêu cầu vẽ lại.

<a id="cost"></a>

## Chi phí

3.000 dòng của hillclimb (`kept_hover`, `kept_page`), phần việc của một
frame do callgrind đếm:

| cảnh | immediate | island |
|---|---:|---:|
| dáng vẻ một dòng | 32,9 M lệnh | 1,6 M |
| các dòng dời một trang | 33,0 M | 2,4 M |

Điểm ảnh giống hệt từng frame (`--hash`). Khi vẽ, chỉ những box được vẽ
tới mới cần tính ink, cả trong island lẫn view immediate.
