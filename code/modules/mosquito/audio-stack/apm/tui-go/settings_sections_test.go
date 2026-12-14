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
	want := []string{"General", "Plugin windows", "Fixes", "Plugin library", "Prefix backups"}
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
	if got := seen["backup_compression"]; got != "Compression: smallest" {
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
	if got := stepBackupCompression("bogus", false); got != "fastest" {
		t.Fatalf("compression left from bogus = %q", got)
	}
}

func TestBackupDefaultsAreTheOnesShipped(t *testing.T) {
	for row, want := range map[string]string{
		"backup_keep":        "3",
		"backup_compression": "smallest",
		"backup_scope":       "plugins",
	} {
		got, ok := defaultSettingValue(row)
		if !ok || got != want {
			t.Fatalf("default %s = %q (ok=%v), want %q", row, got, ok, want)
		}
	}
}
