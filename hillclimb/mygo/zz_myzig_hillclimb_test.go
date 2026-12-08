//go:build myzig_hillclimb

// Copied into mygo's ui package by myzig's hill-climb tool (tag
// myzig_hillclimb). It runs the scenes of hillclimb/src/scenes.zig with
// mygo 1.0's engine, without a window: each view runs once, as a 1.0 view
// does, and binds what changes to a signal of the frame (hcTick), which
// the test sets before each frame, as an app's state changing. A Tester
// lays out and paints each frame into a scene, then mygo's Metal renderer
// draws it into a texture (its CPU renderer into memory where there is no
// Metal: zz_myzig_hillclimb_other_test.go). Nothing shows on screen.
package ui

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/internal/scene"
	st "github.com/egoist/mygo/style"
)

// hcRenderer draws each frame's scene, timed: the CPU time of encoding it
// (or of drawing it, on the CPU) and the GPU's time, if any.
type hcRenderer interface {
	frame(sc *scene.Scene) (encode, gpu time.Duration, err error)
	release()
}

// hcTick is the frame being measured, which the scenes' bindings read.
var hcTick = NewSignal(0)

func hcFrameOf() int     { return hcTick.Get() }
func hcTimeOf() float32  { return float32(hcTick.Get()) / 120 }
func hcInt(i int) string { return strconv.Itoa(i) }

func hcView(name string) func() {
	switch name {
	case "boxes":
		return hcBoxes
	case "text":
		return hcText
	case "scroll", "kept_scroll":
		// mygo's views are all retained: the same rows.
		return hcScroll
	case "layout":
		return hcLayout
	case "list":
		return hcList
	case "rows_hover", "rows_filter", "rows_sort", "rows_search", "rows_page":
		return hcRowsView(strings.TrimPrefix(name, "rows_"))
	case "kept_hover", "kept_filter", "kept_sort", "kept_search", "kept_page":
		// mygo's views are all retained: the same rows.
		return hcRowsView(strings.TrimPrefix(name, "kept_"))
	case "memo_hover", "memo_filter", "memo_sort", "memo_search", "memo_page":
		return hcRowsView(strings.TrimPrefix(name, "memo_"))
	default:
		return hcDashboard
	}
}

func hcBoxes() {
	Column().Style(st.Width(st.Fill), st.Height(st.Fill), st.Padding(10), st.Gap(4)).Children(func() {
		for r := 0; r < 20; r++ {
			Row().Style(st.Gap(4)).Children(func() {
				for col := 0; col < 30; col++ {
					i := float32(r*30 + col)
					Box().Style(st.Width(24), st.Height(24), st.Radius(6),
						st.Shadow(st.BoxShadow{Y: 2, Blur: 4, Color: st.RGBA(0, 0, 0, 0.2)}),
						st.Dynamic(func() st.Attr {
							t := hcTimeOf()
							return st.Of(
								st.Background(hcHSL(float32(math.Mod(float64(t*60+i*3), 360)))),
								st.Translate(0, 6*float32(math.Sin(float64(t*3+i*0.1)))),
							)
						}))
				}
			})
		}
	})
}

func hcText() {
	Column().Style(st.Width(st.Fill), st.Height(st.Fill), st.Padding(10), st.Gap(6)).Children(func() {
		for r := 0; r < 15; r++ {
			Row().Style(st.Gap(4)).Children(func() {
				for col := 0; col < 20; col++ {
					i := r*20 + col
					Box().Style(st.Width(40)).Children(func() {
						Text(func() string { return hcInt((hcFrameOf()*7 + i*13) % 10000) }).Style(st.FontSize(13))
					})
				}
			})
		}
	})
}

func hcScroll() {
	const rowH, rows = 28, 1000
	Box().Style(st.Width(st.Fill), st.Height(st.Fill), st.Overflow(st.Clip)).Children(func() {
		Column().Style(st.Dynamic(func() st.Attr {
			return st.Translate(0, -float32(math.Mod(float64(hcTimeOf()*600), rowH*rows-640)))
		})).Children(func() {
			for i := 0; i < rows; i++ {
				Row().Style(st.Height(rowH), st.Padding(0, 12), st.Gap(8)).Children(func() {
					Text("Row " + hcInt(i) + " — a line of a long list").Style(st.FontSize(13))
					Spacer()
					Text(hcInt(i * 7 % 100)).Style(st.FontSize(12))
				})
			}
		})
	})
}

// hcList is a virtual list of 100 000 rows, scrolled to another row each frame.
func hcList() {
	const rows = 100_000
	items := make([]int, rows)
	for i := range items {
		items[i] = i
	}
	l := List(items, func(i int) int { return i }, func(i int, _ ListRow) {
		Row().Style(st.Height(28), st.Padding(0, 12), st.Gap(8)).Children(func() {
			Text("Row " + hcInt(i) + " — a line of a long list").Style(st.FontSize(13))
			Spacer()
			Text(hcInt(i * 7 % 100)).Style(st.FontSize(12))
		})
	})
	l.Style(st.Width(st.Fill), st.Height(st.Fill))
	Effect(func() { l.ScrollTo((hcFrameOf()*3)%(rows-40), st.Start) })
}

