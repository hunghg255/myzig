# Coming from Electron

An Electron app that shows a web app in a window can move to myzig. Its
page runs in the system's webview, and the app ships no browser of its own.
This page maps what such an app uses to myzig's calls.

On Windows the webview is WebView2, which is Chromium. A page there works
as it does in Electron. On macOS and Linux the webview is WebKit: see
[What WebKit lacks](#what-webkit-lacks).

## The main process

| Electron | myzig |
|---|---|
| `app.requestSingleInstanceLock()`, `second-instance` | `app.requestSingleInstanceLock()`, `AppOptions.on_second_instance` ([The application](app.md#a-single-instance)) |
| `nativeTheme.themeSource = "light"` | `app.setAppearance(.light)` |
| `app.commandLine.appendSwitch("unsafely-treat-insecure-origin-as-secure", o)` | `AppOptions.secure_origins` |
| `new BrowserWindow({ show: false })`, `ready-to-show` | `app.newWindow(.{ .visible = false })`, the page's `dom_ready` |
| `win.showInactive()` | `win.showInactive()` (Windows; elsewhere it shows and focuses) |
| `win.on("close", e => e.preventDefault())` | `WindowOptions.on_close_request` |
| `dialog.showMessageBox(win, { buttons, defaultId })` | `myzig.dialog.message(.{ .buttons, .default, .caption, .owner = win })` |
| `screen.getAllDisplays()`, `getDisplayMatching` | `myzig.screen.displays(gpa)`, `myzig.screen.matching(list, rect)` (Windows) |
| `webContents.getPrintersAsync()` | `myzig.printers.list(gpa)` (Windows) |
| `shell.openExternal`, `shell.openPath` | `myzig.shell.openUrl`, `myzig.shell.openPath` |
| `net.fetch` | `std.http.Client`, or the [fetch plugin](plugins/fetch.md) |
| `serialport` | the [serial plugin](plugins/serial.md) |
| `electron-updater` | the [updater plugin](plugins/updater.md) |

## Sessions

`session.fromPartition("persist:name")` keeps a window's cookies and storage
apart from the others'. A page of its own profile does the same:

```zig
_ = try app.newWindow(.{ .content = .{ .page = .{ .url = url, .profile = "his-2" } } });
```

- WebView2 keeps each named profile under the app's user data folder.
- A null profile is the default one, shared by the windows without one.
- WebKit's pages ignore it and share their store.

## IPC

`contextBridge` and `ipcMain.handle` become a bound service and the page's
`window.myzig`. A user script can rebuild the API the web app expects
(`window.myApp = { … }`) over `myzig.call`.

A handler that returns a promise in Electron answers later in myzig:

```zig
pub fn sign(_: *Signer, call: *myzig.Call, pdf: []const u8) void {
    const reply = call.later(); // the page's promise waits
    startSigning(pdf, reply); // on a thread; then, on the main thread:
}

fn signed(reply: myzig.Reply, result: Result) void {
    reply.resolve(result); // or reply.reject("why")
}
```

- `Reply` is small: keep it by value until the work is done.
- Answer it on the main thread, once.
- A reply to a document the page left, or to a window that closed, is
  dropped.
- `reply.pending()` says whether anyone still waits.

`webContents.send` is an [event](bindings.md#events): `Event.emit` to one
window's page, `Event.broadcast` to all.

## Windows the page opens

`setWindowOpenHandler` is the page's `new_window` event. Set `handled` and
open a window of the app, or let http and https URLs open in the browser.

WebView2 can also make the app's window the script's own, as Electron's
`{ action: "allow" }` does. Then `window.open` returns it, with its name
and its `opener`:

```zig
.new_window => |req| if (req.opener) |o| {
    req.handled = true;
    _ = try app.newWindow(.{ .content = .{ .page = .{ .opener = o, .profile = profile } } });
},
```

- Give it the opener's `profile`: WebView2 requires the same one.
- A later `window.open` of the same name goes to that window.
- `window.close()` in its page closes it.
- `req.name` is the name the script gave.

::: warning
WebView2 drops some of the bridge's messages from the documents of such
a window: seen on runtime 158, it comes and goes. Use it for windows whose
page does not call the app, or open a window of the URL instead.
:::

## webContents

| Electron | myzig `Page` |
|---|---|
| `print({ silent: true, deviceName, pageSize, landscape, margins })` | `printSilently(.{ .printer, .width, .height, .landscape, margins… }, cb)` (WebView2) |
| `print()` | `print()`, the system's dialog |
| `printToPDF(options)` | `printToPdf(options, cb)` |
| `insertText(text)` | `insertText(text)`: trusted input on WebView2 |
| `sendInputEvent({ type: "keyDown", keyCode: "Enter" })` | `sendKey(.enter)`: trusted on WebView2 |
| `debugger.sendCommand(method, params)` | `callDevTools(method, params_json, cb)` (WebView2) |
| `executeJavaScript(js)` | `eval(js)`, `evalResult(js, cb)` |
| `session.setPermissionRequestHandler` | the page's `permission` event; `.file_system` is the File System Access API |

- `printSilently` takes inches. Zero sizes keep the printer's paper.
- It answers `.printed`, `.printer_unavailable`, `.failed`, or
  `.unsupported`: a runtime before 1.0.1518, or WebKit.
- `insertText` types as an IME commits text, not as keystrokes. A keyboard
  layout or an input method in the system does not change it.

## What WebKit lacks

macOS (WKWebView) and Linux (WebKitGTK) have no Chromium. An app built for
Electron finds there:

- no `secure_origins`: a plain http server is no secure context, so it
  can't use the camera or the microphone;
- no File System Access API (`showDirectoryPicker`);
- no silent printing (`printSilently` answers `.unsupported`);
- no DevTools protocol: `insertText` and `sendKey` go through the page's
  script, and its events are untrusted;
- no named profiles, and no `window.open` answered with a window of the app;
- no `screen.displays` and `printers.list` yet (`error.Unsupported`).

Serve the app over https, or give it fallbacks for these, to run it on
every platform.
