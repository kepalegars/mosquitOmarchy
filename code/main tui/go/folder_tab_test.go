package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func TestTabOnFolderTicksAll(t *testing.T) {
	m := flatSetup()
	m.nav = []screen{scrMain, scrSetup}
	m.w, m.h = 100, 34
	m.treeMode = "install"
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	var cmd tea.Cmd
	m.setupPicker, cmd = m.setupPicker.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("\t")})
	_ = cmd
	m, _ = m.update(tuikit.PickerToggleMsg{Value: "cat:apps"})
	if !m.selected[setupValue("apps", "reaper")] || !m.selected[setupValue("apps", "extracto")] {
		t.Fatalf("folder Tab did not tick the children: %v", m.selected)
	}
	m, _ = m.update(tuikit.PickerToggleMsg{Value: "cat:apps"})
	if m.selected[setupValue("apps", "reaper")] || m.selected[setupValue("apps", "extracto")] {
		t.Fatalf("second folder Tab did not untick: %v", m.selected)
	}
}

func TestFolderSquareNeedsFullTick(t *testing.T) {
	m := flatSetup()
	m.w, m.h = 100, 34
	m.treeMode = "install"
	square := func() bool {
		for _, it := range m.rebuildSetup().Items() {
			if it.Value == "cat:apps" {
				return it.TrailingBadge == "■"
			}
		}
		return false
	}
	m.selected[setupValue("apps", "reaper")] = true
	if square() {
		t.Fatalf("partial tick filled the folder square")
	}
	m.selected[setupValue("apps", "extracto")] = true
	if !square() {
		t.Fatalf("full tick did not fill the folder square")
	}
	filled := false
	for _, it := range m.rebuildSetup().Items() {
		if it.Value == "cat:apps" {
			filled = it.Filled
		}
	}
	if !filled {
		t.Fatalf("full tick did not fill the folder glyph")
	}
}

func TestParentFolderSquareFillsWhenNestedFoldersTicked(t *testing.T) {
	m := model{
		setupFolders: []FolderRec{
			{Folder: "themes", Label: "Themes"},
			{Folder: "user", Label: "user", Parent: "themes"},
			{Folder: "defaults", Label: "defaults", Parent: "themes"},
		},
		setupItems: []SetupItemRec{
			{Folder: "user", Key: "achraf67", Label: "achraf67"},
			{Folder: "defaults", Key: "stocktheme:nord", Label: "nord"},
		},
		selected: map[string]bool{
			setupValue("user", "achraf67"):            true,
			setupValue("defaults", "stocktheme:nord"): true,
		},
	}
	filled := func() bool {
		for _, r := range m.buildSetupRows(false, allFoldersOpen(m), m.setupIndex(false)) {
			if r.Value == "cat:themes" {
				return r.Filled
			}
		}
		t.Fatal("themes folder row missing")
		return false
	}
	if !filled() {
		t.Fatalf("themes square empty although every nested theme is ticked")
	}
	delete(m.selected, setupValue("defaults", "stocktheme:nord"))
	if filled() {
		t.Fatalf("themes square filled on a partial tick")
	}
}

func TestEnterOnItemInstallsWholeTickedFolder(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m, _ = m.update(tuikit.PickerToggleMsg{Value: "cat:apps"})
	if !m.selected[setupValue("apps", "reaper")] || !m.selected[setupValue("apps", "extracto")] {
		t.Fatalf("folder tick did not select its children: %v", m.selected)
	}
	m.setupPicker = m.setupPicker.SelectValue("item:apps:reaper")
	m, _ = m.screenPicked(tuikit.PickerResultMsg{Value: "item:apps:reaper"})
	if len(m.pendingArgs) != 1 {
		t.Fatalf("pendingArgs = %#v, want one grouped plan", m.pendingArgs)
	}
	plan := m.pendingArgs[0]
	if !strings.Contains(plan, "reaper") || !strings.Contains(plan, "extracto") {
		t.Fatalf("Enter installed %q, want both ticked apps", plan)
	}
}

func TestCategoryInfoExplainsPurposeThenContents(t *testing.T) {
	m := flatSetup()
	info := m.categoryInfo("apps")
	purpose := categoryPurpose["apps"]
	if purpose == "" {
		t.Fatal("apps category has no purpose text")
	}
	if !strings.Contains(info, purpose) {
		t.Fatalf("category info lost the purpose:\n%s", info)
	}
	if !strings.Contains(info, "reaper") || !strings.Contains(info, "extracto") {
		t.Fatalf("category info lost the contents:\n%s", info)
	}
	if strings.Index(info, purpose) > strings.Index(info, "reaper") {
		t.Fatalf("purpose must come before the item list:\n%s", info)
	}
}

