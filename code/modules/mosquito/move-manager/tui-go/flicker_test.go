package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func TestMainMenuCloseRowStable(t *testing.T) {
	st := MoveStatus{Connected: true, Host: "move.local", Address: "1", FilePicker: "default", MoveDir: "/tmp/x"}
	for h := 18; h <= 40; h++ {
		m := initialModel()
		mm, _ := m.Update(tea.WindowSizeMsg{Width: 120, Height: h})
		m = mm.(model)
		mm, _ = m.Update(statusMsg{status: st})
		m = mm.(model)
		mainClose := strings.Contains(m.View(), "Close")

		m.push(scrSettings)
		_ = m.enterCmd()
		mm, _ = m.Update(statusMsg{status: st})
		m = mm.(model)

		m.pop()
		_ = m.enterCmd()
		popClose := strings.Contains(m.View(), "Close")

		mm, _ = m.Update(statusMsg{status: st})
		m = mm.(model)
		afterClose := strings.Contains(m.View(), "Close")

		if mainClose != popClose || popClose != afterClose {
			t.Errorf("height %d: Close row unstable (main=%v pop=%v after=%v)",
				h, mainClose, popClose, afterClose)
		}
	}
}
