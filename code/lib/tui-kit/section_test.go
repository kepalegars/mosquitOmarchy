package tuikit

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

func TestSectionTitleBoxFramesTheTitle(t *testing.T) {
	box := SectionTitleBox("Aggregate devices", 40)
	if lipgloss.Width(box) != 40 {
		t.Fatalf("box width = %d, want 40: %q", lipgloss.Width(box), box)
	}
	for _, glyph := range []string{"╭", "╮", "╰", "╯", "Aggregate devices"} {
		if !strings.Contains(box, glyph) {
			t.Errorf("box missing %q: %q", glyph, box)
		}
	}
	// A long title must be cut, never wrapped into a second line.
	long := SectionTitleBox(strings.Repeat("x", 80), 30)
	// One title line between the top and bottom border — never a wrapped
	// second title line that would throw the picker's pagination off.
	if got := strings.Count(long, "\n"); got != 2 {
		t.Fatalf("long section title rendered %d lines: %q", got+1, long)
	}
	if lipgloss.Width(long) != 30 {
		t.Fatalf("long box width = %d, want 30", lipgloss.Width(long))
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
	if !strings.Contains(view, "╭") || !strings.Contains(view, "Aggregate devices") {
		t.Fatalf("section title not framed:\n%s", view)
	}
	if !inert(items[0]) {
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
