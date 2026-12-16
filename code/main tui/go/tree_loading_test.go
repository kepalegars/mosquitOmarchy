package main

import "testing"

func TestTreeLoadingSurvivesBlink(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup}
	m.w, m.h = 100, 34
	m.treeMode = "uninstall"
	m.treeLoading = true
	m.setupPicker = loadingTreePicker(m)
	m, _ = m.update(blinkMsg{})
	m.setupPicker = m.rebuildSetup()
	found := false
	for _, it := range m.setupPicker.Items() {
		if it.Display == "loading…" {
			found = true
		}
	}
	if !found {
		t.Fatalf("loading row wiped while treeLoading")
	}
	m, _ = m.update(setupMsg{folders: []FolderRec{{Folder: "apps", Label: "Apps"}}})
	if m.treeLoading {
		t.Fatalf("treeLoading still set after arrival")
	}
}
