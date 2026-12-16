package main

import "testing"

func TestSettingsHaveSections(t *testing.T) {
	items := settingsItems(Status{BackupKeep: 3, BackupCompression: "smallest"})
	var sections []string
	for _, it := range items {
		if it.Section {
			if !it.Heading {
				t.Fatalf("section %q must also be a heading", it.Display)
			}
			sections = append(sections, it.Display)
		}
	}
	want := []string{"General", "Plugin windows", "Fixes", "Plugin library", "Prefix snapshots"}
	if len(sections) != len(want) {
		t.Fatalf("sections = %v, want %v", sections, want)
	}
	for i := range want {
		if sections[i] != want[i] {
			t.Fatalf("sections = %v, want %v", sections, want)
		}
	}
	// Every row after a section must belong to it: headings never carry a value.
	for _, it := range items {
		if it.Section && it.Value != "" {
			t.Fatalf("section %q must not be selectable", it.Display)
		}
	}
}

func TestSettingsBackupRows(t *testing.T) {
	items := settingsItems(Status{BackupKeep: 5, BackupCompression: "fastest"})
	seen := map[string]string{}
	for _, it := range items {
		if it.Value == "backup_keep" || it.Value == "backup_compression" {
			seen[it.Value] = it.Display
		}
	}
	if got := seen["backup_keep"]; got != "Keep the last: 5 snapshots" {
		t.Fatalf("keep row = %q", got)
	}
	if got := seen["backup_compression"]; got != "Compression: fastest" {
		t.Fatalf("compression row = %q", got)
	}
}

func TestSettingsBackupDefaultsWhenStatusEmpty(t *testing.T) {
	items := settingsItems(Status{})
	seen := map[string]string{}
	for _, it := range items {
		seen[it.Value] = it.Display
	}
	if got := seen["backup_keep"]; got != "Keep the last: 3 snapshots" {
		t.Fatalf("default keep row = %q", got)
	}
	if got := seen["backup_compression"]; got != "Compression: fastest" {
		t.Fatalf("default compression row = %q", got)
	}
}

func TestBackupKeepLabelSingularPlural(t *testing.T) {
	if got := backupKeepLabel(1); got != "Keep the last: 1 snapshot" {
		t.Fatalf("label(1) = %q", got)
	}
	if got := backupKeepLabel(10); got != "Keep the last: 10 snapshots" {
		t.Fatalf("label(10) = %q", got)
	}
}

func TestBackupStepsGoBothWays(t *testing.T) {
	cases := []struct{ cur, fwd, back int }{
		{1, 2, 10},
		{3, 5, 2},
		{10, 1, 5},
		{7, 5, 2}, // unknown value restarts from 3
	}
	for _, c := range cases {
		if got := stepBackupKeep(c.cur, true); got != c.fwd {
			t.Fatalf("stepBackupKeep(%d, right) = %d, want %d", c.cur, got, c.fwd)
		}
		if got := stepBackupKeep(c.cur, false); got != c.back {
			t.Fatalf("stepBackupKeep(%d, left) = %d, want %d", c.cur, got, c.back)
		}
	}
	if got := stepBackupCompression("smallest", true); got != "fastest" {
		t.Fatalf("compression right = %q", got)
	}
	if got := stepBackupCompression("fastest", false); got != "smallest" {
		t.Fatalf("compression left from fastest = %q", got)
	}
	if got := stepBackupCompression("bogus", false); got != "smallest" {
		t.Fatalf("compression left from bogus = %q", got)
	}
}

func TestBackupBeforeInstallRow(t *testing.T) {
	row := func(st Status) string {
		for _, it := range settingsItems(st) {
			if it.Value == "toggle_backup_before_install" {
				return it.Display
			}
		}
		return ""
	}
	if got := row(Status{BackupBeforeInstall: true}); got != "Snapshot before each install: On" {
		t.Fatalf("enabled row = %q", got)
	}
	if got := row(Status{}); got != "Snapshot before each install: Off" {
		t.Fatalf("disabled row = %q", got)
	}
}

func TestBackupBeforeUninstallRow(t *testing.T) {
	row := func(st Status) string {
		for _, it := range settingsItems(st) {
			if it.Value == "toggle_backup_before_uninstall" {
				return it.Display
			}
		}
		return ""
	}
	if got := row(Status{BackupBeforeUninstall: true}); got != "Snapshot before each uninstall: On" {
		t.Fatalf("enabled row = %q", got)
	}
	if got := row(Status{}); got != "Snapshot before each uninstall: Off" {
		t.Fatalf("default row = %q, want Off", got)
	}
}

func TestBackupDefaultsAreTheOnesShipped(t *testing.T) {
	for row, want := range map[string]string{
		"backup_keep":                    "3",
		"backup_compression":             "fastest",
		"backup_scope":                   "plugins",
		"toggle_backup_before_install":   "on",
		"toggle_backup_before_uninstall": "off",
	} {
		got, ok := defaultSettingValue(row)
		if !ok || got != want {
			t.Fatalf("default %s = %q (ok=%v), want %q", row, got, ok, want)
		}
	}
}
