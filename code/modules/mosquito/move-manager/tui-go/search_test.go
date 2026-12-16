package main

import (
	"strings"
	"testing"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
)

func TestCtrlKSearchOnMoveManager(t *testing.T) {
	m := initialModel()
	if hint := m.mainPicker.ShortcutsHint(); !strings.Contains(hint, "ctrl+k search") {
		t.Fatalf("move-manager legend does not advertise ctrl+k search: %q", hint)
	}
	m.w, m.h = 120, 40
	m.status = MoveStatus{Connected: true, Host: "move.local", MoveDir: "/tmp/x", FilePicker: "default"}
	m.mainPicker = newNavPicker("", mainMenuItems(m.status, false)).SetSize(m.mainContentSize()).
		SetHelpKeys(key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "refresh")))

	next, _ := m.updateScreen(tea.KeyMsg{Type: tea.KeyCtrlK})
	m = next.(model)
	if !m.searchingPicker() {
		t.Fatal("ctrl+k did not open the move-manager search")
	}
	for _, r := range "settings" {
		next, _ = m.updateScreen(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}})
		m = next.(model)
	}
	if got := m.mainPicker.SelectedValue(); got != "settings" {
		t.Fatalf("search for settings selected %q, want settings", got)
	}
	if got := m.mainPicker.SearchStatus(); got != "1/1" {
		t.Fatalf("search status = %q, want 1/1", got)
	}
	next, _ = m.updateScreen(tea.KeyMsg{Type: tea.KeyEsc})
	m = next.(model)
	if m.searchingPicker() {
		t.Fatal("esc did not close the search")
	}
	if got := m.mainPicker.SelectedValue(); got != "address" {
		t.Fatalf("closing search should restore the pre-search row, got %q", got)
	}
}
