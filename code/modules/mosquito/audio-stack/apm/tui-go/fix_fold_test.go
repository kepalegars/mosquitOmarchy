package main

import (
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func TestFixPluginFoldersArriveCollapsedAndKeepTheirMarker(t *testing.T) {
	m := &model{
		nav:                []screen{scrFixPluginPick},
		w:                  100,
		h:                  34,
		folderExpanded:     map[string]bool{},
		folderFoldedByUser: map[string]bool{},
		fixPluginCache: []PluginItem{
			{Kind: "folder", Value: "folder:vst", Display: "VST plugins"},
			{Kind: "plugin", Value: "vst:2:/x/CrispyTuner.vst3", Display: "CrispyTuner", Parent: "folder:vst"},
			{Kind: "folder", Value: "folder:other", Display: "Other"},
		},
		fixAppliedPlugins: map[string]bool{"CrispyTuner": true},
		pluginChecked:     map[string]bool{},
	}
	m.rebuildFixPluginPicker()

	if len(m.folderExpanded) != 0 {
		t.Fatalf("a folder was force-opened on arrival: %v", m.folderExpanded)
	}
	for _, it := range m.picker.Items() {
		if it.Value == "vst:2:/x/CrispyTuner.vst3" {
			t.Fatal("a plugin is visible while its folder is collapsed")
		}
	}
	marked := false
	for _, it := range m.picker.Items() {
		if it.Value == "folder:vst" && it.TrailingBadge == fixAppliedBadge {
			marked = true
		}
	}
	if !marked {
		t.Error("the closed folder lost its applied-fix marker")
	}

	got := pressArrow(t, *m, tea.KeyRight)
	if !got.folderExpanded["folder:vst"] {
		t.Fatal("→ did not open the folder")
	}
	for i := 0; i < 3; i++ {
		got.rebuildFixPluginPicker()
		if !got.folderExpanded["folder:vst"] {
			t.Fatalf("rebuild %d closed a folder the user had opened", i+1)
		}
	}
	got2 := pressArrow(t, got, tea.KeyLeft)
	if got2.folderExpanded["folder:vst"] {
		t.Fatal("← did not fold the folder")
	}
	for i := 0; i < 3; i++ {
		got2.rebuildFixPluginPicker()
		if got2.folderExpanded["folder:vst"] {
			t.Fatalf("rebuild %d re-opened a folder the user had folded", i+1)
		}
	}
}

func TestFixPluginFoldFromInsideTheFolder(t *testing.T) {
	m := &model{
		nav:            []screen{scrFixPluginPick},
		w:              100,
		h:              34,
		folderExpanded: map[string]bool{"folder:vst": true},
		fixPluginCache: []PluginItem{
			{Kind: "folder", Value: "folder:vst", Display: "VST plugins"},
			{Kind: "plugin", Value: "vst:2:/x/CrispyTuner.vst3", Display: "CrispyTuner", Parent: "folder:vst"},
		},
		pluginChecked: map[string]bool{},
	}
	m.rebuildFixPluginPicker()
	for i, it := range m.picker.Items() {
		if it.Value == "vst:2:/x/CrispyTuner.vst3" {
			m.picker = m.picker.SelectIndex(i)
		}
	}
	if got := m.picker.SelectedValue(); got != "vst:2:/x/CrispyTuner.vst3" {
		t.Fatalf("cursor is on %q, want the plugin row", got)
	}
	got := pressArrow(t, *m, tea.KeyLeft)
	if !got.folderExpanded["folder:vst"] {
		t.Error("← from a plugin closed instead of focusing its folder")
	}
	if v := got.picker.SelectedValue(); v != "folder:vst" {
		t.Errorf("cursor is on %q, want the folder name", v)
	}
	got = pressArrow(t, got, tea.KeyLeft)
	if got.folderExpanded["folder:vst"] {
		t.Error("← from the folder did not close it")
	}
	if v := got.picker.SelectedValue(); v != "folder:vst" {
		t.Errorf("cursor is on %q after folding, want the folder we closed", v)
	}
}
