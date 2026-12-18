# liquid

Kính lỏng cho native UI, học từ bộ liquid-glass của Bilal Abdullah Gürşen. Dùng nó cho kính biết chuyển động: tấm kính, card, badge, nút phồng lên dưới con trỏ, các control và menu của bộ kit, và một trang lật qua sau một dải màu.

Thứ nằm dưới một tấm kính hiện xuyên qua nó:

- bị bẻ cong vào giữa gần vành, như nhìn qua mép một thấu kính dày;
- tách nhẹ thành các màu ở đó;
- được nhuộm màu và làm mờ;
- được chiếu sáng: một đường viền sáng hướng về nguồn sáng, một vệt tối bên trong nó, một lớp bóng sáng phía trên.

Package là `plugins/liquid` (module `liquid`). Xem [Plugin](../plugins.md) để thêm nó vào app. Ví dụ `liquid` (`zig build run-liquid`) được bày như trang docs của bộ kit: mỗi component một trang, demo đặt trên một sân khấu xám nhạt, và nút đổi theme ở góc trên bên phải lật trang.

```zig
const liquid = @import("liquid");

fn view(s: *State, c: *ui.Context) void {
    _ = liquid.card(c, .{ .width = .{ .px = 320 }, .height = .{ .px = 180 } }, .{});
    ui.text(c, "Card", .{ .size = 24, .weight = .bold, .color = .white });
    c.end();
    if (liquid.button(c, "Play", .{}).clicked) s.play();
    s.range = liquid.group(c, &.{ "Day", "Week", "Month" }, s.range, .{});
}
```

<a id="panes-and-materials"></a>

## Tấm kính và chất liệu

`liquid.pane(c, style, material, key)` mở một box bằng kính và trả về chỉ số của nó. Các phần tử con theo sau cho đến `c.end()`. Một `liquid.Material` có bốn mẫu dựng sẵn:

| mẫu | |
|---|---|
| `.frost` | mờ và sáng hơn, vành bị bẻ cong |
| `.clear` | không mờ: một thấu kính bẻ cong và tách màu nhiều hơn |
| `.smoke` | tối và mờ, cho chữ trên trang nhiều chi tiết |
| `.tinted(color)` | hơi mờ, phủ màu đó lên trên |

Các trường, tính bằng điểm; `bend` và `band` là tỉ lệ của cạnh ngắn:

| Trường | Mặc định | |
|---|---|---|
| `tint` | trắng, alpha 0.14 | phủ lên thứ hiện qua, theo alpha của nó |
| `blur` | 10 | thứ bên dưới mờ đến đâu |
| `bend`, `bend_max` | 0.22, 26 | vành bẻ cong xa đến đâu, và mức trần |
| `band`, `band_max` | 0.16, 26 | dải bị bẻ cong rộng đến đâu, và mức trần |
| `dispersion` | 0.08 | màu tách xa đến đâu ở vành |
| `sheen` | 0.10 | ánh sáng phía trên |
| `rim`, `rim_light` | 1, 0.6 | độ rộng và độ sáng của đường viền |
| `shade` | 0.10 | vệt tối ngay bên trong vành |
| `saturation` | 1.3 | 1 giữ nguyên màu |
| `light` | góc trên bên trái | ánh sáng đến từ đâu |
| `glow_color` | trắng | màu sáng lên khi hover |
| `shadow` | đen 0.22, blur 28, lệch xuống 10 | một `ui.Shadow`, hoặc null |
| `studio` | 0 | kính của switch, slider và checkbox trong kit: viền sáng từ bên phải, phản chiếu phía trên của chúng; một đơn vị thiết kế bằng bấy nhiêu point |
| `frost_edge` | `#e9ebef` | với `studio`, màu lớp mờ ở viền; `tint` là màu ở giữa |

`liquid.apply(c, index, material, state)` biến box đang mở bất kỳ thành tấm kính. `liquid.State` chứa những gì thay đổi theo từng frame:

| Trường | Mặc định | |
|---|---|---|
| `glow` | 0 | độ sáng khi hover, từ 0 đến 1 |
| `press`, `press_at` | 0, (0, 0) | chớp sáng khi bấm, và vị trí trong box |
| `swell` | 1 | vành bẻ cong xa gấp bấy nhiêu lần |
| `light` | null | hướng ánh sáng, khi không lấy của chất liệu |
| `lean` | 0 | với `studio`, viền ngả về phía `light` đến đâu |
| `shift` | 0 | với `studio`, kính nhìn lệch sang ngang bao nhiêu điểm |

Với `studio`, kính được tô bóng như của kit:

