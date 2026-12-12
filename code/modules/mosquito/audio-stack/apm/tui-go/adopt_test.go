package main

import (
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestAdoptPluginsIsOfferedInSettings(t *testing.T) {
	m := initialModel()
	found := false
	for _, it := range settingsItems(m.status) {
		if it.Value == "adopt_plugins" {
			found = true
			if !strings.Contains(strings.ToLower(it.Display), "track") {
				t.Errorf("the row does not say what it does: %q", it.Display)
			}
		}
	}
	if !found {
		t.Fatal("Settings has no adopt-plugins row")
	}
}

func TestSweepsCanReturnNothing(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	mm, _ := m.update(reconcileOrphansMsg{})
	got, _ := mm.(model)
	if got.top() != scrMain {
		t.Errorf("no orphans, yet a screen appeared (top=%d)", got.top())
	}

	mm2, _ := got.update(reconcileMissingMsg{})
	got2, _ := mm2.(model)
	if got2.top() != scrMain {
		t.Errorf("nothing missing, yet a screen appeared (top=%d)", got2.top())
	}
}

func TestSweepOpensFormatFoldersWhenThereIsSomethingToAdopt(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	mm, _ := m.update(reconcileOrphansMsg{items: []Item{
		{Display: "FabFilter One", Value: "vst:vst2:/x/One.dll", Formats: "vst2,vst3"},
		{Display: "FabFilter Pro-Q 4", Value: "vst:vst3:/x/ProQ.vst3", Formats: "vst3"},
		{Display: "Some LV2", Value: "native:/home/u/.lv2/some.lv2", Formats: "lv2"},
	}})
	got, _ := mm.(model)
	if got.top() != scrReconcileOrphansTick {
		t.Fatalf("with three orphans no screen appeared (top=%d)", got.top())
	}
	vals := map[string]bool{}
	for _, it := range got.picker.Items() {
		vals[it.Value] = true
	}
	for _, want := range []string{"orphan-folder:vst2", "orphan-folder:vst3", "orphan-folder:lv2",
		"vst:vst2:/x/One.dll", "vst:vst3:/x/ProQ.vst3", "native:/home/u/.lv2/some.lv2"} {
		if !vals[want] {
			t.Errorf("missing row %q (have %v)", want, vals)
		}
	}
	if vals["orphan-folder:clap"] {
		t.Error("empty clap folder shown with no clap orphans")
	}
}

func TestOrphanFolderTabAndConfirm(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain}
	mm, _ := m.update(reconcileOrphansMsg{items: []Item{
		{Display: "One", Value: "vst:vst2:/x/One.dll", Formats: "vst2"},
		{Display: "Two", Value: "vst:vst2:/x/Two.dll", Formats: "vst2"},
	}})
	got, _ := mm.(model)
	mm2, _ := got.update(tuikit.PickerResultMsg{Value: "vst:vst2:/x/One.dll"})
	got2, _ := mm2.(model)
	if got2.top() == scrOrphansConfirm {
		t.Fatal("confirm opened with nothing checked")
	}
	mm3, _ := got2.update(tuikit.PickerToggleMsg{Value: "orphan-folder:vst2"})
	got3, _ := mm3.(model)
	if !got3.orphanChecked["vst:vst2:/x/One.dll"] || !got3.orphanChecked["vst:vst2:/x/Two.dll"] {
		t.Fatalf("folder tab did not check both: %v", got3.orphanChecked)
	}
	mm4, _ := got3.update(tuikit.PickerResultMsg{Value: "vst:vst2:/x/One.dll"})
	got4, _ := mm4.(model)
	if got4.top() != scrOrphansConfirm {
		t.Fatalf("no batch confirm (top=%d)", got4.top())
	}
	mm5, _ := got4.update(tuikit.ConfirmResultMsg{Yes: false})
	got5, _ := mm5.(model)
	if got5.top() != scrReconcileOrphansTick {
		t.Fatalf("declined confirm did not return to the list (top=%d)", got5.top())
	}
}

