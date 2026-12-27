<a id="rendering-native-ui"></a>

# Render native UI

Một view trở thành pixel như thế nào. Trang này gồm:

- pipeline dựng frame, dùng chung cho cửa sổ và `ui.Tester`;
- các instance mà mọi renderer vẽ;
- năm renderer: Metal, Direct3D 11, OpenGL, WebGL 2 và CPU, cùng renderer Vulkan offscreen;
- bản sao CPU (CPU twin) chứng minh chúng cho cùng kết quả;
- chữ và atlas, và surface của từng nền tảng.

Cách dùng native UI có trong [hướng dẫn native UI](ui/README.md). Render và hiệu năng nhìn từ phía app có trong [rendering](ui/rendering.md) và [performance](ui/performance.md). Quay lại [tổng quan](architecture.md).

<a id="one-frame"></a>

## Một frame

![Pipeline của native UI: surface của cửa sổ hoặc ui.Tester chạy view, layout và paint; damage giới hạn phần vẽ lại, và một renderer GPU hoặc CPU vẽ các instance.](../images/architecture-native-ui.svg)

Đọc các mũi tên từ nơi gọi frame qua build, layout và paint, rồi xuống renderer. `gpu.Instance` là giao ước vẽ dùng chung. Nhánh CPU còn cung cấp pixel tham chiếu cho các test GPU. Việc shape chữ diễn ra trong layout; glyph atlas được đọc trong paint.

`run` của `ui/frame.zig` dựng một frame. Surface của mọi cửa sổ và `ui.Tester` đều gọi nó, nên test thấy gì thì cửa sổ hiện đúng như thế:

1. **Build.** View (`ui.View`: một con trỏ và một hàm `build`) chạy với một `*ui.Context`.
   - Widget mở và đóng box (`Context.open`, `leaf`, `end`) thành một cây node phẳng cho frame này.
   - Chúng trả lời tương tác (bấm, hover, kéo, phím) theo layout của frame **trước**.
   - Widget nào làm đổi state của app thì đặt `c.changed`. Khi đó frame được build lại (`c.rebuild()`), tối đa bốn lượt, nên màn hình không bao giờ chậm hơn state.
   - Một box quên đóng sẽ panic, kèm số box còn mở.
2. **Layout** (`ui/layout.zig`). Flexbox chạy hai lượt:
   - `measure` đo box theo nội dung, từ dưới lên. Chữ được shape và xuống dòng ở đây, từ layout đã cache.
   - Chiều rộng và các chỗ xuống dòng của mỗi box chữ được giữ theo id qua các frame và so sánh, trong `layout_cache.zig`. Một box được đo lại ở cùng chiều rộng trong một frame thì giữ nguyên kết quả.
   - `arrange` đặt chúng từ trên xuống. Nó chia khoảng trống thừa cho các box grow và lấy bớt từ các box shrink, như CSS flexbox (`layout_flex.zig`). Nó căn baseline (`layout_baseline.zig`).
   - Box absolute, scroll view, grid (`grid_layout.zig`) và phải sang trái (`direction.zig`) được xử lý ở đây.
   - Một box bị box clip hoặc box cuộn để ngoài vùng nhìn, xa hơn một chiều dài vùng nhìn, vẫn giữ vị trí của nó, còn các box bên trong không được đặt chỗ và không được vẽ (`layout_cull.zig`). Chúng xử sự như box chưa layout. Box absolute hoặc bị dời chỗ, chữ selectable, scroll view, focus, overlay và box có input handler riêng sẽ ghim các box bao quanh. Khi bật công nghệ hỗ trợ, mọi box đều được layout.
   - Một hàng có chiều cao cố định và lấp đầy chiều rộng của cha được đo mà không cần các box bên trong. Các box đó được đo khi hàng được đặt chỗ, nên hàng ngoài vùng nhìn không bao giờ được đo (`layout_lazy.zig`). Hàng có chữ xuống dòng, grid và scroll view vẫn được đo cả.
   - Hình chữ nhật của mỗi node được ghi theo id cho tương tác ở frame sau.
3. **Paint** (`ui/paint.zig`). Cây đã layout trở thành các **instance** của renderer, theo thứ tự vẽ.
   - Instance là nền, viền, bóng, dãy glyph, icon, ảnh, gradient, hiệu ứng và mốc layer.
   - Mỗi instance có vùng clip của nó, kể cả clip bo góc. Box nằm ngoài vùng clip bị loại.
   - Box clip cắt các box con ở mép trong của viền, như CSS clip theo padding box. Bán kính của clip bo góc là bán kính của box trừ độ dày viền.
   - Độ dày viền được làm tròn theo pixel của thiết bị, ít nhất một pixel, nên viền 1 point vẫn sắc nét ở 1.25x và 1.5x.
   - Box có transform vẽ cây con trong không gian riêng của nó (`paint_xf.zig`). Gradient, transform và hiệu ứng thêm các hàng dữ liệu phía sau các instance.
   - Box tương tác ghi lại hình chữ nhật nhìn thấy được (`hit.zig`), kèm phép ánh xạ ngược cho box có transform. Nhờ đó con trỏ khớp với những gì được vẽ.
   - Box nào có **ink** nằm hẳn ngoài vùng clip thì bị bỏ qua cùng mọi thứ bên trong, như Blink và Flutter bỏ qua những gì ngoài cull rect. Một trang nghìn hàng bị clip chỉ vẽ các hàng đang thấy.
   - Ink là box nới rộng thêm phần bóng, blur, chữ và icon tràn ra ngoài, cộng với ink của các box bên trong. Nó được tính từ cây trong một lượt, từ sau ra trước.
   - Box có transform và chữ chọn được thì luôn được vẽ, ở đâu cũng vậy. Không gì bị bỏ qua khi transition đang di chuyển box, hoặc khi có webview.
   - `tests_paint_cull.zig` kiểm tra rằng các instance đúng bằng các instance vẽ khi không bỏ qua gì.
   - Nếu một atlas đầy và bị reset trong lúc paint, frame được paint lại.
