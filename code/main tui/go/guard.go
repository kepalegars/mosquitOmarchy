package main

import (
	"os"
	"path/filepath"
	"strings"
)

func liveGuardActive() bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return false
	}
	stateDir := os.Getenv("XDG_STATE_HOME")
	if stateDir == "" {
		stateDir = filepath.Join(home, ".local", "state")
	}
	configDir := os.Getenv("XDG_CONFIG_HOME")
	if configDir == "" {
		configDir = filepath.Join(home, ".config")
	}
	if _, err := os.Stat(filepath.Join(stateDir, "live-mode", "active")); err != nil {
		return false
	}
	data, err := os.ReadFile(filepath.Join(configDir, "live-mode", "settings"))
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

var liveGuardModules = map[string]bool{
	"audio":                true,
	"live-mode":            true,
	"mixbay":               true,
	"levels-guard":         true,
	"douze":                true,
	"pipewire-settings":    true,
	"ableton-move-manager": true,
}