- ba dải bóng bên trong viền, và một đường fresnel mảnh;
- lớp mờ đi từ `tint` ở giữa đến `frost_edge` ở viền;
- `press` và `press_at` là ánh sáng con trỏ của kit: màu trắng, tỏa
  đến `press_reach`.

`liquid.studio` vẽ phần còn lại của một control đang được giữ:

| hàm | |
|---|---|
| `studio.shadow(c, x, y, w, h, radius, shadow, canvas)` | bóng của kit dưới một lens, đậm hơn ở dưới; mở nó trước tấm kính |
| `studio.Shadow.kit(press, clear, k, unit)` | độ đậm, độ mềm và độ lệch của kit cho một lần bấm |
| `studio.light(c, index, w, h, held, strength, *State)` | ánh sáng con trỏ của kit: bật lên khi giữ và mờ dần khi thả |
| `studio.stretch(c, id, speed)` | độ giãn của kit theo một tốc độ tính bằng đơn vị thiết kế: tối đa ±0.04, đuổi theo với tốc độ 18 |
| `studio.follow(c, id, key, target, rate)` | một giá trị đuổi dần về `target` với tốc độ `rate` mỗi giây |

- Bóng bị cắt ở `canvas`, canvas của kit quanh control. Nó mờ dần
  trong 14 px cuối trước mép.
- Đó là một over shader không đọc backdrop.

<a id="widgets"></a>

## Widget

| hàm | trả về | |
|---|---|---|
| `button(c, label, opts)` | `liquid.Button` | một viên thuốc phồng lên và chớp sáng |
| `card(c, style, opts)` | chỉ số của box | một tấm kính mờ, bán kính 28, padding 24; đóng bằng `c.end()` |
| `badge(c, label, opts)` | | một viên thuốc nhỏ có một chữ; có `paint` thì chữ chạy qua nó |
| `group(c, labels, chosen, opts)` | lựa chọn | một segmented control |

`liquid.Button` có `clicked`, `hovered`, `pressed` và `scale`, độ phồng ở frame này. Label của nó đậm vừa (semibold), như của kit.

Badge chạy chữ giống của kit:

| `BadgeOptions` | Mặc định | |
|---|---|---|
| `paint` | null | màu dưới tấm kính; khi đặt, chữ chạy qua badge |
| `dot` | màu chữ | dấu chấm giữa các bản sao của chữ |
| `width` | 64 | chiều rộng badge |
| `speed` | 0.4 | số vòng mỗi giây |
| `fast` | false | nhanh gấp 3.5 lần, tăng dần, như khi hover card của kit |

Khi giảm chuyển động, chữ đứng yên ở giữa.

Hành vi:

- Nút phồng lên ×1.04 dưới con trỏ và ×1.08 khi giữ, trên một lò xo ω 16, ζ 0.6.
- Chiều rộng và chiều cao của nó rung lệch nhịp nhau, trên lò xo ω 17, ζ 0.42 và ω 12, ζ 0.34. Thả ra thì rung một chút.
- Lò xo có ω và ζ là `liquid.spring(omega, zeta)`: độ cứng ω², giảm chấn 2ζω.
- Vành bẻ cong nhiều hơn khi nút phồng, và bóng đổ đậm hơn.
- Bấm thì chớp sáng tại chỗ bấm.
- Ánh sáng ở vành nghiêng về phía con trỏ khi con trỏ ở trên nút.
- Thấu kính của group trượt trên lò xo ω 14, ζ 0.75. Trên đường đi nó phồng lên, trong hơn, và bẻ cong các label nó đi qua.
- Nút và các mục của group nhận focus và phím, như `ui.button`.
- Giảm chuyển động thì nhảy thẳng tới đích.

<a id="controls"></a>

## Control

```zig
_ = liquid.switchControl(c, &s.on, .{ .label = "Notifications", .description = "Banners and sounds" });
_ = liquid.slider(c, &s.brightness, .{ .label = "Brightness", .start_icon = "moon", .end_icon = "sun" });
_ = liquid.checkbox(c, &s.remember, "Remember this device", .{});
```

Mỗi hàm trả về true khi người dùng đổi giá trị. Rãnh hoặc ô được vẽ phẳng; bên trên là một viên thuốc trắng hóa thành kính trong khi được giữ.

Kính đó là kính riêng của các control trong kit (`liquid.lens(press, height, unit, rest_bend, bend, frost)`):

- đường viền sáng từ bên phải, với ánh xanh dội lại ở bên trái;
- khi con trỏ ở trên cửa sổ, ánh sáng ngả 0.4 về phía nó (`liquid.pointerLight`);
- phía trên tối đi một chút, và chỉ phần vát ngoài bẻ cong;
- bóng của chính nó không hiện qua kính.

