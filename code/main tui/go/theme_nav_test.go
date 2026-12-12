package main

import (
	"os"
	"testing"

	"mosquitomarchy.local/tui-kit"
)

func TestThemeDoneBackReachesTheMenu(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain}

	mm, _ := m.startWorking("Creating the theme", "theme-create")
	if mm.top() != scrWorking {
		t.Fatalf("the runner is not on top: %d", mm.top())
	}
	mm.themeCreated = "Nebula"
	mm.themeDonePicker = mm.rebuildThemeDone()
	mm.replace(scrThemeDone)

	if len(mm.nav) != 1 || mm.top() != scrThemeDone {
		t.Fatalf("stack is %v, want the success screen alone over the menu", mm.nav)
	}

	logFile := t.TempDir() + "/create.log"
	if err := os.WriteFile(logFile, []byte("out\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	mm.nav = []screen{scrMain, scrThemeDone}
	mm.themeLog = logFile
	mm, _ = mm.themePicked(scrThemeDone, tuikit.PickerResultMsg{Value: "log"})
	if mm.top() != scrInfo {
		t.Fatalf("the log did not open: %v", mm.nav)
	}
	mm.pop()
	if mm.top() != scrMain {
		t.Fatalf("Esc off the log landed on %d, want the main menu", mm.top())
	}

	mm.resetThemeFlow()
	mm.nav = []screen{scrMain, scrThemeDone}
	mm.pop()
	if mm.top() != scrMain {
		t.Fatalf("Back on the success screen landed on %d, want the main menu", mm.top())
	}
}

func TestThemeApplyDoesNotStack(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain}
	m.themeCreated = "Nebula"

	mm, _ := m.startWorking("Applying the theme", "theme-apply", "Nebula")
	if len(mm.nav) != 1 || mm.top() != scrWorking {
		t.Fatalf("stack is %v, want the runner alone over the menu", mm.nav)
	}

	done, _ := mm.update(themeCreateMsg{name: "Nebula"})
	if len(done.nav) != 1 || done.top() != scrMain {
		t.Fatalf("after applying, stack is %v, want the main menu alone", done.nav)
	}
}
