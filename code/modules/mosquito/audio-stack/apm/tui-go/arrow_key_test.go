package main

import (
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func pressArrow(t *testing.T, m model, k tea.KeyType) model {
	t.Helper()
	next, cmd := m.Update(tea.KeyMsg{Type: k})
	got, _ := next.(model)
	if cmd == nil {
		return got
	}
	msg := cmd()
	for {
		again, more := got.Update(msg)
		nm, _ := again.(model)
		got = nm
		if more == nil {
			return got
		}
		msg = more()
	}
}

func TestLeftOnASubPluginClosesItsFolderOnTheUninstallScreen(t *testing.T) {
	m := &model{
		nav: []screen{scrUninstallPick}, w: 100, h: 40,
		uninstallCache: []Item{
			{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One", Parent: "vendor:FabFilter"},
			{Kind: "plugin", Value: "vst:vst2:/x/Two.dll", Display: "FabFilter Two", Parent: "vendor:FabFilter"},
		},
		uninstallChecked: map[string]bool{},
		folderExpanded:   map[string]bool{"vendor:FabFilter": true},
	}
	m.rebuildUninstallPicker()
	for i, it := range m.picker.Items() {
		if it.Value == "vst:vst2:/x/Two.dll" {
			m.picker = m.picker.SelectIndex(i)
		}
	}
	if got := m.picker.SelectedValue(); got != "vst:vst2:/x/Two.dll" {
		t.Fatalf("cursor is on %q, want a sub-plugin", got)
	}

	got := pressArrow(t, *m, tea.KeyLeft)
	if !got.folderExpanded["vendor:FabFilter"] {
		t.Fatal("← on a sub-plugin closed instead of focusing its folder")
	}
	if v := got.picker.SelectedValue(); v != "vendor:FabFilter" {
		t.Fatalf("cursor is on %q, want the folder name", v)
	}
	got = pressArrow(t, got, tea.KeyLeft)
	if got.folderExpanded["vendor:FabFilter"] {
		t.Fatal("← on the folder did not close it")
	}
	for _, it := range got.picker.Items() {
		if it.Value == "vst:vst2:/x/Two.dll" {
			t.Error("the sub-plugin is still listed under a closed folder")
		}
	}
	if v := got.picker.SelectedValue(); v != "vendor:FabFilter" {
		t.Errorf("cursor is on %q after folding, want the folder we closed", v)
	}
}

func TestLeftOnClosedSubgroupGoesToVendor(t *testing.T) {
	m := &model{
		nav: []screen{scrUninstallPick}, w: 100, h: 40,
		uninstallCache: []Item{
			{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
			{Kind: "plugin", Value: "vst:/x/One", Display: "One", Parent: "vendor:FabFilter", Group: "One"},
			{Kind: "plugin", Value: "vst:/x/Two", Display: "Two", Parent: "vendor:FabFilter", Group: "Two"},
		},
		uninstallChecked: map[string]bool{},
		folderExpanded:   map[string]bool{"vendor:FabFilter": true}, // vendor open, lines closed
	}
	m.rebuildUninstallPicker()
	line := "vendor:FabFilter\x00One"
	found := false
	for _, it := range m.picker.Items() {
		if it.Value == line {
			m.picker = m.picker.SelectIndex(indexOfItem(m.picker.Items(), line))
			found = true
			break
		}
	}
	if !found {
		t.Fatal("closed product line not visible")
	}
	got := pressArrow(t, *m, tea.KeyLeft)
	if got.folderExpanded[line] {
		t.Fatal("← on a closed line must not open it")
	}
	if v := got.picker.SelectedValue(); v != "vendor:FabFilter" {
		t.Errorf("cursor is on %q, want the vendor", v)
	}
}

func indexOfItem(items []tuikit.PickerItem, value string) int {
	for i, it := range items {
		if it.Value == value {
			return i
		}
	}
	return -1
}

func TestLeftOnAChildFoldsOnEveryFolderScreen(t *testing.T) {
	children := []PluginItem{
		{Kind: "plugin", Value: "vst:2:/x/One.vst3", Display: "One", Vendor: "FabFilter", Parent: "vendor:FabFilter"},
	}
	cases := []struct {
		name   string
		screen screen
		setup  func(*model)
		folder string
		child  string
	}{
		{"plugin list", scrPluginList, func(m *model) {
			m.pluginCache = append([]PluginItem{{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"}}, children...)
			m.pluginChecked = map[string]bool{}
			m.rebuildPluginPicker()
		}, "vendor:FabFilter", "vst:2:/x/One.vst3"},
		{"fix plugin pick", scrFixPluginPick, func(m *model) {
			m.fixPluginCache = append([]PluginItem{{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"}}, children...)
			m.fixAppliedPlugins = map[string]bool{}
			m.pluginChecked = map[string]bool{}
			m.rebuildFixPluginPicker()
		}, "vendor:FabFilter", "vst:2:/x/One.vst3"},
		{"uninstall pick", scrUninstallPick, func(m *model) {
			m.uninstallCache = []Item{
				{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
				{Kind: "plugin", Value: "vst:2:/x/One.vst3", Display: "One", Parent: "vendor:FabFilter"},
			}
			m.uninstallChecked = map[string]bool{}
			m.rebuildUninstallPicker()
		}, "vendor:FabFilter", "vst:2:/x/One.vst3"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			m := &model{
				nav: []screen{c.screen}, w: 100, h: 40,
				folderExpanded: map[string]bool{c.folder: true},
			}
			c.setup(m)
			for i, it := range m.picker.Items() {
				if it.Value == c.child {
					m.picker = m.picker.SelectIndex(i)
				}
			}
			if got := m.picker.SelectedValue(); got != c.child {
				t.Skipf("this screen does not nest %q under a folder row", c.child)
			}
			got := pressArrow(t, *m, tea.KeyLeft)
			if !got.folderExpanded[c.folder] {
				t.Errorf("← on a child closed %q instead of focusing it", c.folder)
			}
			if v := got.picker.SelectedValue(); v != c.folder {
				t.Errorf("cursor is on %q, want %q", v, c.folder)
			}
			got = pressArrow(t, got, tea.KeyLeft)
			if got.folderExpanded[c.folder] {
				t.Errorf("← on %q did not close it", c.folder)
			}
		})
	}
}