`liquid.knob(press, height)` là viên thuốc đơn giản hơn của plugin, sáng từ góc trên bên trái như các tấm kính.

| hàm | | kích thước, theo bộ kit |
|---|---|---|
| `switchControl(c, *bool, opts)` | núm trượt qua, phồng ×1.55 thành thấu kính khi đang đi | rãnh cao 28 |
| `slider(c, *f32, opts)` | giá trị từ 0 đến 1; núm mở thành thấu kính rộng khi giữ | rãnh 12, núm 50×26, thấu kính 92×45 |
| `checkbox(c, *bool, label, opts)` | ô đầy màu khi dấu check vẽ vào, dưới một nắp kính trong ×1.2 | ô 22 |

- `liquid.Tokens` chứa màu của bộ kit: `.light` và `.dark`, màu nhấn `#3291FF`.
- Bấm thì lò xo ω 16, ζ 0.6; núm thì ω 15, ζ 0.7.
- `SliderOptions` là comptime: icon của nó là tên của Lucide.

<a id="tabs-actions-and-groups"></a>

## Tab, nút hành động và nhóm nút

| hàm | trả về | |
|---|---|---|
| `tabs(c, labels, chosen, opts)` | lựa chọn | mục được chọn nằm trên viên thuốc trắng; một thấu kính trong trượt tới mục mới |
| `actionButton(c, *ActionState, label, opts)` | true khi bấm | mũi tên là một giọt kính tan vào nút; rồi `pending`, rồi `success` |
| `slideToConfirm(c, *SlideState, label, opts)` | true một lần, quá 9/10 | thả sớm hơn thì núm bật về |
| `buttonGroup(c, items, opts)` | mục được bấm | một khối kính phồng lên dưới con trỏ |

- Một dải sáng lướt qua chữ của slide mỗi 2 giây, như shimmer của kit.
  `SlideOptions.shimmer = false`, hoặc khi giảm chuyển động, thì không có nó.
- Núm slider giãn dọc theo rãnh khi nó chạy nhanh, và kính nhìn hơi
  trễ lại sau nó.
- `ActionState` giữ lúc nó được bấm; đặt nó về `.{}` để bắt đầu lại.
- `ActionOptions.takes` là thời gian hành động chạy, mặc định 1.4 giây.
- Giọt kính tan vào thân suốt lúc hiện `pending` và `success`. Khi reset,
  nó tách ra lại trên lò xo chậm của kit, ω 5, ζ 0.72.
- Mỗi label mới hiện ra từng chữ, mỗi chữ 0.25 giây, cách nhau 0.01 giây.
- `ActionOptions.color` là màu kính, mặc định `#0a6cff`.
- `ActionOptions.sweep` lật trang khi hành động thành công, như `sweep` của kit.
  Lúc đó nút được vẽ đè lên trang, nên con sóng chạy bên dưới nó.
- Khi thành công, nó đặt `ActionState.turn`. Nơi gọi xoá cờ này và lật một
  `Sweep` với một vòng từ nút, như demo của kit:
  `.wave = .{ .paint = liquid.wave.paint(liquid.wave.blue) }, .ring = rect`.
- `liquid.action_sweep` từ `liquid.sweepFrom(c, rect, .top)`, với
  `.wave = null`, thì lật bằng dải màu.
  `ActionState.rect` là vị trí gần nhất của nút.
- `icon` của một `GroupItem` là tài liệu SVG, như `ui.lucide.svg("archive")`.
- `liquid.pill(dark)` là loại kính chúng dùng: trắng trên trang sáng, khói trên trang tối.

<a id="menus-and-popups"></a>

## Menu và popup

```zig
s.speed = liquid.select(c, &s.select, &.{ "Standard", "Express" }, s.speed, "Choose a speed", .{});
if (liquid.menu(c, &s.menu, .{ .icon = ui.lucide.svg("ellipsis"), .round = true, .height = 48 }, &.{
    .{ .label = "Share", .icon = ui.lucide.svg("share-2") },
    .{ .label = "Move to", .items = &.{ .{ .label = "Archive" }, .{ .label = "New folder…" } } },
    .{ .separator = true },
    .{ .label = "Delete", .icon = ui.lucide.svg("trash-2"), .destructive = true },
}, .{ .center = true })) |pick| s.run(pick.item, pick.sub);
```

Kính của nút mở lớn ra thành panel, như một khối, và co lại vào nút khi đóng.
Danh sách của select phồng ra khỏi nút trên một cái cổ kéo dài rồi đứt, như của kit.

