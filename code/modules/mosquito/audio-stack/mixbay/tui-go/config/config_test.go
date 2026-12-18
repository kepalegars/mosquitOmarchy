package config

import (
	"path/filepath"
	"testing"
)

func TestDirPrecedence(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("MIXBAY_CONFIG_DIR", "")
	t.Setenv("XDG_CONFIG_HOME", filepath.Join(home, "xdg"))
	if got, want := Dir(), filepath.Join(home, "xdg", "mosquitomixbay"); got != want {
		t.Fatalf("Dir = %q, want %q", got, want)
	}
	t.Setenv("MIXBAY_CONFIG_DIR", filepath.Join(home, "custom"))
	if got, want := Dir(), filepath.Join(home, "custom"); got != want {
		t.Fatalf("Dir = %q, want %q", got, want)
	}
}
