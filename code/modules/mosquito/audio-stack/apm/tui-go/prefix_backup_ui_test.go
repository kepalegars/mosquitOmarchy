package main

import (
	"strings"
	"testing"
)

func TestVstMenuBackupRows(t *testing.T) {
	items := vstMenuItems(Status{PrefixHasDriveC: true, PrefixBackupCount: 2})
	var now, list *string
	for i := range items {
		switch items[i].Value {
		case "backup_now":
			now = &items[i].Display
		case "backup_list":
			list = &items[i].Display
		}
	}
	if now == nil || list == nil {
		t.Fatal("backup rows missing from the wine menu")
	}
	if *now != "Snapshot the wine prefix now" {
		t.Fatalf("backup_now row = %q", *now)
	}
	if *list != "Wine prefix snapshots (2)" {
		t.Fatalf("backup_list row = %q", *list)
	}
	if strings.Contains(*list, "…") {
		t.Fatalf("backup_list row must not carry an ellipsis: %q", *list)
	}
}

func TestVstMenuBackupRowsDisabledWithoutPrefix(t *testing.T) {
	items := vstMenuItems(Status{PrefixHasDriveC: false})
	for _, it := range items {
		if it.Value == "backup_now" || it.Value == "backup_list" {
			if !it.Disabled {
				t.Fatalf("%q must be disabled when the prefix has no drive_c", it.Value)
			}
		}
	}
}

func TestVstMenuBackupListDisabledWhenEmpty(t *testing.T) {
	items := vstMenuItems(Status{PrefixHasDriveC: true, PrefixBackupCount: 0})
	for _, it := range items {
		if it.Value == "backup_list" && !it.Disabled {
			t.Fatal("the list row must be disabled when there is no snapshot")
		}
	}
}

func TestBackupScopeSettingsRow(t *testing.T) {
	for scope, want := range map[string]string{
		"plugins": "What to back up: the plugins and user data",
		"full":    "What to back up: the whole prefix",
		"bogus":   "What to back up: the plugins and user data",
	} {
		items := settingsItems(Status{BackupScope: scope, BackupKeep: 3, BackupCompression: "smallest"})
		var got string
		for _, it := range items {
			if it.Value == "backup_scope" {
				got = it.Display
			}
		}
		if got != want {
			t.Fatalf("scope %q row = %q, want %q", scope, got, want)
		}
	}
	if nextBackupScope("plugins") != "full" || nextBackupScope("full") != "plugins" {
		t.Fatal("the scope cycle must toggle plugins/full")
	}
}

func TestBackupListLabelsShowWhatWasCaptured(t *testing.T) {
	m := model{status: Status{}, nav: []screen{scrPrefixBackups}, w: 100, h: 40}
	m.backupCache = []BackupEntry{
		{Archive: "/b/a.tar.zst", Date: "2026-12-14T11:42:00+01:00", Label: "before-install",
			Scope: "plugins", Bytes: 4 * 1024 * 1024, Entries: 12},
		{Archive: "/b/b.tar.zst", Date: "2026-12-13T09:00:00+01:00", Scope: "full"},
	}
	m.rebuildBackupPicker()
	items := m.picker.Items()
	if len(items) != 3 {
		t.Fatalf("rows = %d, want 2 snapshots + back", len(items))
	}
	got := items[0].Display
	for _, want := range []string{"2026-12-14 11:42", "before-install", "the plugins and user data", "4.0 MB", "12 entries"} {
		if !strings.Contains(got, want) {
			t.Fatalf("first row = %q, missing %q", got, want)
		}
	}
	if items[0].Value != "/b/a.tar.zst" {
		t.Fatalf("row value = %q, want the archive path", items[0].Value)
	}
	if items[2].Value != "back" {
		t.Fatalf("last row = %q, want back", items[2].Value)
	}
}

func TestBackupConfirmStatesScopeAndSize(t *testing.T) {
	m := model{
		status:       Status{BackupCompression: "smallest"},
		backupPrefix: "/home/u/.wine-vst",
		backupLabel:  "before-install",
		backupEstimate: backupEstimateMsg{
			entries: 12, selected: 4 * 1024 * 1024, prefix: 9 * 1024 * 1024 * 1024,
			excluded: 5 * 1024 * 1024 * 1024, scope: "plugins",
		},
	}
	text := backupConfirmText(m)
	for _, want := range []string{".wine-vst", "the plugins and user data", "before-install",
		"12", "4.0 MB", "Compression: smallest"} {
		if !strings.Contains(text, want) {
			t.Fatalf("confirmation missing %q:\n%s", want, text)
		}
	}
}

func TestOneStatePrefixSkipsThePicker(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu}, w: 100, h: 40}
	m.status = Status{StatePrefixes: []string{"/home/u/.wine-vst"}, BackupScope: "plugins"}
	m.picker = m.picker.SetSize(m.contentSize())
	next, _ := m.handleVstMenuChoice("backup_now")
	mm := next.(model)
	if got := mm.top(); got != scrPrefixBackupLabel {
		t.Fatalf("top = %v, want the label prompt directly", got)
	}
	if mm.backupPrefix != "/home/u/.wine-vst" {
		t.Fatalf("prefix = %q", mm.backupPrefix)
	}
}