| hàm | |
|---|---|
| `popup(c, *PopupState, trigger, opts)` | một panel để điền: trả về `?Panel`, đóng bằng `Panel.end()` |
| `menu(c, *PopupState, trigger, items, opts)` | `MenuPick` được chọn, nếu có: `item`, và `sub` trong menu con |
| `select(c, *SelectState, options, chosen, placeholder, opts)` | lựa chọn |
| `menuItem(c, item, tokens, dark)` | một dòng của panel; true khi được bấm |
| `menuSeparator(c, tokens)` | một đường kẻ giữa các dòng |
| `quietButton(c, item, tokens)` | nút của popover: một viên thuốc mờ; true khi được bấm |

- Một `Trigger` có `label`, `icon`, `chevron`, `round`, `width`, `height`,
  `weight`, `size` và `padding`.
- `PopupOptions` đặt vị trí panel: `width`, `above`, `center`, `gap`.
  `padding` và `spacing` là khoảng trống bên trong.
- Một `MenuItem` có `label`, `icon`, `checked`, `destructive` (màu đỏ),
  `separator` và `items`, một menu con.
- Menu con mở bên cạnh dòng của nó khi con trỏ dừng trên dòng, hoặc khi bấm.
  Đường kẻ không chiếm chỉ số.
- Bấm ra ngoài panel và menu con thì nó đóng.
- Mở hay đóng bằng phím, kể cả Escape, panel hiện ra hay biến mất ngay.
  Bấm chuột thì giữ chuyển động.
- Cú bấm lên nút làm nút sáng lên ở chỗ bấm (GLOW của kit). Một lần chọn
  làm panel sáng quanh lựa chọn.
- Không có `over`, kính lớn ra như Menu của kit (MENU, `grow_tune`):
  - Cạnh đi đầu và kích thước chạy trên lò xo riêng, trên mỗi trục. Kính
    vượt quá panel rồi ổn định.
  - Nó mở với chu kỳ 0.94 giây và đóng với 0.56 giây, như một khối.
  - Trên đường đi nó là viên thuốc, và lấy góc bo gần cuối.
  - Label biến mất ngay. Nội dung rõ dần từ độ nhòe 8 điểm, lớn hơn 22%,
    từ cạnh gần nút.
- `PopupOptions.over` mở panel đè lên nút, căn giữa trên nút, như dropdown menu
  với `over="center"` và popover của kit (MORPH):
  - Cú bấm ném nút xuống. Label của nó biến mất ngay.
  - 0.1 giây sau, card lớn ra từ khung của nút. Cạnh phải đi xa hơn chạy trên
    ω 30, ζ 1; cạnh kia trên ω 16, ζ 0.58.
  - Nó được nhấc cao hơn chỗ của nó 60 điểm, rồi hạ xuống trên ω 9.
  - Trên đường đi nó là viên thuốc, và lấy góc bo của mình khi ổn định (ω 12).
    Nội dung rõ dần cùng nó, từ độ nhòe 5.5 điểm.
  - Ánh sáng của cú bấm phủ cả card cho tới khi nó mở được một phần mười,
    rồi tắt dần.
  - Khi đóng, nội dung biến mất trong 0.12 giây và card trượt về nút trên ω 14, ζ 1.
    Label hiện lại từng chữ một, cách nhau 0.01 giây.
- Select mở trên ω 11, ζ 1. Cổ của nó đứt khi đi được một phần mười đường,
  kèm một cú giật lại.
- Các lựa chọn của nó hiện lên lần lượt, cách nhau 0.06 giây.
- Nó đóng bằng cách phát ngược lúc mở, nhanh gấp 26/11, như của kit. Phần cuối
  đã ổn định của lúc mở được bỏ qua.
- Khi mở, nó tô sáng lựa chọn đang chọn, hoặc lựa chọn đầu. Một lần chọn làm
  danh sách sáng lên ở chỗ bấm.
- `SelectOptions.disabled` liệt kê các lựa chọn hiện ở 40% và không chọn được.
- `SelectOptions` có `tokens`, `dark`, `width` (256), `height` (48) và `gap` (12).

<a id="panels-and-fields"></a>

## Panel và ô nhập

| hàm | |
|---|---|
| `dialog(c, *bool, opts)` | một tấm kính trên cửa sổ bị làm tối; điền nó, rồi gọi `c.end()` hai lần |
| `accordion(c, items, open, opts)` | các viên thuốc mở thành card; trả về mục đang mở |
| `toast(c, *ToastState, news, opts)` | đứng ở góc trên bên phải cửa sổ 5 giây |
| `field(c, *ui.TextBuffer, opts)` | một ô nhập bằng kính mờ; nút xóa là một giọt kính của nó |
| `search(c, *SearchState, *ui.TextBuffer, layers, opts)` | kết quả được chọn; các lớp của nó tách ra thành giọt |
| `reel(c, *ReelState, wheels, opts)` | các bánh xe giá trị quay như một cái trống; true khi một bánh vừa quay |

