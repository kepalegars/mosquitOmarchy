package main

import (
	"testing"

	tea "github.com/charmbracelet/bubbletea"

	"mosquitomarchy.local/tui-kit"
)

func TestToggleDoesNotMoveTheCursor(t *testing.T) {
	items := []ExecToggleItem{
		{Display: "SubLabXL.exe", Value: "/x/SubLabXL.exe", Shown: true},
		{Display: "RX 11.exe", Value: "/x/RX11.exe", Shown: false},
		{Display: "Neuron.exe", Value: "/x/Neuron.exe", Shown: false},
	}

	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrExecsToggle}
	m.picker = tuikit.NewPicker("execs", execItemsToPicker(items)).
		SetSize(m.contentSize()).SelectIndex(0)

	np, cmd := m.picker.Update(tea.KeyMsg{Type: tea.KeyTab})
	m.picker = np
	if cmd == nil {
		t.Fatalf("tab produced no command")
	}
	_, ok := cmd().(tuikit.PickerToggleMsg)
	if !ok {
		t.Fatalf("tab produced %T, want PickerToggleMsg", cmd())
	}
	if m.picker.Index() != 0 {
		t.Fatalf("the kit itself moved the cursor to %d", m.picker.Index())
	}

	after := []ExecToggleItem{
		{Display: "SubLabXL.exe", Value: "/x/SubLabXL.exe", Shown: false},
		{Display: "RX 11.exe", Value: "/x/RX11.exe", Shown: false},
		{Display: "Neuron.exe", Value: "/x/Neuron.exe", Shown: false},
	}
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker("execs", execItemsToPicker(after)).SetSize(m.contentSize())
	})

	if m.picker.SelectedValue() != "/x/SubLabXL.exe" {
		t.Errorf("after toggling the first row the cursor is on %q, want SubLabXL",
			m.picker.SelectedValue())
	}
}

func TestToggleThroughUpdateKeepsTheRow(t *testing.T) {
	for _, key := range []tea.KeyMsg{
		{Type: tea.KeyTab},
		{Type: tea.KeyRunes, Runes: []rune{'x'}},
		{Type: tea.KeyEnter},
	} {
		items := []ExecToggleItem{
			{Display: "SubLabXL.exe", Value: "/x/SubLabXL.exe", Shown: true},
			{Display: "RX 11.exe", Value: "/x/RX11.exe", Shown: false},
			{Display: "Neuron.exe", Value: "/x/Neuron.exe", Shown: false},
		}
		m := initialModel()
		m.w, m.h = 120, 40
		m.nav = []screen{scrMain, scrExecsToggle}
		m.picker = tuikit.NewPicker("execs", execItemsToPicker(items)).SetSize(m.contentSize())

		out, cmd := m.update(key)
		if cmd == nil {
			continue
		}
		msg := cmd()
		if _, is := msg.(execToggleMsg); !is {
			continue
		}
		et, _ := msg.(execToggleMsg)
		et.items = []ExecToggleItem{
			{Display: "SubLabXL.exe", Value: "/x/SubLabXL.exe", Shown: false},
			{Display: "RX 11.exe", Value: "/x/RX11.exe", Shown: false},
			{Display: "Neuron.exe", Value: "/x/Neuron.exe", Shown: false},
		}
		out2, _ := out.(model).update(et)
		got := out2.(model)
		if got.picker.SelectedValue() != "/x/SubLabXL.exe" {
			t.Errorf("key %v: after toggling the first row the cursor is on %q, want SubLabXL",
				key.Type, got.picker.SelectedValue())
		}
	}
}

func TestEnteringFromAnotherScreenDoesNotImportItsRow(t *testing.T) {
	main := []tuikit.PickerItem{
		{Display: "Installed plugins", Value: "list"},
		{Display: "Install a plugin", Value: "install"},
		{Display: "Settings", Value: "settings"},
	}
	execs := []tuikit.PickerItem{
		{Display: "●  SubLabXL.exe", Value: "/x/a.exe"},
		{Display: "○  RX 11.exe", Value: "/x/b.exe"},
		{Display: "○  Neuron.exe", Value: "/x/c.exe"},
	}

	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain}
	m.picker = tuikit.NewPicker("main", main).SetSize(m.contentSize()).SelectIndex(1)

	m.push(scrExecsToggle)
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker("execs", execs).SetSize(m.contentSize())
	})

	if m.picker.Index() != 0 {
		t.Fatalf("entering the screen landed on row %d (%q), want row 0",
			m.picker.Index(), m.picker.SelectedValue())
	}

	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker("execs", []tuikit.PickerItem{
			{Display: "○  SubLabXL.exe", Value: "/x/a.exe"},
			{Display: "○  RX 11.exe", Value: "/x/b.exe"},
			{Display: "○  Neuron.exe", Value: "/x/c.exe"},
		}).SetSize(m.contentSize())
	})
	if m.picker.SelectedValue() != "/x/a.exe" {
		t.Errorf("after the first toggle the cursor is on %q, want SubLabXL", m.picker.SelectedValue())
	}
}
