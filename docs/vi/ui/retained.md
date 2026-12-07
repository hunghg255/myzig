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

<a id="behavior"></a>

## Hành vi

- View chạy một lần, ở frame đầu tiên hiện island.
- Binding chỉ ghi vào box của nó. Không có bước so sánh nào.
- Style của island lấy từ frame, nên view bên ngoài có thể dời nó mỗi frame.
- Kích thước được đo lại chỉ sau khi một binding `.layout` chạy, hoặc ở độ rộng khác.
- Dòng ngoài màn hình không được layout hay vẽ, như view immediate.
- Island không hiện trong một frame thì bị bỏ, cùng các binding. Nó được dựng lại khi hiện.
- Chữ mà binding trả về phải sống trong lúc hiện: của state, hoặc tĩnh.
- Island hiện đúng những gì cùng view dựng lại mỗi frame hiện. Test so sánh từng instance.

<a id="limits"></a>

## Giới hạn

Đây là giai đoạn 3 của [RFC về UI retained](../../../rfc/retained-ui.md):

- Một island mỗi cửa sổ.
- Chỉ box và chữ: không widget, không chữ xuống dòng, không grid, không overlay.
- Frame sau khi signal đổi vẫn đến như hiện nay: từ input, hoặc yêu cầu vẽ lại.

<a id="cost"></a>

## Chi phí

3.000 dòng của hillclimb (`kept_hover`, `kept_page`), phần việc của một
frame do callgrind đếm:

| cảnh | immediate | island |
|---|---:|---:|
| dáng vẻ một dòng | 34,0 M lệnh | 3,6 M |
| các dòng dời một trang | 34,1 M | 3,8 M |

Điểm ảnh giống hệt từng frame (`--hash`). Phần còn lại là việc theo từng
box, thuộc giai đoạn 4: ink, sắp xếp, vị trí.
