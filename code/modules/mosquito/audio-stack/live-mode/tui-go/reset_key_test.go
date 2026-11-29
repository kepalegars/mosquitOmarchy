package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

// Reset is destructive: R opens a two-button prompt, and nothing changes
// until the user confirms. It is a shortcut, not a row on the home screen.
func TestResetDefaultsNeedsConfirmation(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	for _, it := range m.mainItems() {
		if it.Value == "reset" {
			t.Fatal("Reset defaults is still a selectable row")
		}
	}
	m.settings.ThermalLimitC = 95
	next, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'R'}})
	m2 := next.(model)
	if m2.top() != scrConfirm || !m2.resetAsking {
		t.Fatalf("R did not open the reset prompt: top=%d asking=%v", m2.top(), m2.resetAsking)
	}
	if m2.settings.ThermalLimitC != 95 {
		t.Fatal("R changed settings before confirmation")
	}
	next, _ = m2.Update(tuikit.ConfirmResultMsg{Canceled: true})
	canceled := next.(model)
	if canceled.settings.ThermalLimitC != 95 || canceled.top() != scrMain {
		t.Fatal("cancelling reset changed settings or left the prompt up")
	}
	next, _ = m2.Update(tuikit.ConfirmResultMsg{Yes: true})
	confirmed := next.(model)
	if got, want := confirmed.settings.ThermalLimitC, defaultSettings().ThermalLimitC; got != want {
		t.Fatalf("confirmed reset left thermal limit %d, want %d", got, want)
	}
	if confirmed.top() != scrMain {
		t.Fatalf("confirmed reset left top=%d, want home", confirmed.top())
	}
}

func TestResetShortcutAppearsInFirstDrawLegend(t *testing.T) {
	m := initialModel()
	if !strings.Contains(m.picker.ShortcutsHint(), "R reset all") {
		t.Fatalf("first-draw legend missing R: %q", m.picker.ShortcutsHint())
	}
}