func TestMainMenuIsDrawnBeforeStatusArrives(t *testing.T) {
	m := initialModel()
	if len(m.picker.Items()) == 0 {
		t.Fatal("the main menu is empty until the status fetch returns")
	}
}

func TestBackupListRefreshesTheCount(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu, scrPrefixBackups}, w: 100, h: 40}
	next, _ := m.Update(backupListMsg{items: []BackupEntry{
		{Archive: "/b/one.tar.zst", Label: "one"},
		{Archive: "/b/two.tar.zst", Label: "two"},
	}})
	mm := next.(model)
	if mm.status.PrefixBackupCount != 2 {
		t.Fatalf("count = %d, want 2", mm.status.PrefixBackupCount)
	}
	if len(mm.picker.Items()) == 0 {
		t.Fatal("the list picker stayed empty after the list arrived")
	}
}

func TestBackupListShowsCacheImmediately(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu}, w: 100, h: 40}
	m.backupCache = []BackupEntry{{Archive: "/b/one.tar.zst", Label: "one"}}
	m.push(scrPrefixBackups)
	m.enterCmd()
	if m.loading {
		t.Fatal("the screen went back to its loading state even though the list was cached")
	}
	if len(m.picker.Items()) == 0 {
		t.Fatal("the cached list was not drawn")
	}
}

func TestDeletingTheLastSnapshotReturnsToTheMenu(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu, scrPrefixBackups}, w: 100, h: 40}
	m.backupDeleted = true
	next, _ := m.Update(backupListMsg{items: nil})
	mm := next.(model)
	if got := mm.top(); got != scrVstMenu {
		t.Fatalf("top = %v, want the wine menu", got)
	}
	if mm.status.PrefixBackupCount != 0 {
		t.Fatalf("count = %d, want 0", mm.status.PrefixBackupCount)
	}
}

func TestDeletingOneOfManyStaysOnTheList(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu, scrPrefixBackups}, w: 100, h: 40}
	m.backupDeleted = true
	next, _ := m.Update(backupListMsg{items: []BackupEntry{{Archive: "/b/one.tar.zst"}}})
	mm := next.(model)
	if got := mm.top(); got != scrPrefixBackups {
		t.Fatalf("top = %v, want the list", got)
	}
}

func TestQuarantineConfirmUsesSingularPluralAndMentionsSnapshots(t *testing.T) {
	one := quarantineConfirmText(Status{QuarantineEntries: 1, QuarantineSnapshots: 1})
	for _, want := range []string{"1 parked entry ", "This includes 1 prefix snapshot "} {
		if !strings.Contains(one, want) {
			t.Fatalf("singular confirm missing %q:\n%s", want, one)
		}
	}
	if strings.Contains(one, "entry(ies)") || strings.Contains(one, "entr(y/ies)") || strings.Contains(one, "snapshot(s)") {
		t.Fatalf("confirm still has placeholder plurals:\n%s", one)
	}
	many := quarantineConfirmText(Status{QuarantineEntries: 8, QuarantineSnapshots: 2})
	for _, want := range []string{"8 parked entries ", "This includes 2 prefix snapshots "} {
		if !strings.Contains(many, want) {
			t.Fatalf("plural confirm missing %q:\n%s", want, many)
		}
	}
	without := quarantineConfirmText(Status{QuarantineEntries: 6})
	if strings.Contains(without, "prefix snapshot") {
		t.Fatalf("snapshot clause shown without snapshots:\n%s", without)
	}
}

func TestDuplicateSnapshotNameShowsErrorToast(t *testing.T) {
	m := model{nav: []screen{scrMain, scrVstMenu, scrPrefixBackupLabel}, w: 100, h: 40}
	next, _ := m.Update(backupEstimateMsg{err: errAction{msg: `a snapshot named "taken" already exists for .wine-vst — choose another name`}})
	mm := next.(model)
	if got := mm.toast.View(); !strings.Contains(got, "already exists") {
		t.Fatalf("duplicate snapshot toast = %q", got)
	}
	if mm.loading {
		t.Fatal("duplicate snapshot answer left the screen loading")
	}
	if got := mm.top(); got != scrPrefixBackupLabel {
		t.Fatalf("top = %v, want the label prompt to retry", got)
	}
}

func TestSettingsQuarantineRowCountsSnapshotsAsParkedEntries(t *testing.T) {
	var got string
	for _, it := range settingsItems(Status{QuarantineEntries: 8, QuarantineSnapshots: 2}) {
		if it.Value == "empty_quarantine" {
			got = it.Display
		}
	}
	if got != "Empty the quarantine (8 parked)" {
		t.Fatalf("quarantine row = %q, want 8 parked including snapshots", got)
	}
}