4. **Commit.** Thứ đang nằm dưới con trỏ được cập nhật theo các hit mới. Nếu nó đổi trong khi con trỏ đứng yên, `Result.hot_changed` yêu cầu thêm một frame.

Những gì view truyền vào được đọc ở các giai đoạn sau, khi view đã return:

- shape và xuống dòng chữ trong layout;
- glyph của chữ trong paint;
- cây accessibility sau cả hai.

Vì vậy `Context.leaf` chép chuỗi và span của box chữ vào arena của frame (`c.alloc()`, reset khi frame sau bắt đầu). `access.describe` cũng chép chuỗi của nó. Giải phóng các chuỗi đó trong view, kể cả giữa hai widget hiển thị chúng, không thể khiến layout đọc vùng nhớ đã giải phóng (`tests_frame_strings.zig`).

Việc chép tốn 0,04 đến 0,06 ms mỗi frame cho mỗi nghìn box chữ trong các cảnh của hill climb.

Mọi thứ khác mà node trỏ tới phải sống đến khi frame được vẽ: byte của ảnh, tên icon, gradient, path của canvas. App giải phóng dữ liệu này sau frame (một frame sau, hoặc ở event kế tiếp). Hoặc app giữ bản cũ thêm một lần cập nhật.

`c.stats` (`ui.FrameStats`) ghi số mili giây của từng giai đoạn, số lượt, số node và số instance. Inspector và hill climb đọc nó.

Frame chỉ chạy khi có thứ yêu cầu:

- input;
- đổi kích thước;
- thay đổi từ ngoài view: `Window.redraw()`, gọi trên main thread, cho state bị đổi bởi timer hay output của một process;
- một animation đang chạy (`c.animating`, do `Context.animate` và motion đặt).

