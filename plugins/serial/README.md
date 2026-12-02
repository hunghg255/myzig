# serial

Serial ports (COM ports), as Node's `serialport` does for Electron apps:

- `serial.list(gpa)`: the ports plugged in, sorted by number, with the
  device's friendly name, maker, instance (`pnp_id`) and, for USB
  devices, the vendor and product ids and serial number;
- `serial.Port.open(gpa, "COM3", .{ .baud = 9600, .dtr = true, .rts = true })`,
  then `read(buf, timeout_ms)`, `write(bytes)`, `setLines(dtr, rts)`,
  `close()` (from any thread) and `destroy(gpa)`.

Reads block up to their timeout: read on a thread of your own and hand
what comes to the main thread with the [mainthread](../mainthread/README.md)
plugin. A port another program holds fails with `error.AccessDenied`.

Windows only for now (SetupAPI and the COM functions). Elsewhere `list`
and `open` fail with `error.Unsupported`.

```sh
cd plugins/serial
zig build test
```
