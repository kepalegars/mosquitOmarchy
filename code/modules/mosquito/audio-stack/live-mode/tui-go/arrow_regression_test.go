package main

import (
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func TestArrowCycleReturnsModelType(t *testing.T) {
	m := initialModel()
	res, _ := m.update(tea.WindowSizeMsg{Width: 100, Height: 30})
	m = res.(model)

	for i := 0; i < len(m.mainItems()); i++ {
		m.picker = m.picker.SelectIndex(i)
		out, cmd := m.cycleSetting(1)
		if _, ok := out.(model); !ok {
			t.Fatalf("cycleSetting returned %T, want main.model (a *model crashes the runtime)", out)
		}
		_ = out
		if cmd != nil {
			_ = cmd()
		}
	}
}