func TestRealKeysFolderThenEnterOnChild(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyTab})
	if !m.selected[setupValue("apps", "reaper")] || !m.selected[setupValue("apps", "extracto")] {
		t.Fatalf("Tab on folder did not tick children: %v (cursor %q)", m.selected, m.setupPicker.SelectedValue())
	}
	m.setupPicker = m.setupPicker.SelectValue("item:apps:reaper")
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if len(m.pendingArgs) != 1 || !strings.Contains(m.pendingArgs[0], "extracto") {
		t.Fatalf("Enter after folder Tab = %#v (top %v, cursor %q)", m.pendingArgs, m.top(), m.setupPicker.SelectedValue())
	}
}

func TestEnterOnUntickedFolderDoesNothing(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if m.top() != scrSetup || m.pendingAction != "" || len(m.pendingArgs) != 0 {
		t.Fatalf("unticked folder Enter acted: top=%v action=%q args=%v", m.top(), m.pendingAction, m.pendingArgs)
	}
	if len(m.selected) != 0 {
		t.Fatalf("folder Enter auto-ticked rows: %v", m.selected)
	}
}

func TestEnterOnUntickedItemDoesNothing(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.setupPicker = m.setupPicker.SelectValue("item:apps:reaper")
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if m.top() != scrSetup || m.pendingAction != "" || len(m.pendingArgs) != 0 {
		t.Fatalf("unticked item Enter acted: top=%v action=%q args=%v", m.top(), m.pendingAction, m.pendingArgs)
	}
}

func TestEnterOnTickedFolderInstallsTickedSet(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m, _ = m.update(tuikit.PickerToggleMsg{Value: "cat:apps"})
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if m.top() != scrConfirm || m.pendingAction != "apply" {
		t.Fatalf("ticked folder Enter did not open the install confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	plan := strings.Join(m.pendingArgs, "|")
	if !strings.Contains(plan, "reaper") || !strings.Contains(plan, "extracto") {
		t.Fatalf("ticked folder Enter plan = %q, want both apps", plan)
	}
}

func TestEnterAppliesSelectionsAcrossFolders(t *testing.T) {
	m := flatSetup()
	m.treeMode = "install"
	m.selected[setupValue("apps", "reaper")] = true
	m.selected[setupValue("mosquito", "live-mode")] = true
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if m.top() != scrConfirm || m.pendingAction != "apply" {
		t.Fatalf("cross-folder Enter did not confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	plan := strings.Join(m.pendingArgs, "|")
	if !strings.Contains(plan, "reaper") || !strings.Contains(plan, "live-mode") {
		t.Fatalf("cross-folder plan = %q, want both checked rows", plan)
	}
}

func TestEnterOnCatalogFolderStaysInert(t *testing.T) {
	for _, folder := range []string{"fixes", "tweaks", "preinstalls", "patches"} {
		m := flatSetup()
		m.setupFolders = append(m.setupFolders, FolderRec{Folder: folder, Label: folder})
		m.setupItems = append(m.setupItems, SetupItemRec{Folder: folder, Key: "x", Label: "x"})
		m.setupPicker = m.rebuildSetup()
		m.setupPicker = m.setupPicker.SelectValue("cat:" + folder)
		m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
		if m.top() != scrSetup || m.pendingAction != "" || m.pendingArgs != nil {
			t.Fatalf("%s: folder Enter acted as a module install (top=%v action=%q args=%v)", folder, m.top(), m.pendingAction, m.pendingArgs)
		}
	}
}

func TestFolderInstallConfirmShowsShortfall(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.setupPicker.SelectValue("cat:apps")
	m, _ = m.update(tuikit.PickerToggleMsg{Value: "cat:apps"})
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	m.applySpaceMsg(spaceMsg{seq: m.spaceSeq, rec: DiskRec{FreeKB: 1024, NeedKB: 4096}})
	if !strings.Contains(m.confirm.Message, notEnough) {
		t.Fatalf("folder confirm lost the warning: %q", m.confirm.Message)
	}
}
