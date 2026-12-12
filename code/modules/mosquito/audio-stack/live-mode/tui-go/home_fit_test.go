package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func TestTheHomeScreenFitsTheTerminal(t *testing.T) {
	for _, h := range []int{18, 20, 22, 24, 26, 28, 30, 32, 34, 40, 50} {
		for _, w := range []int{74, 80, 100, 120, 160} {
			m := initialModel()
			mm, _ := m.Update(tea.WindowSizeMsg{Width: w, Height: h})
			got := mm.(model)
			rows := strings.Count(got.View(), "\n") + 1
			if rows > h {
				t.Errorf("%dx%d renders %d rows — bubbletea will clip the top", w, h, rows)
			}
		}
	}
}

func TestTheBannerIsNeverLost(t *testing.T) {
	for _, s := range []struct{ w, h int }{{100, 24}, {100, 30}, {100, 20}, {100, 18}, {80, 26}} {
		m := initialModel()
		mm, _ := m.Update(tea.WindowSizeMsg{Width: s.w, Height: s.h})
		got := mm.(model).View()
		boxed := strings.Contains(got, "█")
		wordmark := strings.Contains(got, "(_)_") || strings.Contains(got, "l i v e")
		if !boxed && !wordmark {
			t.Errorf("%dx%d: the home screen has no banner at all", s.w, s.h)
		}
	}
}
