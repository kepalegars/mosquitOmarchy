package main

import (
	"testing"

	"mosquitomarchy.local/tui-kit"
)

func TestSeeLogThenEscReachesTheMenu(t *testing.T) {
	stacks := map[string][]screen{
		"plain install":      {scrMain, scrInstalling},
		"auto apply":         {scrInstalling}, // replaced onto a 1-deep stack
		"auto apply, none":   {scrInstalling},
		"manual apply, back": {scrMain, scrFixChoose},
	}

	for name, st := range stacks {
		m := initialModel()
		m.w, m.h = 120, 40
		m.nav = append([]screen{}, st...)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		m.installLog = "install log"
		m.replace(scrRunnerSuccessConfirm)

		out, _ := m.update(tuikit.ConfirmResultMsg{})
		got := out.(model)
		if got.top() != scrInfo {
			t.Fatalf("%s: \"See log\" landed on %d, want the log (%d)", name, got.top(), scrInfo)
		}
		out2, _ := got.update(tuikit.InfoDismissedMsg{})
		esc := out2.(model)
		if esc.top() != scrMain {
			t.Errorf("%s: Esc off the log landed on screen %d, want the main menu",
				name, esc.top())
		}
	}
}

func TestSuccessBackReachesTheMenu(t *testing.T) {
	for _, st := range [][]screen{{scrMain, scrInstalling}, {scrInstalling}} {
		m := initialModel()
		m.w, m.h = 120, 40
		m.nav = append([]screen{}, st...)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		m.replace(scrRunnerSuccessConfirm)

		out, _ := m.update(tuikit.ConfirmResultMsg{Yes: true})
		if got := out.(model); got.top() != scrMain {
			t.Errorf("stack %v: Back landed on %d, want the main menu", st, got.top())
		}
	}
}
