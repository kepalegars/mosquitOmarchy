package main

import (
	"testing"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func settingsModel(t *testing.T, st Status) model {
	t.Helper()
	m := initialModel()
	m.w, m.h = 120, 40
	m.status = st
	m.push(scrSettings)
	_ = m.enterCmd()
	return m
}

func rowDisplay(m model, value string) string {
	for _, it := range m.settingsItemsWithPending() {
		if it.Value == value {
			return it.Display
		}
	}
	return ""
}

func TestArrowShowsTheNewValueBeforeWritingIt(t *testing.T) {
	m := settingsModel(t, Status{BackupKeep: 3, BackupCompression: "smallest", BackupScope: "plugins"})
	m.picker = m.picker.SelectValue("backup_compression")

	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm := next.(model)

	if got := mm.settingsPending["backup_compression"]; got != "fastest" {
		t.Fatalf("pending compression = %q, want fastest (smallest → fastest)", got)
	}
	if got, want := rowDisplay(mm, "backup_compression"), "Compression: fastest"; got != want {
		t.Fatalf("row shows %q, want the pending value %q", got, want)
	}
	if mm.status.BackupCompression != "smallest" {
		t.Fatalf("the real setting changed before the dwell: %q", mm.status.BackupCompression)
	}

	next2, cmd := mm.Update(settingsDwellMsg{row: "backup_compression", seq: mm.settingsDwellSeq})
	m2 := next2.(model)
	if cmd == nil {
		t.Fatal("the dwell did not return the write command")
	}
	_ = m2
}

func TestBackupBeforeUninstallSettingStagesFromArrowAndEnter(t *testing.T) {
	m := settingsModel(t, Status{BackupBeforeUninstall: false})
	m.picker = m.picker.SelectValue("toggle_backup_before_uninstall")
	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm := next.(model)
	if got := mm.settingsPending["toggle_backup_before_uninstall"]; got != "on" {
		t.Fatalf("arrow pending = %q, want on", got)
	}
	if got := rowDisplay(mm, "toggle_backup_before_uninstall"); got != "Snapshot before each uninstall: On" {
		t.Fatalf("row after arrow = %q", got)
	}
	reset, _ := mm.resetSetting("toggle_backup_before_uninstall")
	rm := reset.(model)
	if got := rm.settingsPending["toggle_backup_before_uninstall"]; got != "off" {
		t.Fatalf("reset pending = %q, want off", got)
	}

	enter := settingsModel(t, Status{BackupBeforeUninstall: false})
	enter.picker = enter.picker.SelectValue("toggle_backup_before_uninstall")
	next, _ = enter.Update(tuikit.PickerResultMsg{Value: "toggle_backup_before_uninstall"})
	em := next.(model)
	if got := em.settingsPending["toggle_backup_before_uninstall"]; got != "on" {
		t.Fatalf("enter pending = %q, want on", got)
	}
}

func TestScopeAndKeepShowInstantly(t *testing.T) {
	m := settingsModel(t, Status{BackupKeep: 3, BackupCompression: "smallest", BackupScope: "plugins"})

	m.picker = m.picker.SelectValue("backup_scope")
	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm := next.(model)
	if got := rowDisplay(mm, "backup_scope"); got != "What to back up: the whole prefix" {
		t.Fatalf("scope row = %q", got)
	}

	mm.picker = mm.picker.SelectValue("backup_keep")
	next, _ = mm.Update(tuikit.PickerSortMsg{Dir: 1})
	mm = next.(model)
	if got := rowDisplay(mm, "backup_keep"); got != "Keep the last: 5 snapshots" {
		t.Fatalf("keep row = %q", got)
	}
}

func TestEnterUsesTheSameOptimisticPath(t *testing.T) {
	m := settingsModel(t, Status{BackupKeep: 3, BackupCompression: "smallest", BackupScope: "plugins"})
	m.picker = m.picker.SelectValue("backup_compression")

	next, _ := m.Update(tuikit.PickerResultMsg{Value: "backup_compression"})
	mm := next.(model)
	if _, ok := mm.settingsPending["backup_compression"]; !ok {
		t.Fatal("Enter did not stage the change before writing it")
	}
}

func TestResetCurrentRow(t *testing.T) {
	m := settingsModel(t, Status{
		FilePicker: "superfile", BackupKeep: 10, BackupCompression: "fastest",
		BackupScope: "full", AutoFixOn: false,
	})
	m.picker = m.picker.SelectValue("backup_keep")

	next, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("r")})
	mm := next.(model)
	if got := mm.settingsPending["backup_keep"]; got != "3" {
		t.Fatalf("r staged %q, want 3", got)
	}
	if got := rowDisplay(mm, "backup_keep"); got != "Keep the last: 3 snapshots" {
		t.Fatalf("keep row after reset = %q", got)
	}
	if mm.status.BackupKeep != 10 {
		t.Fatalf("r wrote the setting immediately: %d", mm.status.BackupKeep)
	}
	if mm.toast.Gen() == 0 {
		t.Fatal("r gave no confirmation toast")
	}
}

