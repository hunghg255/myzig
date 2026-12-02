# Chuyển từ Electron

Một app Electron chỉ hiện một web app trong cửa sổ có thể chuyển sang
myzig. Trang chạy trong webview của hệ điều hành, app không phải mang theo
trình duyệt. Trang này đối chiếu những gì app đó dùng với lời gọi của myzig.

Trên Windows webview là WebView2, tức Chromium: trang chạy như trong
Electron. Trên macOS và Linux webview là WebKit: xem
[Những gì WebKit thiếu](#what-webkit-lacks).

<a id="the-main-process"></a>

## Tiến trình chính

| Electron | myzig |
|---|---|
| `app.requestSingleInstanceLock()`, `second-instance` | `app.requestSingleInstanceLock()`, `AppOptions.on_second_instance` ([Ứng dụng](app.md#a-single-instance)) |
| `nativeTheme.themeSource = "light"` | `app.setAppearance(.light)` |
| `app.commandLine.appendSwitch("unsafely-treat-insecure-origin-as-secure", o)` | `AppOptions.secure_origins` |
| `new BrowserWindow({ show: false })`, `ready-to-show` | `app.newWindow(.{ .visible = false })`, `dom_ready` của trang |
| `win.showInactive()` | `win.showInactive()` (Windows; nơi khác hiện và lấy focus) |
| `win.on("close", e => e.preventDefault())` | `WindowOptions.on_close_request` |
| `dialog.showMessageBox(win, { buttons, defaultId })` | `myzig.dialog.message(.{ .buttons, .default, .caption, .owner = win })` |
| `screen.getAllDisplays()`, `getDisplayMatching` | `myzig.screen.displays(gpa)`, `myzig.screen.matching(list, rect)` (Windows) |
| `webContents.getPrintersAsync()` | `myzig.printers.list(gpa)` (Windows) |
| `shell.openExternal`, `shell.openPath` | `myzig.shell.openUrl`, `myzig.shell.openPath` |
| `net.fetch` | `std.http.Client`, hoặc [plugin fetch](plugins/fetch.md) |
| `serialport` | [plugin serial](plugins/serial.md) |
| `electron-updater` | [plugin updater](plugins/updater.md) |

<a id="sessions"></a>

## Session

`session.fromPartition("persist:name")` tách cookie và storage của một cửa
sổ khỏi các cửa sổ khác. Trang có profile riêng làm điều tương tự:

```zig
_ = try app.newWindow(.{ .content = .{ .page = .{ .url = url, .profile = "his-2" } } });
```

- WebView2 giữ mỗi profile có tên trong thư mục dữ liệu của app.
- Profile null là profile mặc định, các cửa sổ không đặt tên dùng chung.
- Trang WebKit bỏ qua nó và dùng chung kho.

## IPC

`contextBridge` và `ipcMain.handle` thành một service được bind và
`window.myzig` của trang. Một user script dựng lại API mà web app cần
(`window.myApp = { … }`) trên `myzig.call`.

Handler trả promise trong Electron thì trong myzig trả lời sau:

```zig
pub fn sign(_: *Signer, call: *myzig.Call, pdf: []const u8) void {
    const reply = call.later(); // promise của trang chờ
    startSigning(pdf, reply); // trên một thread; rồi, trên main thread:
}

fn signed(reply: myzig.Reply, result: Result) void {
    reply.resolve(result); // hoặc reply.reject("lý do")
}
```

- `Reply` nhỏ: giữ theo giá trị tới khi xong việc.
- Trả lời trên main thread, một lần.
- Câu trả lời cho tài liệu trang đã rời, hay cửa sổ đã đóng, bị bỏ.
- `reply.pending()` cho biết còn ai chờ không.

`webContents.send` là một [event](bindings.md#events): `Event.emit` tới
trang của một cửa sổ, `Event.broadcast` tới mọi trang.

<a id="windows-the-page-opens"></a>

## Cửa sổ trang mở

`setWindowOpenHandler` là event `new_window` của trang. Đặt `handled` rồi
mở cửa sổ của app, hoặc để URL http, https mở trong trình duyệt.

WebView2 còn cho cửa sổ của app làm cửa sổ của script, như
`{ action: "allow" }` của Electron. Khi đó `window.open` trả về nó, với
tên và `opener`:

```zig
.new_window => |req| if (req.opener) |o| {
    req.handled = true;
    _ = try app.newWindow(.{ .content = .{ .page = .{ .opener = o, .profile = profile } } });
},
```

- Đưa nó `profile` của trang mở: WebView2 đòi cùng profile.
- `window.open` sau với cùng tên đi tới cửa sổ đó.
- `window.close()` trong trang của nó đóng nó.
- `req.name` là tên script đặt.

::: warning
WebView2 làm rơi một số tin nhắn của bridge từ tài liệu trong cửa sổ như
vậy: thấy trên runtime 158, lúc có lúc không. Chỉ dùng cho cửa sổ mà trang
không gọi app, hoặc mở cửa sổ theo URL.
:::

## webContents

| Electron | `Page` của myzig |
|---|---|
| `print({ silent: true, deviceName, pageSize, landscape, margins })` | `printSilently(.{ .printer, .width, .height, .landscape, lề… }, cb)` (WebView2) |
| `print()` | `print()`, hộp thoại của hệ thống |
| `printToPDF(options)` | `printToPdf(options, cb)` |
| `insertText(text)` | `insertText(text)`: nhập thật trên WebView2 |
| `sendInputEvent({ type: "keyDown", keyCode: "Enter" })` | `sendKey(.enter)`: thật trên WebView2 |
| `debugger.sendCommand(method, params)` | `callDevTools(method, params_json, cb)` (WebView2) |
| `executeJavaScript(js)` | `eval(js)`, `evalResult(js, cb)` |
| `session.setPermissionRequestHandler` | event `permission` của trang; `.file_system` là File System Access API |

- `printSilently` tính bằng inch. Kích thước 0 giữ giấy của máy in.
- Nó trả `.printed`, `.printer_unavailable`, `.failed`, hoặc
  `.unsupported`: runtime trước 1.0.1518, hoặc WebKit.
- `insertText` gõ như IME chốt chữ, không phải từng phím. Bố cục bàn phím
  hay bộ gõ của hệ thống không làm đổi nó.

<a id="what-webkit-lacks"></a>

## Những gì WebKit thiếu

macOS (WKWebView) và Linux (WebKitGTK) không có Chromium. App viết cho
Electron sẽ thấy ở đó:

- không có `secure_origins`: server http thường không phải secure context,
  nên không dùng được camera hay micro;
- không có File System Access API (`showDirectoryPicker`);
- không in im lặng (`printSilently` trả `.unsupported`);
- không có DevTools protocol: `insertText` và `sendKey` đi qua script của
  trang, sự kiện không phải thật;
- không có profile có tên, không có `window.open` trả về cửa sổ của app;
- chưa có `screen.displays` và `printers.list` (`error.Unsupported`).

Phục vụ app qua https, hoặc làm đường dự phòng cho những thứ này, để chạy
trên mọi nền tảng.
