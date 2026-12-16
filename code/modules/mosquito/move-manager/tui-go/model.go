package main

import (
	"os"
	"time"

	"github.com/charmbracelet/bubbles/key"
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
	scrAddress
	scrSettings
	scrAbletonVersion
	scrBundlePick
	scrRoutePick
	scrConverting
	scrManagerWait
	scrClearAlsConfirm
	scrSuperfileInstallConfirm
	scrSuperfileInstalling
	scrBundleEmptyConfirm
	scrAbletonConflictConfirm
	scrAbletonClosing
	scrBitwigOpening
	scrQuitConfirm
	scrWorkingDirRunning
	scrManagerDownloadConfirm
	scrAbletonCloseRetryConfirm
	scrConvertRetryConfirm
	scrNoAlsConfirm
	scrConvertPresetSource
	scrConvertPresetPicking
	scrConvertPresetAddMore
	scrPresetConverting
	scrPresetUploadConfirm
	scrPresetUpload
	scrPresetNoMove
	scrSchwungMenu
	scrSchwungInstalling
	scrSchwungUninstallConfirm
	scrSchwungUninstalling
	scrBitwigRoutes
	scrBitwigMenu
	scrBitwigNativeMenu
	scrBitwigGateConfirm
	scrBitwigNativeUninstalling
	scrBitwigNativeUninstallConfirm
	scrBitwigInstalling
	scrBitwigUninstallConfirm
	scrBitwigUninstalling
	scrBitwigModuleUninstallConfirm
	scrBitwigModuleUninstalling
	scrBitwigTipConfirm
	scrBitwigTipWait
	scrBitwigGuide
)

type model struct {
	w, h int

	nav []screen

	status  MoveStatus
	loading bool
	fatal   error

	mainPicker         navPicker
	settingsPicker     navPicker
	abletonPicker      navPicker
	bundlePicker       navPicker
	routePicker        navPicker
	convertPresetPckr  navPicker
	schwungPicker      navPicker
	bitwigPicker       navPicker
	bitwigRoutesPicker navPicker
	bitwigNativePicker navPicker
	addressInput       tuikit.TextInput
	confirm            tuikit.Confirm
	runner             tuikit.Runner
	toast              tuikit.Toast
	tipInfo            tuikit.Info

	pendingBundle   string // chosen in scrBundlePick, consumed by scrRoutePick
	pendingAls      string // resolved by open-ableton-route, opened by scrBitwigOpening
	pendingRoute    string // set by startConvert / startAbletonConversion (als|bitwig|midi)
	managerPrompted string // last bundle shown in the download prompt (scrManagerWait flow)
	managerWaiting  bool   // true once the Manager is open and scrManagerWait switched to polling
	quit            bool

	markerMode string

	discretion bool

	presetKind             string   // "ableton" (.adg) or "bitwig" (.bwpreset)
	presetFiles            []string // the source preset files accumulated for this run
	presetDir              string   // where converted presets land (presets_dir from the action)
	presetPickDir          string   // where the .adg picker starts (default_dir)
	presetBwPickDir        string   // where the .bwpreset picker starts (bw_default_dir)
	presetOutputs          []string // converted preset paths parsed from the runner output (post-conversion screen)
	presetUploadSawRunning bool     // post-conversion upload: saw the Manager running once, so a later "not running" means it closed

	presetNoMovePicker navPicker // "Move not connected" choices after a preset conversion
	bitwigSawRunning   bool      // scrBitwigTipWait: saw Bitwig running once, so a later "not running" means it was closed

	schwungReachable bool
	schwungInstalled bool
	schwungVersion   string
	schwungLatest    string

	bitwigInstalled   bool
	bitwigBin         string
	bitwigControllers bool
	bitwigNative      bool
	bitwigOnDevice    string

	bitwigGate           string
	bitwigPendingInstall string
	bitwigRecheckInstall bool
	bitwigAfterSchwung   bool
	bitwigTipRoute       string

	settingsPending  map[string]string
	settingsDwellSeq int
}

