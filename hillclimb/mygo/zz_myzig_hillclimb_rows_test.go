//go:build myzig_hillclimb

// The twin of hillclimb/src/rows.zig in mygo 1.0's model: a table of
// 3,000 rows, 11 elements a row, and the five interactions of mygo 1.0's
// benchmark, one again each frame. The view runs once; the rows shown are
// a For keyed by their ids over what the filter, the sort and the search
// leave, the row under the pointer a selector, the page an offset bound
// to its signal: what an app written for 1.0 does.
package ui

import (
	"fmt"
	"sort"
	"strings"

	st "github.com/egoist/mygo/style"
)

const hcRowCount, hcRowH = 3000, 28

var (
	hcFirst    = []string{"Ada", "Grace", "Alan", "Barbara", "Edsger", "Frances", "Ken", "Margaret", "Dennis", "Radia", "Linus", "Anita", "Niklaus"}
	hcLast     = []string{"Lovelace", "Hopper", "Turing", "Liskov", "Dijkstra", "Allen", "Thompson", "Hamilton", "Ritchie", "Perlman", "Torvalds", "Borg", "Wirth"}
	hcStatuses = []string{"Active", "Paused", "Invited"}
	hcQueries  = []string{"", "a", "an", "ann"}
)

type hcRow struct {
	id, status, amount int
	name, email, date  string
}

var (
	hcRows     []hcRow
	hcByAmount []int
)

func hcTable() {
	if hcRows != nil {
		return
	}
	hcRows = make([]hcRow, hcRowCount)
	for i := range hcRows {
		f, l := hcFirst[(i*7)%len(hcFirst)], hcLast[(i*13)%len(hcLast)]
		hcRows[i] = hcRow{
			id: i, status: i % 3, amount: (i * 7919) % 100_000,
			name:  f + " " + l,
			email: strings.ToLower(fmt.Sprintf("%s.%d@example.com", l, i)),
			date:  fmt.Sprintf("2026-%02d-%02d", i%12+1, i%28+1),
		}
	}
	hcByAmount = make([]int, hcRowCount)
	for i := range hcByAmount {
		hcByAmount[i] = i
	}
	sort.SliceStable(hcByAmount, func(a, b int) bool {
		return hcRows[hcByAmount[a]].amount > hcRows[hcByAmount[b]].amount
	})
}

// hcContains is rows.zig's contains: q in name, in any (ASCII) case.
func hcContains(name, q string) bool {
	return q == "" || strings.Contains(strings.ToLower(name), strings.ToLower(q))
}

func hcRowsView(action string) func() {
	return func() {
		hcTable()
		flip := func() bool { return hcFrameOf()%2 == 1 }
		hovered := NewMemo(func() int {
			if action == "hover" && flip() {
				return 5
			}
			return 4
		})
		isHovered := NewSelector[int](hovered)
		onlyActive := NewMemo(func() bool { return action == "filter" && flip() })
		sorted := NewMemo(func() bool { return action == "sort" && flip() })
		query := NewMemo(func() string {
			if action == "search" {
				return hcQueries[hcFrameOf()%len(hcQueries)]
			}
			return ""
		})
		shown := func() []int {
			only, by, q := onlyActive.Get(), sorted.Get(), query.Get()
			ids := make([]int, 0, hcRowCount)
			for k := 0; k < hcRowCount; k++ {
				i := k
				if by {
					i = hcByAmount[k]
				}
				r := &hcRows[i]
				if only && r.status != 0 || !hcContains(r.name, q) {
					continue
				}
				ids = append(ids, i)
			}
			return ids
		}
		white, chip := st.RGB(255, 255, 255), st.RGB(224, 224, 229)
		hover := st.Of(st.Background(st.RGB(232, 240, 254)))
		Column().Style(st.Width(st.Fill), st.Height(st.Fill)).Children(func() {
			Row().Style(st.Height(40), st.Padding(0, 12), st.Gap(8), st.Align(st.Center), st.Background(st.RGB(244, 244, 246))).Children(func() {
				Box().Style(st.Width(220), st.Padding(4, 8), st.Radius(6), st.Background(white)).Children(func() {
					Text(func() string {
						if q := query.Get(); q != "" {
							return q
						}
						return "Search"
					}).Style(st.FontSize(13))
				})
				Box().Style(st.Padding(4, 8), st.Radius(6), st.Background(white), st.When(onlyActive, st.Background(st.RGB(10, 132, 255)))).Children(func() {
					Text("Active only").Style(st.FontSize(13))
				})
				Box().Style(st.Padding(4, 8), st.Radius(6), st.Background(white)).Children(func() {
					Text(func() string {
						if sorted.Get() {
							return "Amount ↓"
						}
						return "ID ↑"
					}).Style(st.FontSize(13))
				})
			})
			Box().Style(st.Grow(1), st.Overflow(st.Clip)).Children(func() {
				Column().Style(st.Dynamic(func() st.Attr {
					if action != "page" {
						return st.Of()
					}
					return st.Translate(0, -float32((hcFrameOf()%100)*600))
				})).Children(func() {
					For(shown, func(i int) int { return i }, func(i int) {
						r := &hcRows[i]
						Row().Style(st.Height(hcRowH), st.Padding(0, 12), st.Gap(10), st.Align(st.Center), st.Background(white),
							st.When(func() bool { return isHovered.Is(i) }, hover)).Children(func() {
							Box().Style(st.Width(14), st.Height(14), st.Radius(3), st.Background(st.RGB(208, 208, 214)))
							Text(fmt.Sprintf("#%d", r.id)).Style(st.FontSize(12))
							Text(r.name).Style(st.FontSize(13))
							Text(r.email).Style(st.FontSize(12))
							Box().Style(st.Padding(1, 6), st.Radius(8), st.Background(chip)).Children(func() { Text(hcStatuses[r.status]).Style(st.FontSize(11)) })
							Text(fmt.Sprintf("$%d.%02d", r.amount/100, r.amount%100)).Style(st.FontSize(13))
							Text(r.date).Style(st.FontSize(12))
							Box().Style(st.Padding(2, 8), st.Radius(4), st.Background(st.RGB(240, 240, 242))).Children(func() { Text("Open").Style(st.FontSize(12)) })
						})
					})
				})
			})
		})
	}
}
