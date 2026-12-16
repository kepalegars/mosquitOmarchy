package main

import "testing"

func updateSquareOnMainRow(m model) bool {
	for _, it := range m.mainPicker.Items() {
		if it.Value == "update" {
			return it.TrailingBadge == "■"
		}
	}
	return false
}

func TestUpdateSquareFollowsChecks(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrUpdate}
	m.w, m.h = 100, 34
	m.updateChecking, m.healthChecking = false, false
	m.mainPicker = m.rebuildMainMenu()
	if updateSquareOnMainRow(m) {
		t.Fatalf("square present before any check")
	}
	m, _ = m.update(queryMsg{kind: "update", update: UpdateRec{RepoUpdate: true}})
	if !updateSquareOnMainRow(m) {
		t.Fatalf("square missing although the check found a repo update (top=%v)", m.top())
	}
	m, _ = m.update(queryMsg{kind: "update", update: UpdateRec{}})
	if updateSquareOnMainRow(m) {
		t.Fatalf("square stuck after a clean check")
	}
}