- `liquid.Tone` gộp `tokens` và `dark`.
- `AccordionOptions` có `look` (một `Tone`), `width` (576), `height`
  và `key`.
- Các viên thuốc của accordion nằm trên một cột bên trái. Card đang mở
  ghi tiêu đề đậm trước nội dung.
- Viên thuốc vừa mở sáng lên từ giữa, như của kit: ánh sáng lên trong
  0.2 giây rồi tắt dần trong khoảng một giây.
- Nút đóng nằm ở góc trên bên phải; nút lên và xuống ở bên trái chuyển
  giữa các mục. Escape để đóng.
- Bấm vào cửa sổ bị làm tối thì dialog đóng. Nó nổi lên trên lò xo ω 14, ζ 0.55.
- Đặt `ToastState.since` bằng `c.time` để hiện toast. Nút hành động của nó đóng nó.
- Trang đón nó như của kit (`gatherPage`):
  - 48 ms sau khi nó được hiện, trang nghiêng về chỗ của nó trong 0.36 giây.
  - Được nửa đường, toast nổi lên từ 0.8 kích thước (stiffness 256, damping 19.2).
  - Trang buông ra trong 0.22 giây, và một gợn sóng lan ra từ chỗ đó trong 1.1 giây.
- `ToastOptions` có `look`, `gather` (true) và `stays` (5 giây).
  `gather = false`, hoặc khi giảm chuyển động, thì trang đứng yên.
- `liquid.Gather` là riêng phần nghiêng và gợn sóng: `start(c, point, tune)`,
  rồi `draw(c, keep)` mỗi frame. `GatherTune` giữ các con số của kit.
- Nút xóa của ô nhập tách ra khỏi đầu ô khi có chữ.
  `clearable = false` thì không có nút này.
- Đặt `FieldOptions.invalid_at` bằng `c.time` khi giá trị sai. Ô nhập lắc
  trong 0.2 giây, mỗi bên hai điểm.
- Rồi `message` hiện lên dưới nó thành một viên thuốc, và bay lên biến mất sau 2 giây.
- Để trống trong `layers_after` (2 giây) khi có focus hoặc con trỏ, các lớp
  của ô tìm kiếm tách ra khỏi đầu ô, tối đa ba giọt.
- Bấm một giọt thì chỉ tìm trong lớp đó. Khi gõ, ô lớn xuống thành danh sách
  kết quả, tối đa `limit`.
- Reel là date reel của kit:
  - Mỗi `liquid.Wheel` có `values`, `index`, `cyclic` (true) và `width`
    (null: giá trị rộng nhất cộng 16).
  - Các dòng nhỏ dần và mờ dần khi xa giữa, như trên một cái trống.
  - Dòng giữa nằm trên một dải xám phẳng, chữ đậm màu.
  - Kéo 42 px thì đi một dòng. Thả nhanh thì bánh xe trôi tiếp rồi
    khớp vào một dòng.
  - Mỗi nấc bánh xe chuột quay một dòng; bấm một dòng thì nó quay về dải.
  - Đặt `index` từ bên ngoài thì bánh xe bật về đó, các bánh lệch nhau một chút.
  - `ReelOptions.intro` quay các bánh vào chỗ khi chúng hiện lần đầu.
  - Giữ một `ReelState` cho reel trong state của app.

<a id="melted-glass"></a>

## Kính tan chảy

```zig
liquid.melt.drops(c, .{ .x = 90, .y = 24, .hx = 90, .hy = 24 }, &.{
    .{ .x = 210, .y = 24, .r = 24, .k = 16 },
}, .{ .tint = .hex(0x0a6cff) });
```

Một khối kính làm từ nhiều hình, tan vào nhau bằng một hàm min mượt, như `melt`
của kit. Action button, select, ô nhập và ô tìm kiếm vẽ kính của chúng bằng nó.

| hàm | |
|---|---|
| `melt.drops(c, body, drops, look)` | một box bo góc với tối đa ba giọt tan vào |
| `melt.neck(c, body, blob, look, in)` | một box và một panel nối bằng cổ; `in` cắt nó |
| `melt.pill(w, h, t, closing, k, grow, gx, gy)` | hình viên thuốc và giọt của kit, `t` từ dính tới tách |
| `melt.pressLight(c, id, pressed, h)` | ánh sáng khi bấm của kit: độ mạnh và tầm xa |
| `melt.Spring` | lò xo của kit, giải chính xác từng bước |

- Độ dài tính bằng điểm từ góc của box đang mở.
- `k` của một `Drop` là độ mềm của cầu nối. 0 thì nó tách rời.
- Cổ của một `Blob` mềm ở chỗ `neck_x` và `neck_w` chỉ ra, và nhạt dần về
  mép xa của thân.
