//go:build myzig_hillclimb

// The twin of hillclimb/src/rows.zig: a table of 3,000 rows built whole,
// 11 elements a row, and the five interactions of mygo 1.0's benchmark,
// one again each frame, with the same rows, text and changes.
package ui

import (
	"fmt"
	"sort"
	"strings"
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

func hcRowsView(action string) func(c *Context) {
	return func(c *Context) {
		hcTable()
		flip := hcFrame%2 == 1
		hovered := 4
		if action == "hover" && flip {
			hovered = 5
		}
		onlyActive := action == "filter" && flip
		sorted := action == "sort" && flip
		query := ""
		if action == "search" {
			query = hcQueries[hcFrame%len(hcQueries)]
		}
		var offset float32
		if action == "page" {
			offset = float32((hcFrame % 100) * 600)
		}
		white, chip := RGB(255, 255, 255), RGB(224, 224, 229)
		Column(c).Fill().Children(func() {
			Row(c).Height(40).Padding(0, 12).Gap(8).AlignItems(Center).Background(RGB(244, 244, 246)).Children(func() {
				search := "Search"
				if query != "" {
					search = query
				}
				Box(c).Width(220).Padding(4, 8).Radius(6).Background(white).Children(func() { Text(c, search).FontSize(13) })
				filter := white
				if onlyActive {
					filter = RGB(10, 132, 255)
				}
				Box(c).Padding(4, 8).Radius(6).Background(filter).Children(func() { Text(c, "Active only").FontSize(13) })
				by := "ID ↑"
				if sorted {
					by = "Amount ↓"
				}
				Box(c).Padding(4, 8).Radius(6).Background(white).Children(func() { Text(c, by).FontSize(13) })
			})
			Box(c).Grow(1).Clip().Children(func() {
				Column(c).Translate(0, -offset).Children(func() {
					for k := 0; k < hcRowCount; k++ {
						i := k
						if sorted {
							i = hcByAmount[k]
						}
						r := &hcRows[i]
						if onlyActive && r.status != 0 || !hcContains(r.name, query) {
							continue
						}
						bg := white
						if i == hovered {
							bg = RGB(232, 240, 254)
						}
						Row(c).Height(hcRowH).Padding(0, 12).Gap(10).AlignItems(Center).Background(bg).Children(func() {
							Box(c).Size(14, 14).Radius(3).Background(RGB(208, 208, 214))
							Text(c, fmt.Sprintf("#%d", r.id)).FontSize(12)
							Text(c, r.name).FontSize(13)
							Text(c, r.email).FontSize(12)
							Box(c).Padding(1, 6).Radius(8).Background(chip).Children(func() { Text(c, hcStatuses[r.status]).FontSize(11) })
							Text(c, fmt.Sprintf("$%d.%02d", r.amount/100, r.amount%100)).FontSize(13)
							Text(c, r.date).FontSize(12)
							Box(c).Padding(2, 8).Radius(4).Background(RGB(240, 240, 242)).Children(func() { Text(c, "Open").FontSize(12) })
						})
					}
				})
			})
		})
	}
}
