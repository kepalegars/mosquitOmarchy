package tuikit

import (
	"errors"
	"strings"
	"testing"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

func newTestPicker(t *testing.T, it PickerItem) Picker {
	t.Helper()
	return NewPicker("", []PickerItem{it}).SetSize(60, 20)
}

func TestBlockForClampsToTheList(t *testing.T) {
	cases := []struct{ maxRowW, listW, want int }{
		{maxRowW: 0, listW: 92, want: 92},   // nothing measured: fill the list
		{maxRowW: 57, listW: 92, want: 57},  // fits: centering still applies
		{maxRowW: 92, listW: 92, want: 92},  // exactly the list
		{maxRowW: 118, listW: 92, want: 92}, // overflows: flush left
	}
	for _, c := range cases {
		if got := blockFor(c.maxRowW, c.listW); got != c.want {
			t.Errorf("blockFor(%d, %d) = %d, attendu %d", c.maxRowW, c.listW, got, c.want)
		}
	}
}

func TestFitBlockTruncatesInsteadOfWrapping(t *testing.T) {
	out := fitBlock(strings.Repeat("x", 200), 30, 40)
	if strings.Contains(out, "\n") {
		t.Errorf("fitBlock a replie la ligne: %q", out)
	}
	if w := lipgloss.Width(out); w != 40 {
		t.Errorf("largeur %d, attendu 40", w)
	}
}

func TestPinnedPickerKeepsOneLinePerOption(t *testing.T) {
	items := []PickerItem{
		{Display: "alpha", Value: "a"},
		{Display: "beta", Value: "b"},
		{Display: "gamma", Value: "c"},
	}
	for _, pinned := range []int{0, 200} {
		p := NewPicker("", items).SetSize(60, 20)
		if pinned > 0 {
			p = p.SetContentWidth(pinned)
		}
		view := p.View()
		seen := 0
		for _, l := range strings.Split(view, "\n") {
			if strings.Contains(l, "alpha") || strings.Contains(l, "beta") || strings.Contains(l, "gamma") {
				seen++
			}
		}
		if seen != len(items) {
			t.Errorf("pinned=%d: %d/%d options rendues", pinned, seen, len(items))
		}
		var idx []int
		for i, l := range strings.Split(view, "\n") {
			for _, it := range items {
				if strings.Contains(ansi.Strip(l), it.Display) {
					idx = append(idx, i)
				}
			}
		}
		for k := 1; k < len(idx); k++ {
			if idx[k] != idx[k-1]+1 {
				t.Errorf("pinned=%d: blank line between options %d and %d", pinned, idx[k-1], idx[k])
			}
		}
	}
}

func TestToggleRowAsksForTheOtherState(t *testing.T) {
	p := newTestPicker(t, PickerItem{
		Value:   "opt",
		Display: "off label",
		Toggle:  &ToggleSpec{On: "on label", Off: "off label", Value: false},
	})
	p, cmd := p.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd == nil {
		t.Fatal("Enter on a toggle row produced no command")
	}
	got, ok := cmd().(PickerToggleOptionMsg)
	if !ok {
		t.Fatalf("Enter on a toggle row emitted %T, want PickerToggleOptionMsg", cmd())
	}
	if got.Value != "opt" || !got.Next || got.Previous {
		t.Fatalf("got %+v, want Value=opt Next=true Previous=false", got)
	}

	p = newTestPicker(t, PickerItem{
		Value:   "opt",
		Display: "on label",
		Toggle:  &ToggleSpec{On: "on label", Off: "off label", Value: true},
	})
	_, cmd = p.Update(tea.KeyMsg{Type: tea.KeyEnter})
	got = cmd().(PickerToggleOptionMsg)
	if got.Next || !got.Previous {
		t.Fatalf("got %+v, want Next=false Previous=true", got)
	}
}

func TestPlainRowStillEmitsAResult(t *testing.T) {
	p := newTestPicker(t, PickerItem{Value: "opt", Display: "do the thing"})
	_, cmd := p.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if _, ok := cmd().(PickerResultMsg); !ok {
		t.Fatalf("Enter on a plain row emitted %T, want PickerResultMsg", cmd())
	}
}

func TestToggleOptionCmdReportsFailureWithTheRealState(t *testing.T) {
	boom := errors.New("refused")
	cmd := ToggleOptionCmd("opt", true, func(on bool) (bool, error) { return !on, boom })
	res := cmd().(ToggleOptionResultMsg)
	if !res.Failed || res.Err != boom {
		t.Fatalf("failure not reported: %+v", res)
	}
	if res.On {
		t.Fatal("On must be the state the setting REALLY has, not the one we asked for")
	}

	cmd = ToggleOptionCmd("opt", true, func(on bool) (bool, error) { return on, nil })
	res = cmd().(ToggleOptionResultMsg)
	if res.Failed || !res.On {
		t.Fatalf("success not reported: %+v", res)
	}
}

func TestToggleSpecDisplay(t *testing.T) {
	s := ToggleSpec{On: "ON", Off: "OFF"}
	if s.Display(true) != "ON" || s.Display(false) != "OFF" {
		t.Fatalf("Display returned %q / %q", s.Display(true), s.Display(false))
	}
}

func TestShortcutsHintKeepsFoldAndBackWhenNarrow(t *testing.T) {
	kb := func(k, d string) key.Binding {
		return key.NewBinding(key.WithKeys(k), key.WithHelp(k, d))
	}
	p := NewPicker("", []PickerItem{{Display: "a", Value: "a"}}).
		SetSize(88, 20).WithFoldState().SetHelpKeys(
		kb("F", "search"),
		kb("tab", "toggle"),
		kb("i", "info"),
		key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
		kb("enter", "install selection"),
	)
	plain := ansi.Strip(p.ShortcutsHint())
	for _, want := range []string{"←/→/l fold/unfold", "enter install selection", "esc/h/q back"} {
		if !strings.Contains(plain, want) {
			t.Errorf("narrow tree bar dropped %q: %s", want, plain)
		}
	}
}

func TestShortcutsHintFitsAndKeepsThePrimaryAction(t *testing.T) {
	kb := func(k, d string) key.Binding {
		return key.NewBinding(key.WithKeys(k), key.WithHelp(k, d))
	}
	p := NewPicker("", []PickerItem{
		{Display: "one", Value: "1"},
		{Display: "two", Value: "2"},
	}).SetSize(92, 20).SetHelpKeys(
		kb("tab/x", "select"),
		kb("i", "info"),
		kb("F", "search"),
		kb("right", "open"),
		kb("left", "close"),
		kb("enter", "install selection"),
	)

	hint := p.ShortcutsHint()
	plain := ansi.Strip(hint)
	if w := lipgloss.Width(plain); w > 92 {
		t.Errorf("hint is %d columns in a 92-column panel:\n%s", w, plain)
	}
	for _, want := range []string{"i info", "enter/l install selection"} {
		if !strings.Contains(plain, want) {
			t.Errorf("hint dropped %q — it must survive the fit:\n%s", want, plain)
		}
	}
	tiny := p.SetSize(24, 20).ShortcutsHint()
	if lipgloss.Height(tiny) != 1 {
		t.Errorf("hint wrapped at 24 columns:\n%s", ansi.Strip(tiny))
	}
}
