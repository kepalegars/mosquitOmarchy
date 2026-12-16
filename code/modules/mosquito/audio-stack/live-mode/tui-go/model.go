package main

import (
	"fmt"
	"os"
	"strconv"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

const settingsDwell = 800 * time.Millisecond

type settingsDwellMsg struct {
	row string
	seq int
}

type screen int

const (
	scrMain screen = iota
	scrApps
	scrAppAdd
	scrQuit
	scrConfirm
)

var thermalSteps = []int{75, 80, 85, 90, 95}

type model struct {
	w, h     int
	settings Settings
	nav      []screen
	cursor   *tuikit.CursorMemory

	picker      tuikit.Picker
	appsPicker  tuikit.Picker
	confirm     tuikit.Confirm
	resetAsking bool // scrConfirm is the reset prompt, not the quit prompt
	toast       tuikit.Toast
	quit        bool

	pending  map[string]string
	dwellSeq int

	appsSnapshot []string
}

func initialModel() model {
	m := model{nav: []screen{scrMain}, settings: loadSettings(), cursor: tuikit.NewCursorMemory()}
	m.picker = tuikit.NewPicker("", m.mainItems()).SetSize(m.contentSize()).
		SetHelpKeys(mainHelpKeys()...)
	m.appsPicker = tuikit.NewPicker("",
		m.settings.selectedAppItems(),
	).SetSize(m.contentSize())
	return m
}

func (m model) Init() tea.Cmd { return tuikit.ThemeWatchCmd() }

func (m model) top() screen { return m.nav[len(m.nav)-1] }

func (m *model) pop() {
	m.cursor.Remember(screenKey(m.top()), m.picker)
	if len(m.nav) > 1 {
		m.nav = m.nav[:len(m.nav)-1]
	}
	m.toast = m.toast.ClearNonCritical()
	m.picker = m.cursor.Restore(screenKey(m.top()), m.picker)
}

func screenKey(s screen) string { return strconv.Itoa(int(s)) }

func (m model) mainItems() []tuikit.PickerItem {
	s := m.settings
	locked := patchbayLocked()
	lockedSuffix := ""
	if locked {
		lockedSuffix = "  (needs mixbay or qpwgraph)"
	}
	aggLocked := !haveMixbay()
	aggSuffix := ""
	if aggLocked {
		aggSuffix = "  (needs mixbay)"
	}
	return []tuikit.PickerItem{
		{Display: "Session", Heading: true, Section: true},
		{Display: fmt.Sprintf("Thermal limit: %d°C", s.ThermalLimitC), Value: "thermal"},
		{Display: "Confirm before changing power profile: " + boolLabel(s.ProfilePrompt), Value: "profile_prompt"},
		{Display: "Silence notifications: " + boolLabel(s.SilenceNotifs), Value: "notifs"},
		{Display: "Window gaps disabled during the session: " + boolLabel(s.NoGaps), Value: "gaps"},
		{Display: "Switch to the Live theme on activation: " + boolLabel(s.SwitchTheme), Value: "theme"},

		{Display: "Background apps", Heading: true, Section: true},
		{Display: "Ask to close background apps at start: " + boolLabel(s.CloseApps), Value: "close_apps"},
		{Display: fmt.Sprintf("Background apps to close in live mode: %d selected", len(s.CloseAppsList)), Value: "choose_apps"},
		{Display: "Relaunch closed apps on deactivation: " + boolLabel(s.RelaunchApps), Value: "relaunch"},

		{Display: "Audio", Heading: true, Section: true},
		{Display: "Audio mixer/patchbay in the scratchpad: " + boolLabel(s.RoutingTool), Value: "routing", Disabled: locked, Suffix: lockedSuffix},
		{Display: "Scratchpad app: " + patchbayLabel(s.PatchbayApp), Value: "patchbay", Disabled: locked, Suffix: lockedSuffix},
		{Display: "Lock PipeWire Settings during live mode: " + boolLabel(s.PipewireAutolock), Value: "pipewire_lock"},
		volumeLockItem(s.LockOutputVolume),
		pinAudioItem(s.PinAudioDefaults),
		{Display: "Mute system sounds during the session: " + boolLabel(s.MuteSystemSounds), Value: "mute_sounds"},
		{Display: "Lock aggregate devices during live mode: " + boolLabel(s.AggregateLock), Value: "aggregate_lock", Disabled: aggLocked, Suffix: aggSuffix},
		moveAudioItem(s.MoveAudio),

		{Display: "Safety", Heading: true, Section: true},
		{Display: "Block audio-cutting system changes: " + boolLabel(s.GuardAudio), Value: "guard_audio"},
		{Display: "Block package installation during the session: " + boolLabel(s.FencePackages), Value: "fence"},
		{Display: "Disable passwordless sudo on activation: " + boolLabel(s.DisablePasswordlessSudo), Value: "sudo_hardening"},

		{Display: "Close", Value: "quit"},
	}
}

func (s Settings) selectedAppItems() []tuikit.PickerItem {
	items := []tuikit.PickerItem{{Display: "+ Add an app to close", Value: "add_app"}}
	for _, name := range installedApps() {
		if hasApp(s.CloseAppsList, name) {
			items = append(items, tuikit.PickerItem{Display: "● " + name, Value: name})
		}
	}
	return items
}

func (s Settings) allAppItems() []tuikit.PickerItem {
	apps := installedApps()
	items := make([]tuikit.PickerItem, len(apps))
	for i, name := range apps {
		mark := "○"
		if hasApp(s.CloseAppsList, name) {
			mark = "●"
		}
		items[i] = tuikit.PickerItem{Display: mark + " " + name, Value: name}
	}
	return items
}

func boolLabel(b bool) string {
	if b {
		return "On"
	}
	return "Off"
}

func volumeLockItem(on bool) tuikit.PickerItem {
	it := tuikit.PickerItem{
		Display: "Lock output volume to hardware & UI: " + boolLabel(on),
		Value:   "volume_lock",
	}
	if !levelsGuardInstalled() {
		it.Disabled = true
		it.Suffix = "  (needs Levels Guard)"
	}
	return it
}

func pinAudioItem(on bool) tuikit.PickerItem {
	it := tuikit.PickerItem{
		Display: "Keep the default input/output when devices connect: " + boolLabel(on),
		Value:   "pin_audio",
	}
	if !levelsGuardInstalled() {
		it.Disabled = true
		it.Suffix = "  (needs Levels Guard)"
	}
	return it
}

func moveAudioItem(on bool) tuikit.PickerItem {
	it := tuikit.PickerItem{
		Display: "Release the Ableton Move audio interface at start: " + boolLabel(on),
		Value:   "move_audio",
	}
	if !moveAudioInstalled() {
		it.Disabled = true
		it.Suffix = "  (needs the Move profile)"
	}
	return it
}

func liveToggleTarget(on bool) string {
	if on {
		return "on"
	}
	return "off"
}

func (m model) mainItemsWithPending() []tuikit.PickerItem {
	items := m.mainItems()
	for i := range items {
		target, ok := m.pending[items[i].Value]
		if !ok {
			continue
		}
		switch items[i].Value {
		case "thermal":
			items[i].Display = fmt.Sprintf("Thermal limit: %s°C", target)
		case "close_apps":
			items[i].Display = "Ask to close background apps at start: " + boolLabel(target == "on")
		case "relaunch":
			items[i].Display = "Relaunch closed apps on deactivation: " + boolLabel(target == "on")
		case "routing":
			items[i].Display = "Audio mixer/patchbay in the scratchpad: " + boolLabel(target == "on")
		case "patchbay":
			items[i].Display = "Scratchpad app: " + patchbayLabel(target)
		case "pipewire_lock":
			items[i].Display = "Lock PipeWire Settings during live mode: " + boolLabel(target == "on")
		case "volume_lock":
			items[i] = volumeLockItem(target == "on")
		case "aggregate_lock":
			items[i].Display = "Lock aggregate devices during live mode: " + boolLabel(target == "on")
		case "move_audio":
			items[i] = moveAudioItem(target == "on")
		case "gaps":
			items[i].Display = "Window gaps disabled during the session: " + boolLabel(target == "on")
		case "notifs":
			items[i].Display = "Silence notifications: " + boolLabel(target == "on")
		case "guard_audio":
			items[i].Display = "Block audio-cutting system changes: " + boolLabel(target == "on")
		case "fence":
			items[i].Display = "Block package installation during the session: " + boolLabel(target == "on")
		case "sudo_hardening":
			items[i].Display = "Disable passwordless sudo on activation: " + boolLabel(target == "on")
		}
	}
	return items
}

func (m *model) rebuildMainPicker() {
	idx := m.picker.Index()
	open, query := m.picker.Searching(), m.picker.SearchQuery()
	m.picker = tuikit.NewPicker("", m.mainItemsWithPending()).SetSize(m.contentSize()).
		SetHelpKeys(mainHelpKeys()...)
	m.picker = m.picker.WithSearchState(open, query).SelectIndex(idx)
}

func setPending(s Settings, row, target string) Settings {
	switch row {
	case "thermal":
		if n, err := strconv.Atoi(target); err == nil {
			s.ThermalLimitC = n
		}
	case "close_apps":
		s.CloseApps = target == "on"
	case "relaunch":
		s.RelaunchApps = target == "on"
	case "routing":
		s.RoutingTool = target == "on"
	case "patchbay":
		if validPatchbayApp(target) {
			s.PatchbayApp = target
		}
	case "pipewire_lock":
		s.PipewireAutolock = target == "on"
	case "volume_lock":
		s.LockOutputVolume = target == "on"
	case "pin_audio":
		s.PinAudioDefaults = target == "on"
	case "mute_sounds":
		s.MuteSystemSounds = target == "on"
	case "aggregate_lock":
		s.AggregateLock = target == "on"
	case "move_audio":
		s.MoveAudio = target == "on"
	case "theme":
		s.SwitchTheme = target == "on"
	case "profile_prompt":
		s.ProfilePrompt = target == "on"
	case "gaps":
		s.NoGaps = target == "on"
	case "notifs":
		s.SilenceNotifs = target == "on"
	case "guard_audio":
		s.GuardAudio = target == "on"
	case "fence":
		s.FencePackages = target == "on"
	case "sudo_hardening":
		s.DisablePasswordlessSudo = target == "on"
	}
	return s
}

func (m *model) applyPendingRow(row string) {
	target, ok := m.pending[row]
	if !ok {
		return
	}
	s := setPending(m.settings, row, target)
	if err := saveSettings(s); err != nil {
		m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
		return
	}
	m.settings = s
	delete(m.pending, row)
	m.toast, _ = m.toast.SetOK("Settings saved")
}

func (m *model) applyAllPending() {
	if len(m.pending) == 0 {
		return
	}
	s := m.settings
	for row, target := range m.pending {
		s = setPending(s, row, target)
	}
	if err := saveSettings(s); err != nil {
		m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
		return
	}
	m.settings = s
	m.pending = map[string]string{}
	m.toast, _ = m.toast.SetOK("Settings saved")
}

func (m *model) applyAllPendingExcept(except string) {
	delete(m.pending, except)
	if len(m.pending) == 0 {
		return
	}
	s := m.settings
	for row, target := range m.pending {
		s = setPending(s, row, target)
	}
	if err := saveSettings(s); err != nil {
		m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
		return
	}
	m.settings = s
	m.pending = map[string]string{}
	m.toast, _ = m.toast.SetOK("Settings saved")
}

func (m model) cycleSetting(dir int) (tea.Model, tea.Cmd) {
	row := m.picker.SelectedValue()
	if m.pending == nil {
		m.pending = map[string]string{}
	}
	if (row == "routing" || row == "patchbay") && patchbayLocked() {
		m.toast, _ = m.toast.SetWarn("No scratchpad audio app installed — install mosquito mixbay or qpwgraph first")
		return m, nil
	}
	if row == "aggregate_lock" && !haveMixbay() {
		m.toast, _ = m.toast.SetWarn("Aggregate lock needs Mixbay")
		return m, nil
	}
	switch row {
	case "thermal":
		cur := m.settings.ThermalLimitC
		if p, ok := m.pending[row]; ok {
			if n, err := strconv.Atoi(p); err == nil {
				cur = n
			}
		}
		idx := 0
		for i, v := range thermalSteps {
			if v == cur {
				idx = i
				break
			}
		}
		idx = ((idx+dir)%len(thermalSteps) + len(thermalSteps)) % len(thermalSteps)
		m.pending[row] = itoa(thermalSteps[idx])
	case "close_apps":
		cur := m.settings.CloseApps
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "relaunch":
		cur := m.settings.RelaunchApps
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "routing":
		cur := m.settings.RoutingTool
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "patchbay":
		curApp := m.settings.PatchbayApp
		if p, ok := m.pending[row]; ok && validPatchbayApp(p) {
			curApp = p
		}
		m.pending[row] = nextPatchbayApp(curApp)
	case "pipewire_lock":
		cur := m.settings.PipewireAutolock
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "aggregate_lock":
		if !haveMixbay() {
			m.toast, _ = m.toast.SetWarn("Aggregate lock needs Mixbay")
			return m, nil
		}
		cur := m.settings.AggregateLock
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "volume_lock":
		if !levelsGuardInstalled() {
			m.toast, _ = m.toast.SetWarn("Volume lock needs Levels Guard")
			return m, nil
		}
		cur := m.settings.LockOutputVolume
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "pin_audio":
		if !levelsGuardInstalled() {
			m.toast, _ = m.toast.SetWarn("Default pin needs Levels Guard")
			return m, nil
		}
		cur := m.settings.PinAudioDefaults
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "mute_sounds":
		cur := m.settings.MuteSystemSounds
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "move_audio":
		if !moveAudioInstalled() {
			m.toast, _ = m.toast.SetWarn("Release needs the Move profile (MixBay)")
			return m, nil
		}
		cur := m.settings.MoveAudio
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "gaps":
		cur := m.settings.NoGaps
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "notifs":
		cur := m.settings.SilenceNotifs
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "profile_prompt":
		cur := m.settings.ProfilePrompt
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "guard_audio":
		cur := m.settings.GuardAudio
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "fence":
		cur := m.settings.FencePackages
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "sudo_hardening":
		cur := m.settings.DisablePasswordlessSudo
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	case "theme":
		cur := m.settings.SwitchTheme
		if p, ok := m.pending[row]; ok {
			cur = p == "on"
		}
		m.pending[row] = liveToggleTarget(!cur)
	default:
		return m, nil
	}
	m.rebuildMainPicker()
	m.dwellSeq++
	seq := m.dwellSeq
	rowID := row
	return m, tea.Tick(settingsDwell, func(time.Time) tea.Msg {
		return settingsDwellMsg{row: rowID, seq: seq}
	})
}

func (m *model) apply(choice string) {
	s := m.settings
	if (choice == "routing" || choice == "patchbay") && patchbayLocked() {
		m.toast, _ = m.toast.SetWarn("No scratchpad audio app installed — install mosquito mixbay or qpwgraph first")
		return
	}
	if choice == "aggregate_lock" && !haveMixbay() {
		m.toast, _ = m.toast.SetWarn("Aggregate lock needs Mixbay")
		return
	}
	switch choice {
	case "choose_apps":
		m.applyAllPending()
		m.appsPicker = tuikit.NewPicker("",
			m.settings.selectedAppItems(),
		).SetSize(m.contentSize())
		m.picker = m.picker.SetSize(m.contentSize())
		m.nav = append(m.nav, scrApps)
		return
	case "quit":
		m.applyAllPending()
		m.confirm = tuikit.NewConfirm("Quit mosquito Live Mode Manager?", "No", "Yes")
		m.nav = append(m.nav, scrQuit)
		return
	case "reset":
		s = defaultSettings()
		m.pending = map[string]string{}
	case "thermal":
		idx := 0
		for i, v := range thermalSteps {
			if v == s.ThermalLimitC {
				idx = i
				break
			}
		}
		s.ThermalLimitC = thermalSteps[(idx+1)%len(thermalSteps)]
	case "close_apps":
		s.CloseApps = !s.CloseApps
	case "relaunch":
		s.RelaunchApps = !s.RelaunchApps
	case "routing":
		s.RoutingTool = !s.RoutingTool
	case "patchbay":
		s.PatchbayApp = nextPatchbayApp(s.PatchbayApp)
	case "pipewire_lock":
		s.PipewireAutolock = !s.PipewireAutolock
	case "aggregate_lock":
		if !haveMixbay() {
			m.toast, _ = m.toast.SetWarn("Aggregate lock needs Mixbay")
			return
		}
		s.AggregateLock = !s.AggregateLock
	case "volume_lock":
		if !levelsGuardInstalled() {
			m.toast, _ = m.toast.SetWarn("Volume lock needs Levels Guard")
			return
		}
		s.LockOutputVolume = !s.LockOutputVolume
	case "pin_audio":
		if !levelsGuardInstalled() {
			m.toast, _ = m.toast.SetWarn("Default pin needs Levels Guard")
			return
		}
		s.PinAudioDefaults = !s.PinAudioDefaults
	case "mute_sounds":
		s.MuteSystemSounds = !s.MuteSystemSounds
	case "move_audio":
		if !moveAudioInstalled() {
			m.toast, _ = m.toast.SetWarn("Release needs the Move profile (MixBay)")
			return
		}
		s.MoveAudio = !s.MoveAudio
	case "theme":
		s.SwitchTheme = !s.SwitchTheme
	case "profile_prompt":
		s.ProfilePrompt = !s.ProfilePrompt
	case "gaps":
		s.NoGaps = !s.NoGaps
	case "notifs":
		s.SilenceNotifs = !s.SilenceNotifs
	case "guard_audio":
		s.GuardAudio = !s.GuardAudio
	case "fence":
		s.FencePackages = !s.FencePackages
	case "sudo_hardening":
		s.DisablePasswordlessSudo = !s.DisablePasswordlessSudo
	default:
		return
	}
	if err := saveSettings(s); err != nil {
		m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
		return
	}
	m.settings = s
	m.rebuildMainPicker()
	if choice == "reset" {
		m.toast, _ = m.toast.SetOK("Defaults restored")
	} else {
		m.toast, _ = m.toast.SetOK("Settings saved")
	}
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if em, ok := msg.(tuikit.ToastExpireMsg); ok {
		m.toast = m.toast.Expire(em.Gen)
		return m, nil
	}
	before := m.toast.Gen()
	next, cmd := m.update(msg)
	m = next.(model)
	if m.toast.Gen() != before {
		cmd = tea.Batch(cmd, m.toast.ExpireCmd())
	}
	return m, cmd
}

func (m model) update(msg tea.Msg) (tea.Model, tea.Cmd) {
	m.confirm = m.confirm.SetSize(m.contentSize())
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.w, m.h = msg.Width, msg.Height
		m.picker = m.picker.SetSize(m.contentSize())
		m.appsPicker = m.appsPicker.SetSize(m.contentSize())
		return m, nil
	case tea.KeyMsg:
		if m.top() == scrMain && !m.picker.Searching() && (msg.String() == "R" || msg.String() == "shift+r") {
			m.applyAllPending()
			m.resetAsking = true
			m.confirm = tuikit.NewConfirm("Reset all settings to defaults?", "Cancel", "Reset")
			m.nav = append(m.nav, scrConfirm)
			return m, nil
		}
		if msg.String() == "ctrl+c" {
			if len(m.nav) == 1 {
				m.applyAllPending()
				m.quit = true
				return m, tea.Quit
			}
			m.pop()
			return m, nil
		}

	case tuikit.ThemeTickMsg:
		tuikit.ApplyTheme()
		return m, tuikit.ThemeWatchCmd()
	case settingsDwellMsg:
		if m.top() == scrMain && msg.seq == m.dwellSeq {
			m.applyPendingRow(msg.row)
			m.rebuildMainPicker()
		}
		return m, nil
	case tuikit.PickerSortMsg:
		if m.top() == scrMain {
			return m.cycleSetting(msg.Dir)
		}
		return m, nil
	case tuikit.PickerToggleMsg:
		if m.top() == scrAppAdd {
			name := msg.Value
			if hasApp(m.settings.CloseAppsList, name) {
				var next []string
				for _, a := range m.settings.CloseAppsList {
					if a != name {
						next = append(next, a)
					}
				}
				m.settings.CloseAppsList = next
			} else {
				m.settings.CloseAppsList = append(m.settings.CloseAppsList, name)
			}
			old := m.appsPicker
			m.appsPicker = tuikit.NewPicker("",
				m.settings.allAppItems(),
			).SetSize(m.contentSize()).
				WithSearchState(old.Searching(), old.SearchQuery()).
				SelectValue(old.SelectedValue())
			return m, nil
		}
		return m, nil
	case tuikit.PickerResultMsg:
		switch m.top() {
		case scrMain:
			if msg.Canceled {
				m.applyAllPending()
				m.confirm = tuikit.NewConfirm("Quit mosquito Live Mode Manager?", "No", "Yes")
				m.nav = append(m.nav, scrQuit)
				return m, nil
			}
			m.applyAllPendingExcept(msg.Value)
			m.apply(msg.Value)
			if m.quit {
				return m, tea.Quit
			}
			return m, nil
		case scrApps:
			if msg.Canceled {
				m.pop()
				return m, nil
			}
			if msg.Value == "add_app" {
				m.appsSnapshot = append([]string(nil), m.settings.CloseAppsList...)
				m.appsPicker = tuikit.NewPicker("",
					m.settings.allAppItems(),
				).SetSize(m.contentSize())
				m.nav = append(m.nav, scrAppAdd)
				return m, nil
			}
			var next []string
			for _, a := range m.settings.CloseAppsList {
				if a != msg.Value {
					next = append(next, a)
				}
			}
			m.settings.CloseAppsList = next
			if err := saveSettings(m.settings); err != nil {
				m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
				return m, nil
			}
			m.appsPicker = tuikit.NewPicker("",
				m.settings.selectedAppItems(),
			).SetSize(m.contentSize())
			m.toast, _ = m.toast.SetOK("Removed " + msg.Value)
			return m, nil
		case scrAppAdd:
			if msg.Canceled {
				m.settings.CloseAppsList = append([]string(nil), m.appsSnapshot...)
				m.pop()
				return m, nil
			}
			if err := saveSettings(m.settings); err != nil {
				m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
				return m, nil
			}
			m.pop()
			m.appsPicker = tuikit.NewPicker("",
				m.settings.selectedAppItems(),
			).SetSize(m.contentSize())
			m.toast, _ = m.toast.SetOK("Choices saved")
			return m, nil
		}
	case tuikit.ConfirmResultMsg:
		if m.top() == scrQuit {
			m.pop()
			if msg.Yes && !msg.Canceled {
				m.quit = true
				return m, tea.Quit
			}
			return m, nil
		}
		if m.top() == scrConfirm {
			m.resetAsking = false
			m.pop()
			if msg.Yes && !msg.Canceled {
				m.apply("reset")
			}
			return m, nil
		}
	}

	var cmd tea.Cmd
	if m.top() == scrQuit || m.top() == scrConfirm {
		m.confirm, cmd = m.confirm.Update(msg)
		m.toast = m.toast.Update(msg)
		return m, cmd
	}
	switch m.top() {
	case scrMain:
		before := m.picker.SelectedValue()
		wasSearching := m.picker.Searching()
		m.picker, cmd = m.picker.Update(msg)
		after := m.picker.SelectedValue()
		if !wasSearching && !m.picker.Searching() && before != "" && before != after {
			m.applyPendingRow(before)
			m.rebuildMainPicker()
		}
	case scrApps, scrAppAdd:
		m.appsPicker, cmd = m.appsPicker.Update(msg)
	}
	m.toast = m.toast.Update(msg)
	return m, cmd
}

func main() {
	p := tea.NewProgram(initialModel(), tea.WithAltScreen(), tea.WithMouseCellMotion())
	if _, err := p.Run(); err != nil {
		fmt.Fprintln(os.Stderr, "mosquito-live-mode-tui:", err)
		os.Exit(1)
	}
}
