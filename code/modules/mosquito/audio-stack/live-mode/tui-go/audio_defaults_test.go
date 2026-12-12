package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestAudioDefaultsAndSystemSoundsPersist(t *testing.T) {
	path := isolateSettings(t)
	d := defaultSettings()
	if !d.PinAudioDefaults {
		t.Fatal("PIN_AUDIO_DEFAULTS must default to on")
	}
	if d.MuteSystemSounds {
		t.Fatal("MUTE_SYSTEM_SOUNDS must default to off")
	}

	s := d
	s.PinAudioDefaults = false
	s.MuteSystemSounds = true
	if err := saveSettings(s); err != nil {
		t.Fatal(err)
	}
	got := loadSettings()
	if got.PinAudioDefaults || !got.MuteSystemSounds {
		t.Fatal("the two new settings did not survive a write and a read")
	}

	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, v := range []string{"", "no", "true", "banana"} {
		if err := os.WriteFile(path, []byte("MUTE_SYSTEM_SOUNDS=\""+v+"\"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		if loadSettings().MuteSystemSounds {
			t.Errorf("MUTE_SYSTEM_SOUNDS=%q turned system sounds off", v)
		}
	}
}

func TestNewAudioRowsAreOnTheMainPage(t *testing.T) {
	isolateSettings(t)
	m := initialModel()
	rows := map[string]bool{}
	for _, it := range m.mainItems() {
		rows[it.Value] = true
	}
	for _, want := range []string{"pin_audio", "mute_sounds"} {
		if !rows[want] {
			t.Fatalf("row %q is missing from the Live Manager", want)
		}
	}
	m.pending = map[string]string{"pin_audio": "off", "mute_sounds": "on"}
	m.applyPendingRow("pin_audio")
	m.applyPendingRow("mute_sounds")
	if m.settings.PinAudioDefaults {
		t.Fatal("applying the pending pin row did not turn it off")
	}
	if !m.settings.MuteSystemSounds {
		t.Fatal("applying the pending sound row did not turn it on")
	}
}
