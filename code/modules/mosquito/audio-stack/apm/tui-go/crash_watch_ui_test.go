package main

import (
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestPluginRowShowsCrashCount(t *testing.T) {
	items := []Item{
		{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
		{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One",
			Parent: "vendor:FabFilter", Formats: "vst2", Crashes: 2},
		{Kind: "plugin", Value: "vst:vst2:/x/Two.dll", Display: "FabFilter Two",
			Parent: "vendor:FabFilter", Formats: "vst2"},
	}
	m := &model{
		nav: []screen{scrUninstallPick}, w: 100, h: 40,
		uninstallCache: items, uninstallChecked: map[string]bool{},
		folderExpanded: map[string]bool{"vendor:FabFilter": true},
	}
	m.rebuildUninstallPicker()
	rows := m.picker.Items()
	if got := rows[1].Suffix; got != "  [v2]  2 crashes" {
		t.Fatalf("crashing plugin suffix = %q", got)
	}
	if got := rows[2].Suffix; got != "  [v2]" {
		t.Fatalf("clean plugin suffix = %q", got)
	}
}

func TestPluginListCarriesCrashCounts(t *testing.T) {
	m := &model{
		nav: []screen{scrPluginList}, w: 100, h: 40,
		pluginCache: []PluginItem{
			{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One",
				Vendor: "FabFilter", Parent: "vendor:FabFilter", Formats: "vst2", Crashes: 1},
		},
		pluginChecked:  map[string]bool{"vst:vst2:/x/One.dll": true},
		folderExpanded: map[string]bool{"vendor:FabFilter": true},
	}
	m.rebuildPluginPicker()
	found := false
	for _, it := range m.picker.Items() {
		if it.Value == "vst:vst2:/x/One.dll" {
			found = true
			if !strings.Contains(it.Suffix, "1 crash") {
				t.Fatalf("plugin row suffix = %q, want crash count", it.Suffix)
			}
		}
	}
	if !found {
		t.Fatal("plugin row missing from the list")
	}
}

func TestCrashLogSettingsRows(t *testing.T) {
	row := func(st Status, value string) (string, bool) {
		for _, it := range settingsItems(st) {
			if it.Value == value {
				return it.Display, it.Disabled
			}
		}
		t.Fatalf("missing settings row %q", value)
		return "", false
	}
	if got, _ := row(Status{CrashLogOn: true, CrashLogSize: 4096}, "toggle_crash_log"); got != "Crash log (yabridge): On" {
		t.Fatalf("enabled crash log row = %q", got)
	}
	if got, _ := row(Status{CrashLogOn: false}, "toggle_crash_log"); got != "Crash log (yabridge): Off" {
		t.Fatalf("disabled crash log row = %q", got)
	}
	if got, disabled := row(Status{CrashLogSize: 4096}, "clear_crash_log"); got != "Clear the crash log (4.0 KB)" || disabled {
		t.Fatalf("clear row = %q disabled=%v", got, disabled)
	}
	if got, disabled := row(Status{CrashLogSize: 0}, "clear_crash_log"); got != "Clear the crash log (already empty)" || !disabled {
		t.Fatalf("empty clear row = %q disabled=%v", got, disabled)
	}
	if got, ok := defaultSettingValue("toggle_crash_log"); !ok || got != "on" {
		t.Fatalf("default crash log = %q ok=%v", got, ok)
	}
}

func TestCrashLogToggleStagesOptimistically(t *testing.T) {
	m := settingsModel(t, Status{CrashLogOn: true, CrashLogSize: 10})
	m.picker = m.picker.SelectValue("toggle_crash_log")
	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm := next.(model)
	if got := mm.settingsPending["toggle_crash_log"]; got != "off" {
		t.Fatalf("pending crash log = %q, want off", got)
	}
	if got := rowDisplay(mm, "toggle_crash_log"); got != "Crash log (yabridge): Off" {
		t.Fatalf("row display after toggle = %q", got)
	}
}
