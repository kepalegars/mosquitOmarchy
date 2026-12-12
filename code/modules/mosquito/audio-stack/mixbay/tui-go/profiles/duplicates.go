package profiles

import (
	"sort"
	"strings"
	"unicode"
)

type Duplicate struct {
	KeepID        string `json:"keep_id"`
	KeepDisplay   string `json:"keep_display"`
	RemoveID      string `json:"remove_id"`
	RemoveDisplay string `json:"remove_display"`
}

func sameName(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func sameCard(a, b Card) bool {
	as, bs := a.Spec, b.Spec
	if as.USBVID != "" && as.USBVID == bs.USBVID &&
		as.USBPID != "" && as.USBPID == bs.USBPID {
		return true
	}
	if na, nb := sameName(as.Display), sameName(bs.Display); na != "" && na == nb {
		return true
	}
	for _, ma := range as.CardMatch {
		ma = sameName(ma)
		if len(ma) < 4 {
			continue
		}
		for _, mb := range bs.CardMatch {
			if ma == sameName(mb) {
				return true
			}
		}
	}
	return false
}

func Duplicates() []Duplicate {
	metas := Installed()
	cards := make([]Card, len(metas))
	for i, m := range metas {
		cards[i], _, _ = Effective(m.ID)
	}
	parent := make([]int, len(metas))
	for i := range parent {
		parent[i] = i
	}
	var find func(int) int
	find = func(i int) int {
		for parent[i] != i {
			parent[i] = parent[parent[i]]
			i = parent[i]
		}
		return i
	}
	for i := 0; i < len(metas); i++ {
		for j := i + 1; j < len(metas); j++ {
			if sameCard(cards[i], cards[j]) {
				if ri, rj := find(i), find(j); ri != rj {
					parent[rj] = ri
				}
			}
		}
	}
	groups := map[int][]Meta{}
	for i, m := range metas {
		root := find(i)
		groups[root] = append(groups[root], m)
	}
	var out []Duplicate
	for _, g := range groups {
		if len(g) < 2 {
			continue
		}
		sort.Slice(g, func(i, j int) bool { return keepRank(g[i]) < keepRank(g[j]) })
		keep := g[0]
		for _, m := range g[1:] {
			if m.Native {
				continue
			}
			out = append(out, Duplicate{
				KeepID: keep.ID, KeepDisplay: keep.Display,
				RemoveID: m.ID, RemoveDisplay: m.Display,
			})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].RemoveDisplay != out[j].RemoveDisplay {
			return out[i].RemoveDisplay < out[j].RemoveDisplay
		}
		return out[i].RemoveID < out[j].RemoveID
	})
	return out
}

func keepRank(m Meta) string {
	rank := "2"
	switch {
	case m.Native:
		rank = "0"
	case m.Source == "repo" || m.Source == "built-in" || m.Source == "preinstalled":
		rank = "1"
	}
	beta := "0"
	if strings.HasPrefix(m.ID, "beta-") {
		beta = "1"
	}
	return rank + beta + m.ID
}
