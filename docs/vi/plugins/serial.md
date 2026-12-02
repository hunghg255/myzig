# serial

Cổng nối tiếp (cổng COM), như `serialport` của Node làm cho app Electron:

- `serial.list(gpa)`: các cổng đang cắm, sắp theo số, với tên thiết bị,
  hãng, instance (`pnp_id`) và, với thiết bị USB, vendor id, product id và
  số serial;
- `serial.Port.open(gpa, "COM3", .{ .baud = 9600, .dtr = true, .rts = true })`,
  rồi `read(buf, timeout_ms)`, `write(bytes)`, `setLines(dtr, rts)`,
  `close()` (từ thread nào cũng được) và `destroy(gpa)`.

Lệnh đọc chặn tới hết timeout: đọc trên một thread riêng và chuyển dữ liệu
về main thread bằng plugin [mainthread](mainthread.md). Cổng mà chương
trình khác đang giữ báo `error.AccessDenied`.

Hiện chỉ có trên Windows (SetupAPI và các hàm COM). Nơi khác `list` và
`open` báo `error.Unsupported`.

```sh
cd plugins/serial
zig build test
```
