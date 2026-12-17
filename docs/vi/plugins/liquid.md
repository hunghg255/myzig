# liquid

Kính lỏng cho native UI, học từ bộ liquid-glass của Bilal Abdullah Gürşen. Dùng nó cho kính biết chuyển động: tấm kính, card, badge, nút phồng lên dưới con trỏ, và một thấu kính trượt giữa các lựa chọn.

Thứ nằm dưới một tấm kính hiện xuyên qua nó:

- bị bẻ cong vào giữa gần vành, như nhìn qua mép một thấu kính dày;
- tách nhẹ thành các màu ở đó;
- được nhuộm màu và làm mờ;
- được chiếu sáng: một đường viền sáng hướng về nguồn sáng, một vệt tối bên trong nó, một lớp bóng sáng phía trên.

Package là `plugins/liquid` (module `liquid`). Xem [Plugin](../plugins.md) để thêm nó vào app. Ví dụ `liquid` (`zig build run-liquid`) có đủ mọi phần.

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

`liquid.apply(c, index, material, state)` biến box đang mở bất kỳ thành tấm kính. `liquid.State` chứa những gì thay đổi theo từng frame:

| Trường | Mặc định | |
|---|---|---|
| `glow` | 0 | độ sáng khi hover, từ 0 đến 1 |
| `press`, `press_at` | 0, (0, 0) | chớp sáng khi bấm, và vị trí trong box |
| `swell` | 1 | vành bẻ cong xa gấp bấy nhiêu lần |
| `light` | null | hướng ánh sáng, khi không lấy của chất liệu |

<a id="widgets"></a>

## Widget

| hàm | trả về | |
|---|---|---|
| `button(c, label, opts)` | `liquid.Button` | một viên thuốc phồng lên và chớp sáng |
| `card(c, style, opts)` | chỉ số của box | một tấm kính mờ, bán kính 28, padding 24; đóng bằng `c.end()` |
| `badge(c, label, opts)` | | một viên thuốc nhỏ có một chữ |
| `group(c, labels, chosen, opts)` | lựa chọn | một segmented control |

`liquid.Button` có `clicked`, `hovered`, `pressed` và `scale`, độ phồng ở frame này.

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
| một nút đang phồng, vẽ một phần | 0.8 |
| cả 20 tấm, vẽ toàn bộ | khoảng 14 |

Một effect có shader tốn trên CPU hơn một lớp blur đơn thuần: bản tương ứng của nó chạy cả chương trình, tám pixel một lúc. Scene hillclimb `liquid` đo điều này.

<a id="tests"></a>

## Test

```sh
cd plugins/liquid
zig build test     # widgets through ui.Tester, frames, damage, the shader on Vulkan
```