func TestResetAllRows(t *testing.T) {
	m := settingsModel(t, Status{
		FilePicker: "superfile", BackupKeep: 10, BackupCompression: "fastest",
		BackupScope: "full", AutoFixOn: false, HideVst2: true,
	})

	next, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("R")})
	mm := next.(model)
	if got := mm.top(); got != scrResetAllConfirm {
		t.Fatalf("R did not ask for confirmation, top = %v", got)
	}

	next, _ = mm.Update(tuikit.ConfirmResultMsg{Yes: false})
	if got := next.(model); got.top() != scrSettings || len(got.settingsPending) != 0 {
		t.Fatalf("cancelling R changed something: top=%v pending=%v", got.top(), got.settingsPending)
	}

	next, cmd := mm.Update(tuikit.ConfirmResultMsg{Yes: true})
	mm = next.(model)
	if cmd == nil {
		t.Fatal("confirmed R did not schedule the write")
	}
	for row, want := range map[string]string{
		"switch_file_picker": "default",
		"backup_keep":        "3",
		"backup_compression": "fastest",
		"backup_scope":       "plugins",
		"toggle_auto_fix":    "on",
	} {
		if got := mm.settingsPending[row]; got != want {
			t.Fatalf("R staged %s = %q, want %q", row, got, want)
		}
	}
	if got := rowDisplay(mm, "backup_scope"); got != "What to back up: the plugins and user data" {
		t.Fatalf("scope row after reset = %q", got)
	}
	if mm.toast.Gen() == 0 {
		t.Fatal("reset all gave no confirmation toast")
	}

	next2, apply := mm.Update(settingsDwellMsg{row: "", seq: mm.settingsDwellSeq})
	if apply == nil {
		t.Fatal("the reset-all dwell did not apply anything")
	}
	_ = next2
}

func TestResetLegendFollowsTheCursor(t *testing.T) {
	if !legendHas(settingsHelpKeys("backup_keep"), "r") {
		t.Fatal("a resettable row must advertise r reset")
	}
	if legendHas(settingsHelpKeys("backup_now"), "r") {
		t.Fatal("an action row must not advertise r reset")
	}
	if !legendHas(settingsHelpKeys("backup_now"), "R") {
		t.Fatal("R reset all is page-wide and must always show")
	}
}

func legendHas(keys []key.Binding, label string) bool {
	for _, k := range keys {
		if k.Help().Key == label {
			return true
		}
	}
	return false
}

func TestBackspaceEditsEveryTextInput(t *testing.T) {
	for _, top := range []screen{scrInstallPrefixName, scrPrefixMoveTargetName, scrPrefixBackupLabel} {
		m := model{nav: []screen{scrMain, top}, w: 100, h: 40}
		m.input = tuikit.NewTextInput("label", "abc")
		next, _ := m.Update(tea.KeyMsg{Type: tea.KeyBackspace})
		got := next.(model)
		if got.top() != top {
			t.Fatalf("backspace left %v for %v", top, got.top())
		}
		next, _ = got.Update(tea.KeyMsg{Type: tea.KeyDelete})
		if got := next.(model); got.top() != top {
			t.Fatalf("delete left %v for %v", top, got.top())
		}
	}
	if !usesTextInput(scrPrefixBackupLabel) || !usesTextInput(scrInstallPrefixName) || !usesTextInput(scrPrefixMoveTargetName) {
		t.Fatal("usesTextInput is missing a field screen")
	}
}
