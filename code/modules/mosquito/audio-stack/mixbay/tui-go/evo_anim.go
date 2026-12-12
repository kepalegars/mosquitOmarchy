package main

import (
	"math"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
)

const evoAnimDur = 220 * time.Millisecond

type evoAnim struct {
	cur, from, to float64
	start         time.Time
}

type evoAnimTickMsg struct{ gen int }

func evoAnimTick(gen int) tea.Cmd {
	return tea.Tick(30*time.Millisecond, func(time.Time) tea.Msg { return evoAnimTickMsg{gen: gen} })
}

func (m *model) startEvoRamps(old, cur drivers.Status) bool {
	if m.evo.spec.ID == "" || old.Spec.ID != cur.Spec.ID || !cur.Online {
		return false
	}
	changed := false
	for _, g := range evoGroups(cur.Spec) {
		for _, e := range g.elements {
			from := evoElemValueIn(old, e)
			to := evoElemValueIn(cur, e)
			if math.Abs(to-from) < 0.01 {
				continue
			}
			m.evo.startAnim(e.key, from, to)
			changed = true
		}
	}
	if !changed {
		return false
	}
	m.evo.animGen++
	return true
}

func (u *evoUI) startAnim(key string, from, to float64) {
	if u.anims == nil {
		u.anims = map[string]evoAnim{}
	}
	if a, ok := u.anims[key]; ok {
		from = a.cur
	}
	u.anims[key] = evoAnim{cur: from, from: from, to: to, start: time.Now()}
}

func (u *evoUI) clearAnims() {
	if len(u.anims) > 0 {
		u.anims = nil
		u.animGen++
	}
}

func (u *evoUI) tickAnims(now time.Time) bool {
	active := false
	for key, a := range u.anims {
		f := float64(now.Sub(a.start)) / float64(evoAnimDur)
		if f >= 1 {
			delete(u.anims, key)
			continue
		}
		if f < 0 {
			f = 0
		}
		ease := 1 - math.Pow(1-f, 3)
		a.cur = a.from + (a.to-a.from)*ease
		u.anims[key] = a
		active = true
	}
	return active
}