- `Look` giữ màu, độ mờ, độ cong, ánh bóng và ánh sáng khi bấm.
- Bóng đổ là của kit theo chiều cao thân: lệch 22 và mềm 34 đơn vị thiết kế trên 120.
- Kính là một over shader. Bóng đổ và khe giữa các hình để lộ trang sắc nét.

<a id="page-turn"></a>

## Lật trang

```zig
const Look = enum { light, dark };
sweep: liquid.Sweep(Look) = .{ .look = .light },

// the theme's button, pressed at `center`:
s.sweep.turn(c, .dark, center, .{ .old_bg = white, .new_bg = black });
// the view:
s.sweep.draw(c, s, page); // fn page(s: *State, c: *ui.Context, look: Look) void
```

`Sweep` lật một trang vẽ ở một kiểu sang kiểu khác. Mặc định trang mới hiện ra sau một con sóng, kiểu sweep của bộ kit: Distortion Waves của Jakub Antalik.

1. Trong 0.5 giây con sóng gom lại: trang bị kéo về phía cạnh của nó.
2. Một mặt sóng rời cạnh đó và đi qua cửa sổ. Nó uốn và làm mờ trang, mang màu trên mình và các hạt bay trước nó.
3. Trang mới nằm sau mặt sóng. Các cạnh cửa sổ giữ lại màu thành từng khối và một đường mảnh, chúng nhạt dần khi mặt sóng đi qua.

Một lần lật mất khoảng 3.6 giây khi đi từ một cạnh, và 4.2 giây khi là một vòng.

| Trường của `Wave` | Mặc định | |
|---|---|---|
| `type` | null | `.vertical`, `.horizontal` hoặc `.center`; null: theo cạnh của lần lật, một vòng khi có `ring` |
| `paint` | `paint(kit)` | shader màu, mỗi bảng màu một shader |
| `tune` | null | một hàm đổi các số của `Style` |
| `light` | null | nền sáng; null: độ sáng của nền cũ trên 0.3 |
| `lens` | `wave.lens` | shader của thấu kính |

| Trường của `Options` | Mặc định | |
|---|---|---|
| `wave` | `.{}` | con sóng; null thì lật bằng dải màu bên dưới |
| `ring` | null | rect mà con sóng mở ra thành một vòng, như một nút vừa bấm |

| Bảng màu | |
|---|---|
| `liquid.wave.kit` | bảng màu cosin của chính bộ kit |
| `liquid.wave.blue` | màu xanh trong demo nút hành động của kit |
| `liquid.wave.ofBand(p)` | bảng màu cosin của một dải, như `SweepPalette.to_dark` |
| `liquid.wave.ofColors(.{ deep, vivid, light, pale })` | bốn màu của bạn, dạng hex |

- `liquid.wave.paint(palette)` biên dịch shader màu cho một bảng màu, một lần.
- Con sóng có màn hình riêng: cửa sổ được co về diện tích của một điện thoại 393×852, trong khoảng 0.6 đến 2.2 lần. Nó trông giống nhau ở mọi cửa sổ.
- Trên nền sáng, màu dịu hơn, còn đường mảnh và các hạt gần như đen.

Với `.wave = null`, dải màu lật trang, như nút đổi theme của bộ kit:

1. Trong 620 ms trang nghiêng vào điểm được bấm, mờ đi thành một vòng quanh nó, và tối đi một chút ở xa nó.
2. Một dải màu đi xuống cửa sổ trong 2.7 giây, hai đầu chậm hơn phần giữa. Trang mới nằm sau nó.
3. Dưới dải màu, trang cũ hòa vào trang mới.
4. Một gợn sóng chạy ra từ điểm bấm khi trang buông ra.

| Trường của `Tune` | Mặc định | |
|---|---|---|
| `gather`, `snap` | 0.62, 0.44 | lúc nghiêng vào, và cú đẩy sau đó, tính bằng giây |
| `release`, `run` | 0.22, 2.7 | lúc buông ra, và lúc dải màu đi qua |
| `tight`, `curve` | 28, 0.12 | dải màu hẹp đến đâu, hai đầu chậm đến đâu |
| `alpha`, `brightness`, `swell` | 1.1, 1.15, 0.15 | độ đậm, màu và điểm sáng của nó |
| `soft`, `dusk` | 1.2, 0.09 | hai trang hòa vào nhau xa đến đâu; trang tối đi bao nhiêu |
| `palette` | `.to_dark` | `.to_dark`, `.to_light` hoặc `.kit`, một bảng màu cosin |
| `from` | `.top` | cạnh dải màu hoặc con sóng rời đi: trên, dưới, trái hoặc phải |

