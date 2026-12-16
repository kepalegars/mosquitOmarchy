package main

import "testing"

func healthSquareOnMainRow(m model) bool {
	for _, it := range m.mainPicker.Items() {
		if it.Value == "health" {
			return it.TrailingBadge == "■"
		}
	}
	return false
}

func TestHealthSquareFollowsLatestCheck(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	m.w, m.h = 100, 34
	m.mainPicker = m.rebuildMainMenu()

	m, _ = m.update(healthMsg{items: []HealthRec{{ID: "hook", Label: "hook"}}})
	if !healthSquareOnMainRow(m) {
		t.Fatalf("square missing although the check found something")
	}
	m, _ = m.update(healthMsg{})
	if healthSquareOnMainRow(m) {
		t.Fatalf("square stuck after a clean check")
	}
	m.healthItems = []HealthRec{{ID: "stale", Label: "stale"}}
	m.mainPicker = m.rebuildMainMenu()
	if !healthSquareOnMainRow(m) {
		t.Fatalf("setup: stale square expected before open")
	}
	m.healthItems = nil
	m.healthChecked = map[string]bool{}
	m.mainPicker = m.rebuildMainMenu()
	if healthSquareOnMainRow(m) {
		t.Fatalf("stale square survived opening Health")
	}
}

func TestHealthResultDoesNotOpenThePage(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	m.w, m.h = 100, 34
	m, _ = m.update(healthMsg{items: []HealthRec{{ID: "hook", Label: "hook"}}})
	if m.top() != scrMain {
		t.Fatalf("health result opened screen %v instead of staying on the menu", m.top())
	}
	if !healthSquareOnMainRow(m) {
		t.Fatal("health finding should still show the square")
	}
}
