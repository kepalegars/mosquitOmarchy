package main

import (
	"fmt"
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

// mixedSetup builds a Setup model with one module and one missing stock app
// ticked.
func mixedSetup(t *testing.T) model {
	t.Helper()
	m := flatSetup()
	m.treeMode = "install"
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "preinstalls", Label: "Preinstalls"})
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "preinstalls", Key: "preinstall:obsidian", Label: "Obsidian",
	})
	m.selected[setupValue("apps", "reaper")] = true
	m.selected[setupValue("preinstalls", "preinstall:obsidian")] = true
	return m
}

// TestMixedSelectionGetsOneConfirm: modules + stock apps share a single
// question whose recap lists both halves, instead of a preinstall-only prompt
// followed by a second install prompt.
func TestMixedSelectionGetsOneConfirm(t *testing.T) {
	m := mixedSetup(t)
	m, _ = m.confirmInstallSelection()
	if m.top() != scrConfirm {
		t.Fatalf("mixed selection did not confirm, top=%d", m.top())
	}
	if m.pendingAction != "preinstalls-install" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "obsidian" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want the stock half in front", m.pendingAction, m.pendingArgs)
	}
	if len(m.pendingInstallPlan) == 0 {
		t.Fatal("the module half was not stashed behind the stock half")
	}
	txt := m.confirm.View()
	for _, want := range []string{"Install 2 selected item(s)", "reaper", "Obsidian"} {
		if !strings.Contains(txt, want) {
			t.Fatalf("single confirm recap missing %q:\n%s", want, txt)
		}
	}
}

// TestMixedUninstallGetsOneConfirm: a mixed Uninstall selection asks once,
// listing modules and stock apps together, and runs the module half as soon as
// the removal is done.
func TestMixedUninstallGetsOneConfirm(t *testing.T) {
	m := mixedSetup(t)
	m.treeMode = "uninstall"
	m, _ = m.confirmUninstallSelection()
	if m.top() != scrConfirm {
		t.Fatalf("mixed uninstall did not confirm, top=%d", m.top())
	}
	if m.pendingAction != "preinstalls-remove" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "obsidian" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want the stock half in front", m.pendingAction, m.pendingArgs)
	}
	if len(m.uninstallWait) != 1 || m.uninstallWait[0] != "reaper" {
		t.Fatalf("uninstallWait = %q, want the module held behind the removal", m.uninstallWait)
	}
	txt := m.confirm.View()
	for _, want := range []string{"Uninstall 2 selected item(s)", "reaper", "Obsidian"} {
		if !strings.Contains(txt, want) {
			t.Fatalf("single confirm recap missing %q:\n%s", want, txt)
		}
	}
	m, _ = m.update(preinstallsMsg{done: "obsidian removed"})
	if m.top() == scrConfirm {
		t.Fatal("the already-confirmed uninstall asked a second question")
	}
}

// half AND the stashed module plan, so a later removal result cannot replay a
// selection the user declined.
func TestDecliningMixedSelectionKeepsEverything(t *testing.T) {
	m := mixedSetup(t)
	m, _ = m.confirmInstallSelection()
	m, _ = m.update(tuikit.ConfirmResultMsg{Yes: false})
	if m.pendingInstallPlan != nil {
		t.Fatalf("declined selection left a plan to replay: %q", m.pendingInstallPlan)
	}
	if len(m.selected) != 2 {
		t.Fatalf("declining changed the ticks: %v", m.selected)
	}
}

// TestLargeSelectionRecapScrolls: a recap taller than the window scrolls with
// the kit's list instead of pushing the modal off the screen.
func TestLargeSelectionRecapScrolls(t *testing.T) {
	m := flatSetup()
	m.w, m.h = 100, 30
	for i := 0; i < 20; i++ {
		key := fmt.Sprintf("app%02d", i)
		m.setupItems = append(m.setupItems, SetupItemRec{Folder: "apps", Key: key, Label: key})
		m.selected[setupValue("apps", key)] = true
	}
	m, _ = m.confirmInstallSelection()
	if !strings.Contains(m.confirm.View(), "↑/↓") {
		t.Fatal("large recap does not scroll")
	}
}

// TestSetupPreinstallSelectionAsksInstall: Enter with ticked preinstall rows
// in Setup asks to install the missing stock apps (nothing happens silently,
// and nothing reaches the module install plan).
func TestSetupPreinstallSelectionAsksInstall(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.nav = []screen{scrMain, scrSetup, scrSetupCat}
	m.w, m.h = 120, 40
	m.setupCat = "preinstalls"
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "preinstalls", Key: "preinstall:obsidian", Label: "Obsidian",
	})
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "preinstalls", Label: "Preinstalls"})
	m.folderOpen["preinstalls"] = true
	m.selected[setupValue("preinstalls", "preinstall:obsidian")] = true
	m.setupCatPicker = m.rebuildSetupCat()
	m, _ = m.update(tuikit.PickerResultMsg{Value: "item:preinstalls:preinstall:obsidian"})
	if m.top() != scrConfirm {
		t.Fatalf("Enter did not ask, top=%d", m.top())
	}
	if m.pendingAction != "preinstalls-install" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "obsidian" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want preinstalls-install [obsidian]", m.pendingAction, m.pendingArgs)
	}
	if len(m.pendingInstallPlan) != 0 {
		t.Fatalf("pure preinstall selection stashed an install plan: %q", m.pendingInstallPlan)
	}
}

// TestResumeInstallPlanStartsWithoutSecondPrompt: the module plan was already
// covered by the mixed selection's single confirmation, so it starts straight
// away instead of asking again.
func TestResumeInstallPlanStartsWithoutSecondPrompt(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.pendingInstallPlan = []string{"apps\treaper"}
	m.setupFolders = []FolderRec{{Folder: "apps", Label: "Apps"}}
	m.setupItems = []SetupItemRec{{Folder: "apps", Key: "reaper", Label: "reaper"}}
	m.setupByValue = map[string]SetupItemRec{
		setupValue("apps", "reaper"): {Folder: "apps", Key: "reaper", Label: "reaper"},
	}
	m, _ = m.resumeInstallPlan()
	if m.top() == scrConfirm {
		t.Fatal("the already-confirmed plan asked a second question")
	}
	if m.pendingAction != "apply" {
		t.Fatalf("pendingAction = %q, want apply", m.pendingAction)
	}
	if len(m.pendingInstallPlan) != 0 {
		t.Fatalf("stash not consumed: %q", m.pendingInstallPlan)
	}
}
