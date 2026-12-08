# Giữ một phần view

`ui.memo` giữ một phần của view immediate khi những gì nó hiện vẫn như
cũ. Code của phần đó không chạy, và các box của nó được giữ. Dùng nó cho
các dòng hay card của view mà mỗi lần chỉ đổi một cái.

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

View vẫn là code cũ. Chỉ lời gọi bọc nó là đổi.

| Tham số | |
|---|---|
| `style` | style của box chứa phần đó, đọc mỗi frame |
| `deps` | những gì phần đó hiện: một giá trị, struct hoặc tuple |
| `ctx` | thứ `view` nhận; có thể chứa con trỏ |
| `view` | `fn (@TypeOf(ctx), *ui.Context) void` |

<a id="when-the-part-runs"></a>

## Khi nào phần đó chạy

Code của nó chạy lại, và phần đó được dựng mới, khi:

- `deps` khác với frame trước;
- con trỏ nằm trên, bấm hoặc rời một widget của nó;
- một widget của nó đang giữ focus;
- nó xin thêm frame, ví dụ một animation;
- công nghệ hỗ trợ đang bật;
- nó không hiện quá 8 frame.

`deps` được so theo giá trị:

| Kiểu | So theo |
|---|---|
| số, bool, enum | giá trị; float theo các bit của nó |
| struct, tuple, mảng, optional, tagged union | những gì chúng chứa |
| slice và con trỏ | địa chỉ và độ dài, như signal so sánh |

Một đoạn chữ đổi byte tại chỗ thì giữ nguyên địa chỉ. Hãy đặt một số phiên bản vào `deps` cho nó.

<a id="behavior"></a>

## Hành vi

- Một phần được giữ từ frame thứ ba giống nhau. Frame đầu chạy nó như mọi view; frame thứ hai dựng nó để giữ.
- Phần nào được dựng rồi bị bỏ trước khi kịp giữ thì lần sau chờ thêm một frame. Nhờ vậy các dòng đến rồi đi mỗi frame chạy như code thường.
- Phần đã dựng mà bị ẩn tối đa 8 frame thì giữ box của nó. Các dòng bị search hay filter ẩn đi rồi hiện lại vẫn được giữ.
- Widget của nó đáp lại con trỏ, cú bấm, phím và Tab như trong mọi view.
- Khi được giữ, các box giữ nguyên vị trí nếu box chứa và kích thước không đổi.
- Phần đó hiện đúng những gì cùng view dựng lại mỗi frame hiện. Test so sánh từng instance.
- Phần nào mở overlay, ví dụ menu hay popover, thì không bao giờ được giữ. Code của nó chạy mỗi frame.
- Phần nào không hiện trong 120 frame thì bị quên.
- Key của nó là id của box. Trong vòng lặp, hãy cho mỗi phần một `c.keyed(id)`, để phần đó đi theo item khi các item dời chỗ. Không có key, phần đó được tìm theo vị trí, và sẽ hiện box của item khác khi các item dời chỗ.

<a id="limits"></a>

## Giới hạn

- Những gì phần đó hiện phải đến từ `deps` và `ctx`. Nó không được đọc thời gian, offset scroll hay state nào khác ngoài `deps`.
- Grid trong phần đó được giữ. Grid trong một dòng của [danh sách retained](retained.md#keyed-lists) thì không.
- Ghi vào box của nó từ ngoài phần đó (`c.node`) có thể không được vẽ.

<a id="cost"></a>

## Chi phí

3.000 dòng của hillclimb (`memo_*` so với `rows_*`), trung vị mỗi frame
tính bằng mili giây trên Linux, Intel Xeon 2,10 GHz:

| cảnh | dựng lại mỗi frame | `ui.memo` | |
|---|---:|---:|---:|
| dáng vẻ một dòng | 2.13 | 0.88 | nhanh hơn 2.4× |
| các dòng dời một trang | 2.72 | 1.04 | nhanh hơn 2.6× |
| sắp xếp, mọi dòng dời chỗ | 2.33 | 1.58 | nhanh hơn 1.5× |
| lọc, 2.000 dòng đi hoặc đến | 2.28 | 1.31 | nhanh hơn 1.7× |
| tìm, từng chữ | 2.08 | 0.98 | nhanh hơn 2.1× |

- Phần ở yên tốn rất ít. Phần thay đổi tốn một lần chạy và một lần tra.
- Các dòng bị filter hay search ẩn đi rồi hiện lại trong vòng 8 frame vẫn được giữ.
- Khi phần lớn dòng đổi mỗi frame, hãy dựng chúng như thường hoặc dùng [island](retained.md).
- Điểm ảnh giống hệt từng frame (`--hash`).

<a id="memo-island-or-neither"></a>

## Memo, island hay không gì cả

| | View immediate | `ui.memo` | [Retained island](retained.md) |
|---|---|---|---|
| Code | một view | cùng view đó | view chạy một lần, cùng các binding |
| Thay đổi tới màn hình nhờ | view chạy | `deps` đổi | signal và binding của nó |
| Widget | tất cả | tất cả | box, chữ và widget form |
| Hợp nhất với | phần lớn view | dòng hay card đổi từng cái một | hàng nghìn dòng giữ nguyên |