func TestTrackingBatchReturnsToMainImmediately(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrReconcileOrphansTick, scrOrphansConfirm}
	m.orphanTargets = []string{"vst:vst2:/x/One.dll", "vst:vst3:/x/Two.vst3"}
	mm, cmd := m.update(tuikit.ConfirmResultMsg{Yes: true})
	got, _ := mm.(model)
	if got.top() != scrMain {
		t.Fatalf("Yes did not return to the main menu (top=%d)", got.top())
	}
	if !strings.Contains(got.toast.View(), "tracking 2 plugin") {
		t.Errorf("the batch is not announced: %q", got.toast.View())
	}
	foundMainRow := false
	for _, it := range got.picker.Items() {
		if it.Value == "list" {
			foundMainRow = true
		}
	}
	if !foundMainRow {
		t.Error("the main menu still shows the orphan picker rows")
	}
	if cmd == nil {
		t.Fatal("Yes started no tracking command")
	}

	mm2, _ := got.update(reconcileResultMsg{ok: "added to the manager: 2 plugin(s)"})
	got2, _ := mm2.(model)
	if got2.top() != scrMain {
		t.Errorf("the result changed screen (top=%d)", got2.top())
	}
	if !strings.Contains(got2.toast.View(), "2 plugin") {
		t.Errorf("the toast does not report the batch: %q", got2.toast.View())
	}
}

func TestAdoptingReportsAndReturns(t *testing.T) {
	m := initialModel()
	m.loading = true
	mm, _ := m.update(adoptPluginsMsg{n: 23})
	got, _ := mm.(model)
	if got.loading {
		t.Error("the spinner is still running after the adoption finished")
	}
	if !strings.Contains(got.toast.View(), "23") {
		t.Errorf("the toast does not say how many were tracked: %q", got.toast.View())
	}
	mm2, _ := got.update(adoptPluginsMsg{n: 0})
	got2, _ := mm2.(model)
	if !strings.Contains(strings.ToLower(got2.toast.View()), "already") {
		t.Errorf("a no-op adoption should say everything is already tracked: %q", got2.toast.View())
	}
}

func TestAdoptionFailureIsReported(t *testing.T) {
	m := initialModel()
	m.loading = true
	mm, _ := m.update(adoptPluginsMsg{err: errBoom{}})
	got, _ := mm.(model)
	if got.loading {
		t.Error("the spinner is still running after a failure")
	}
	if strings.Contains(got.toast.View(), "tracked") &&
		!strings.Contains(got.toast.View(), "could not") {
		t.Errorf("a failure reads like a success: %q", got.toast.View())
	}
}

type errBoom struct{}

func (errBoom) Error() string { return "boom" }

func TestFolderSquareFillsWhenFull(t *testing.T) {
	items := []Item{
		{Display: "One", Value: "vst:vst2:/x/One.dll", Formats: "vst2"},
		{Display: "Two", Value: "vst:vst2:/x/Two.dll", Formats: "vst2"},
	}
	tree := orphanTree(items)
	checked := map[string]bool{}
	rows := treeItemsToPicker(tree, checked, map[string]bool{"orphan-folder:vst2": true})
	for _, r := range rows {
		if r.Value == "orphan-folder:vst2" && r.Filled {
			t.Fatal("empty folder renders filled")
		}
	}
	checked["vst:vst2:/x/One.dll"] = true
	checked["vst:vst2:/x/Two.dll"] = true
	rows = treeItemsToPicker(tree, checked, map[string]bool{"orphan-folder:vst2": true})
	found := false
	for _, r := range rows {
		if r.Value == "orphan-folder:vst2" {
			found = true
			if !r.Filled {
				t.Fatal("full folder does not render filled")
			}
		}
	}
	if !found {
		t.Fatal("folder row missing")
	}
}

func TestOrphansConfirmRenders(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrReconcileOrphansTick, scrOrphansConfirm}
	m.w, m.h = 100, 34
	m.confirm = tuikit.NewConfirm("Track 2 plugins?", "No", "Yes")
	if v := m.View(); v == "" {
		t.Fatal("orphans confirm renders nothing")
	} else if !strings.Contains(v, "Track 2 plugins?") {
		t.Fatalf("orphans confirm missing its question:\n%s", v)
	}
}
