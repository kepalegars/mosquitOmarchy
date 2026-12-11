package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLiveGuardActiveReadsTheSessionState(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	if liveGuardActive() {
		t.Fatal("no session: the guard must be reported off")
	}

	if err := os.MkdirAll(filepath.Join(home, ".local", "state", "live-mode"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".local", "state", "live-mode", "active"), []byte("on\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if !liveGuardActive() {
		t.Fatal("active session with no settings file: the guard defaults ON")
	}

	settings := filepath.Join(home, ".config", "live-mode", "settings")
	if err := os.MkdirAll(filepath.Dir(settings), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(settings, []byte("GUARD_AUDIO=\"no\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if liveGuardActive() {
		t.Fatal("GUARD_AUDIO=no must turn the badge off")
	}
	if err := os.WriteFile(settings, []byte("GUARD_AUDIO=\"yes\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if !liveGuardActive() {
		t.Fatal("GUARD_AUDIO=yes must keep the badge on")
	}
}

func TestLiveGuardBadgeCoversTheAudioModules(t *testing.T) {
	for _, id := range []string{"audio", "live-mode", "mixbay", "levels-guard", "douze", "pipewire-settings", "ableton-move-manager"} {
		if !liveGuardModules[id] {
			t.Errorf("audio module %q has no live-guard badge", id)
		}
	}
	if liveGuardModules["reaper"] {
		t.Error("reaper is not blocked by the audio guard")
	}
}
