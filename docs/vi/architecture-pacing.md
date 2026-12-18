<a id="frame-pacing"></a>

# Nhịp frame

Khi nào một cửa sổ native UI build frame mà không có input nào yêu cầu. Trang này nói về nguồn nhịp của frame animation trên từng nền tảng, và cách Windows theo nhịp refresh của màn hình. Quay lại [render native UI](architecture-rendering.md#surfaces).

<a id="per-platform"></a>

## Theo nền tảng

Frame chạy khi có input, khi đổi kích thước, khi gọi `Window.redraw()`, và khi có thứ đang animate. Chỉ trường hợp cuối cần đồng hồ:

| nền tảng | frame animation đến từ | khi rảnh |
|---|---|---|
| macOS | display link của view (`CADisplayLink`), theo tần số màn hình | link tạm dừng |
| Linux | frame clock của GTK, qua một tick callback | callback bị gỡ |
| Windows | nhịp refresh của màn hình, trên một thread (`windows/vblank.zig`); không thì timer 16 ms | thread ngủ, timer bị hủy |
| Trình duyệt | `requestAnimationFrame`, một lần cho mỗi frame cần vẽ | không gọi gì |

Frame hẹn sau (`c.frame_in`) dùng timer một lần trên mọi nền tảng. Trên Windows đó là `later_timer`.

<a id="windows"></a>

## Windows

Timer không giữ nhịp animation tốt trên Windows:

- `WM_TIMER` tick theo timer của hệ thống, khoảng 15,6 ms một lần.
- Message của nó có độ ưu tiên thấp nhất trong hàng đợi, và bị gộp lại.
- Nên timer 16 ms cho khoảng 64 frame mỗi giây, bước không đều.
- Màn hình 120, 144 hay 165 Hz không bao giờ được hơn.

Vì vậy một thread chờ màn hình của cửa sổ refresh. Nó post `WM_VBLANK`, và main thread build frame khi nhận được.

| Windows | thread chờ trên |
|---|---|
| 11 | compositor clock: `DCompositionWaitForCompositorClock` từ `dcomp.dll` |
| 10 | DXGI output của màn hình: `IDXGIOutput::WaitForVBlank` |

Cả hai được tìm bằng `GetProcAddress` lần đầu có thứ animate. App không bao giờ animate thì không nạp cái nào.

**Hành vi**

- Thread được tạo ở animation đầu tiên. Khi không còn gì animate, nó ngủ trên một event, không thức dậy lần nào. Nó giữ output của màn hình cho animation sau.
- Mỗi lúc chỉ một `WM_VBLANK` chờ. Refresh đến khi đã có một cái chờ thì không post thêm.
- Main thread không bao giờ chờ refresh.
- Thread theo màn hình của cửa sổ. Nó bind lại sau `WM_MOVE` sang màn hình khác, `WM_DPICHANGED` và `WM_DISPLAYCHANGE`.
- Tần số refresh là của chính màn hình đó (`EnumDisplaySettingsW`). Màn hình 144 Hz cạnh màn hình chính 60 Hz chạy nhịp 144.
- Compositor clock có thể tick nhanh hơn màn hình của cửa sổ. Chỉ tick gần nhịp refresh của chính màn hình đó mới thành frame.
- Trên Windows 11, compositor clock được tăng tốc khi có thứ animate (`DCompositionBoostCompositorClock`), cho màn hình có tần số refresh thay đổi.
- Thời điểm của frame là thời điểm refresh, không phải lúc main thread xử lý đến. Các refresh cách nhau đúng số chu kỳ nguyên, nên bước animation đều.
- Frame do input vẫn đọc đồng hồ như trước, nên thao tác kéo giữ được tốc độ.

**Quay về timer**

- Frame vẽ bằng CPU dùng timer 16 ms. Vẽ cả cửa sổ bằng CPU ở 144 Hz quá tốn.
- Khi Direct3D sẵn sàng giữa lúc animation, frame tiếp theo chuyển sang nhịp refresh.
- Đồng hồ hỏng khi không tìm được output cho màn hình. Nó cũng hỏng khi lần chờ trả về ngay tám lần liên tiếp, như trong phiên remote hay khi màn hình tắt.
- Mỗi lần chờ trả về ngay như vậy, thread ngủ hết phần còn lại của chu kỳ, nên không bao giờ quay vòng.
- Năm lần timeout hay lỗi liên tiếp cũng làm nó hỏng. Trước đó mỗi lần vẫn cho một frame.
- Sau khi hỏng, timer giữ nhịp frame đến khi màn hình thay đổi.

**Với frame latency object của swap chain**

Swap chain giữ một frame chờ sẵn trước màn hình ([render native UI](architecture-rendering.md#surfaces)):

- Refresh đến khi một frame đang chờ present thì không build frame. Frame được build khi frame đang chờ đã present.
- Nên không frame nào phải chờ cả refresh lẫn latency object.
- Frame do input vẫn được build ngay, như trước.

Trang web và web view không theo nhịp này. WebView2 compose chúng bằng đồng hồ riêng.

<details>
<summary>Bước đều, và nguồn gốc ý tưởng</summary>

Thread thức dậy hơi trễ, ngẫu nhiên. `ui/pacing.zig` đổi các lần thức dậy thành thời điểm:

- Thời điểm của một lần thức là thời điểm trước cộng một số nguyên chu kỳ.
- Nó dịch một phần mười sáu về phía lần thức thật. Nên pha theo được màn hình chậm hay nhanh hơn tần số danh nghĩa, như 59,94 Hz báo là 59 hay 60.
- `ui/pacing.zig` không có code của nền tảng. Test của nó chạy ở mọi nơi: chọn giữa refresh và timer, khi hỏng, gộp các lần thức, và bước đều từ những lần thức lệch nhịp.

Sàn chu kỳ chống lần chờ trả về ngay, và bộ lọc khóa pha cho compositor clock nhanh hơn, theo cách Windows pacing của [Rune](https://github.com/anomalyco/rune). Không chép code nào.

</details>