- `draw` xin frame ở mỗi frame khi đang lật, và không xin sau đó.
- Trang cũ không nhận bấm khi nó còn hiện. Widget của trang mới giữ state của chúng.
- Khi giảm chuyển động, hoặc khi đang có một lần lật trên màn hình, kiểu đổi ngay lập tức.
- `Options.old_bg` và `new_bg` là màu nền của hai trang: mỗi bên nhạt dần về màu của bên kia.

<details>
<summary>Con sóng, so với của bộ kit</summary>

- Mô hình của nó được port từng dòng, số f64 như số của JavaScript. Test giữ nó khớp với giá trị của kit.
- Kit đặt một ảnh chụp trang cũ lên trang mới. myzig vẽ cả hai trang trực tiếp: trang cũ trọn vẹn, trang mới trong tối đa 24 dải bám theo hình của chính mặt sóng, lệch vài point.
- Chỗ kit trộn hai ảnh qua mặt sóng, mỗi trang nhạt dần về màu nền của trang kia, 60 point mỗi bên.
- Kit làm mờ bằng cách chồng hai ảnh đã mờ. Thấu kính làm mờ bằng mười sáu lần đọc trên một đường xoắn ốc góc vàng, như phần nghiêng.
- Góc vuông: cửa sổ không có góc bo của điện thoại.
- Nút đổi theme của chính bộ kit dùng dải màu, và nút của trang trưng bày cũng vậy (`.wave = null`). Nút hành động của nó lật bằng con sóng.

</details>

<a id="frames"></a>

## Frame

- Kính đứng yên không xin frame nào. Chỉ lò xo xin, khi đang chạy.
- Con trỏ di chuyển trên nút thì xin frame, để dời ánh sáng của nó.
- Nút đang phồng chỉ vẽ lại vùng của chính nó, cùng bóng đổ và phần nó đọc, khi không có kính nào khác ở gần như vậy (`ui.damage`).
- Bóng đổ của tấm kính là `Style.shadow`. Kính đọc thứ đã vẽ bên dưới, nên bóng đổ gần tấm kính hiện qua nó.

<details>
<summary>Cách nó vẽ</summary>

Một shader ZSL, `src/liquid.zsl`, vẽ kính ([Shader](../ui/shaders.md)). Uniform của nó chiếm 24 số float, nên nó là shader rộng: chỉ effect của chính nó mang thêm bốn hàng. Mọi renderer chạy nó, còn renderer CPU chạy bản tương ứng:

1. Khoảng cách tới box bo góc cho dải vành và pháp tuyến. Pháp tuyến lấy từ một box tròn hơn, nên góc vuông không bị gãy.
2. Trong dải đó, nó đọc thứ bên dưới ở sâu hơn vào trong, tới `bend`. Màu đỏ và xanh lam đọc xa hơn và gần hơn một chút.
3. Độ bão hòa và màu nhuộm, vòng tối, đường viền sáng và một vệt sáng ấm dọc cạnh dưới.
4. Lớp bóng sáng, rồi độ sáng khi hover: tăng độ sáng, giữ sắc màu, và một chùm sáng trắng từ chỗ bấm.

Các test so pixel của Vulkan với renderer CPU trên lavapipe.

</details>

<a id="cost"></a>

## Chi phí

Trên renderer CPU, 900×640 ở 2x, 20 tấm kính 130×100:

| | ms một frame |
|---|---|
| một nút đang phồng, vẽ một phần | 0.5 |
| cả 20 tấm, vẽ toàn bộ | khoảng 11 |

Một effect có shader tốn trên CPU hơn một lớp blur đơn thuần: bản tương ứng của nó chạy cả chương trình, tám pixel một lúc. Scene hillclimb `liquid` đo điều này.

Kính tan chảy, trang của ví dụ ở 1280×800, 1x, mọi frame được CPU renderer
vẽ toàn bộ, ms một frame:

| | trung bình | tệ nhất |
|---|---|---|
| action button, từ lúc bấm tới `success` | 1.0 | 2 tới 4.4 |
| select mở ra, cổ kéo dài rồi đứt | 1.9 tới 2.0 | 2.7 tới 3.6 |

Lật trang, trang của ví dụ ở 1280×800, mọi frame của một lần lật, ms một frame:

| | trung bình | chậm nhất |
|---|---|---|
| renderer CPU, 1x | 3.4 | 7.7 |
| renderer CPU, 2x | 13 | 31 |
| Vulkan trên lavapipe, 1x | 28 | 54 |
| Vulkan trên lavapipe, 2x | 106 | 234 |

