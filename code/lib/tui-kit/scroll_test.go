package tuikit

import (
	"fmt"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"
)

func numberedRows(n int) string {
	lines := make([]string, n)
	for i := 1; i <= n; i++ {
		lines[i-1] = fmt.Sprintf("row %02d", i)
	}
	return strings.Join(lines, "\n")
}

func TestInfoHomeEndAndGG(t *testing.T) {
	info := NewInfo(numberedRows(40)).SetSize(80, 12)
	if !strings.Contains(info.View(), "row 01") || strings.Contains(info.View(), "row 40") {
		t.Fatalf("Info did not start at the top:\n%s", info.View())
	}
	info, _ = info.Update(kmsg("G"))
	if !strings.Contains(info.View(), "row 40") {
		t.Fatalf("G did not jump to the end:\n%s", info.View())
	}
	info, _ = info.Update(kmsg("g"))
	if !strings.Contains(info.View(), "row 01") {
		t.Fatalf("g did not jump to the top:\n%s", info.View())
	}
	info, _ = info.Update(tea.KeyMsg{Type: tea.KeyEnd})
	if !strings.Contains(info.View(), "row 40") {
		t.Fatalf("end did not jump to the end:\n%s", info.View())
	}
	info, _ = info.Update(tea.KeyMsg{Type: tea.KeyHome})
	if !strings.Contains(info.View(), "row 01") {
		t.Fatalf("home did not jump to the top:\n%s", info.View())
	}
	if !strings.Contains(ansi.Strip(info.ShortcutsHint()), "home/end/g/G") {
		t.Fatalf("scrollable Info hint omits the jump keys: %s", ansi.Strip(info.ShortcutsHint()))
	}
}

func TestInfoConfirmHomeEndAndGG(t *testing.T) {
	c := NewInfoConfirm(numberedRows(40), "No", "Yes").SetSize(80, 14)
	if !strings.Contains(c.View(), "row 01") {
		t.Fatalf("InfoConfirm did not start at the top:\n%s", c.View())
	}
	c, _ = c.Update(kmsg("G"))
	if !strings.Contains(c.View(), "row 40") {
		t.Fatalf("G did not jump to the end:\n%s", c.View())
	}
	c, _ = c.Update(kmsg("g"))
	if !strings.Contains(c.View(), "row 01") {
		t.Fatalf("g did not jump to the top:\n%s", c.View())
	}
	if !strings.Contains(ansi.Strip(c.ShortcutsHint()), "scroll") {
		t.Fatalf("scrollable InfoConfirm hint omits scrolling: %s", ansi.Strip(c.ShortcutsHint()))
	}
}

func TestRunnerHomeEndAndGG(t *testing.T) {
	r := NewRunner().SetSize(80, 12)
	for i := 1; i <= 40; i++ {
		r, _ = r.Update(RunnerLineMsg{Text: fmt.Sprintf("row %02d", i)})
	}
	r, _ = r.Update(kmsg("g"))
	if !strings.Contains(r.View(), "row 01") {
		t.Fatalf("g did not jump to the top:\n%s", r.View())
	}
	r, _ = r.Update(kmsg("G"))
	if !strings.Contains(r.View(), "row 40") {
		t.Fatalf("G did not jump to the end:\n%s", r.View())
	}
	r, _ = r.Update(tea.KeyMsg{Type: tea.KeyHome})
	if !strings.Contains(r.View(), "row 01") {
		t.Fatalf("home did not jump to the top:\n%s", r.View())
	}
	r, _ = r.Update(tea.KeyMsg{Type: tea.KeyEnd})
	if !strings.Contains(r.View(), "row 40") {
		t.Fatalf("end did not jump to the end:\n%s", r.View())
	}
	if !strings.Contains(ansi.Strip(r.ShortcutsHint()), "scroll") {
		t.Fatalf("scrollable Runner hint omits scrolling: %s", ansi.Strip(r.ShortcutsHint()))
	}
}

