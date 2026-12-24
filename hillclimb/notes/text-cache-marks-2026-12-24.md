# Text caches slowed down as texts came and went (2026-12-24)

Zig's hash map marks a removed slot and counts it as room. The caches of
shaped lines (`layout_keep.zig`) and of boxes' texts (`layout_cache.zig`)
add and remove keys all the time, so marks filled them until each new
text walked the whole map. Both now rehash after a sweep that let
something go, as `Context.anims` already did.

It was found by a test that did not finish: "lines that change every
frame keep the cache within its size...". `zig build test` hung on it;
it now finishes in about 3 minutes, build included.

`ui.Tester`, 900 × 640, every row of every frame a new box with a new
text. ReleaseFast on Linux; µs a frame over 600 frames, the first of two
runs.

| rows | after | median before → now | p99 before → now |
|---|---|---|---|
| 40 | 600 frames | 134 → 95 | 1052 → 318 |
| 40 | 1800 frames | 2655 → 96 | 5532 → 357 |
| 200 | 600 frames | 8203 → 321 | 35358 → 1685 |
| 200 | 1800 frames | 28217 → 322 | 40611 → 1881 |

ReleaseSmall on Linux: counter 849,512 → 850,392 bytes, hello 983,976 →
984,920.