- Các frame chậm nhất nằm trong 1.5 giây đầu, khi trang nghiêng vào. Khi chỉ còn dải màu đi qua, một frame mất 1.5 ms ở 1x và 5 đến 6 ở 2x.
- Dải màu đổi chậm trên cửa sổ. Nó được tính trên lưới 4 x 16 pixel vào một `ui.picture`, rồi renderer kéo giãn ra.
- Phần nghiêng chỉ vẽ trong vòng mà nó làm dịch. Bản tương ứng trên CPU được viết tay. Nó đọc trường của mình từ một bảng theo khoảng cách. Chỗ blur rộng, nó đọc hai lần từ các bản thô hơn của backdrop (`cpu_levels`), thay vì mười sáu lần trên một đường xoắn ốc.
- lavapipe chạy Vulkan trên CPU, nên số của nó không phải của một GPU.
- Scene hillclimb `turn` đo điều này.

Trang nghiêng vào đón toast và khi nút hành động lật trang, một trang test
1280×800, 1x, mỗi frame được renderer CPU vẽ lại toàn bộ, ms một frame:

| | tệ nhất |
|---|---|
| toast hiện vào, gợn sóng lan ra | 4.5 đến 5.6 |
| nút hành động lật trang từ cạnh trên, bằng dải màu | 9.4 đến 12.4 |

- Các frame tệ nhất của lần lật là lúc trang nghiêng vào: khi đó vòng của nó
  phủ gần hết cửa sổ. Khi dải màu chạy, một frame mất chưa tới 2 ms.

Nút đổi theme và con sóng, trang của ví dụ ở 1280×800, 1x, mỗi frame được renderer CPU vẽ lại toàn bộ trên bốn core, ms một frame, tất cả đo cùng lúc:

| | trung bình | tệ nhất |
|---|---|---|
| nút đổi theme, dải màu | 4.8 | 10.9 |
| con sóng từ nút đổi theme, sáng sang tối | 11.1 | 30 |
| con sóng từ nút đổi theme, tối sang sáng | 10.7 | 25 |
| vòng của nút hành động, sáng | 7.5 | 19 |
| vòng của nút hành động, tối | 7.3 | 17 |

- Các frame tệ nhất là lúc con sóng rời đi. Khi chỉ còn các cạnh, một frame mất dưới 4 ms; với vòng, dưới 8 rồi dưới 3.
- Con sóng chưa đạt 8 ms một frame. Lúc nó rời đi, thấu kính và lớp màu mỗi thứ phủ gần hết cửa sổ: trang bị bẻ cong, tách màu và làm mờ ở từng pixel.
- Thấu kính chỉ giữ phần nó dịch đi hoặc làm mờ, và 60 point nơi hai trang hòa vào nhau. Nó vẽ trên cả cửa sổ khi gom lại; ngoài ra chỉ gần mặt sóng, rộng bằng phần nó đọc.
- Lớp màu được vẽ theo ô 32 point ở nơi nó có thể hiện. Nó không đọc gì bên dưới (over shader không có `backdrop()`).
- Cả hai bản tương ứng trên CPU đều viết tay và vẽ thô (`cpu_coarse`). Bản tương ứng chạy ở mỗi pixel thứ tư theo cả hai chiều. Một pixel ở giữa là trung bình của các pixel quanh nó khi chúng khớp nhau, nếu không thì do bản tương ứng vẽ. Chúng khớp khi cách nhau trong 3 mức cộng phần dither của bản tương ứng (`ui.effect.coarseWithin`).
- Thấu kính đánh dấu phần trang bị bẻ cong mà gần như không mờ là sắc, lớp màu đánh dấu đường viền mảnh của nó; ở đó chúng được vẽ ở từng pixel.
- Chỗ trang bị làm mờ rộng, bốn lần đọc tách màu của thấu kính đọc các bản thô hơn của backdrop, chọn một lần cho cả bốn.

<a id="tests"></a>

## Test

```sh
cd plugins/liquid
zig build test     # widgets through ui.Tester, frames, damage, the shaders on Vulkan
```

Các test của lật trang theo dòng thời gian của nó qua `ui.Tester`, kiểm tra màu của dải, trang cũ bị chặn bấm, và so Vulkan với renderer CPU. Bản tám pixel của CPU khớp từng bit với bản một pixel. Bản viết tay của phần nghiêng lệch không quá một hai mức so với bản biên dịch.

Các test của con sóng giữ mô hình khớp với giá trị mà TypeScript của kit cho ra, và theo một lần lật và một vòng qua `ui.Tester`. Các dải của trang mới phải bám theo hình của mặt sóng. Bản viết tay được giữ sát bản biên dịch, và các ô được giữ sát bản phủ cả cửa sổ. Vulkan được so với bản biên dịch.
