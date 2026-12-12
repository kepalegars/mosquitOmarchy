package main

import (
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestPrefixTempsRowAndConfirm(t *testing.T) {
	found := false
	for _, it := range vstMenuItems(Status{}) {
		if it.Value != "cleanup_prefix_temps" {
			continue
		}
		found = true
		if it.Disabled {
			t.Fatal("temp cleanup row must be available even on a tidy machine")
		}
	}
	if !found {
		t.Fatal("temp cleanup row missing from the Wine submenu")
	}

	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrVstMenu}
	next, _ := m.handleVstMenuChoice("cleanup_prefix_temps")
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("handler returned %T, want model", next)
	}
	if got, want := mm.top(), scrPrefixTempsConfirm; got != want {
		t.Fatalf("top = %v, want scrPrefixTempsConfirm", got)
	}
	_ = mm.View()

	back, _ := mm.update(tuikit.ConfirmResultMsg{Yes: false})
	got := back.(model)
	if got.top() != scrVstMenu {
		t.Fatalf("cancel left screen %v, want scrVstMenu", got.top())
	}

	run, _ := mm.update(tuikit.ConfirmResultMsg{Yes: true})
	if got := run.(model).top(); got != scrPrefixTempsRunning {
		t.Fatalf("after Yes screen = %v, want scrPrefixTempsRunning", got)
	}
}
