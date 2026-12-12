package main

import (
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestRunLogAlwaysQuits(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	m.w, m.h = 100, 34
	m.nav = []screen{scrInfo}
	m, _ = m.update(tuikit.InfoDismissedMsg{})
	if m.top() != scrMain || len(m.nav) != 1 {
		t.Fatalf("orphan info did not rewind, nav=%v", m.nav)
	}
}
