package tuikit

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

func TestSectionLabelUsesTheBackBlockWithoutToggle(t *testing.T) {
	label := SectionLabel("Aggregate devices")
	plain := ansi.Strip(label)
	if plain != " Aggregate devices " {
		t.Fatalf("section label = %q, want the Back block padding", plain)
	}
	if lipgloss.Width(label) != lipgloss.Width(plain) {
		t.Fatalf("ANSI changed the width: %q", label)
	}
	// Exactly the Back row's block, but the fixed (never selected) variant:
	// no inversion, no rounded border of its own.
	if label != terminalRowStyle(true, false).Render("Aggregate devices") {
		t.Fatalf("section label drifted from the Back block: %q", label)
	}
}

func TestPickerSectionIsFramedAndSkipped(t *testing.T) {
	items := []PickerItem{
		{Display: "Aggregate devices", Heading: true, Section: true},
		{Display: "Studio pair", Value: "a"},
		{Display: "Back", Value: "back"},
	}
	p := NewPicker("", items).SetSize(60, 20)
	view := ansi.Strip(p.View())
	if !strings.Contains(view, " Aggregate devices ") {
		t.Fatalf("section title missing from view:\n%s", view)
	}
	if !inert(items[0]) || !tabInert(items[0]) {
		t.Fatal("section row is not inert")
	}
	if got := p.SelectedValue(); got != "a" {
		t.Fatalf("cursor started on %q, want the first option (section skipped)", got)
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyDown})
	if got := p.SelectedValue(); got != "back" {
		t.Fatalf("down landed on %q, want the next option", got)
	}
}