func initialModel() model {
	m := model{nav: []screen{scrMain}}
	m.mainPicker = newNavPicker("", mainMenuItems(MoveStatus{}, true)).
		SetHelpKeys(key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "refresh")))
	m.settingsPicker = newNavPicker("", nil)
	m.abletonPicker = newNavPicker("", nil)
	m.bundlePicker = newNavPicker("", nil)
	m.routePicker = newNavPicker("", nil)
	m.convertPresetPckr = newNavPicker("", nil)
	m.presetNoMovePicker = newNavPicker("", nil)
	m.schwungPicker = newNavPicker("", nil)
	m.bitwigPicker = newNavPicker("", nil)
	m.bitwigRoutesPicker = newNavPicker("", nil)
	m.bitwigNativePicker = newNavPicker("", nil)
	m.runner = tuikit.NewRunner()
	return m
}

func (m model) Init() tea.Cmd {
	return tea.Batch(fetchStatus(), tuikit.ThemeWatchCmd())
}

func (m *model) top() screen { return m.nav[len(m.nav)-1] }

func (m model) isActiveWork() bool {
	switch m.top() {
	case scrManagerWait:
		return m.managerWaiting || !m.runner.Done()
	case scrPresetUpload, scrBitwigTipWait:
		return true
	case scrConverting, scrAbletonClosing, scrBitwigOpening,
		scrPresetConverting, scrWorkingDirRunning, scrSchwungInstalling,
		scrSchwungUninstalling, scrBitwigInstalling, scrBitwigUninstalling,
		scrBitwigModuleUninstalling:
		return !m.runner.Done()
	}
	return false
}

func (m *model) syncWorkMarker() {
	want := ""
	switch {
	case m.discretion:
		want = "discretion"
	case m.isActiveWork():
		want = "busy"
	}
	if want == m.markerMode {
		return
	}
	pid := os.Getpid()
	if want == "" {
		removeDiscretionMarker(pid)
	} else {
		writeStateMarker(pid, want)
	}
	m.markerMode = want
}

func (m *model) push(s screen) { m.nav = append(m.nav, s) }

func (m *model) pop() {
	if len(m.nav) > 1 {
		m.nav = m.nav[:len(m.nav)-1]
	}
	m.toast = m.toast.ClearNonCritical()
}

func (m *model) replace(s screen) { m.nav[len(m.nav)-1] = s }

func mainMenuItems(s MoveStatus, checking bool) []tuikit.PickerItem {
	managerLabel := "Open the Move Manager & convert"
	managerDisabled := false
	switch {
	case checking:
		managerDisabled = true
	case !s.Connected:
		managerDisabled = true
	}
	items := []tuikit.PickerItem{
		{Display: "Set the Move address", Value: "address"},
		{Display: managerLabel, Value: "manager", Disabled: managerDisabled},
		{Display: "Convert a Move set", Value: "convert"},
		{Display: "Convert a preset", Value: "convert_preset"},
	}
	items = append(items,
		tuikit.PickerItem{Display: "Schwung", Value: "schwung", Disabled: !s.Connected},
		tuikit.PickerItem{Display: "Move as Bitwig controller", Value: "bitwig_move"},
	)
	items = append(items, tuikit.PickerItem{Display: "Settings", Value: "settings"})
	items = append(items, tuikit.PickerItem{Display: "Close", Value: "quit"})
	return items
}

