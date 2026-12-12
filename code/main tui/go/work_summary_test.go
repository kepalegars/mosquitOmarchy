package main

import (
	"strings"
	"testing"
	"time"
)

func TestWorkFinishedTextNamesTheOperation(t *testing.T) {
	cases := []struct {
		sub  string
		want string
	}{
		{"apply", "Setup"},
		{"uninstall", "Uninstall"},
		{"preinstalls-remove", "Uninstall"},
		{"restore", "Restore"},
		{"update-modules", "Update"},
		{"update-repo", "Update"},
		{"backup", "Backup"},
		{"heal", "Repair"},
		{"kb-remove", "Keybindings"},
		{"theme-create", "Theme"},
		{"tweaks-run", "Tweaks"},
	}
	for _, c := range cases {
		if got := operationName(c.sub); got != c.want {
			t.Errorf("operationName(%q) = %q, want %q", c.sub, got, c.want)
		}
	}

	m := model{workOp: operationName("uninstall"), workStart: time.Now().Add(-65 * time.Second)}
	if got := m.workFinishedText(false); got != "Uninstall finished in 1m 05s" {
		t.Fatalf("success text = %q", got)
	}
	if got := m.workFinishedText(true); !strings.HasPrefix(got, "Uninstall finished with errors in 1m 05s") {
		t.Fatalf("failure text = %q", got)
	}
}

func TestWorkFinishedTextWithoutStartTime(t *testing.T) {
	m := model{workOp: "Update"}
	if got := m.workFinishedText(false); got != "Update finished in 0s" {
		t.Fatalf("text = %q", got)
	}
}
