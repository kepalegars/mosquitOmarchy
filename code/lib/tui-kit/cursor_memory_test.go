package tuikit

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func memPick() Picker {
	return NewPicker("h", []PickerItem{
		{Display: "one", Value: "a"},
		{Display: "two", Value: "b"},
		{Display: "three", Value: "c"},
	}).SetSize(60, 20)
}

func TestCursorSurvivesARebuild(t *testing.T) {
	mem := NewCursorMemory()
	p := memPick().SelectIndex(2)
	mem.Remember("execs", p)

	fresh := NewPicker("h", []PickerItem{
		{Display: "one", Value: "a"},
		{Display: "two", Value: "b"},
		{Display: "three", Value: "c"},
	}).SetSize(60, 20)

	got := mem.Restore("execs", fresh)
	if got.Index() != 2 {
		t.Fatalf("after a rebuild the cursor is at %d, want 2", got.Index())
	}
	if got.SelectedValue() != "c" {
		t.Errorf("selected %q, want c", got.SelectedValue())
	}
}

func TestRestoreMatchesByValueNotIndex(t *testing.T) {
	mem := NewCursorMemory()
	mem.Remember("execs", memPick().SelectValue("b"))

	fresh := NewPicker("h", []PickerItem{
		{Display: "new", Value: "z"},
		{Display: "one", Value: "a"},
		{Display: "two", Value: "b"},
	}).SetSize(60, 20)

	got := mem.Restore("execs", fresh)
	if got.SelectedValue() != "b" {
		t.Errorf("selected %q, want b — a row was inserted above the cursor", got.SelectedValue())
	}
}

func TestRestoreFallsBackWhenTheRowIsGone(t *testing.T) {
	mem := NewCursorMemory()
	mem.Remember("execs", memPick().SelectValue("c"))

	fresh := NewPicker("h", []PickerItem{
		{Display: "one", Value: "a"},
	}).SetSize(60, 20)

	got := mem.Restore("execs", fresh)
	if got.Index() >= len(got.Items()) {
		t.Fatalf("cursor is at %d with %d rows", got.Index(), len(got.Items()))
	}
}

func TestScreensDoNotShare(t *testing.T) {
	mem := NewCursorMemory()
	mem.Remember("plugins", memPick().SelectIndex(2))

	other := mem.Restore("uninstall", memPick())
	if other.Index() != 0 {
		t.Errorf("an unvisited screen came back at row %d, want 0", other.Index())
	}
}

func TestForget(t *testing.T) {
	mem := NewCursorMemory()
	mem.Remember("x", memPick().SelectIndex(2))
	mem.Forget("x")
	if got := mem.Restore("x", memPick()); got.Index() != 0 {
		t.Errorf("after Forget the cursor is at %d, want 0", got.Index())
	}
}

func TestNilMemoryIsSafe(t *testing.T) {
	var mem *CursorMemory
	mem.Remember("x", memPick())
	if got := mem.Restore("x", memPick()); got.Index() != 0 {
		t.Errorf("a nil memory moved the cursor to %d", got.Index())
	}
}

func TestEnterAndLeaveKeepsTheRow(t *testing.T) {
	mem := NewCursorMemory()
	p := memPick().SetHelpKeys()

	for i := 0; i < 2; i++ {
		np, _ := p.Update(tea.KeyMsg{Type: tea.KeyDown})
		p = np
	}
	if p.SelectedValue() != "c" {
		t.Fatalf("setup failed: at %q", p.SelectedValue())
	}
	mem.Remember("menu", p)

	back := mem.Restore("menu", memPick())
	if back.SelectedValue() != "c" {
		t.Errorf("coming back landed on %q, want c — the user has to walk again", back.SelectedValue())
	}
	_ = strings.TrimSpace(back.View())
}

func TestRememberIfAbsentDoesNotClobber(t *testing.T) {
	mem := NewCursorMemory()
	mem.Remember("execs", memPick().SelectValue("b"))

	mem.RememberIfAbsent("execs", memPick().SelectValue("a"))
	if got := mem.Restore("execs", memPick()); got.SelectedValue() != "b" {
		t.Errorf("clobbered to %q, want b", got.SelectedValue())
	}

	mem2 := NewCursorMemory()
	mem2.RememberIfAbsent("execs", memPick().SelectValue("c"))
	if got := mem2.Restore("execs", memPick()); got.SelectedValue() != "c" {
		t.Errorf("first save did not take: %q", got.SelectedValue())
	}
}
