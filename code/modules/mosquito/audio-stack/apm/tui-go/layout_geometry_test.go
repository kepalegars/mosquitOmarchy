package main

import (
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

var tiles = [][2]int{
	{74, 18}, {80, 20}, {90, 22}, {100, 24}, {110, 26},
	{120, 30}, {140, 36}, {160, 50},
	{60, 40}, {48, 60}, {200, 14}, {30, 12}, {20, 8},
}

func TestViewNeverOverflows(t *testing.T) {
	for _, sz := range tiles {
		w, h := sz[0], sz[1]
		m := initialModel()
		m.w, m.h = w, h
		out := m.View()
		if out == "" {
			continue
		}
		plain := ansiSGR.ReplaceAllString(out, "")
		if gotH := lipgloss.Height(plain); gotH > h {
			t.Errorf("%dx%d: rendered %d lines in a %d-row window — the terminal "+
				"scrolls and the title is lost", w, h, gotH, h)
		}
		if gotW := lipgloss.Width(plain); gotW > w {
			t.Errorf("%dx%d: widest line is %d columns in a %d-column window", w, h, gotW, w)
		}
	}
}

func TestHomeTitleNeverWraps(t *testing.T) {
	for w := 30; w <= 200; w++ {
		for _, h := range []int{10, 18, 24, 40, 60} {
			m := initialModel()
			m.w, m.h = w, h
			title := ansiSGR.ReplaceAllString(m.homeTitle(), "")
			if title == "" {
				t.Fatalf("empty home title at %dx%d", w, h)
			}
			for i, line := range strings.Split(title, "\n") {
				if lw := lipgloss.Width(line); lw > w {
					t.Fatalf("%dx%d: title line %d is %d columns — it was wrapped, not shrunk",
						w, h, i, lw)
				}
			}
		}
	}
}

func TestHomeTitleMatchesItsReserve(t *testing.T) {
	for w := 40; w <= 200; w += 7 {
		for h := 10; h <= 60; h += 5 {
			m := initialModel()
			m.w, m.h = w, h
			reserved := m.homeBannerReserve()
			drawn := lipgloss.Height(ansiSGR.ReplaceAllString(m.homeTitle(), ""))
			if reserved != drawn {
				t.Errorf("%dx%d: reserve says %d rows, title draws %d", w, h, reserved, drawn)
			}
		}
	}
}

func TestContentSizeFitsTheGap(t *testing.T) {
	for w := 40; w <= 200; w += 3 {
		for h := 10; h <= 60; h += 2 {
			m := initialModel()
			m.w, m.h = w, h
			_, body := m.contentSize()
			gap := h - m.homeBannerReserve() - tuikit.BarRows
			if body > gap {
				t.Errorf("%dx%d: panel is %d rows but only %d are free", w, h, body, gap)
			}
		}
	}
}

func TestQuitDeclineKeepsMenuDrawn(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 30
	m.nav = []screen{scrMain, scrQuitConfirm}
	mm, cmd := m.update(tuikit.ConfirmResultMsg{Yes: false})
	if cmd != nil {
		t.Fatalf("declining quit must not start work, got a command")
	}
	m = mm.(model)
	if m.top() != scrMain {
		t.Fatalf("not back on the menu")
	}
	if m.loading {
		t.Fatalf("menu flagged loading with its rows already drawn")
	}
	if strings.Contains(m.View(), "loading…") {
		t.Fatalf("menu flashed a loading frame with rows on screen")
	}
}