Một frame chỉ do track xin là **motion frame** (`frame_motion.zig`). Nó giữ cây của frame trước, ghi giá trị của track ở thời điểm của nó, rồi chạy paint và commit: không build, không layout. `c.stats.cause` cho biết vì sao mỗi frame chạy. Xem [Chuyển động](ui/motion.md#tracks).

Khi rảnh, cửa sổ không vẽ gì. `tests_idle.zig` hover một nút có tooltip, bấm, bật tắt, gõ phím, rời một trường, chuyển sang giao diện tối và đổi kích thước. Sau mỗi bước, nó kiểm tra ba điều:

- cửa sổ đã ổn định không animate gì;
- nó không xin thêm frame nào;
- một frame có build thì cũng không vẽ gì.

Khi cửa sổ không có phần nào đang hiện, các frame không do input yêu cầu sẽ chờ đến khi có phần hiện ra. Trình duyệt cũng không vẽ gì cho cửa sổ khuất tầm nhìn.

- Không hiện nghĩa là bị che khuất, ở Space khác hoặc thu nhỏ trên macOS. Trên Windows là thu nhỏ hoặc bị ẩn.
- Các frame đó là của display link, nhịp refresh hay timer animation, yêu cầu từ bên ngoài, và đổi kích thước.
- Input vẫn build một frame, chẳng hạn phím gõ vào key window đang bị cửa sổ khác che.

<a id="instances"></a>

## Instance

`ui/gpu.zig` là giao ước giữa paint và mọi renderer. Một frame là một mảng `gpu.Instance`, mỗi phần tử là một quad:

```zig
pub const Instance = extern struct {
    rect: [4]f32,
    color: [4]f32,
    border_color: [4]f32 = .{ 0, 0, 0, 0 },
    uv: [4]f32 = .{ 0, 0, 0, 0 },
    clip: [4]f32 = .{ -1e6, -1e6, 1e6, 1e6 },
    radius: f32 = 0,
    border_width: f32 = 0,
    kind: f32 = 0,
    clip_round: f32 = 0,
};
```

`kind` (`gpu.Kind`) cho biết quad là gì:

| `kind` | |
|---|---|
| `quad` | hình chữ nhật bo góc có viền |
| `text` | một glyph hoặc icon lấy từ glyph atlas |
| `shadow` | Gaussian blur của một box bo góc, như GPUI vẽ |
| `image` | lấy từ image atlas |
| `effect` | mốc của một backdrop effect |
| `gradient` | một gradient |
| `layer`, `layer_end` | một nhóm bị blur hoặc làm mờ dần |
| `trailer` | trỏ tới các hàng dữ liệu |

Các bit cao của `kind` mang số hàng của một transform. `gpu.Frame.of(instances)` tách các instance cần vẽ khỏi các hàng dữ liệu xếp sau chúng; instance `trailer` cuối cùng trỏ tới các hàng đó. Renderer vẽ một frame bằng một lệnh instanced draw. Nó chỉ tách lệnh ở hiệu ứng và layer.

**Góc liên tục.** `radius` âm yêu cầu góc liên tục (`Style.corners`, `raster_corner.zig`, theo mygo: đường cong của Core Animation). Một `clip_round` tạo bởi `gpu.clipContinuous` yêu cầu điều đó cho vùng clip: các bit góc cộng 16.

- Mọi renderer tính đường cong bằng cùng một phép tính, các hàm `cont_*` của shader.
- Đường cong chỉ áp dụng trong box của góc: `extent` lần bán kính tính từ góc. Ngoài đó là khoảng cách tới cạnh gần nhất, như góc vuông.
- Mép của nó được làm mượt theo gradient của giá trị, tính bằng hiệu số cách nhau một phần mười sáu pixel.
- Các hàng của bóng bị blur được thu hẹp ở chỗ có đường cong, tìm bằng regula falsi.

<details>
<summary>Nine-patch cho bóng lớn</summary>

Các renderer GPU cắt bóng lớn có góc liên tục thành nine-patch (`gpu_corners.zig`, theo commit 8b35d8e và 3e9f9c6 của mygo):

- Các dải hàng đi qua góc được vẽ nguyên dạng ở hai đầu, và vẽ như bản sao góc vuông ở giữa.
- Dải nằm giữa chúng được vẽ như bản sao góc vuông. Bản sao này tính ra đúng những giá trị đó mà không cần tìm kiếm.
- Một dải chỉ được cắt khi pixel của bản sao tiết kiệm hơn chi phí các mảnh (mỗi mảnh một instance).

Renderer CPU vẽ nguyên khối; pixel của nó vẫn giống hệt.

</details>

<a id="the-renderers"></a>

## Các renderer

| renderer | file và shader | ở đâu |
|---|---|---|
| Metal | `ui/metal.zig`, `shader.metal`, hiệu ứng trong `metal_fx.zig`/`metal_fx.metal` | macOS, vẽ vào một `CAMetalLayer` do native view chứa |
| Direct3D 11 | `ui/d3d11.zig`, `d3d11.hlsl` (biên dịch trước thành `d3d11.cso`), `d3d11_fx.*` | Windows, vẽ vào một flip sequential swap chain |
| OpenGL | `ui/gl.zig`, `gl.glsl`, `gl_fx.*`, nạp qua `gl_api.zig` (libepoxy) | Linux, trong một GtkGLArea (`gl_gtk.zig`); OpenGL 3.3 core hoặc ES 3.0 |
| WebGL 2 | `ui/webgl.zig`, `webgl_shaders.zig` (`gl.glsl` dưới dạng GLSL ES 3.0) | trình duyệt; context nằm trong `web/host_gl.js` |
| CPU | `ui/raster.zig`, `raster_lanes.zig`, `raster_fill.zig`, `raster_shadow.zig`, `raster_xf.zig`, `raster_fx.zig`, `raster_pool.zig`, `raster_sched.zig` | mọi nơi: phương án dự phòng, `ui.Tester` ngoài macOS, bản tham chiếu |

Mỗi renderer GPU dùng một pipeline. Nó upload các instance của frame và các hàng atlas đã đổi từ lần trước (`dirty`). Rồi nó vẽ các instance trong một lệnh. Metal và Direct3D 11 đưa ảnh thẳng vào texture, không giữ bản sao image atlas trong bộ nhớ.

Hiệu ứng và layer bị blur cần những gì đã vẽ trước đó. Tại một mốc `effect`, renderer:

1. đọc các pixel quanh hình;
2. blur chúng (`backdrop.zig`): thu nhỏ lấy trung bình cho blur lớn, rồi Gaussian theo hàng và cột (của CPU ở `raster_effects.zig`);
3. vẽ box từ các pixel đó, qua shader của hiệu ứng hoặc giữ nguyên.

`d3d11.cso` là HLSL được biên dịch trước bằng `zig run src/ui/d3d11_gen.zig`. Chạy lệnh này trên Windows sau khi sửa shader. Nhờ vậy cửa sổ mở ra mà không phải nạp trình biên dịch shader. File bắt đầu bằng hash của mã nguồn. Renderer nào có hash nhúng khác với mã nguồn thì biên dịch mã nguồn lúc khởi động.

<a id="drawing-only-what-changed"></a>

### Chỉ vẽ phần thay đổi

Frame nào chỉ đổi một phần nhỏ của cửa sổ thì chỉ vẽ các pixel có thể khác frame trước. Ví dụ con trỏ nhập liệu nhấp nháy, spinner quay, nút dưới con trỏ chuột. Phần còn lại giữ nguyên. Cách này theo `scene.Differ` của mygo (`ui/damage.zig`).

- `Differ` so sánh instance của frame này với frame trước, từ cả hai đầu.
- Các instance khác nhau đánh dấu hỏng (damage) các pixel chúng đã vẽ và sẽ vẽ. `boundsOf` cho ra bounds của renderer CPU, thêm hai pixel cho quad của GPU, thêm năm khi có transform.
- Instance được so sánh kèm các hàng dữ liệu chúng đọc (của transform, gradient, hiệu ứng), dù các hàng đó nằm ở đâu.
- Ảnh được tính là đã đổi khi image atlas đổi.
- Frame được vẽ toàn bộ nếu đổi kích thước, scale hay màu nền, hoặc sau khi glyph atlas bị làm rỗng (`Atlas.resets`).
- Hiệu ứng và layer bị blur đọc những gì nằm dưới chúng. Vùng nào chạm một hiệu ứng sẽ nới rộng thêm toàn bộ phần hiệu ứng đọc (`grow`, đến điểm bất động). Nhờ vậy hiệu ứng không đọc gì của frame trước.
- Khi vẽ một phần, frame chỉ vẽ các hiệu ứng và layer trong vùng của nó (`Markers`).
- Renderer GPU chỉ nhận các instance có thể chạm vào vùng đó (`Differ.visible`), cùng mọi marker và các row. Frame có ít hơn 32 instance được gửi cả.
- Quá nửa cửa sổ thì frame được vẽ toàn bộ.
- `MYZIG_PARTIAL=0` vẽ toàn bộ mọi frame.

Khi vẽ một phần, mọi pixel giống hệt từng byte so với vẽ toàn bộ frame. `damage_test.zig` vẽ các frame ngẫu nhiên với mọi loại instance thay đổi qua từng frame, theo cả hai cách. Nó chạy trên CPU và với từng renderer GPU.

| renderer | đích giữ frame trước | vẽ một phần |
|---|---|---|
| CPU | pixel của cửa sổ | trong tối đa tám hình chữ nhật rời nhau (`raster.drawPart`), mỗi dải được clip theo chúng |
| Direct3D 11 | swap chain, flip *sequential*: khi một frame được present với vùng nó vẽ làm dirty rectangle (`Present1`), DXGI lấp phần còn lại của buffer từ frame present trước đó | dùng scissor, xóa bằng một quad đặc màu của frame (`damage.clearQuad`); frame không đổi gì thì không present |
| OpenGL | framebuffer của GtkGLArea, GTK giữ nó giữa các lần render nhưng tạo mới khi cấp phát lại vùng (`Gpu.invalidate`) | scissor test, `glClear` cũng tuân theo |
| WebGL 2 | canvas, với `preserveDrawingBuffer` | scissor test, như OpenGL |
| Metal | các drawable của layer, mỗi cái giữ frame đã vẽ vào nó vài frame trước: `damage.Ages` lưu theo texture của drawable (được retain để không cái nào khác lấy địa chỉ đó) những gì đã đổi kể từ đó | các pass nạp drawable, dùng scissor, xóa bằng quad; frame không đổi gì thì không lấy drawable |

Số đo, tính bằng ms mỗi frame: vẽ một phần (vẽ toàn bộ).

| cảnh | con trỏ nhập liệu nhấp nháy | spinner |
|---|---|---|
| cửa sổ 2560 × 1600, 108 thẻ, Intel Iris Xe: CPU | 0,15 (9,3) | 0,34 (10,4) |
| như trên, Direct3D, vẽ xong hẳn | 0,64 (5,6) | 0,78 (6,0) |
| cảnh `caret` và `spinner` của hill climb (900 × 640 ở 2x): CPU | 0,07 (6,7) | 0,19 (6,8) |
| như trên với `--gpu`: thời gian GPU của Direct3D | 0,02 (2,2) | 0,03 (2,2) |

Các pass của hiệu ứng và layer bị blur vẽ qua các texture được giữ từ frame này sang frame khác theo kích thước. Đó là `Pool` trong `d3d11_fx.zig`, `gl_fx.zig` và `metal_fx.zig`, theo effect layer của mygo.

- Hiệu ứng có box di chuyển sẽ đọc qua texture của frame trước, thay vì tạo texture mới.
- 40 frame của một hiệu ứng và layer di chuyển tạo ra 13 texture, không phải 240.
- Texture không frame nào dùng trong 120 frame thì bị bỏ.

<a id="falling-back-to-the-cpu"></a>

### Chuyển sang CPU

Renderer GPU không khởi động được thì cũng không bao giờ ngăn cửa sổ hiện ra. Các frame đó được vẽ trên CPU:

- **Windows**: một thread tạo device Direct3D. Trong lúc đó các frame đầu của cửa sổ được vẽ trên CPU và GDI hiển thị chúng. Sau đó main thread tạo swap chain (`Startup` trong `windows/surface_present.zig`), và frame tiếp theo present qua nó. Nếu không có device hay swap chain, GDI tiếp tục hiển thị pixel của renderer CPU (`windows/surface.zig`). Với Basic Render Driver của Microsoft cũng vậy: Windows đưa nó ra như một GPU khi máy không có driver đồ họa.
- **Linux**: khi không có OpenGL, một GtkDrawingArea và cairo hiển thị chúng. Tức là không có libepoxy, không có GL context, hoặc renderer bị lỗi. `MYZIG_GPU=0` giữ frame trên CPU. `MYZIG_GPU=1` dùng OpenGL kể cả trên llvmpipe của Mesa, vốn bị bỏ qua vì chậm hơn renderer CPU của myzig.
- **Trình duyệt**: khi không có WebGL 2, một canvas 2D hiển thị chúng.

<a id="the-cpu-renderer"></a>

### Renderer CPU

`raster.zig` vẽ đúng các instance mà `shader.metal` vẽ, vào bộ nhớ: BGRA, premultiplied, giá trị mã hóa sRGB được blend như GPU blend.

- Frame được vẽ theo dải 64 hàng. Khi frame lớn, nhiều core lần lượt nhận các dải.
- Mỗi pixel giống hệt khi vẽ riêng nó, nên các dải có thể vẽ theo thứ tự bất kỳ.
- Các core là thread của `raster_pool.zig`. Chúng khởi động khi một frame cần lần đầu, rồi chờ trên futex giữa các frame. Khởi động thread mỗi frame tốn ngang vẽ một frame nhỏ.
- Frame được chia cho nhiều core khi mỗi core có khoảng 2¹⁸ pixel việc.
- Frame có effect dùng shader là một job (`raster_sched.zig`, `Shader.cpu_frame`).
- Bước xóa bỏ qua các pixel mà instance đầu tiên tô kín, bất kể bên dưới là gì, để không ghi hai lần. Điều này áp dụng khi instance đó là quad đặc không bị clip góc, như nền cửa sổ (`Frame.clearRows`, `raster_fill.zig`).
- Trong một instance, phần giống nhau dọc một hàng hay một cột chỉ tính một lần. Vùng tô đặc được copy, texel rỗng được bỏ qua.
- `raster_lanes.zig` tính tám pixel một lúc.
- Mỗi đường tắt cho đúng giá trị của đường tổng quát.

<a id="vulkan-offscreen-experimental"></a>

### Vulkan (offscreen, thử nghiệm)

`ui/vk.zig` vẽ cùng các frame đó qua Vulkan. Chỉ test dùng nó, trừ khi app được build với `-Dvulkan=true` (bên dưới), nên app mặc định không phình ra. Kế hoạch ở [RFC](../../rfc/vulkan.md).

- API giống `gl.zig`: `drawPart` nhận target, và `drawOffscreen` trả về pixel.
- Chỉ Linux và Windows. Vulkan được nạp lúc chạy, không dùng C (`vk_api.zig`). macOS, web và máy không có driver trả về `error.Unsupported`.
- Target là `B8G8R8A8_UNORM`, hàng từ trên xuống, không lật y.
- `-Dvulkan=true` (mặc định false, `build_options.vulkan`) làm cửa sổ native UI trên Linux vẽ bằng nó (`linux/surface_vk.zig`):
  - GTK không có surface Vulkan, nên cửa sổ là một GtkDrawingArea. Mỗi frame được vẽ vào một target rồi đọc ngược về, và cairo hiện các pixel đó, như với renderer CPU.
  - Frame vẽ theo từng phần: target giữ frame trước và chỉ hình chữ nhật thay đổi được vẽ đè lên (`damage.zig`). Chỉ hình chữ nhật đó được đọc ngược. Frame không đổi gì thì không được vẽ.
  - Các hàng thay đổi của atlas, việc vẽ và việc đọc ngược đi chung một lần submit (`drawInto`), nên CPU chỉ chờ GPU một lần.
  - Mỗi cửa sổ có một thiết bị Vulkan riêng. Không có driver thì cửa sổ vẽ như khi không có option (OpenGL, không thì CPU), quyết định lúc tạo cửa sổ.
  - `MYZIG_RENDERER=cpu` hoặc `gl` giữ cửa sổ khỏi Vulkan.
  - Windows vẫn dùng Direct3D 11. Hiện qua swap chain (Windows) và không đọc ngược (Linux) còn phải làm.
- Hiệu ứng và layer bị blur chạy được. Các pass hiệu ứng không bị clip theo part, giống OpenGL và CPU.
- Shader của hiệu ứng vẽ từ SPIR-V làm sẵn từ trước (`effect.Shader.spirv`). Không có nó, hiệu ứng được vẽ như hiệu ứng thường.
- `ui.effect.vulkan` cho biết shader có mang SPIR-V không: bản build Vulkan trên Linux và test. Hiệu ứng của riêng bạn dùng nó để chỉ nhúng SPIR-V khi cần, nên app khác không phải giữ nó. Plugin glass làm vậy (`glass.spv`, build lại bằng `zig build vk-shaders` trong `plugins/glass`).
- Shader ZSL và shader box sinh SPIR-V ngay lúc Zig compile, trong bản build Vulkan và test (`ui/shader/spirv.zig`). Không cần chạy công cụ ngoài nào.
- Module đó là module của hiệu ứng thường (`vk_fx_effect.spv`), với `effect_color` được thay bằng các hàm của shader. Pass bao quanh chúng là output của glslang từ `gl_fx.glsl`, nên khớp với OpenGL.
- Tham số hiệu ứng nằm trong một uniform buffer, set 1, vì push constant đã đầy. Module của một shader rộng bắt đầu từ `vk_fx_effect_wide.spv`.
- Bộ nhớ được cấp phát con (`vk_alloc.zig`): buffer hoặc image lấy một đoạn của block 16 MiB, nên không bao giờ chạm giới hạn số lần cấp phát của thiết bị (thường 4096).
  - Buffer và image có block riêng, nên `bufferImageGranularity` không bao giờ áp dụng. Block host là coherent và được map liên tục.
  - Tài nguyên lớn hơn 4 MiB có block riêng. Block rỗng được giải phóng, trừ một block cho mỗi loại bộ nhớ và mỗi kiểu.
  - Command pool được reset cả pool, không reset từng buffer.

| File | Chứa |
|---|---|
| `ui/vk_api.zig`, `vk_types.zig`, `vk_structs.zig`, `vk_pipeline.zig` | bộ nạp, cùng các type và hàm Vulkan được dùng |
| `ui/vk.zig`, `vk_setup.zig`, `vk_mem.zig` | renderer, device và pipeline của nó, buffer và image |
| `ui/vk_alloc.zig` | bộ nhớ thiết bị theo block, một đoạn cho mỗi buffer và image |
| `ui/vk_fx.zig`, `vk_fx_setup.zig` | hiệu ứng và layer bị blur |
| `ui/vk.glsl`, `vk_fx.glsl` | các shader, dùng chung mã nguồn với `gl.glsl` và `gl_fx.glsl` qua `VK_BACKEND` |
| `ui/vk_effect.glsl` | pass hiệu ứng mà GLSL của shader hiệu ứng được biên dịch qua |
| `ui/shader/spirv.zig`, `spirv_fn.zig`, `spirv_expr.zig` | SPIR-V của ZSL: đọc module của hiệu ứng thường, rồi sinh các hàm của shader vào đó |
| `ui/vk_spv/*.spv`, `vk_shaders.zig` | SPIR-V, được commit và nhúng vào |
| `ui/testdata/tint*` | GLSL của hiệu ứng dùng trong test và SPIR-V của nó |

Để đổi shader, sửa GLSL rồi chạy `zig build vk-shaders`. Lệnh này cũng build lại SPIR-V của hiệu ứng dùng trong test. Lệnh cần `glslangValidator` và `spirv-val` trong `PATH`. Build thường không cần, vì nó nhúng SPIR-V đã commit.

`ui/vk_test.zig` so renderer với CPU, như `gl_test.zig`. Test chạy trên lavapipe, driver Vulkan chạy bằng CPU của Mesa, và bỏ qua nếu không có driver.

```sh
apt-get install mesa-vulkan-drivers
VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation zig build test   # optional
```

Dòng thứ hai bật validation layer của Khronos, gồm cả sync validation. Test đã chạy với nó và báo 0 lỗi.

Hạn chế:

- Chưa chạy trên Windows hay GPU thật.
- Chưa có swapchain: cửa sổ chưa vẽ bằng nó.

<a id="the-cpu-twin"></a>

## Bản sao CPU

Renderer CPU là bản tham chiếu mà mọi renderer GPU phải khớp. Mỗi shader được viết để tính, trên từng pixel, đúng những gì `raster.zig` tính, bằng cùng phép tính:

- bounds của instance được làm tròn cùng một cách;
- gradient khoảng cách chính xác thay vì `fwidth`;
- texture được lọc thủ công từ texel, với trọng số độ chính xác đầy đủ.

Test render cùng các frame theo cả hai cách rồi so sánh, sai lệch chỉ trong một hai mức làm tròn của blend:

| test | so sánh |
|---|---|
| `ui/tests_raster.zig` | renderer CPU với Metal (macOS): widget, chữ, icon, viền, góc bo và clip, bóng, một ảnh |
| `ui/d3d11_test.zig` | Direct3D 11 offscreen (đọc ngược một texture) với CPU; bỏ qua nếu không có GPU |
| `ui/gl_test.zig` | OpenGL 3.3 và ES 3.0 offscreen (EGL không có surface, `gl_offscreen.zig`; llvmpipe của Mesa không cần GPU) với CPU |
| `ui/gl_gtk_test.zig` | nhánh GtkGLArea |
| `ui/vk_test.zig` | Vulkan offscreen với CPU trên lavapipe, gồm hiệu ứng và part; bỏ qua nếu không có driver |
| `ui/gpu_fx_test.zig` | mọi renderer GPU với CPU trên đường tổng quát: transform ngẫu nhiên mọi loại, gradient, backdrop effect thường và có shader, layer bị blur, trong frame widget và frame ngẫu nhiên |
| `ui/shader/tests_gpu.zig` | shader của `ui.shader` trên từng GPU với bản sao CPU của chúng |
| `ui/shader/tests_spirv.zig` | SPIR-V của ZSL được `spirv-val` kiểm tra, và từng shader test trên Vulkan so với bản sao CPU của nó |
| `ui/damage_test.zig` | frame vẽ một phần với frame vẽ toàn bộ, từng byte: CPU, Direct3D 11 (một texture, và swap chain của một cửa sổ ẩn), OpenGL 3.3 và ES 3.0 |

`ui.gpu_testing` export `gpu_fx_test.zig`, để plugin giữ hiệu ứng của mình theo cùng chuẩn. Shader của plugin glass có bản sao CPU phải vẽ ra đúng các pixel đó, và test của nó vẽ các tấm kính trên Vulkan rồi so với renderer CPU (trung bình 0,0006, lệch nhất 1 mức).

Shader do app viết cũng theo quy tắc này: `ui.shader`, các file như `examples/*/*.zsl`. Một ngôn ngữ nhỏ theo cú pháp Zig (`ui/shader/parse.zig`) được biên dịch lúc compile time thành:

- HLSL;
- GLSL (3.3, ES 3.0, WebGL 2);
- Metal;
- một bản sao CPU bằng mã Zig (`shader/cpu.zig`) mà renderer CPU và `ui.Tester` chạy.

Xem [shaders](ui/shaders.md).

Canvas (`ui.canvas`) và ảnh SVG được rasterize trên CPU vào image atlas (`canvas_render.zig`, `path_raster.zig`). Bộ rasterize dùng cách tích lũy, theo font-rs, hỗ trợ cả hai fill rule. Sau đó mọi renderer vẽ atlas như vẽ `ui.image`, nên ở đâu chúng cũng trông giống nhau.

<a id="text"></a>

## Chữ

`ui/text.zig` chọn hệ thống chữ lúc compile time:

- **CoreText** trên macOS (`text_mac.zig`, `atlas.zig`). Hệ thống lo font, shape và rasterize glyph, vào một texture atlas R8. ASCII in được đi qua một đường tắt chính xác (`shaper.zig`), được test với chính cách shape của CoreText.
- **TrueType của myzig** ở mọi nơi khác, và trên macOS khi dùng `-Dportable=true` (`text_tt.zig`, `ui/tt/`):
  - `tt/fontdb.zig` tìm các font đã cài một lần, theo family, weight, nghiêng và độ rộng. Font được nạp khi dùng lần đầu. Ký tự thiếu sẽ tìm trong các family dự phòng, rồi đến bất kỳ face nào.
  - `tt/font.zig` đọc file font.
  - `tt/raster.zig` biến outline thành coverage.
  - `atlas_tt.zig` giữ glyph trong một ảnh mỗi texel một byte trong bộ nhớ. Renderer CPU lấy mẫu từ nó, renderer GPU upload nó.
  - Nơi có engine shape chữ (DirectWrite, HarfBuzz), chữ đơn giản không cần qua engine (`text_simple.zig`). Glyph, advance và kerning của từng cặp được học từ engine một lần. Ký hiệu có glyph phụ thuộc vào thứ cách nó một dấu cách được học cùng hai ký tự mỗi bên.
  - Icon là icon nét do myzig vẽ (`icons.zig`) thay cho SF Symbols.
  - Trên trình duyệt, font đi kèm trang web ([browsers](browsers.md)).

Cả hai có cùng giao diện: font, layout đã shape và xuống dòng được cache qua các frame, con trỏ nhập liệu, và glyph atlas.

- Mỗi glyph được rasterize một lần cho mỗi font và mỗi phần tư pixel vị trí ngang, ở scale của màn hình.
- Chúng được xếp theo kiểu shelf packing.
- Atlas đầy thì lớn lên, rồi reset, và frame được paint lại.

Ảnh (`ui.image`) được giải mã một lần:

- ImageIO trên macOS; Windows Imaging Component rồi tới `png_decode.zig` trên Windows; `png_decode.zig` ở nơi khác.
- Ảnh từ 512×512 pixel trở lên được giải mã ở một luồng riêng, trên bản sao của dữ liệu. Các frame tiếp tục được yêu cầu cho tới khi giải mã xong.
- Mỗi ảnh được thu nhỏ theo cạnh nó được hiển thị (`fitSide`: 128 tới 1024 pixel) và giữ dưới một key riêng cho cạnh đó (`sideKey`).
- Ảnh được xếp vào một atlas BGRA (`images.zig`). Atlas đầy thì được làm rỗng và xếp lại.

<a id="surfaces"></a>

## Surface

Surface nối một cửa sổ với native UI của nó. Nó đổi event của nền tảng thành `ui.Input`, chạy frame khi cần, và present chúng.

| nền tảng | surface | present bằng | nhịp frame theo |
|---|---|---|---|
| macOS | `ui/surface.zig`: một NSView chứa Metal layer, NSTextInputClient (`textinput.zig`) | Metal | display link của view, khi có thứ đang animate; bỏ qua khi cửa sổ bị che khuất |
| Linux | `linux/surface.zig` | GtkGLArea (OpenGL), không thì GtkDrawingArea và cairo | frame clock của GTK (một tick callback) |
| Windows | `windows/surface.zig` | swap chain Direct3D 11, không thì GDI | nhịp refresh của màn hình khi có thứ đang animate, không thì timer 16 ms ([nhịp frame](architecture-pacing.md)); `WM_FRAME` cho yêu cầu từ bên ngoài; frame latency object của swap chain (`surface_present.zig`) |
| Trình duyệt | `web/surface.zig` | WebGL 2, không thì canvas 2D | `requestAnimationFrame`, gọi một lần cho mỗi frame cần vẽ |

Tất cả đều vẽ theo scale của màn hình: Retina, DPI theo từng màn hình, device pixel ratio. Tất cả đều đưa chữ từ bộ gõ (input method) vào trường đang focus.

**Windows.** Một frame chờ sẵn trước màn hình, và `Present` không bao giờ chặn main thread vì nó, theo mygo.

- Swap chain có một frame latency object (`FRAME_LATENCY_WAITABLE_OBJECT`, `SetMaximumFrameLatency(1)` trên `IDXGISwapChain2`). DXGI báo hiệu nó khi màn hình nhận một frame.
- Frame chỉ present sau khi chờ trên object thành công: đó là token của lần chờ.
- Frame vẽ xong khi object chưa báo hiệu thì chờ (`pending`). Một thread chờ trên object rồi post `WM_PRESENT`, lúc đó frame mới present.
- Trong lúc chờ, frame của nhịp refresh hay timer animation không được build. Frame do input vẽ vào frame đang chờ, và frame đó present với vùng dirty là hợp các vùng của chúng.
- Frame của thao tác đổi kích thước present ngay.
- Mỗi lần present lấy một token, nên bộ đếm của object luôn bằng số frame màn hình có thể nhận.
- Khi mất device (cập nhật driver chẳng hạn), frame được vẽ trên CPU. Một frame sau đó tạo lại Direct3D: sau 0,5 giây, rồi lâu hơn sau mỗi lần, nhiều nhất năm lần (`ui/gpu_retry.zig`).

**macOS.** Main thread không bao giờ bị chặn trong `-[CAMetalLayer nextDrawable]`, theo mygo. Lời gọi đó chờ khi mọi drawable của layer đang bận. Màn hình giữ chúng đến các lần refresh sau. Nên frame nối tiếp frame khác sẽ chờ gần hết một lần refresh, với input xếp hàng phía sau.

- Sau mỗi frame được present, ngay khi vẽ xong, một serial dispatch queue lấy drawable cho frame sau. Queue chạy ở độ ưu tiên của main thread (user interactive).
- Drawable được đặt vào một mailbox một chỗ (`ui/metal_present.zig`). Queue post thông báo hoàn tất về main queue.
- Frame do input đến trong lúc đó được build ngay: xử lý input, layout, paint. Phần vẽ thì chờ.
- Khi drawable đã đến, main thread vẽ các instance của surface ở trạng thái lúc đó (`wake`, `drawableCame` của surface). Frame giống frame trước thì không vẽ gì.
- Tick của display link không build frame khi đang lấy drawable (`Renderer.ready`). Frame tiếp theo được build khi drawable đến, display link vẫn tick trong lúc đó.

<details>
<summary>Các thread, khi layer thay đổi, và giải phóng</summary>

Các thread chỉ dùng chung một thứ. Queue ghi drawable vào mailbox, rồi post thông báo hoàn tất. Main thread chỉ đọc nó trong thông báo đó, hoặc sau `settle`, hàm chờ queue (`dispatch_sync_f`). Cả hai cách đều bảo đảm lần ghi xảy ra trước lần đọc. Mọi thứ khác thuộc về main thread: đang lấy, đang cần, số thông báo hoàn tất.

Trước khi layer thay đổi, main thread settle lần lấy drawable và nhả drawable ra. Thay đổi gồm kích thước drawable, định dạng của chúng, present cùng transaction, và giải phóng renderer. Frame present cùng transaction (của thao tác live resize) tự lấy drawable trên main thread, như frame đầu tiên.

Presenter bị giải phóng khi còn thông báo đã post thì tự giải phóng khi thông báo cuối chạy, nên không thông báo nào chạm vùng nhớ đã giải phóng. Lần lấy có thông báo đến sau `settle` được tính là cũ và không kết thúc lần kế tiếp. Giao thức này được test với một layer và queue giả (`ui/metal_present_test.zig`).

</details>

**Độ trễ input** là thời gian từ khi event đến tới khi frame thể hiện nó lên màn hình. `tools/inputlatency` đo nó (xem README của nó), theo mygo.

- Nó đo gõ phím, scroll, kéo và animation trong một cửa sổ nó tự mở.
- Nó chia thời gian thành: chờ main thread, xử lý, đến lúc present, và đến lúc lên màn hình.
- Nó cũng báo về thời gian main thread chờ drawable, và tỷ lệ lần refresh có frame mới.
- Nó tự tạo input vào cửa sổ của mình, nên phải do người chạy. Agent chỉ build và test nó.

Accessibility là một cây riêng dựng từ frame (`ui/access_tree.zig`), cung cấp theo từng nền tảng:

- NSAccessibility (`access_mac.zig`);
- AT-SPI qua D-Bus (`linux/atspi*.zig`);
- UI Automation (`windows/uia*.zig`).

Xem [accessibility](ui/accessibility.md).
