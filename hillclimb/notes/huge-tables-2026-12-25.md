# Tables of millions of rows, and of hundreds of columns

Found while reading [WinUI.TableView](https://github.com/w-ahmad/WinUI.TableView)
at 452e791, which builds only the rows and the columns in view.

**Offsets.** They were `f32`. Near the end of 1,000,000 rows of 28 points,
six wheel moves of one point moved the rows by 0; of 10,000,000, rows lay 32
points apart; of 100,000,000, the last never showed. Offsets are now `f64`,
and past 2^20 points the room out of view is kept in `scroll_base.zig`, so
places stay small. Shorter content is laid out as before.

**Columns.** `ui.table` with `sideways` built every column. Now it builds those
in view. CPU time of a frame that scrolls 400 points down, 1200 x 700, ten
columns of 120 points in view, ReleaseFast, the better of two medians of 300:

| Rows x columns | Before | After | Boxes before | After |
|---|---|---|---|---|
| 1,000,000 x 10 | 0.39 ms | 0.30 ms | 720 | 720 |
| 100,000 x 50 | 1.77 ms | 0.36 ms | 3,441 | 828 |
| 100,000 x 200 | 7.67 ms | 0.34 ms | 13,641 | 978 |
| 100,000 x 500 | 23.6 ms | 0.43 ms | 34,041 | 1,278 |

The first row's code did not change: its difference is the machine's noise.

**Left.** `ui.island.table` makes every column of its rows: 100,000 x 500
takes 6.5 ms a frame. A text editor's rows are still placed in `f32`, exact to
about 800,000 lines.

**1,000,000 rows x 100 columns.** 9,000 random steps (wheel, keys, bars,
clicks, resizes, Cmd+A) on `ui.table` and 3,000 on `ui.island.table`, with
every cell's place checked after each and an allocator that reports leaks:
no leak, no misplaced cell. Resident memory stayed at 13 MB for `ui.table`,
60 to 66 MB for the island. Its Cmd+A takes about 0.1 s.

**A crash found on the way.** `paint_ink.zig` took an island's ink buffers
from the window's allocator, and the island freed them with its own. With
the C allocator and the page allocator, as here, that asked the system to
unmap part of the heap: refused, unless the buffer began on a page, when it
left a hole and the next `malloc` crashed (about one run in nine of
`kept_filter,kept_sort,kept_search`; none in 34 since). Older than this change.
