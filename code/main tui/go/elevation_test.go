package main

import (
	"errors"
	"strings"
	"testing"
	"time"

	tuikit "mosquitomarchy.local/tui-kit"
)

func elevationFailureModel(t *testing.T) model {
	t.Helper()
	m := initialModel()
	m.w, m.h = 100, 34
	m.nav = []screen{scrMain, scrSetup}
	m.push(scrWorking)
	m.workOp = "Setup"
	m.workStart = time.Now()
	m.pendingAction = "apply"
	m.selected["apps:reaper"] = true
	m.setupItems = []SetupItemRec{{Folder: "apps", Key: "reaper", Label: "reaper"}}
	m.setupByValue[setupValue("apps", "reaper")] = m.setupItems[0]
	out := []byte("mosquitomarchy: elevation failed — sudo/polkit authentication was cancelled or could not be completed; no action was run.\n" +
		"{\"error\":\"elevation_failed\"}\n")
	return feedStreamedRun(t, m, out, errors.New("exit status 3"))
}

// A cancelled/failed sudo prompt aborts before any module runs. The failure
// prompt must name the cause, keep the ticks, and offer the log and a back path.
func TestElevationFailureAbortsAndKeepsSelection(t *testing.T) {
	m := elevationFailureModel(t)
	if m.pendingAction != "elevation-failed" {
		t.Fatalf("pendingAction = %q, want elevation-failed", m.pendingAction)
	}
	for _, want := range []string{"Elevation was cancelled or failed", "Nothing was installed or removed", "still ticked"} {
		if !strings.Contains(m.pendingMsg, want) {
			t.Errorf("prompt missing %q: %q", want, m.pendingMsg)
		}
	}
	if !m.selected["apps:reaper"] {
		t.Fatal("selection was dropped on elevation failure")
	}

	// "View the log": dismissing it returns to Setup with the ticks intact.
	m2, _ := m.update(tuikit.ConfirmResultMsg{Yes: true})
	if m2.top() != scrInfo {
		t.Fatalf("View the log left top=%d, want scrInfo", m2.top())
	}
	m3, _ := m2.update(tuikit.InfoDismissedMsg{})
	if m3.top() != scrSetup || !m3.selected["apps:reaper"] {
		t.Fatalf("closing the log left top=%d selected=%v", m3.top(), m3.selected)
	}

	// "Back" (or Esc) returns without touching the ticks.
	m4, _ := elevationFailureModel(t).update(tuikit.ConfirmResultMsg{Canceled: true})
	if m4.top() != scrSetup || !m4.selected["apps:reaper"] {
		t.Fatalf("Back lost the selection: top=%d selected=%v", m4.top(), m4.selected)
	}
}
