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
	want := []string{"General", "Plugin windows", "Install fixes", "Plugin library", "Prefix backups", "Maintenance"}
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
	if got := seen["backup_keep"]; got != "Keep the last 5 snapshot(s)" {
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
	if got := seen["backup_keep"]; got != "Keep the last 3 snapshot(s)" {
		t.Fatalf("default keep row = %q", got)
	}
	if got := seen["backup_compression"]; got != "Compression: balanced" {
		t.Fatalf("default compression row = %q", got)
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
