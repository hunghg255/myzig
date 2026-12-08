# Benchmarks

What a myzig app costs next to [mygo](https://github.com/egoist/mygo),
which myzig is a port of, and [Electron](https://www.electronjs.org).

- Native UI's frame times against mygo come from the hill climb
  ([hillclimb/README.md](../hillclimb/README.md)).
- Binary sizes are in
  [Testing, size and features](architecture-testing.md).

## Native UI against mygo

Frame times on Linux, Zig 0.17.0 against mygo v1.0.0-beta.4. Lower is
better; the full table is in [Native UI performance](ui/performance.md#results).

| scene | myzig (ms) | mygo (ms) | myzig is |
|---|---:|---:|---:|
| boxes: 600 shadowed boxes | 0.134 | 0.950 | 7.1× faster |
| text: 300 changing labels | 0.351 | 7.126 | 20× faster |
| list: 100,000-row virtual list | 0.081 | 0.877 | 11× faster |
| dashboard: 12 cards | 0.054 | 0.988 | 18× faster |
| kept_scroll: 1,000 kept rows scrolling | 0.083 | 0.182 | 2.2× faster |
| kept_hover: a hover over 3,000 kept rows | 0.012 | 0.070 | 5.8× faster |
| kept_filter: 3,000 kept rows filtered | 6.08 | 292.3 | 48× faster |

- mygo keeps its tree. The `kept_*` scenes keep myzig's rows the same way, in a [retained island](ui/retained.md).
- An immediate myzig view builds its rows every frame. For 3,000 rows that is about 2 ms, slower than mygo where one row changes.

## Memory of a page window on Windows

One window on `about:blank`. The memory is private bytes of the app's
whole process tree: the app and every WebView2 or Chromium process it
started. Each figure is the median of five runs.

| process (MiB) | myzig 0.1.7 | mygo | Electron 38 |
|---|---:|---:|---:|
| the app | 3.7 | 47.4 | 36.3 |
| browser (WebView2 Manager) | 29.8 | 30.4 | in the app |
| GPU | 51.8 | 50.9 | 77.1 |
| renderer (the page) | 19.4 | 23.5 | 22.6 |
| network service | 11.5 | 11.2 | 13.1 |
| storage service | 7.3 | 7.3 | in the browser |
| crash handler | 2.4 | 2.4 | none |
| **total** | **127.2** | **173.7** | **149.0** |
| processes | 7 | 7 | 4 |

| on disk | myzig | mygo | Electron |
|---|---:|---:|---:|
| what the app ships | 1.2 MiB (`hello.exe`) | 6.8 MiB | 324 MiB (its own Chromium) |

Windows 10 19045, Core i5-1145G7, WebView2 Runtime 155, myzig ReleaseSmall,
mygo at 9c05b11 built with Go 1.27 (`-s -w`).

The windows were hidden. A hidden myzig page asks WebView2 for its low
memory target ([Pages](pages.md)), which saves little on `about:blank`.
With the normal target, as a shown window has, myzig's total was
130.7 MiB.

What it says:

- **Most of the memory is the browser engine's.** myzig and mygo use the
  same engine: their WebView2 processes are within a few MiB of each
  other.
- Electron runs its own Chromium. It has fewer processes, since its main
  process is also the browser and runs storage. Its GPU process is
  larger.
- **myzig's own part is about 4 MiB**: the executable, its allocations and
  the system DLLs it maps.
- mygo's Go runtime is about 47 MiB. Electron's main process (Node and
  the browser) is about 36 MiB.
- A real page adds what its DOM, scripts and images need to the renderer
  and the GPU process, the same in every framework.

### Why Task Manager shows several processes

WebView2 is Chromium. Chromium splits its work over processes, so that a
crash or a compromised page stays in its own:

| in Task Manager | what it does |
|---|---|
| WebView2 Manager | the browser process: it starts and supervises the others |
| WebView2 GPU Process | compositing and drawing with the GPU |
| WebView2 Utility: Network Service | every network request |
| WebView2 Utility: Storage Service | localStorage, IndexedDB, the cache |
| WebView2: *page title* | the renderer: the page's DOM and JavaScript |

Every WebView2 app has them; myzig adds none.

Some Windows builds and runtime versions list them under the app. Others
list them apart, as "Microsoft Edge WebView2" among the background
processes, and the app then looks like a few MiB. To compare builds:

- add up the app and all its `msedgewebview2.exe` processes in the
  Details tab, or
- run the script below, which follows the process tree.

### Using less

Chromium takes flags from `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS`, set
before the app starts. Measured with the hello example's frontend, one
run each, so a few MiB either way:

| flags | processes | total (MiB) |
|---|---:|---:|
| none | 7 | 131 |
| `--in-process-gpu` | 6 | 120 |
| `--disable-gpu` | 7 | 93 |
| `--disable-gpu --in-process-gpu --enable-features=NetworkServiceInProcess2` | 5 | 80 |

- `--disable-gpu` draws the page on the CPU. That is fine for forms and
  tables, and slower for animation, long scrolling lists, canvas and
  WebGL.
- The in-process flags merge the GPU or network work into the browser
  process. A crash there takes the page down.
- Those flags are Chromium internals that a runtime update may drop.
- The browser, renderer, storage service and crash handler always run.

### Measuring it again

[hillclimb/webview-memory](../hillclimb/webview-memory/README.md) has the
three apps and `measure.ps1`. The script runs them in turn without
showing a window and prints the table above. The dated results, with
myzig 0.1.5 against 0.1.7, are in
[hillclimb/notes](../hillclimb/notes/webview-memory-vs-mygo-electron-2026-10-22.md).
