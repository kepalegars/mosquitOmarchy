package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

var knownApps = []string{"Superwhisper"}

type Settings struct {
	ThermalLimitC           int      // 95|90|85|80|75 (°C)
	CloseApps               bool     // offer closing background apps at start
	CloseAppsList           []string // subset of knownApps (configured app names)
	RoutingTool             bool     // park the scratchpad audio apps on activation
	PatchbayApp             string
	NoGaps                  bool // disable window gaps during the session
	SilenceNotifs           bool // DND during the session
	SwitchTheme             bool // switch to the Live theme on activation
	ProfilePrompt           bool
	FencePackages           bool
	RelaunchApps            bool
	DisablePasswordlessSudo bool
	PipewireAutolock        bool
	LockOutputVolume        bool
	PinAudioDefaults        bool
	MuteSystemSounds        bool
	AggregateLock           bool
	MoveAudio               bool
	GuardAudio              bool
}

func defaultSettings() Settings {
	return Settings{
		ThermalLimitC:           85,
		CloseApps:               true,
		CloseAppsList:           append([]string(nil), knownApps...),
		RoutingTool:             true,
		PatchbayApp:             PatchbayBoth,
		NoGaps:                  true,
		SilenceNotifs:           true,
		SwitchTheme:             true,
		ProfilePrompt:           true,
		FencePackages:           false,
		RelaunchApps:            false,
		DisablePasswordlessSudo: true,
		PipewireAutolock:        true,
		LockOutputVolume:        true,
		PinAudioDefaults:        true,
		MuteSystemSounds:        false,
		AggregateLock:           true,
		MoveAudio:               true,
		GuardAudio:              true,
	}
}

func settingsFile() string {
	home, err := os.UserHomeDir()
	if err != nil {
		home = "."
	}
	return filepath.Join(home, ".config", "live-mode", "settings")
}

func loadSettings() Settings {
	s := defaultSettings()
	kv := readKV(settingsFile())
	if v, ok := kv["THERMAL_LIMIT_C"]; ok {
		if n, err := strconv.Atoi(v); err == nil {
			switch n {
			case 95, 90, 85, 80, 75:
				s.ThermalLimitC = n
			}
		}
	}
	if v, ok := kv["CLOSE_APPS"]; ok {
		s.CloseApps = v != "no"
	}
	if v, ok := kv["CLOSE_APPS_LIST"]; ok {
		s.CloseAppsList = parseAppList(v)
	}
	if v, ok := kv["ROUTING_TOOL"]; ok {
		s.RoutingTool = v != "no"
	}
	if v, ok := kv["PATCHBAY_APP"]; ok {
		if validPatchbayApp(v) {
			s.PatchbayApp = v
		}
	}
	if v, ok := kv["NO_GAPS"]; ok {
		s.NoGaps = v != "no"
	}
	if v, ok := kv["SILENCE_NOTIFICATIONS"]; ok {
		s.SilenceNotifs = v != "no"
	}
	if v, ok := kv["SWITCH_THEME"]; ok {
		s.SwitchTheme = v != "no"
	}
	if v, ok := kv["POWER_PROFILE_PROMPT"]; ok {
		s.ProfilePrompt = v != "no"
	}
	if v, ok := kv["FENCE_PACKAGES"]; ok && v == "yes" {
		s.FencePackages = true
	}
	if v, ok := kv["RELAUNCH_APPS"]; ok && v == "yes" {
		s.RelaunchApps = true
	}
	if v, ok := kv["DISABLE_PASSWORDLESS_SUDO"]; ok {
		s.DisablePasswordlessSudo = v != "no"
	}
	if v, ok := kv["PIPEWIRE_AUTOLOCK"]; ok {
		s.PipewireAutolock = v != "no"
	}
	if v, ok := kv["LOCK_OUTPUT_VOLUME"]; ok {
		s.LockOutputVolume = v != "no"
	}
	if v, ok := kv["PIN_AUDIO_DEFAULTS"]; ok {
		s.PinAudioDefaults = v != "no"
	}
	if v, ok := kv["MUTE_SYSTEM_SOUNDS"]; ok && v == "yes" {
		s.MuteSystemSounds = true
	}
	if v, ok := kv["AGGREGATE_LOCK"]; ok {
		s.AggregateLock = v != "no"
	}
	if v, ok := kv["MOVE_AUDIO"]; ok {
		s.MoveAudio = v != "no"
	}
	if v, ok := kv["GUARD_AUDIO"]; ok {
		s.GuardAudio = v != "no"
	}
	return s
}

func saveSettings(s Settings) error {
	path := settingsFile()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	app := s.PatchbayApp
	if !validPatchbayApp(app) {
		app = PatchbayBoth
	}
	content := "THERMAL_LIMIT_C=\"" + itoa(s.ThermalLimitC) + "\"\n" +
		"CLOSE_APPS=\"" + boolVal(s.CloseApps) + "\"\n" +
		"CLOSE_APPS_LIST=\"" + joinFields(s.CloseAppsList) + "\"\n" +
		"ROUTING_TOOL=\"" + boolVal(s.RoutingTool) + "\"\n" +
		"PATCHBAY_APP=\"" + app + "\"\n" +
		"NO_GAPS=\"" + boolVal(s.NoGaps) + "\"\n" +
		"SILENCE_NOTIFICATIONS=\"" + boolVal(s.SilenceNotifs) + "\"\n" +
		"SWITCH_THEME=\"" + boolVal(s.SwitchTheme) + "\"\n" +
		"POWER_PROFILE_PROMPT=\"" + boolVal(s.ProfilePrompt) + "\"\n" +
		"FENCE_PACKAGES=\"" + boolVal(s.FencePackages) + "\"\n" +
		"RELAUNCH_APPS=\"" + boolVal(s.RelaunchApps) + "\"\n" +
		"DISABLE_PASSWORDLESS_SUDO=\"" + boolVal(s.DisablePasswordlessSudo) + "\"\n" +
		"PIPEWIRE_AUTOLOCK=\"" + boolVal(s.PipewireAutolock) + "\"\n" +
		"LOCK_OUTPUT_VOLUME=\"" + boolVal(s.LockOutputVolume) + "\"\n" +
		"PIN_AUDIO_DEFAULTS=\"" + boolVal(s.PinAudioDefaults) + "\"\n" +
		"MUTE_SYSTEM_SOUNDS=\"" + boolVal(s.MuteSystemSounds) + "\"\n" +
		"AGGREGATE_LOCK=\"" + boolVal(s.AggregateLock) + "\"\n" +
		"MOVE_AUDIO=\"" + boolVal(s.MoveAudio) + "\"\n" +
		"GUARD_AUDIO=\"" + boolVal(s.GuardAudio) + "\"\n"
	return os.WriteFile(path, []byte(content), 0o644)
}

