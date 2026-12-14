package main

import "testing"

func TestSettingsHaveSections(t *testing.T) {
	items := settingsItems(Status{BackupKeep: 3, BackupCompression: "balanced"})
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
	items := settingsItems(Status{BackupKeep: 5, BackupCompression: "max"})
	seen := map[string]string{}
	for _, it := range items {
		if it.Value == "backup_keep" || it.Value == "backup_compression" {
			seen[it.Value] = it.Display
		}
	}
	if got := seen["backup_keep"]; got != "Keep the last: 5 snapshots" {
		t.Fatalf("keep row = %q", got)
	}
	if got := seen["backup_compression"]; got != "Compression: max" {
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
	if got := seen["backup_compression"]; got != "Compression: balanced" {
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
	if got := stepBackupCompression("balanced", true); got != "max" {
		t.Fatalf("compression right = %q", got)
	}
	if got := stepBackupCompression("fast", false); got != "max" {
		t.Fatalf("compression left from fast = %q", got)
	}
	if got := stepBackupCompression("bogus", false); got != "fast" {
		t.Fatalf("compression left from bogus = %q", got)
	}
}

func TestBackupCycles(t *testing.T) {
	if got := nextBackupKeep(3); got != 5 {
		t.Fatalf("nextBackupKeep(3) = %d, want 5", got)
	}
	if got := nextBackupKeep(10); got != 1 {
		t.Fatalf("nextBackupKeep(10) = %d, want 1", got)
	}
	if got := nextBackupKeep(7); got != 3 {
		t.Fatalf("nextBackupKeep(7) = %d, want 3 (fallback)", got)
	}
	if got := nextBackupCompression("balanced"); got != "max" {
		t.Fatalf("nextBackupCompression(balanced) = %q", got)
	}
	if got := nextBackupCompression("max"); got != "fast" {
		t.Fatalf("nextBackupCompression(max) = %q", got)
	}
}
