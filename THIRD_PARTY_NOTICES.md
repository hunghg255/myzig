# Third-party notices

myzig's own source code is licensed under the MIT License in
[`LICENSE`](LICENSE). The material below keeps its own copyright and license.

## mygo

myzig began as a port of the core of [mygo](https://github.com/egoist/mygo)
to Zig, Copyright (c) 2026 MyGo contributors, and then of the rest of it
(as of mygo `9c05b11`): its platforms' backends, pages and IPC, native UI's
widgets, renderers, text, accessibility, the CLI, the plugins, the examples
and the documentation, written again in Zig. It keeps mygo's architecture:
the Objective-C runtime called directly, runtime classes for delegates, a
batched outbox with one evaluation per main-loop turn, events held until the
page is ready, a generated typed client, and native UI drawn by the framework.
mygo's MIT license, with its permission and warranty notice, is kept verbatim
in [`third_party/licenses/mygo-MIT.txt`](third_party/licenses/mygo-MIT.txt)
(as of mygo
[`269e2f9`](https://github.com/egoist/mygo/tree/269e2f9aca82b742f67497e467a95f6adb54bf5d)).

The loading plugin (`plugins/loading`) and gallery (`examples/loading`) additionally port the example
and indicator designs from mygo commit
`6725e0d4ef2970dc41ba151f5c2d5bd909cbe278` (PR #538). This is an
loading update; the rest of the port keeps the baseline above. Native UI
also follows mygo's hidden window controls (#553) and pinch input (#601),
reviewed through upstream `976f17c9391fb86f9afeba7a2d3b27b54e6d671a`.
From upstream `982590ef`, it also ports the fixes of the WebView2 status of a
canceled navigation (#712), LoadHTML at an about: base URL (#1031), the
accent color off captionless windows (#804), materials of frameless and
maximized windows (#721, #993), maximizing windows without a maximize box
into the work area (#723), `WEBVIEW2_USER_DATA_FOLDER` without the loader
(#657), and a quit that AppKit's event loop outlives (#805). It is
reviewed through upstream `afff19d9`, adding the theme's tooltip delay
(#1062) and CJK-aware Markdown emphasis (#1057, #1066).
Through upstream `a0eaaaaf` it ports bug fixes of the fetch and websocket
plugins (#1105, #1235, #1236, #1345, #1347, #1458), the watch plugin's
file grants (#1237), generated TypeScript names (#1294, #1341, #1421),
wheel reversal (#1356), GFM's tagfilter (#2193), recovery copies that
failed to open (#1125) and the CLI's checks of MIME types and update
URLs (#1241, #1753). Its second review, every commit through `a0eaaaaf`,
adds the end of a press's drag on an edit (#1159), headings that keep
their children for assistive technology (#1310), diff lines of empty texts
and final newlines (#1534, #1631), URLs ending at non-ASCII text in the
terminal (#1481), calls holding half a surrogate pair (#1941), the
bridge's pagehide listener (#1957), empty compositions (#1859), bounded
audio reservations (#1688) and the updater asking again (#1436).
[`UPSTREAM.md`](UPSTREAM.md) lists each mygo commit since `976f17c` and
what the port did with it.
Its loading.dev shapes, path data and timing functions retain Jakub
Krehel's MIT notice in [plugins/loading/NOTICE.md](plugins/loading/NOTICE.md).

## GPUI

myzig's native UI follows designs from
[GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui), part of
Zed, Copyright 2022–2025 Zed Industries, Inc.:
- elements styled by method chains (`src/ui/div.zig`);
- the virtualized `uniform_list` (`src/ui/list.zig`);
- layouts cached across frames, with glyphs rasterized once into an atlas;
- Gaussian shadows (`src/ui/shader.metal`, `src/ui/raster.zig`).

GPUI is licensed under the Apache License 2.0, whose text is kept verbatim in
[`third_party/licenses/GPUI-Apache-2.0.txt`](third_party/licenses/GPUI-Apache-2.0.txt).

## go-mp3

The MP3 decoder's Huffman code tables and synthesis window
(`src/audio/mp3_tables.zig`) come from
[go-mp3](https://github.com/hajimehoshi/go-mp3) (v0.3.4), Copyright 2017
Hajime Hoshi, which has them from the ISO reference decoder. go-mp3 is
licensed under the Apache License 2.0, kept verbatim in
[`third_party/licenses/go-mp3-Apache-2.0.txt`](third_party/licenses/go-mp3-Apache-2.0.txt).
The rest of the MP3 and Ogg Vorbis decoders is written from the
specifications (the Vorbis I specification gives the inverse dB table in
`src/audio/vorbis_floor.zig`).

## alien-signals

The signals plugin (`plugins/signals`) ports
[alien-signals](https://github.com/stackblitz/alien-signals) 3.2.1 (commit
`c00e639`), Copyright (c) 2024-present Johnson Chu, to Zig: its reactive
system (`src/system.zig`), its API (`src/signals.zig`) and its tests
(`src/tests.zig`). Its MIT license is kept verbatim in
[`third_party/licenses/alien-signals-MIT.txt`](third_party/licenses/alien-signals-MIT.txt).

## The terminal plugin

`plugins/terminal` loads, at run time, builds of
[libghostty-vt](https://github.com/ghostty-org/ghostty) (Ghostty, MIT
License, Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors) and
of [OpenConsole's ConPTY](https://github.com/microsoft/terminal) (Windows
Terminal, MIT License, Copyright (c) Microsoft Corporation), which apps
ship beside them with those notices. Its themes
(`plugins/terminal/src/themes_*.zig`) are Ghostty's, from
[iTerm2-Color-Schemes](https://github.com/mbadolato/iTerm2-Color-Schemes)
(MIT License), whose notice the theme files keep.

## shadcn/ui

The palettes of native UI (`src/ui/palettes.zig`) are the colors of
[shadcn/ui](https://github.com/shadcn-ui/ui)'s themes as of commit
[`42f3bb6`](https://github.com/shadcn-ui/ui/tree/42f3bb63b46a69e52a24bd005cdc9ec15ba7a7b9/apps/v4/registry/themes.ts),
MIT License, Copyright (c) 2023 shadcn. The license is kept verbatim in
[`third_party/licenses/shadcn-ui-MIT.txt`](third_party/licenses/shadcn-ui-MIT.txt).

## Inter

The documentation site's demos (`examples/gallery/live-fonts`,
`docs/public/live/fonts`) draw their text with subsets of
[Inter](https://github.com/rsms/inter) 4.1, Copyright (c) 2016 The Inter
Project Authors, SIL Open Font License 1.1, kept in
[`third_party/licenses/Inter-OFL.txt`](third_party/licenses/Inter-OFL.txt).

## Rune

Streaming Markdown follows designs from [Rune](https://github.com/anomalyco/rune)
as of commit [`974a6c1`](https://github.com/anomalyco/rune/tree/974a6c17c2a99c0d04e817ebe3fb7d29394bd37b),
MIT License, Copyright (c) 2026 Anomaly; no code is copied:
- a caller's key proving the text only grew (`Document.setStream`);
- a growing table, code block or list parsed again from its last row,
  line or item (`src/ui/markdown/restart.zig`);
- settled blocks kept in chunks of 32, and tables cut short past 4,096
  cells (`src/ui/markdown/view_chunks.zig`, `view_table.zig`);
- and, as of commit [`8896e02`](https://github.com/anomalyco/rune/tree/8896e02b3eb0fb856babfd317324f0d61a3c4080):
  failed scans for raw HTML's ends remembered, so text that never closes
  them parses in linear time (`scan.Fails`); chunks well out of the
  window not built, a box of their last height (or one reckoned without
  shaping text) standing in (`view_chunks.zig`, `view_estimate.zig`);
  math's delimiters by the rules Rune reads from
  [OpenCode](https://github.com/anomalyco/opencode)'s
  `packages/ui/src/context/marked-parser.tsx` (MIT License), so prices
  and shell variables stay text (`src/ui/markdown/math.zig`); tables
  laid out as a browser's automatic layout, the widest columns shrinking
  first (`src/ui/markdown/table_layout.zig`); finding in a document,
  counted over blocks not built and the current match's chunk built
  (`src/ui/markdown/view_find.zig`);
- the highlighter's finer parts and its fallback for languages without a
  lexer, after the design of Pierre's Highlights in Rune's
  `rune-highlights` (its fallback lexer, `auto.rs`, and Zed's capture
  names falling back to their parents; Highlights' own lexers are a
  WebAssembly module and none is copied) (`src/ui/markdown/highlight_code.zig`);
- the app's own memory and CPU read from inside, after `procwatch`
  (`src/ui/procstat.zig`), shown in a HUD after its live performance
  monitor (`src/ui/perf_hud.zig`); values tuned while the app runs, after
  `rune-knobs` (`src/ui/knobs.zig`); audit rules over the accessibility
  tree, after `rune-runtime-a11y` (`src/ui/access_audit.zig`).

Its license is kept verbatim in
[`third_party/licenses/rune-MIT.txt`](third_party/licenses/rune-MIT.txt).

## HTML named character references

`src/ui/markdown/entities.zig` is generated from the named character
references of the [WHATWG HTML Living Standard](https://html.spec.whatwg.org/multipage/named-characters.html)
(as Python's `html.entities.html5` holds them), Copyright © WHATWG (Apple,
Google, Mozilla, Microsoft), licensed under a
[Creative Commons Attribution 4.0 International License](https://creativecommons.org/licenses/by/4.0/).

## sonner and vaul

Toasts (`src/ui/toast.zig`, `src/ui/toast_view.zig`) follow the behavior,
measures and colors of [sonner](https://github.com/emilkowalski/sonner) as of
commit [`8e4662b`](https://github.com/emilkowalski/sonner/tree/8e4662b39255120b62138312058f5d77c0139a5e),
and drawers (`src/ui/drawer.zig`, `src/ui/drawer_drag.zig`) those of
[vaul](https://github.com/emilkowalski/vaul) as of commit
[`3e97aac`](https://github.com/emilkowalski/vaul/tree/3e97aac6a38e4481bade71d7233ed6002e80f9b0),
both MIT License, Copyright (c) 2023 Emil Kowalski. Their licenses are kept
verbatim in [`third_party/licenses/sonner-MIT.txt`](third_party/licenses/sonner-MIT.txt)
and [`third_party/licenses/vaul-MIT.txt`](third_party/licenses/vaul-MIT.txt).

## liquid-glass

The liquid plugin (`plugins/liquid`) and the `liquid` example re-derive,
in ZSL and Zig, the glass of
[liquid-glass](https://github.com/bilalgursen/liquid-glass) as of commit
[`eb79ea7`](https://github.com/bilalgursen/liquid-glass/tree/eb79ea775ff7f099145a2731c4468dc756337fbf),
MIT License, Copyright (c) 2026 Bilal Abdullah Gürşen: its edge bend and
colour split, its rim light, GLOW and LIGHT, and its springs (press,
hover wobble, the tabs lens's slide), the sizes and springs of its
controls, and its page turn. No source file is copied. The
license is kept verbatim in
[`third_party/licenses/liquid-glass-MIT.txt`](third_party/licenses/liquid-glass-MIT.txt).

The page turn (`liquid.Sweep`: `sweep_field.zig`, `sweep_lean.zsl`,
`sweep_time.zig`) ports the kit's band and lean (`glass-sweep.ts`,
`glass-gather.ts`) with their numbers. The kit states that both are
ported from glimm (glimm.dev, MIT, Copyright Noman Ijaz): its band, its
page lean and its theme demo's timing. glimm's own license text was not
reachable when this was written; it is credited here and in the
files' headers as the kit credits it.

The wave a page turns behind by default (`liquid.wave`: `wave_model.zig`,
`wave_dots.zig`, `wave_lens.zsl`, `wave_paint.zsl` and their CPU twins
`wave_cpu.zig`, `wave_cpu_paint.zig`) ports
[Distortion Waves](https://libraries.dev/waves) 0.1.0 by Jakub Antalik
(github.com/Jakubantalik/Libraries.dev, `packages/distortion-waves`),
MIT License, Copyright (c) 2026 Jakub Antalik, as the kit carries it
(`glass-wave-model.ts`, `glass-wave-renderer.ts`, `turnBehindWave` in
`glass-sweep.ts`, kit commit `2ac798e`). Its model is ported line for
line, its renderer's fragment shader in two halves. The license is kept
verbatim in
[`third_party/licenses/distortion-waves-MIT.txt`](third_party/licenses/distortion-waves-MIT.txt)
and in the headers of `wave_model.zig` and `wave_dots.zig`.
