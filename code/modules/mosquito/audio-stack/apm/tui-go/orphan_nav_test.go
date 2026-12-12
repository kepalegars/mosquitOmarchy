package main

import (
	"strings"
	"testing"

	"mosquitomarchy.local/tui-kit"
)

func TestEscFromUntrackedShowsTheMainMenu(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrReconcileOrphansTick}

	m.picker = tuikit.NewPicker("Found on disk but not tracked",
		[]tuikit.PickerItem{
			{Display: "iZotope/Neutron 5.vst3", Value: "a"},
			{Display: "RX 11 Connect.vst3", Value: "b"},
		}).SetSize(m.contentSize())

	m.pop()

	if m.top() != scrMain {
		t.Fatalf("left on screen %d, want the main menu", m.top())
	}
	view := m.picker.View()
	for _, want := range mainItems() {
		if want.Value == "back" || want.Value == "quit" {
			continue
		}
		if !strings.Contains(view, strings.TrimSpace(want.Display)) {
			t.Errorf("the main menu is missing %q; it shows:\\n%s", want.Display, view)
		}
	}
	if strings.Contains(view, "RX 11 Connect") {
		t.Errorf("an orphan row survived on the main menu:\\n%s", view)
	}
}

func TestPushThenPopRestoresTheMainMenu(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain}
	m.syncPickerToTop()

	m.push(scrReconcileOrphansTick)
	m.picker = tuikit.NewPicker("x", []tuikit.PickerItem{{Display: "LEAKED", Value: "x"}}).SetSize(m.contentSize())
	m.pop()

	if strings.Contains(m.picker.View(), "LEAKED") {
		t.Errorf("the main menu still shows the other screen's row:\\n%s", m.picker.View())
	}
}