func (m model) wireSchwungMenu() []tuikit.PickerItem {
	if !m.status.Connected {
		return []tuikit.PickerItem{
			{Display: "Move not connected — plug it in to use Schwung", Disabled: true},
			{Display: "Back", Value: "back"},
		}
	}
	verb := "Install Schwung"
	if m.schwungInstalled {
		verb = "Update Schwung"
		if m.schwungVersion != "" {
			verb += " (device v" + m.schwungVersion + ")"
		}
		if m.schwungLatest != "" && m.schwungLatest != m.schwungVersion {
			verb += " → v" + m.schwungLatest
		}
	}
	items := []tuikit.PickerItem{
		{Display: verb, Value: "install"},
	}
	if m.schwungInstalled {
		items = append(items, tuikit.PickerItem{Display: "Open the Schwung Manager", Value: "open"})
		items = append(items, tuikit.PickerItem{Display: "Uninstall Schwung", Value: "uninstall"})
	} else {
		openLabel := "Open the Schwung Manager"
		if !m.schwungReachable {
			openLabel = "Open the Schwung Manager (only after installation)"
		}
		items = append(items, tuikit.PickerItem{Display: openLabel, Value: "open", Disabled: true})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	return items
}

func (m model) wireBitwigRoutesMenu() []tuikit.PickerItem {
	schwung := tuikit.PickerItem{Display: "Schwung route — controller + Move module", Value: "schwung_route"}
	native := tuikit.PickerItem{Display: "Native route — one Bitwig script, no Move module", Value: "native_route"}
	if m.bitwigControllers {
		schwung.Suffix = "  (installed)"
	}
	if m.bitwigNative {
		native.Suffix = "  (installed)"
	}
	return []tuikit.PickerItem{schwung, native, {Display: "Back", Value: "back"}}
}

func (m model) wireBitwigMenu() []tuikit.PickerItem {
	if !m.bitwigInstalled {
		return []tuikit.PickerItem{
			{Display: "Bitwig Studio isn't installed on this system", Disabled: true},
			{Display: "Uninstall the Move module from the device", Value: "uninstall_module", Disabled: m.bitwigOnDevice == "no"},
			{Display: "Back", Value: "back"},
		}
	}
	statusLine := "module on the Move: unknown (detection needs ssh to the Move)"
	if m.bitwigOnDevice == "yes" {
		statusLine = "module on the Move: installed"
	} else if m.bitwigOnDevice == "no" {
		statusLine = "module on the Move: not found (install with Schwung first)"
	}
	if !m.bitwigControllers {
		statusLine = "controller scripts: not installed · " + statusLine
	} else {
		statusLine = "controller scripts: installed · " + statusLine
	}
	main := "Install the controller & Move module"
	if m.bitwigControllers {
		main = "Update the controller & Move module"
	}
	return []tuikit.PickerItem{
		{Display: main, Value: "install"},
		{Display: "Uninstall the controller scripts", Value: "uninstall", Disabled: !m.bitwigControllers},
		{Display: "Uninstall the Move module from the device", Value: "uninstall_module", Disabled: m.bitwigOnDevice == "no"},
		{Display: "Guide — set up the controller in Bitwig", Value: "guide"},
		{Display: statusLine, Disabled: true},
		{Display: "Back", Value: "back"},
	}
}

func (m model) wireBitwigNativeMenu() []tuikit.PickerItem {
	statusLine := "native script: not installed"
	if m.bitwigNative {
		statusLine = "native script: installed"
	}
	if !m.bitwigInstalled {
		return []tuikit.PickerItem{
			{Display: "Bitwig Studio isn't installed on this system", Disabled: true},
			{Display: "Uninstall the native controller", Value: "uninstall", Disabled: !m.bitwigNative},
			{Display: statusLine, Disabled: true},
			{Display: "Back", Value: "back"},
		}
	}
	main := "Install the native controller"
	if m.bitwigNative {
		main = "Update the native controller"
	}
	return []tuikit.PickerItem{
		{Display: main, Value: "install"},
		{Display: "Uninstall the native controller", Value: "uninstall", Disabled: !m.bitwigNative},
		{Display: "Guide — set up the controller in Bitwig", Value: "guide"},
		{Display: statusLine, Disabled: true},
		{Display: "Back", Value: "back"},
	}
}

func settingsItems(s MoveStatus) []tuikit.PickerItem {
	hc := "Off"
	if s.HideConverted {
		hc = "On"
	}
	av := s.AbletonVer
	if av == "" {
		av = "(not set)"
	}
	fp := "Default"
	if s.FilePicker == "superfile" {
		fp = "Superfile"
	}
	ya := "Off"
	if s.OpenAlsYdotool {
		ya = "On"
	}
	return []tuikit.PickerItem{
		{Display: "Hide sets converted to Bitwig: " + hc, Value: "hide_converted"},
		{Display: "Open the converted .als directly with Bitwig using ydotool: " + ya, Value: "open_als_ydotool"},
		{Display: "Select Ableton version for conversion: " + av, Value: "ableton_version"},
		{Display: "Change working directory location: " + s.MoveDir, Value: "working_dir"},
		{Display: "File picker: " + fp, Value: "switch_file_picker"},
		{Display: "Clear the als working folder", Value: "clear_als"},
		{Display: "Back", Value: "back"},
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
	m.syncWorkMarker()
	if m.toast.Gen() != before {
		cmd = tea.Batch(cmd, m.toast.ExpireCmd())
	}
	return m, cmd
}

func (m model) searchingPicker() bool {
	switch m.top() {
	case scrMain:
		return m.mainPicker.Searching()
	case scrSettings:
		return m.settingsPicker.Searching()
	case scrAbletonVersion:
		return m.abletonPicker.Searching()
	case scrBundlePick:
		return m.bundlePicker.Searching()
	case scrRoutePick:
		return m.routePicker.Searching()
	case scrConvertPresetSource:
		return m.convertPresetPckr.Searching()
	case scrPresetNoMove:
		return m.presetNoMovePicker.Searching()
	case scrSchwungMenu:
		return m.schwungPicker.Searching()
	case scrBitwigRoutes:
		return m.bitwigRoutesPicker.Searching()
	case scrBitwigMenu:
		return m.bitwigPicker.Searching()
	case scrBitwigNativeMenu:
		return m.bitwigNativePicker.Searching()
	}
	return false
}

func (m model) updateSearchingPicker(msg tea.Msg) (tea.Model, tea.Cmd) {
	var cmd tea.Cmd
	switch m.top() {
	case scrMain:
		m.mainPicker, cmd = m.mainPicker.Update(msg)
	case scrSettings:
		m.settingsPicker, cmd = m.settingsPicker.Update(msg)
	case scrAbletonVersion:
		m.abletonPicker, cmd = m.abletonPicker.Update(msg)
	case scrBundlePick:
		m.bundlePicker, cmd = m.bundlePicker.Update(msg)
	case scrRoutePick:
		m.routePicker, cmd = m.routePicker.Update(msg)
	case scrConvertPresetSource:
		m.convertPresetPckr, cmd = m.convertPresetPckr.Update(msg)
	case scrPresetNoMove:
		m.presetNoMovePicker, cmd = m.presetNoMovePicker.Update(msg)
	case scrSchwungMenu:
		m.schwungPicker, cmd = m.schwungPicker.Update(msg)
	case scrBitwigRoutes:
		m.bitwigRoutesPicker, cmd = m.bitwigRoutesPicker.Update(msg)
	case scrBitwigMenu:
		m.bitwigPicker, cmd = m.bitwigPicker.Update(msg)
	case scrBitwigNativeMenu:
		m.bitwigNativePicker, cmd = m.bitwigNativePicker.Update(msg)
	}
	return m, cmd
}

func (m model) update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if _, ok := msg.(bitwigClosedMsg); ok {
		removeDiscretionMarker(os.Getpid())
		m.quit = true
		return m, tea.Quit
	}
	if m.discretion {
		return m, nil
	}
	m.confirm = m.confirm.SetSize(m.contentSize())
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.w, m.h = msg.Width, msg.Height
		m.mainPicker = m.mainPicker.SetSize(m.mainContentSize())
		m.settingsPicker = m.settingsPicker.SetSize(m.contentSize())
		m.abletonPicker = m.abletonPicker.SetSize(m.contentSize())
		m.bundlePicker = m.bundlePicker.SetSize(m.contentSize())
		m.routePicker = m.routePicker.SetSize(m.contentSize())
		m.convertPresetPckr = m.convertPresetPckr.SetSize(m.contentSize())
		m.presetNoMovePicker = m.presetNoMovePicker.SetSize(m.contentSize())
		m.schwungPicker = m.schwungPicker.SetSize(m.contentSize())
		m.bitwigPicker = m.bitwigPicker.SetSize(m.contentSize())
		m.runner = m.runner.SetSize(m.contentSize())
		return m, nil

	case tea.KeyMsg:
		if m.searchingPicker() {
			return m.updateSearchingPicker(msg)
		}
		if msg.String() == "backspace" && m.top() != scrAddress {
			msg = tea.KeyMsg{Type: tea.KeyEsc}
		}
		if msg.String() == "ctrl+c" {
			if len(m.nav) == 1 {
				m.quit = true
				return m, tea.Quit
			}
			if m.top() == scrSettings {
				cmd := m.applyAllPending()
				if m.top() == scrSettings {
					m.pop()
				}
				return m, tea.Batch(cmd, m.enterCmd())
			}
			m.pop()
			return m, m.enterCmd()
		}

	case tuikit.ThemeTickMsg:
		tuikit.ApplyTheme()
		return m, tuikit.ThemeWatchCmd()

	case statusMsg:
		if msg.skip {
			return m, fetchStatus()
		}
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.status = msg.status
		m.settleSettingsPending()
		if m.top() == scrPresetNoMove {
			if msg.status.Connected {
				m.replace(scrPresetUploadConfirm)
				return m, m.enterCmd()
			}
			m.toast, _ = m.toast.SetWarn("Move still not connected")
			return m, nil
		}
		idx := m.mainPicker.Index()
		items := mainMenuItems(msg.status, false)
		if idx > len(items)-1 {
			idx = len(items) - 1
		}
		if idx < 0 {
			idx = 0
		}
		oldPicker := m.mainPicker
		m.mainPicker = newNavPicker("", items).SetSize(m.mainContentSize()).
			SetHelpKeys(key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "refresh"))).
			carrySearch(oldPicker)
		if !oldPicker.Searching() {
			m.mainPicker = m.mainPicker.SelectIndex(idx)
		}
		if m.top() == scrSettings {
			m.rebuildSettingsPicker()
		}
		if m.bitwigRecheckInstall {
			if msg.status.Connected {
				m.loading = true
				return m, fetchBitwigMoveStatus()
			}
			m.bitwigRecheckInstall = false
			m.bitwigPendingInstall = ""
			m.toast, _ = m.toast.SetWarn("Move still not connected")
		}
		return m, nil

	case bundlesMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			m.pop()
			return m, m.enterCmd()
		}
		if len(msg.items) == 0 {
			m.replace(scrBundleEmptyConfirm)
			return m, m.enterCmd()
		}
		items := make([]tuikit.PickerItem, len(msg.items))
		for i, b := range msg.items {
			items[i] = tuikit.PickerItem{Display: b.Label, Value: b.Path}
		}
		m.bundlePicker = newNavPicker("Which ablbundle set?", items).SetSize(m.contentSize())
		return m, nil

	case abletonConflictMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		if msg.running {
			if m.top() == scrAbletonConflictConfirm {
				m.toast, _ = m.toast.SetWarn("Ableton is still open")
				return m, m.enterCmd()
			}
			m.push(scrAbletonConflictConfirm)
			return m, m.enterCmd()
		}
		if m.top() == scrAbletonConflictConfirm {
			m.toast, _ = m.toast.SetOK("Ableton is closed — continuing")
		}
		return m.startAbletonConversion()

	case pathMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		if msg.kind == "pick-file" {
			if msg.path == "" {
				m.toast, _ = m.toast.SetWarn("no file selected")
				m.pop()
				return m, m.enterCmd()
			}
			m.pendingBundle = msg.path
			m.replace(scrRoutePick)
			return m, m.enterCmd()
		}
		if msg.kind == "pick-adg" || msg.kind == "pick-bwpreset" {
			if msg.path == "" {
				m.toast, _ = m.toast.SetWarn("no file selected")
				m.presetFiles = nil
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			m.presetFiles = append(m.presetFiles, msg.path)
			m.replace(scrConvertPresetAddMore)
			return m, m.enterCmd()
		}
		return m, nil

	case exesMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			m.pop()
			return m, m.enterCmd()
		}
		if len(msg.items) == 0 {
			m.toast, _ = m.toast.SetWarn("no Ableton installation found")
			m.pop()
			return m, m.enterCmd()
		}
		items := make([]tuikit.PickerItem, len(msg.items))
		for i, e := range msg.items {
			items[i] = tuikit.PickerItem{Display: e.Label, Value: e.Path}
		}
		m.abletonPicker = newNavPicker("Which Ableton version should conversions use?", items).SetSize(m.contentSize())
		return m, nil

	case actionOKMsg:
		m.loading = false
		m.toast, _ = m.toast.SetOK(msg.what)
		m.pop()
		return m, tea.Batch(m.enterCmd(), fetchStatus())

	case actionErrMsg:
		m.loading = false
		m.toast, _ = m.toast.SetErr(msg.err.Error())
		return m, nil

	case silentDoneMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
		}
		return m, nil

	case toastOKMsg:
		m.toast, _ = m.toast.SetOK(msg.what)
		return m, fetchStatus()

	case presetStatusMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.presetDir = msg.presetsDir
		m.presetPickDir = msg.defaultDir
		m.presetBwPickDir = msg.bwDefaultDir
		if m.top() == scrConvertPresetPicking {
			pickAction, pickDir := "pick-adg", m.presetPickDir
			if m.presetKind == "bitwig" {
				pickAction, pickDir = "pick-bwpreset", m.presetBwPickDir
			}
			return m, pickViaSuperfileEmbedded(pickAction, pickDir)
		}
		return m, nil

	case schwungInfoMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.schwungReachable = msg.reachable
		m.schwungInstalled = msg.installed
		m.schwungVersion = msg.version
		m.schwungLatest = msg.latest
		if m.top() == scrSchwungMenu {
			m.schwungPicker = newNavPicker("", m.wireSchwungMenu()).SetSize(m.contentSize())
		}
		return m, nil

	case bitwigMoveStatusMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.bitwigInstalled = msg.bitwig
		m.bitwigBin = msg.bitwigBin
		m.bitwigControllers = msg.controllers
		m.bitwigNative = msg.native
		m.schwungInstalled = msg.schwung
		m.bitwigOnDevice = msg.onDevice
		switch m.top() {
		case scrBitwigRoutes:
			m.bitwigRoutesPicker = newNavPicker("", m.wireBitwigRoutesMenu()).SetSize(m.contentSize())
		case scrBitwigMenu:
			m.bitwigPicker = newNavPicker("", m.wireBitwigMenu()).SetSize(m.contentSize())
		case scrBitwigNativeMenu:
			m.bitwigNativePicker = newNavPicker("", m.wireBitwigNativeMenu()).SetSize(m.contentSize())
		}
		if m.bitwigRecheckInstall {
			m.bitwigRecheckInstall = false
			return m.requestBitwigInstall(m.bitwigPendingInstall)
		}
		return m, nil

	case bitwigRunningMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetWarn("bitwig check failed")
			return m, m.enterCmd()
		}
		if m.bitwigSawRunning && !msg.running && m.top() == scrBitwigTipWait {
			m.bitwigSawRunning = false
			m.toast, _ = m.toast.SetOK("Bitwig closed — back to the menu")
			m.pop()
			return m, m.enterCmd()
		}
		if msg.running {
			m.bitwigSawRunning = true
		}
		return m, bitwigRunningCmd()

	case tuikit.RunnerLineMsg, tuikit.RunnerDoneMsg:
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		if _, ok := msg.(tuikit.RunnerLineMsg); ok {
			return m, cmd
		}
		return m.updateScreen(msg)
	}

	return m.updateScreen(msg)
}

func headerFor(s MoveStatus, checking bool) string {
	dot := "🔴"
	switch {
	case checking:
		dot = "🟠"
	case s.Connected:
		dot = "🟢"
	}
	host := s.Host
	if host == "" {
		host = "move.local"
	}
	return host + " " + dot
}