func hcDashboard() {
	Column().Style(st.Width(st.Fill), st.Height(st.Fill), st.Padding(16), st.Gap(12)).Children(func() {
		for r := 0; r < 3; r++ {
			Row().Style(st.Gap(12)).Children(func() {
				for col := 0; col < 4; col++ {
					i := r*4 + col
					v := NewMemo(func() float32 { return 0.5 + 0.5*float32(math.Sin(float64(hcTimeOf()*2+float32(i)))) })
					Column().Style(st.Width(200), st.Padding(14), st.Gap(8), st.Radius(12), st.Background(st.RGB(255, 255, 255)),
						st.Shadow(st.BoxShadow{Y: 4, Blur: 16, Color: st.RGBA(0, 0, 0, 0.12)})).Children(func() {
						Text("Metric " + hcInt(i)).Style(st.FontSize(13))
						Text(func() string { return hcInt(int(v.Get() * 1000)) }).Style(st.FontSize(28), st.FontWeight(st.Bold))
						Box().Style(st.Width(172), st.Height(6), st.Radius(3), st.Background(st.RGB(224, 224, 229))).Children(func() {
							Box().Style(st.Width(func() st.Length { return st.Px(172 * v.Get()) }), st.Height(6), st.Radius(3), st.Background(st.RGB(10, 132, 255)))
						})
						Text(func() string { return "updated " + hcInt(hcFrameOf()%60) + "s ago" }).Style(st.FontSize(11))
					})
				}
			})
		}
	})
}

// hcLayout is two columns of cards of wrapping text, tags and a counter,
// one card's counter changing each frame.
func hcLayout() {
	Row().Style(st.Width(st.Fill), st.Height(st.Fill), st.Padding(12), st.Gap(12), st.Align(st.Start)).Children(func() {
		for col := 0; col < 2; col++ {
			Column().Style(st.Grow(1), st.Basis(0), st.Gap(8)).Children(func() {
				for r := 0; r < 10; r++ {
					i := col*10 + r
					Column().Style(st.Padding(10), st.Gap(6), st.Radius(8), st.Background(st.RGB(255, 255, 255))).Children(func() {
						Row().Style(st.Gap(8), st.Align(st.Center)).Children(func() {
							Text("Card " + hcInt(i)).Style(st.FontSize(14), st.FontWeight(600))
							Spacer()
							Text(func() string {
								if f := hcFrameOf(); f%20 == i {
									return hcInt(f)
								}
								return "–"
							}).Style(st.FontSize(12))
						})
						Text("A paragraph of words that wraps across the width its card is given, as prose does in a column of cards.").Style(st.FontSize(13))
						Row().Style(st.Gap(6), st.Align(st.Start)).Children(func() {
							for _, tag := range []string{"layout", "text", "cache"} {
								Box().Style(st.Padding(2, 6), st.Radius(4), st.Background(st.RGB(224, 224, 229))).Children(func() {
									Text(tag).Style(st.FontSize(11))
								})
							}
						})
					})
				}
			})
		}
	})
}

func hcHSL(h float32) st.Color {
	sat, l := float32(0.7), float32(0.55)
	f := func(n float32) uint8 {
		k := float32(math.Mod(float64(n+h/30), 12))
		a := sat * min(l, 1-l)
		return uint8(255 * (l - a*max(-1, min(min(k-3, 9-k), 1))))
	}
	return st.RGB(f(0), f(8), f(4))
}

func median(xs []float64) float64 {
	c := slices.Clone(xs)
	slices.Sort(c)
	return c[len(c)/2]
}

func p95(xs []float64) float64 {
	c := slices.Clone(xs)
	slices.Sort(c)
	return c[len(c)*95/100]
}

func TestMyzigHillclimb(t *testing.T) {
	name := os.Getenv("HILLCLIMB_SCENE")
	frames, _ := strconv.Atoi(os.Getenv("HILLCLIMB_FRAMES"))
	if frames <= 0 {
		frames = 300
	}
	const w, h, scale = 900, 640, 2
	hcTick.Set(0)
	tt := NewTester(hcView(name), w, h)
	tt.SetScale(scale)
	tt.Frame()
	off, err := hcNewRenderer(w*scale, h*scale)
	if err != nil {
		t.Skip("no renderer:", err)
	}
	defer off.release()
	var frameMs, encodeMs, gpuMs []float64
	var cpu0 time.Duration
	const warmup = 30
	for i := 0; i < warmup+frames; i++ {
		if i == warmup {
			cpu0 = cpuNow()
		}
		t0 := hcNow()
		// The state changes, as an app's in an event, and a frame follows.
		hcTick.Set(i + 1)
		tt.Frame()
		ft := hcNow() - t0
		enc, gpu, err := off.frame(tt.h.last)
		if err != nil {
			t.Fatal(err)
		}
		if i >= warmup {
			frameMs = append(frameMs, float64(ft.Nanoseconds())/1e6)
			encodeMs = append(encodeMs, float64(enc.Nanoseconds())/1e6)
			gpuMs = append(gpuMs, float64(gpu.Nanoseconds())/1e6)
		}
	}
	cpu := cpuNow() - cpu0
	ops := 0
	if tt.h.last != nil {
		ops = len(tt.h.last.Ops)
	}
	out, _ := json.Marshal(map[string]any{
		"fw": "mygo", "scene": name, "frames": frames,
		"frame_ms": median(frameMs), "frame_p95": p95(frameMs),
		"encode_ms": median(encodeMs), "gpu_ms": median(gpuMs),
		"cpu_ms": float64(cpu.Microseconds()) / 1000 / float64(frames),
		"ops":    ops,
	})
	fmt.Println("HILLCLIMB " + string(out))
}
