package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The audio-cut guard is ON by default: a live session must not be able to turn
// its own protection off by accident (or by an old settings file that has no
// GUARD_AUDIO key).
func TestGuardAudioOnByDefaultAndPersists(t *testing.T) {
	isolateSettings(t)
	if !defaultSettings().GuardAudio {
		t.Fatal("GUARD_AUDIO must default to on")
	}
	s := defaultSettings()
	s.GuardAudio = false
	if err := saveSettings(s); err != nil {
		t.Fatal(err)
	}
	if loadSettings().GuardAudio {
		t.Fatal("GUARD_AUDIO=no did not survive a write and a read")
	}
	s.GuardAudio = true
	if err := saveSettings(s); err != nil {
		t.Fatal(err)
	}
	if !loadSettings().GuardAudio {
		t.Fatal("GUARD_AUDIO=yes did not survive a write and a read")
	}
}

func TestGuardAudioRowOnMainPageAndArrowsWork(t *testing.T) {
	isolateSettings(t)
	m := initialModel()
	var found bool
	for _, it := range m.mainItems() {
		if it.Value == "guard_audio" {
			found = true
			if !strings.Contains(it.Display, "audio-cutting") {
				t.Errorf("row does not say what it blocks: %q", it.Display)
			}
		}
	}
	if !found {
		t.Fatal("no audio-cut guard row on the main page")
	}

	m.w, m.h = 120, 40
	m.pending = map[string]string{}
	m.picker = m.picker.SelectValue("guard_audio")
	out, _ := m.cycleSetting(1)
	if pending := out.(model).pending["guard_audio"]; pending == "" {
		t.Fatal("right arrow on the guard row produced no pending value")
	}

	// Enter must apply the pending value, not leave it on screen.
	m2 := initialModel()
	m2.settings.GuardAudio = true
	m2.pending = map[string]string{"guard_audio": "off"}
	m2.applyPendingRow("guard_audio")
	if m2.settings.GuardAudio {
		t.Fatal("applying the pending guard row did not turn it off")
	}
}

// The settings file can be emptied by a restore or edited by hand: absence
// must mean ON, only an explicit "no" means OFF.
func TestGuardAudioUnknownValueStaysOn(t *testing.T) {
	path := isolateSettings(t)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, v := range []string{"", "yes", "1", "true", "banana"} {
		if err := os.WriteFile(path, []byte("GUARD_AUDIO=\""+v+"\"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		if !loadSettings().GuardAudio {
			t.Errorf("GUARD_AUDIO=%q turned the guard off", v)
		}
	}
	if err := os.WriteFile(path, []byte("GUARD_AUDIO=\"no\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if loadSettings().GuardAudio {
		t.Error(`GUARD_AUDIO="no" did not turn the guard off`)
	}
}

// Enter on the row toggles it; keep this separate from the arrow test because
// the toggle handler is a different switch.
func TestGuardAudioEnterToggles(t *testing.T) {
	isolateSettings(t)
	m := initialModel()
	m.settings.GuardAudio = true
	m.apply("guard_audio")
	if m.settings.GuardAudio {
		t.Fatal("Enter on the guard row did not turn it off")
	}
}