func TestRunnerDoesNotYankTheLogBackDown(t *testing.T) {
	r := NewRunner().SetSize(80, 8)
	for i := 1; i <= 30; i++ {
		r, _ = r.Update(RunnerLineMsg{Text: fmt.Sprintf("row %02d", i)})
	}
	r, _ = r.Update(kmsg("g"))
	r, _ = r.Update(RunnerLineMsg{Text: "row 31"})
	if !strings.Contains(r.View(), "row 01") {
		t.Fatalf("a new line while scrolled up moved the log:\n%s", r.View())
	}
}

func TestPickerPagesAndJumpsLikeTheRest(t *testing.T) {
	items := make([]PickerItem, 40)
	for i := range items {
		items[i] = PickerItem{Display: fmt.Sprintf("row %02d", i+1), Value: fmt.Sprintf("row %02d", i+1)}
	}
	p := NewPicker("", items).SetSize(80, 20)
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyPgDown})
	if idx := p.Index(); idx == 0 {
		t.Fatal("pgdown did not page")
	} else if idx != p.VisibleRows() {
		t.Fatalf("pgdown moved to %d, want one page (%d)", idx, p.VisibleRows())
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyPgUp})
	if idx := p.Index(); idx != 0 {
		t.Fatalf("pgup moved to %d, want row 0", idx)
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyEnd})
	if idx := p.Index(); idx != len(items)-1 {
		t.Fatalf("end moved to %d, want %d", idx, len(items)-1)
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyHome})
	if idx := p.Index(); idx != 0 {
		t.Fatalf("home moved to %d, want 0", idx)
	}
	if !strings.Contains(ansi.Strip(p.FullHelpText()), "pgup/pgdn") {
		t.Fatalf("picker help omits paging: %s", ansi.Strip(p.FullHelpText()))
	}
}

func TestConfirmShortTerminalKeepsButtonsAndScrollsMessage(t *testing.T) {
	c := NewConfirm(numberedRows(30), "No", "Yes").SetSize(60, 10)
	view := ansi.Strip(c.View())
	if !strings.Contains(view, "No") || !strings.Contains(view, "Yes") {
		t.Fatalf("buttons are not reachable on a short terminal:\n%s", view)
	}
	if !strings.Contains(view, "row 01") {
		t.Fatalf("message did not start at the top:\n%s", view)
	}
	if !strings.Contains(ansi.Strip(c.ShortcutsHint()), "scroll") {
		t.Fatalf("scrolling message hint omits scrolling: %s", ansi.Strip(c.ShortcutsHint()))
	}
	c, _ = c.Update(tea.KeyMsg{Type: tea.KeyPgDown})
	view = ansi.Strip(c.View())
	if strings.Contains(view, "row 01") || !strings.Contains(view, "No") || !strings.Contains(view, "Yes") {
		t.Fatalf("pgdown did not scroll the message or lost the buttons:\n%s", view)
	}
	c, _ = c.Update(kmsg("G"))
	if !strings.Contains(ansi.Strip(c.View()), "row 30") {
		t.Fatalf("G did not reach the end of the message:\n%s", ansi.Strip(c.View()))
	}
}

func TestWheelScrollsConfirmAndPicker(t *testing.T) {
	wheelDown := tea.MouseMsg{Button: tea.MouseButtonWheelDown, Action: tea.MouseActionPress}

	c := NewConfirm(numberedRows(30), "No", "Yes").SetSize(60, 10)
	before := ansi.Strip(c.View())
	c, _ = c.Update(wheelDown)
	if ansi.Strip(c.View()) == before {
		t.Fatalf("wheel did not scroll the Confirm message:\n%s", before)
	}

	p := NewPicker("", []PickerItem{
		{Display: "a", Value: "a"},
		{Display: "b", Value: "b"},
	}).SetSize(60, 20)
	p, _ = p.Update(wheelDown)
	if p.SelectedValue() != "b" {
		t.Fatalf("wheel moved the Picker to %q, want b", p.SelectedValue())
	}
}
