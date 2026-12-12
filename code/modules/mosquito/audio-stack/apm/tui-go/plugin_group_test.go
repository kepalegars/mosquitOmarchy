package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func TestPluginRowMergesFormatsIntoOneLine(t *testing.T) {
	items := []Item{
		{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
		{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One",
			Parent: "vendor:FabFilter", Formats: "vst2,vst3,clap"},
	}
	m := &model{
		nav: []screen{scrUninstallPick}, w: 100, h: 40,
		uninstallCache: items, uninstallChecked: map[string]bool{},
		folderExpanded: map[string]bool{"vendor:FabFilter": true},
	}
	m.rebuildUninstallPicker()
	rows := m.picker.Items()

	if len(rows) != 2 {
		t.Fatalf("got %d rows, want 2 (folder + one merged plugin)", len(rows))
	}
	if rows[0].Suffix != "  0/1" {
		t.Errorf("the vendor count should count PLUGINS, got %q", rows[0].Suffix)
	}
	if !strings.Contains(rows[1].Display, "FabFilter One") {
		t.Errorf("child label = %q", rows[1].Display)
	}
	if got := rows[1].Suffix; got != "  [v2 v3 clap]" {
		t.Errorf("format suffix = %q, want %q", got, "  [v2 v3 clap]")
	}
}

func TestPluginRowActsOnEveryInstalledFormat(t *testing.T) {
	p := PluginItem{
		Value:    "vst:vst2:/x/Pro-Q.dll",
		Variants: "vst:vst2:/x/Pro-Q.dll;vst:vst3:/x/Pro-Q.vst3;vst:clap:/x/Pro-Q.clap",
	}
	got := p.AllValues()
	if len(got) != 3 {
		t.Fatalf("AllValues = %v, want the 3 installed formats", got)
	}
	if got[0] != "vst:vst2:/x/Pro-Q.dll" {
		t.Errorf("AllValues[0] = %q, want the row's own value", got[0])
	}
	seen := map[string]bool{}
	for _, v := range got {
		if seen[v] {
			t.Errorf("duplicate in AllValues: %q", v)
		}
		seen[v] = true
	}
	if n := len((PluginItem{Value: "vst:vst2:/x/A.dll"}).AllValues()); n != 1 {
		t.Errorf("single-format plugin produced %d actions, want 1", n)
	}
}

func TestVendorFolderResolvesToItsVendor(t *testing.T) {
	items := []PluginItem{
		{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
		{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Vendor: "FabFilter", Parent: "vendor:FabFilter"},
	}
	if got := vendorOfFolder(items, "vendor:FabFilter"); got != "FabFilter" {
		t.Errorf("vendorOfFolder = %q, want FabFilter", got)
	}
	if got := vendorOfFolder(items, "vst:vst2:/x/One.dll"); got != "" {
		t.Errorf("a plugin row resolved to vendor %q, want none", got)
	}
}

func TestPluginListArrivesWithEveryFolderCollapsed(t *testing.T) {
	m := &model{
		nav: []screen{scrPluginList}, w: 100, h: 40,
		pluginCache: []PluginItem{
			{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One",
				Vendor: "FabFilter", Parent: "vendor:FabFilter"},
		},
		pluginChecked: map[string]bool{},
	}
	m.rebuildPluginPicker()
	if len(m.folderExpanded) != 0 {
		t.Errorf("a folder was opened on arrival: %v", m.folderExpanded)
	}
	for _, it := range m.picker.Items() {
		if it.Value == "vst:vst2:/x/One.dll" {
			t.Fatal("a plugin is visible while its folder is collapsed")
		}
	}
	got := pressArrow(t, *m, tea.KeyRight)
	if !got.folderExpanded["vendor:FabFilter"] {
		t.Error("→ did not open the folder")
	}
}

func TestCollapsedVendorFolderStillShowsItHoldsAFix(t *testing.T) {
	m := &model{
		nav: []screen{scrFixPluginPick}, w: 100, h: 40,
		fixPluginCache: []PluginItem{
			{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One",
				Vendor: "FabFilter", Parent: "vendor:FabFilter"},
		},
		fixAppliedPlugins:  map[string]bool{"One": true},
		pluginChecked:      map[string]bool{},
		folderExpanded:     map[string]bool{},
		folderFoldedByUser: map[string]bool{},
	}
	m.rebuildFixPluginPicker()
	marked := false
	for _, it := range m.picker.Items() {
		if it.Value == "vendor:FabFilter" && it.TrailingBadge == fixAppliedBadge {
			marked = true
		}
	}
	if !marked {
		t.Error("the closed folder lost its applied-fix marker")
	}
}

func TestHandPickedPluginClearsTheVendor(t *testing.T) {
	m := &model{
		nav: []screen{scrFixPluginPick}, w: 100, h: 40,
		fixPluginCache: []PluginItem{
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One"},
		},
		pluginChecked: map[string]bool{}, folderExpanded: map[string]bool{},
		fixVendor: "FabFilter",
	}
	m.rebuildFixPluginPicker()
	mm, cmd := m.update(tuikit.PickerResultMsg{Value: "vst:vst2:/x/One.dll"})
	got, _ := mm.(model)
	if got.fixVendor != "" {
		t.Errorf("hand-picking a plugin left the vendor %q in place", got.fixVendor)
	}
	if got.top() != scrFixChoose {
		t.Errorf("hand-picking a plugin went to screen %d", got.top())
	}
	_ = cmd
}