func hasApp(list []string, name string) bool {
	for _, a := range list {
		if a == name {
			return true
		}
	}
	return false
}

const (
	PatchbayBoth   = "mixbay+qpwgraph"
	PatchbayMixbay = "mixbay"
	PatchbayGraph  = "qpwgraph"
	PatchbayNative = "mosquito-patchbay"
)

var patchbayApps = []string{PatchbayBoth, PatchbayMixbay, PatchbayGraph}

func validPatchbayApp(v string) bool {
	switch v {
	case PatchbayBoth, PatchbayMixbay, PatchbayGraph, PatchbayNative:
		return true
	}
	return false
}

func patchbayLabel(v string) string {
	if v == PatchbayBoth {
		return "mixbay + qpwgraph"
	}
	return v
}

var lookPath = exec.LookPath

var levelsGuardInstalled = queryLevelsGuardInstalled

func queryLevelsGuardInstalled() bool {
	if _, err := lookPath("levels-guard"); err == nil {
		return true
	}
	if home, err := os.UserHomeDir(); err == nil {
		if _, err := os.Stat(filepath.Join(home, ".local", "bin", "levels-guard")); err == nil {
			return true
		}
	}
	return false
}

var moveAudioInstalled = queryMoveAudioInstalled

func queryMoveAudioInstalled() bool {
	if _, err := lookPath("move-audio"); err == nil {
		return true
	}
	if home, err := os.UserHomeDir(); err == nil {
		if _, err := os.Stat(filepath.Join(home, ".local", "bin", "move-audio")); err == nil {
			return true
		}
	}
	return false
}

func haveMixbay() bool {
	if _, err := lookPath("mosquito-mixbay"); err == nil {
		return true
	}
	if home, err := os.UserHomeDir(); err == nil {
		if st, err := os.Stat(filepath.Join(home, ".local", "bin", "mosquito-mixbay")); err == nil && !st.IsDir() {
			return true
		}
	}
	return false
}

func haveQpwgraph() bool {
	_, err := lookPath("qpwgraph")
	return err == nil
}

func patchbayLocked() bool {
	return !haveMixbay() && !haveQpwgraph()
}

func nextPatchbayApp(cur string) string {
	for i, v := range patchbayApps {
		if v == cur {
			return patchbayApps[(i+1)%len(patchbayApps)]
		}
	}
	return patchbayApps[0]
}

func parseAppList(v string) []string {
	raw := strings.Fields(v)
	if strings.Contains(v, "|") {
		raw = strings.Split(v, "|")
	}
	seen := map[string]bool{}
	out := make([]string, 0, len(raw))
	for _, name := range raw {
		name = strings.TrimSpace(name)
		if name == "" || seen[name] {
			continue
		}
		seen[name] = true
		out = append(out, name)
	}
	return out
}

func joinFields(list []string) string {
	return strings.Join(list, "|")
}

func installedApps() []string {
	dirs := []string{}
	if home, err := os.UserHomeDir(); err == nil {
		dirs = append(dirs, filepath.Join(home, ".local", "share", "applications"))
	}
	if data := os.Getenv("XDG_DATA_HOME"); data != "" {
		dirs = append(dirs, filepath.Join(data, "applications"))
	}
	dataDirs := os.Getenv("XDG_DATA_DIRS")
	if dataDirs == "" {
		dataDirs = "/usr/local/share:/usr/share"
	}
	for _, d := range strings.Split(dataDirs, ":") {
		if d != "" {
			dirs = append(dirs, filepath.Join(d, "applications"))
		}
	}
	seen := map[string]bool{}
	var apps []string
	for _, dir := range dirs {
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, ent := range entries {
			if ent.IsDir() || !strings.HasSuffix(ent.Name(), ".desktop") {
				continue
			}
			if name, ok := desktopAppName(filepath.Join(dir, ent.Name())); ok && !seen[name] {
				seen[name] = true
				apps = append(apps, name)
			}
		}
	}
	sort.Slice(apps, func(i, j int) bool { return strings.ToLower(apps[i]) < strings.ToLower(apps[j]) })
	return apps
}

func desktopAppName(path string) (string, bool) {
	data, err := os.ReadFile(path)
	if err != nil {
		return "", false
	}
	section, name, kind := "", "", ""
	hidden := false
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			section = line
			continue
		}
		if section != "[Desktop Entry]" || line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, val, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		val = strings.TrimSpace(val)
		switch key {
		case "Name":
			if name == "" {
				name = val
			}
		case "Type":
			kind = val
		case "NoDisplay", "Hidden":
			if val == "true" {
				hidden = true
			}
		}
	}
	return name, name != "" && kind == "Application" && !hidden
}
