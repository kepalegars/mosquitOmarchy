package main

import (
	"os"
	"path/filepath"
	"strings"
)

// liveGuardActive reports whether a live session is running with the audio-cut
// guard enabled. The files are written by the live-mode module (settings by
// the Live Manager), so the Status screen can draw the badge without a
// backend round-trip.
func liveGuardActive() bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return false
	}
	if _, err := os.Stat(filepath.Join(home, ".local", "state", "live-mode", "active")); err != nil {
		return false
	}
	data, err := os.ReadFile(filepath.Join(home, ".config", "live-mode", "settings"))
	if err != nil {
		return true // absent settings mean the guard's default: on
	}
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "GUARD_AUDIO=") {
			continue
		}
		v := strings.Trim(line[len("GUARD_AUDIO="):], "\"' \t")
		return !strings.EqualFold(v, "no")
	}
	return true
}

// liveGuardModules are the modules whose mutating actions the guard can refuse
// while a session is active. The badge is informational: the refusal itself
// lives in live-mode-guard.bash and mq_sudo.
var liveGuardModules = map[string]bool{
	"audio":                true,
	"live-mode":            true,
	"mixbay":               true,
	"levels-guard":         true,
	"douze":                true,
	"pipewire-settings":    true,
	"ableton-move-manager": true,
}
