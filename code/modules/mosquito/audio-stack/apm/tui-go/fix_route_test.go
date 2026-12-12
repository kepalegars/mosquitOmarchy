package main

import (
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestEscLeavesTheVendorFixRoute(t *testing.T) {
	m := partialFixture()
	m.nav = []screen{scrMain, scrFixPluginPick}
	m.fixPluginCache = []PluginItem{
		{Kind: "folder", Value: "vendor:FabFilter", Display: "FabFilter"},
		{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One", Vendor: "FabFilter", Parent: "vendor:FabFilter"},
	}
	m.pluginChecked = map[string]bool{}
	m.pluginOrig = map[string]bool{}

	mm, _ := m.Update(tuikit.PickerResultMsg{Value: "vendor:FabFilter"})
	got, _ := mm.(model)
	if got.top() != scrFixChoose {
		t.Fatalf("Enter on a vendor did not open the fixes list (top=%d)", got.top())
	}
	if got.fixVendor != "FabFilter" {
		t.Fatal("the vendor scope was not recorded")
	}

	mm2, _ := got.Update(tuikit.PickerResultMsg{Canceled: true})
	got2, _ := mm2.(model)
	if got2.top() != scrFixPluginPick {
		t.Fatalf("Esc from the fixes list landed on %d", got2.top())
	}
	mm3, _ := got2.Update(tuikit.PickerResultMsg{Canceled: true})
	got3, _ := mm3.(model)
	if got3.top() != scrMain {
		t.Fatalf("Esc from the plugin chooser landed on %d, want the main menu", got3.top())
	}
}

func TestEscLeavesTheSinglePluginFixRoute(t *testing.T) {
	m := model{
		nav: []screen{scrMain, scrFixPluginPick, scrFixChoose},
		fixPluginCache: []PluginItem{
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "FabFilter One"},
		},
		pluginChecked: map[string]bool{}, pluginOrig: map[string]bool{},
	}
	mm, _ := m.Update(tuikit.PickerResultMsg{Canceled: true})
	got, _ := mm.(model)
	if got.top() != scrFixPluginPick {
		t.Fatalf("Esc landed on %d", got.top())
	}
	mm2, _ := got.Update(tuikit.PickerResultMsg{Canceled: true})
	got2, _ := mm2.(model)
	if got2.top() != scrMain {
		t.Fatalf("Esc landed on %d, want the main menu", got2.top())
	}
}

func TestOneToggleOnAPartialRowIsTheOverride(t *testing.T) {
	m := partialFixture()
	m.nav = []screen{scrFixChoose}
	m.rebuildFixPicker()

	rows := fixItemsToPicker(sortedFixItems(m.fixCache, false), m.fixChecked, m.fixOrig, m.fixOverride, map[string]bool{"Plugin windows": true}, nil)
	if got := markOf(t, rows, "Saturn 2 EQ page"); got != "◐" {
		t.Fatalf("the row starts as %q, want ◐", got)
	}

	m.toggleFixValue("wine_saturn_eq")
	rows = fixItemsToPicker(sortedFixItems(m.fixCache, false), m.fixChecked, m.fixOrig, m.fixOverride, map[string]bool{"Plugin windows": true}, nil)
	if got := markOf(t, rows, "Saturn 2 EQ page"); got != "●" {
		t.Errorf("after one toggle the row is %q, want ● — the circle should FILL", got)
	}

	mm, _ := m.Update(tuikit.PickerResultMsg{Value: "wine_saturn_eq"})
	got, _ := mm.(model)
	if got.top() != scrFixApplyConfirm {
		t.Fatalf("one toggle did not ask: top=%d", got.top())
	}
	if len(got.fixPendingApply) != 1 || got.fixPendingApply[0] != "wine_saturn_eq" {
		t.Errorf("the pending apply is %v, want the partial fix", got.fixPendingApply)
	}
	v := got.confirm.View()
	if !strings.Contains(v, "will NOT be touched") {
		t.Errorf("the dialog does not say the already-fixed plugin is left alone:\n%s", v)
	}
}

func TestAPartialRowCyclesBothWays(t *testing.T) {
	m := partialFixture()
	m.rebuildFixPicker()
	rows := func() []tuikit.PickerItem {
		return fixItemsToPicker(sortedFixItems(m.fixCache, false), m.fixChecked, m.fixOrig, m.fixOverride, map[string]bool{"Plugin windows": true}, nil)
	}
	m.toggleFixValue("wine_saturn_eq")
	if got := markOf(t, rows(), "Saturn 2 EQ page"); got != "●" {
		t.Fatalf("toggle 1 = %q, want ●", got)
	}
	m.toggleFixValue("wine_saturn_eq")
	if got := markOf(t, rows(), "Saturn 2 EQ page"); got != "○" {
		t.Errorf("toggle 2 = %q, want ○", got)
	}
	if m.fixOverride["wine_saturn_eq"] != 2 {
		t.Errorf("toggle 2 should be the remove override, got %d", m.fixOverride["wine_saturn_eq"])
	}
	m.toggleFixValue("wine_saturn_eq")
	if got := markOf(t, rows(), "Saturn 2 EQ page"); got != "◐" {
		t.Errorf("toggle 3 = %q, want ◐ back to the recorded state", got)
	}
}

func TestAFullRowKeepsItsPlainToggle(t *testing.T) {
	m := partialFixture()
	m.rebuildFixPicker()
	rows := func() []tuikit.PickerItem {
		return fixItemsToPicker(sortedFixItems(m.fixCache, false), m.fixChecked, m.fixOrig, m.fixOverride, map[string]bool{"Plugin windows": true}, nil)
	}
	if got := markOf(t, rows(), "Retitle the window"); got != "●" {
		t.Fatalf("the full row starts as %q, want ●", got)
	}
	m.toggleFixValue("wine_gui_input")
	if got := markOf(t, rows(), "Retitle the window"); got != "○" {
		t.Errorf("a plain row toggled to %q, want ○", got)
	}
	if m.fixOverride["wine_gui_input"] != 0 {
		t.Errorf("a non-partial row should not use the override, got %d", m.fixOverride["wine_gui_input"])
	}
}

func TestUntouchedPartialRowsAreNotPending(t *testing.T) {
	m := partialFixture()
	m.nav = []screen{scrFixChoose}
	mm, _ := m.Update(tuikit.PickerResultMsg{Value: "wine_banner"})
	got, _ := mm.(model)
	if got.top() == scrFixApplyConfirm {
		t.Errorf("an untouched page opened the apply dialog: %v", got.fixPendingApply)
	}
	if !strings.Contains(got.toast.View(), "no change") {
		t.Errorf("expected the no-change answer, got %q", got.toast.View())
	}
}

func TestCompletingAPartialFixWritesOnlyToTheMissingPlugins(t *testing.T) {
	m := partialFixture()
	c := m.fixApplyConfirm([]string{"wine_saturn_eq"}, nil)
	v := c.View()

	if strings.Contains(v, "will be written") && strings.Contains(v, "FabFilter Saturn 2") {
		t.Errorf("the dialog offers to rewrite the plugin that already has the fix:\n%s", v)
	}
	for _, n := range []string{"FabFilter One", "FabFilter Pro-Q 4"} {
		if !strings.Contains(v, n) {
			t.Errorf("%s is missing from the dialog:\n%s", n, v)
		}
	}
}

func TestCompletingAPartialFixAppliesToTheMissingPluginsOnly(t *testing.T) {
	m := partialFixture()
	got := m.fixApplyLabels("wine_saturn_eq")
	want := []string{"FabFilter One", "FabFilter Pro-Q 4"}
	if len(got) != len(want) {
		t.Fatalf("apply targets = %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("apply targets = %v, want %v", got, want)
			break
		}
	}
}

func TestUntickingAPartialFixStripsOnlyTheOnesThatHaveIt(t *testing.T) {
	m := partialFixture()
	got := m.fixRemoveLabels("wine_saturn_eq")
	if len(got) != 1 || got[0] != "FabFilter Saturn 2" {
		t.Errorf("remove targets = %v, want [FabFilter Saturn 2]", got)
	}
}

func TestAnUnappliedFixStillTargetsTheWholeSuite(t *testing.T) {
	m := partialFixture()
	got := m.fixApplyLabels("wine_banner")
	if len(got) != len(m.fixVendorPlugins) {
		t.Errorf("an unapplied fix targets %d plugin(s), want the whole suite (%d)", len(got), len(m.fixVendorPlugins))
	}
}

func TestUntickingAFullFixOnAVendorVisitHasTargets(t *testing.T) {
	m := partialFixture()
	got := m.fixRemoveLabels("wine_gui_input")
	if len(got) != 3 {
		t.Errorf("removing a fully-applied fix targets %v, want every plugin that has it", got)
	}
}

func TestPartialDialogNamesThePluginsItWillTouch(t *testing.T) {
	m := partialFixture()
	c := m.fixApplyConfirm([]string{"wine_saturn_eq"}, nil)
	v := c.View()
	if !strings.Contains(v, "plugin") {
		t.Errorf("the dialog never says how many plugins are involved:\n%s", v)
	}
}
