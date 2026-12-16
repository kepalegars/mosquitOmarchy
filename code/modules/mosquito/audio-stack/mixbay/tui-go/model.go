package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/aggregate"
	"mosquitomarchy.local/mosquitomixbay-tui/config"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	"mosquitomarchy.local/mosquitomixbay-tui/meters"
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
	tuikit "mosquitomarchy.local/tui-kit"
)

type screen int

const (
	scrDevices screen = iota
	scrControls
	scrMixer
	scrSettings
	scrAggregate
	scrAggregatePick
	scrAggregateDetail
	scrFoundation
	scrFoundationDefault
	scrAddInterface
	scrLibrary
	scrInput
	scrInfo
	scrConfirm
)

type model struct {
	w, h int
	nav  []screen

	deviceID string
	status   drivers.Status
	loading  bool
	mixBus   int
	ui       uiPrefs

	picker  tuikit.Picker
	confirm tuikit.Confirm
	info    tuikit.Info
	toast   tuikit.Toast
	cursor  *tuikit.CursorMemory

	text    tuikit.TextInput
	textAct func(string) tea.Cmd

	numBuf   string
	numRow   string
	numTitle string

	confirmTitle string
	confirmAct   func() tea.Cmd
	confirmLog   string

	evo evoUI

	patchbay patchbayView

	aggregate aggregateView

	foundation        foundationState
	foundationLoading bool

	scanCards   []scanCard
	scanLoading bool

	hotplugKey       string
	hotplugPending   bool
	pendingInstallID string
	pendingCardID    string
	offeredProfiles  map[string]bool
	compatAsked      map[string]bool

	libraryIndex    profiles.Index
	libraryUpstream map[string]profiles.Card
	libraryLoading  bool
	libraryErr      string
	libraryChecked  map[string]bool
	libraryManual   bool
	libraryTab      int
	dupPrompted     map[string]bool
	profileChecking bool
	profileChecked  bool
	profileBlink    int

	preset string
	blocks []string

	meter         *meters.Engine
	meterStarting bool
	meterSnap     meters.Snapshot
	meterPeakIn   [evoMaxMeterChannels]float64
	meterPeakOut  [evoMaxMeterChannels]float64
	clip          *meters.ClipTracker
	meterFrozen   bool

	focused bool
	session liveSession
	pollGen int

	quit bool
}

func initialModel() model {
	m := model{nav: []screen{scrDevices}, deviceID: defaultDevice(), ui: loadUIPrefs(), focused: true}
	m.picker = tuikit.NewPicker("", nil)
	m.cursor = tuikit.NewCursorMemory()
	m.libraryChecked = map[string]bool{}
	m.dupPrompted = map[string]bool{}
	m.offeredProfiles = map[string]bool{}
	m.compatAsked = map[string]bool{}
	m.clip = meters.NewClipTracker()
	m.bindPreset()
	return m
}

func (m model) Init() tea.Cmd {
	cmds := []tea.Cmd{
		fetchStatus(m.deviceID), tuikit.ThemeWatchCmd(), evoDotBlinkTick(),
		evoPollTick(m.pollGen), trackConnectionsCmd(), cardEventCmd(), cardSignalCmd(),
	}
	if id := takePendingInstall(); id != "" {
		cmds = append(cmds, func() tea.Msg { return installRequestMsg{id: id} })
	}
	if id := takePendingOpen(); id != "" {
		cmds = append(cmds, func() tea.Msg { return cardOpenMsg{id: id} })
	}
	return tea.Batch(cmds...)
}

type connectionsTrackedMsg struct{}

func trackConnectionsCmd() tea.Cmd {
	return func() tea.Msg {
		_ = exec.Command("mixbay-audio-foundation", "--track").Run()
		return connectionsTrackedMsg{}
	}
}

func (m model) openCard(id string) (tea.Model, tea.Cmd) {
	if _, _, err := profiles.Effective(id); err != nil {
		m.toast, _ = m.toast.SetWarn(id + " is not installed")
		return m, nil
	}
	m.deviceID = id
	m.bindPreset()
	m.session.selectDevice()
	m.status = drivers.Status{}
	if m.meter != nil {
		m.meter.Stop()
		m.meter = nil
	}
	m.meterStarting = false
	m.meterSnap = meters.Snapshot{}
	m.meterPeakIn, m.meterPeakOut = [evoMaxMeterChannels]float64{}, [evoMaxMeterChannels]float64{}
	m.resetClip()
	m.meterFrozen = false
	m.evo.spec = drivers.Spec{}
	m.evo.setWindow(evoWinControls)
	m.picker = m.picker.WithSearchState(false, "")
	m.nav = []screen{scrDevices, scrControls}
	m.syncPicker()
	return m, tea.Batch(fetchStatus(id), m.compatPrompt(id))
}
func (m model) top() screen { return m.nav[len(m.nav)-1] }

func (m model) modalOpen() bool {
	switch m.top() {
	case scrConfirm, scrInfo, scrInput:
		return true
	}
	return false
}

func (m *model) push(s screen) {
	m.picker = m.picker.WithSearchState(false, "")
	m.cursor.Remember(strconv.Itoa(int(m.top())), m.picker)
	m.nav = append(m.nav, s)
}
func (m *model) pop() {
	m.picker = m.picker.WithSearchState(false, "")
	m.cursor.Remember(strconv.Itoa(int(m.top())), m.picker)
	if len(m.nav) > 1 {
		m.nav = m.nav[:len(m.nav)-1]
	}
	m.toast = m.toast.ClearNonCritical()
	m.numBuf, m.numRow = "", ""
	m.syncPicker()
	m.picker = m.cursor.Restore(strconv.Itoa(int(m.top())), m.picker)
}

func (m model) contentSize() (int, int) {
	w, h := m.w, m.h
	if w <= 0 {
		w = 90
	}
	if h <= 0 {
		h = 26
	}
	return w, h
}

type uiPrefs struct {
	ShowOnlineOnly        bool              `json:"show_online_only,omitempty"`
	Listed                string            `json:"listed,omitempty"`
	ArtistMixOff          bool              `json:"artist_mix_off"`
	AllowNativeVolume     bool              `json:"allow_native_volume"`
	AllowAggregateVolume  bool              `json:"allow_aggregate_volume"`
	LaunchAtStartup       bool              `json:"launch_at_startup"`
	LaunchInScratchpad    bool              `json:"launch_in_scratchpad"`
	HandleExternalWindows bool              `json:"handle_external_windows"`
	DetectCards           bool              `json:"detect_cards"`
	NotifyCards           bool              `json:"notify_cards"`
	NotifyDisconnected    bool              `json:"notify_disconnected"`
	NotifySticky          bool              `json:"notify_sticky"`
	WatcherMode           string            `json:"watcher_mode"`
	DefaultUI             map[string]string `json:"default_ui,omitempty"`
}

const (
	listedConnected = "only_connected"
	listedAll       = "all_supported"
	listedUsed      = "only_used"

	watcherAlways = "always"
	watcherOpen   = "only_open"
	watcherOff    = "off"
)

func watcherLabel(v string) string {
	switch v {
	case watcherOpen:
		return "Only when Mixbay is open"
	case watcherOff:
		return "Off"
	default:
		return "Always on"
	}
}

func nextWatcher(v string) string {
	switch v {
	case watcherAlways:
		return watcherOpen
	case watcherOpen:
		return watcherOff
	default:
		return watcherAlways
	}
}

func (p uiPrefs) watcherOff() bool { return p.WatcherMode == watcherOff }
func (p uiPrefs) detects() bool    { return !p.watcherOff() && p.DetectCards }
func (p uiPrefs) notifies() bool   { return p.detects() && p.NotifyCards }
func (p uiPrefs) notifiesDisconnected() bool {
	return p.detects() && p.NotifyDisconnected
}

func listedLabel(v string) string {
	switch v {
	case listedConnected:
		return "Only connected"
	case listedUsed:
		return "Only used"
	default:
		return "All supported"
	}
}

func nextListed(v string) string {
	switch v {
	case listedConnected:
		return listedAll
	case listedUsed:
		return listedConnected
	default:
		return listedUsed
	}
}

func uiPrefsFile() string { return filepath.Join(config.Dir(), "ui.json") }

func loadUIPrefs() uiPrefs {
	p := uiPrefs{
		Listed: listedConnected, LaunchAtStartup: true, LaunchInScratchpad: true,
		HandleExternalWindows: true, DetectCards: true, NotifyCards: true,
		NotifyDisconnected: true, AllowNativeVolume: true, AllowAggregateVolume: true, WatcherMode: watcherAlways,
	}
	data, err := os.ReadFile(uiPrefsFile())
	if err != nil {
		return p
	}
	var raw map[string]json.RawMessage
	_ = json.Unmarshal(data, &raw)
	_ = json.Unmarshal(data, &p)
	if p.Listed == "" {
		if v, ok := raw["show_online_only"]; ok {
			var old bool
			_ = json.Unmarshal(v, &old)
			if old {
				p.Listed = listedConnected
			}
		}
	}
	if p.Listed != listedConnected && p.Listed != listedAll && p.Listed != listedUsed {
		p.Listed = listedConnected
	}
	if _, ok := raw["launch_at_startup"]; !ok {
		p.LaunchAtStartup = true
	}
	if _, ok := raw["launch_in_scratchpad"]; !ok {
		p.LaunchInScratchpad = true
	}
	if _, ok := raw["handle_external_windows"]; !ok {
		p.HandleExternalWindows = true
	}
	if _, ok := raw["detect_cards"]; !ok {
		p.DetectCards = true
	}
	if _, ok := raw["notify_cards"]; !ok {
		p.NotifyCards = true
	}
	if _, ok := raw["notify_disconnected"]; !ok {
		p.NotifyDisconnected = true
	}
	if _, ok := raw["allow_native_volume"]; !ok {
		p.AllowNativeVolume = true
	}
	if _, ok := raw["allow_aggregate_volume"]; !ok {
		p.AllowAggregateVolume = true
	}
	if p.WatcherMode != watcherAlways && p.WatcherMode != watcherOpen && p.WatcherMode != watcherOff {
		p.WatcherMode = watcherAlways
	}
	return p
}

func saveUIPrefs(p uiPrefs) error {
	p.ShowOnlineOnly = p.Listed == listedConnected
	data, _ := json.MarshalIndent(p, "", "  ")
	return profiles.WriteFileAtomic(uiPrefsFile(), data)
}

type statusMsg struct {
	dev    string
	status drivers.Status
	err    error
	quiet  bool
	gen    int
	demo   bool
}

func fetchStatus(dev string) tea.Cmd {
	return func() tea.Msg {
		d, err := drivers.Open(dev)
		if err != nil {
			return statusMsg{dev: dev, err: err}
		}
		st, err := d.Status()
		return statusMsg{dev: dev, status: st, err: err, demo: st.Backend == drivers.BackendDemo}
	}
}

const evoPollEvery = 500 * time.Millisecond

type evoPollMsg struct{ gen int }

func evoPollTick(gen int) tea.Cmd {
	return tea.Tick(evoPollEvery, func(time.Time) tea.Msg { return evoPollMsg{gen: gen} })
}

func pollStatus(dev string, gen int) tea.Cmd {
	return func() tea.Msg {
		d, err := drivers.Open(dev)
		if err != nil {
			return statusMsg{dev: dev, err: err, quiet: true, gen: gen}
		}
		if lr, ok := d.(drivers.LiveReader); ok {
			st, err := lr.Read()
			return statusMsg{dev: dev, status: st, err: err, quiet: true, gen: gen}
		}
		st, err := d.Status()
		return statusMsg{dev: dev, status: st, err: err, quiet: true, gen: gen, demo: st.Backend == drivers.BackendDemo}
	}
}

func (m model) shouldPoll() bool {
	if !m.focused {
		return false
	}
	switch m.controlModel() {
	case modelSingle, modelLevels:
		return m.top() == scrControls
	case modelGrid:
		return m.evo.mode == 0 &&
			(m.top() == scrControls || m.top() == scrMixer)
	}
	return false
}

type applyMsg struct {
	what string
	err  error
}

func applyCmdMode(dev string, liveOnly bool, fn func(drivers.Driver) error, what string) tea.Cmd {
	return func() tea.Msg {
		open := drivers.Open
		if liveOnly {
			open = drivers.OpenLive
		}
		d, err := open(dev)
		if err != nil {
			return applyMsg{err: err}
		}
		if err := fn(d); err != nil {
			return applyMsg{err: err}
		}
		return applyMsg{what: what}
	}
}

func (m model) applyCmd(dev string, fn func(drivers.Driver) error, what string) tea.Cmd {
	return applyCmdMode(dev, m.session.live, fn, what)
}

func (m *model) syncPicker() {
	cw, ch := m.contentSize()
	sel := m.picker.SelectedValue()
	searching, query := m.picker.Searching(), m.picker.SearchQuery()
	switch m.top() {
	case scrDevices:
		m.picker = tuikit.NewPicker("mosquitomixbay — interfaces", m.deviceItems()).
			SetSize(cw, ch).
			SetHelpKeys(key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "refresh")))
	case scrControls:
		uis := m.cardUIs()
		chosen := chosenUI(uis, m.ui.DefaultUI[m.deviceID])
		m.picker = tuikit.NewPicker(m.status.Spec.Display+" — controls", controlItems(m.status, uis, chosen)).SetSize(cw, ch)
	case scrMixer:
		m.picker = tuikit.NewPicker(m.status.Spec.Display+" — loopback mixer "+drivers.BusLabel(m.mixBus), mixerItems(m.status, m.mixBus)).SetSize(cw, ch)
	case scrSettings:
		m.picker = tuikit.NewPicker("Settings", m.settingsItems()).SetSize(cw, ch)
	case scrAggregate:
		m.picker = tuikit.NewPicker("Aggregate devices", m.aggregateItems()).SetSize(cw, ch)
	case scrAggregatePick:
		m.picker = tuikit.NewPicker("Pick the interfaces to aggregate", m.aggregatePickItems()).SetSize(cw, ch)
	case scrFoundation:
		m.picker = tuikit.NewPicker("Audio foundation settings", m.foundationItems()).SetSize(cw, ch)
	case scrFoundationDefault:
		m.picker = tuikit.NewPicker("Default audio interface", m.foundationDefaultItems()).SetSize(cw, ch)
	case scrAddInterface:
		m.picker = tuikit.NewPicker("Add an audio interface", m.addInterfaceItems()).SetSize(cw, ch)
	case scrLibrary:
		m.picker = tuikit.NewPicker("Audio interface profiles", m.libraryItems()).SetSize(cw, ch)
	}
	if searching {
		m.picker = m.picker.WithSearchState(true, query)
	}
	if sel != "" {
		m.picker = m.picker.SelectValue(sel)
	}
}

// searchablePage lists the screens whose picker owns a searchable list.
func (m model) searchablePage() bool {
	switch m.top() {
	case scrDevices, scrSettings, scrAggregate, scrFoundation, scrFoundationDefault,
		scrAddInterface, scrLibrary:
		return true
	case scrControls:
		return m.controlModel() == ""
	case scrMixer:
		return m.controlModel() != modelGrid
	}
	return false
}

func (m model) deviceItems() []tuikit.PickerItem {
	var items []tuikit.PickerItem
	specs := drivers.Registry()
	used := map[string]bool{}
	if m.ui.Listed == listedUsed {
		used = drivers.UsedIDs()
	}
	for _, spec := range specs {
		online := false
		if d, err := drivers.Open(spec.ID); err == nil && d.Probe() {
			online = true
		}
		switch m.ui.Listed {
		case listedConnected:
			if !online {
				continue
			}
		case listedUsed:
			if !used[spec.ID] {
				continue
			}
		}
		badge := "offline"
		if spec.Beta {
			badge = "offline-beta"
		}
		if online {
			badge = "online"
			if spec.Beta {
				badge = "online-beta"
			}
		}
		name := fmt.Sprintf("%-26s ", spec.Display)
		items = append(items, tuikit.PickerItem{
			Display:   name + "[" + badge + "]",
			Dim:       !online,
			DimPrefix: len([]rune(name)),
			Value:     spec.ID,
		})
	}
	if len(items) == 0 {
		items = append(items, tuikit.PickerItem{Display: "No interfaces connected", Disabled: true})
	}
	pb := tuikit.PickerItem{Display: "Aggregate devices", Value: "aggregate"}
	if !aggregate.Available() {
		pb.Disabled = true
		pb.Suffix = "  (needs pw-cli, pw-dump and systemctl)"
	}
	items = append(items,
		pb,
		tuikit.PickerItem{Display: "Settings", Value: "settings"},
		tuikit.PickerItem{Display: "Close", Value: "quit"},
	)
	return items
}

var levelsGuardEnabled = queryLevelsGuardEnabled

func queryLevelsGuardEnabled() bool {
	if home, err := os.UserHomeDir(); err == nil {
		if _, err := os.Stat(filepath.Join(home, ".local", "bin", "levels-guard")); err == nil {
			return true
		}
	}
	if _, err := exec.LookPath("levels-guard"); err == nil {
		return true
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "omarchy-plugin-list", "--json").Output()
	if err != nil {
		return false
	}
	var plugins []struct {
		ID      string `json:"id"`
		Enabled bool   `json:"enabled"`
	}
	if json.Unmarshal(out, &plugins) != nil {
		return false
	}
	for _, p := range plugins {
		if p.ID == "mosquito.levels-guard" && p.Enabled {
			return true
		}
	}
	return false
}

func liveVolumeLock() bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return false
	}
	if _, err := os.Stat(filepath.Join(home, ".local", "state", "live-mode", "active")); err != nil {
		return false
	}
	data, err := os.ReadFile(filepath.Join(home, ".config", "live-mode", "settings"))
	if err != nil {
		return true
	}
	for _, line := range strings.Split(string(data), "\n") {
		key, val, ok := strings.Cut(strings.TrimSpace(line), "=")
		if ok && strings.TrimSpace(key) == "LOCK_OUTPUT_VOLUME" {
			return strings.Trim(strings.TrimSpace(val), `"'`) != "no"
		}
	}
	return true
}

func (m model) settingsItems() []tuikit.PickerItem {
	guard := levelsGuardEnabled()
	lock := liveVolumeLock() && guard
	native := tuikit.PickerItem{
		Display: "Audio interface output volume controls: " + volumeControlLabel(!lock && (!guard || m.ui.AllowNativeVolume)),
		Value:   "allow_native",
	}
	switch {
	case lock:
		native.Disabled = true
		native.Suffix = "  (locked by Live Mode)"
	case !guard:
		native.Disabled = true
		native.Suffix = "  (always free without Levels Guard)"
	}
	profilesRow := tuikit.PickerItem{Display: "Audio interface profiles", Value: "profiles"}
	if m.profileChecking {
		profilesRow.TrailingBadge = tuikit.LoadingGlyph(m.profileBlink)
	} else if updates, installs := m.repoNews(); updates+installs > 0 {
		profilesRow.TrailingBadge = "■"
	}
	detect := tuikit.PickerItem{Display: "Detect plugged interfaces: " + onOff(m.ui.detects()), Value: "detect_cards"}
	notify := tuikit.PickerItem{Display: "Notify when an interface is connected: " + onOff(m.ui.notifies()), Value: "notify_cards"}
	notifyGone := tuikit.PickerItem{Display: "Notify when an interface is disconnected: " + onOff(m.ui.notifiesDisconnected()), Value: "notify_disconnected"}
	sticky := tuikit.PickerItem{Display: "Keep notifications on screen: " + onOff(m.ui.NotifySticky), Value: "notify_sticky"}
	aggregateNative := tuikit.PickerItem{
		Display: "Aggregate output volume controls: " + volumeControlLabel(!lock && (!guard || m.ui.AllowAggregateVolume)),
		Value:   "allow_aggregate_volume",
	}
	switch {
	case lock:
		aggregateNative.Disabled = true
		aggregateNative.Suffix = "  (locked by Live Mode)"
	case !guard:
		aggregateNative.Disabled = true
		aggregateNative.Suffix = "  (always free without Levels Guard)"
	}
	if m.ui.watcherOff() {
		detect.Disabled = true
		notify.Disabled = true
		notifyGone.Disabled = true
		sticky.Disabled = true
	} else if !m.ui.DetectCards {
		notify.Disabled = true
		notifyGone.Disabled = true
		sticky.Disabled = true
	}
	return append(settingsNotice(guard), []tuikit.PickerItem{
		{Display: "General", Heading: true, Section: true},
		{Display: "Add an audio interface", Value: "add_interface"},
		profilesRow,
		{Display: "Audio foundation settings", Value: "foundation"},
		{Display: "Listed interfaces: " + listedLabel(m.ui.Listed), Value: "listed"},
		{Display: "System", Heading: true, Section: true},
		{Display: "Launch Mixbay at startup: " + onOff(m.ui.LaunchAtStartup), Value: "launch_startup"},
		{Display: "Launch Mixbay in scratchpad: " + onOff(m.ui.LaunchInScratchpad), Value: "launch_scratchpad"},
		{Display: "Let Mixbay handle external windows: " + onOff(m.ui.HandleExternalWindows), Value: "external_windows"},
		native,
		{Display: "Interface watcher", Heading: true, Section: true},
		{Display: "Interface watcher: " + watcherLabel(m.ui.WatcherMode), Value: "watcher_mode"},
		detect,
		notify,
		notifyGone,
		sticky,
		{Display: "Aggregate devices", Heading: true, Section: true},
		aggregateNative,
		{Display: "Back", Value: "back"},
	}...)
}

func settingsNotice(guard bool) []tuikit.PickerItem {
	if guard {
		return nil
	}
	return []tuikit.PickerItem{
		{Display: "Levels Guard is not installed", Disabled: true},
		{Display: "Some features cannot work without it — install it for clean Mixbay operation.", Disabled: true},
	}
}

func onOff(b bool) string {
	if b {
		return "on"
	}
	return "off"
}

func volumeControlLabel(free bool) string {
	if free {
		return "free"
	}
	return "hardware & UI exclusive"
}

func dbFmt(v float64) string {
	if v <= -127.5 {
		return "-inf"
	}
	return fmt.Sprintf("%+.1fdB", v)
}

func hasControls(st drivers.Status) bool {
	c := st.Spec.Caps
	return c.Gain || c.Phantom || c.Volume || c.Mute || st.Monitor != nil
}

func controlItems(st drivers.Status, uis []cardUI, chosen string) []tuikit.PickerItem {
	caps := st.Spec.Caps
	var items []tuikit.PickerItem
	hasControls := hasControls(st)
	if len(st.Inputs) > 0 && (caps.Gain || caps.Phantom) {
		items = append(items, tuikit.PickerItem{Display: "Inputs", Heading: true, Section: true})
		for _, in := range st.Inputs {
			if caps.Gain {
				items = append(items, tuikit.PickerItem{
					Display: fmt.Sprintf("  %-8s gain %s", strings.ToUpper(in.Name), dbFmt(in.GainDb)),
					Value:   fmt.Sprintf("gain:%s", in.Name),
				})
			}
			if caps.Mute {
				items = append(items, tuikit.PickerItem{
					Display: fmt.Sprintf("  %-8s mute %s", strings.ToUpper(in.Name), onOff(in.Muted)),
					Value:   fmt.Sprintf("mute:%s", in.Name),
				})
			}
			if caps.Phantom {
				items = append(items, tuikit.PickerItem{
					Display: fmt.Sprintf("  %-8s 48V %s", strings.ToUpper(in.Name), onOff(in.Phantom)),
					Value:   fmt.Sprintf("phantom:%s", in.Name),
				})
			}
		}
	}
	if len(st.Outputs) > 0 && (caps.Volume || caps.Mute) {
		items = append(items, tuikit.PickerItem{Display: "Outputs", Heading: true, Section: true})
		for i, o := range st.Outputs {
			if caps.Volume {
				items = append(items, tuikit.PickerItem{
					Display: fmt.Sprintf("  %-8s vol %s", strings.ToUpper(o.Name), dbFmt(o.VolumeDb)),
					Value:   fmt.Sprintf("vol:%d", i),
				})
			}
			if caps.Mute {
				items = append(items, tuikit.PickerItem{
					Display: fmt.Sprintf("  %-8s mute %s", strings.ToUpper(o.Name), onOff(o.Muted)),
					Value:   fmt.Sprintf("mute:%s", o.Name),
				})
			}
		}
	}
	if st.Monitor != nil {
		items = append(items, tuikit.PickerItem{
			Display: fmt.Sprintf("  %-8s %d%% (0=in · 100=playback)", "MONITOR", *st.Monitor),
			Value:   "monitor",
		})
	}
	indent := "  "
	if !hasControls {
		indent = ""
	} else {
		items = append(items, tuikit.PickerItem{Display: "Actions", Heading: true, Section: true})
	}
	add := func(label, value string) {
		items = append(items, tuikit.PickerItem{Display: indent + label, Value: value})
	}
	if caps.Mixer {
		add("Loopback mixer →", "goto:mixer")
	}
	for _, ui := range uis {
		add("Open "+ui.Label, "ui:"+ui.ID)
	}
	if st.Spec.Setup == "oscmix" {
		add("Set up / repair oscmix", "oscmix:setup")
	}
	if st.Spec.Beta {
		items = append(items,
			tuikit.PickerItem{Display: "Beta", Heading: true, Section: true},
			tuikit.PickerItem{Display: "  Restart reverse engineering", Value: "beta:reverse"},
		)
	}
	if st.Spec.ID == drivers.DevSSL12 {
		add("Open Omarchy360 mixer", "ssl12:omarchy360")
		add("Set up / repair SSL 12 (douze)", "ssl12:setup")
	}
	if hasControls {
		add("Save state", "save")
		add("Reload saved state", "load")
	}
	if len(uis) > 1 {
		add(fmt.Sprintf("Default UI: %s  (enter/l or ←/→)", uiLabel(uis, chosen)), uiRowValue)
	}
	add("Back", "back")
	return items
}

func mixerItems(st drivers.Status, bus int) []tuikit.PickerItem {
	items := []tuikit.PickerItem{
		{Display: fmt.Sprintf("MIX bus: %s  (←/→ switch bus)", drivers.BusLabelFor(st.Spec, bus)), Value: "bus"},
		{Display: "Sources → " + drivers.BusLabelFor(st.Spec, bus), Heading: true},
	}
	for _, k := range drivers.MixerSources(st.Spec, bus) {
		c := st.Mixer[k]
		items = append(items, tuikit.PickerItem{
			Display: fmt.Sprintf("  %-12s vol %s  pan %+.0f", k, dbFmt(c.VolumeDb), c.Pan),
			Value:   "mix:" + k,
		})
	}
	items = append(items, tuikit.PickerItem{Display: "  ← Back to controls", Value: "back"})
	return items
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if em, ok := msg.(tuikit.ToastExpireMsg); ok {
		m.toast = m.toast.Expire(em.Gen)
		return m, nil
	}
	before := m.toast.Gen()
	next, cmd := m.update(msg)
	m = next.(model)
	if !m.modalOpen() {
		if id := m.pendingInstallID; id != "" {
			m.pendingInstallID = ""
			next, c := m.startInstall([]string{id}, id)
			m = next.(model)
			cmd = tea.Batch(cmd, c)
		} else if id := m.pendingCardID; id != "" {
			m.pendingCardID = ""
			next, c := m.openCard(id)
			m = next.(model)
			cmd = tea.Batch(cmd, c)
		} else if m.hotplugPending {
			m.hotplugPending = false
			if m.ui.detects() {
				cmd = tea.Batch(cmd, hotplugCheckCmd())
			}
		}
	}
	if m.toast.Gen() != before {
		cmd = tea.Batch(cmd, m.toast.ExpireCmd())
	}
	if meterCmd := m.syncMeters(); meterCmd != nil {
		cmd = tea.Batch(cmd, meterCmd)
	}
	return m, cmd
}

func (m model) update(msg tea.Msg) (tea.Model, tea.Cmd) {
	m.confirm = m.confirm.SetSize(m.contentSize())
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.w, m.h = msg.Width, msg.Height
		cw, ch := m.contentSize()
		m.picker = m.picker.SetSize(cw, ch)
		m.info = m.info.SetSize(cw, ch)
		return m, nil

	case tuikit.ThemeTickMsg:
		tuikit.ApplyTheme()
		return m, tuikit.ThemeWatchCmd()

	case evoStatusExpireMsg:
		if msg.gen == m.evo.statusGen {
			m.evo.statusMsg = ""
		}
		return m, nil

	case evoDotBlinkMsg:
		m.evo.dotLit = !m.evo.dotLit
		m.evo.caretOn = !m.evo.caretOn
		if m.profileChecking {
			m.profileBlink++
			m.syncPicker()
		}
		return m, evoDotBlinkTick()

	case connectionsTrackedMsg:
		m.syncPicker()
		return m, nil

	case libraryBusyMsg:
		m.libraryLoading = true
		m.toast, _ = m.toast.SetOK(msg.what)
		return m, nil

	case libraryIndexMsg:
		m.libraryLoading = false
		m.profileChecking = false
		manual := m.libraryManual
		m.libraryManual = false
		if msg.err != nil {
			m.libraryErr = msg.err.Error()
			if manual {
				m.toast, _ = m.toast.SetErr("Repo check failed: " + msg.err.Error())
			}
			m.syncPicker()
			return m, nil
		}
		m.libraryErr = ""
		m.libraryIndex = msg.ix
		m.libraryUpstream = msg.upstream
		if manual {
			updates, installs := m.repoNews()
			m.toast, _ = m.toast.SetOK("Repo checked · " + repoNewsLabel(updates, installs))
		}
		m.syncPicker()
		return m, nil

	case libraryApplyMsg:
		m.libraryLoading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.what + ": " + msg.err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(msg.what)
		m.syncPicker()
		var focus tea.Cmd
		if msg.focusID != "" {
			focus = cardOpenCmd(msg.focusID)
		}
		if len(msg.setupIDs) > 0 {
			return m, setupChain(msg.setupIDs, focus)
		}
		if focus != nil {
			return m, focus
		}
		if msg.checkDups {
			if dups := profiles.Duplicates(); len(dups) > 0 {
				return m, m.promptDuplicate(dups[0])
			}
		}
		return m, nil

	case tuikit.PickerToggleMsg:
		if id, ok := libraryValueID(msg.Value); ok && m.top() == scrLibrary {
			m.libraryChecked[id] = !m.libraryChecked[id]
			m.syncPicker()
		}
		return m, nil

	case libraryUninstallMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Uninstall: " + msg.err.Error())
		} else {
			m.toast, _ = m.toast.SetOK("Uninstalled " + strings.Join(msg.ids, ", "))
		}
		for _, id := range msg.ids {
			if id != m.deviceID {
				continue
			}
			m.deviceID = ""
			if inst := profiles.Installed(); len(inst) > 0 {
				m.deviceID = inst[0].ID
			}
			m.bindPreset()
			break
		}
		m.libraryChecked = map[string]bool{}
		m.syncPicker()
		return m, nil

	case evoAnimTickMsg:
		if msg.gen != m.evo.animGen {
			return m, nil
		}
		if m.evo.tickAnims(time.Now()) {
			return m, evoAnimTick(msg.gen)
		}
		return m, nil

	case tea.FocusMsg:
		m.focused = true
		m.pollGen++
		cmds := []tea.Cmd{evoPollTick(m.pollGen)}
		if m.shouldPoll() {
			cmds = append(cmds, pollStatus(m.deviceID, m.session.beginRead()))
		}
		return m, tea.Batch(cmds...)

	case tea.BlurMsg:
		m.focused = false
		m.pollGen++
		return m, nil

	case evoPollMsg:
		if msg.gen != m.pollGen {
			return m, nil
		}
		cmds := []tea.Cmd{evoPollTick(m.pollGen)}
		if m.shouldPoll() {
			cmds = append(cmds, pollStatus(m.deviceID, m.session.beginRead()))
		}
		return m, tea.Batch(cmds...)

	case cardsChangedMsg:
		if msg.retry {
			return m, tea.Tick(3*time.Second, func(time.Time) tea.Msg { return cardsChangedMsg{} })
		}
		cmds := []tea.Cmd{cardEventCmd()}
		if m.top() == scrDevices {
			m.syncPicker()
		}
		if m.ui.detects() {
			if m.modalOpen() {
				m.hotplugPending = true
			} else {
				cmds = append(cmds, hotplugCheckCmd())
			}
		}
		return m, tea.Batch(cmds...)

	case cardRequestedMsg:
		cmds := []tea.Cmd{cardSignalCmd()}
		if m.top() == scrDevices {
			m.syncPicker()
		}
		if id := takePendingInstall(); id != "" {
			cmds = append(cmds, func() tea.Msg { return installRequestMsg{id: id} })
		}
		if id := takePendingOpen(); id != "" {
			cmds = append(cmds, func() tea.Msg { return cardOpenMsg{id: id} })
		}
		return m, tea.Batch(cmds...)

	case installRequestMsg:
		if msg.id == "" {
			return m, nil
		}
		if m.modalOpen() {
			m.pendingInstallID = msg.id
			return m, nil
		}
		return m.startInstall([]string{msg.id}, msg.id)

	case cardOpenMsg:
		if msg.id == "" {
			return m, nil
		}
		if m.modalOpen() {
			m.pendingCardID = msg.id
			return m, nil
		}
		return m.openCard(msg.id)

	case hotplugMsg:
		if !msg.ok || msg.key == m.hotplugKey {
			return m, nil
		}
		if m.modalOpen() {
			m.hotplugPending = true
			return m, nil
		}
		m.hotplugKey = msg.key
		for _, o := range profiles.SortedOffers(msg.offers) {
			if o.Kind != "install" || m.offeredProfiles[o.ID] {
				continue
			}
			m.offeredProfiles[o.ID] = true
			id := o.ID
			m.confirm = tuikit.NewConfirm(fmt.Sprintf("%s is connected.\n\nMixbay supports it, but its profile (%s) is not installed. Install it now?", o.Display, o.Version), "Cancel", "Install")
			m.confirmAct = func() tea.Cmd {
				return tea.Sequence(
					func() tea.Msg { return libraryBusyMsg{what: "Installing " + id + "…"} },
					libraryImportCmd([]string{id}, false, ""),
				)
			}
			m.push(scrConfirm)
			break
		}
		return m, nil

	case statusMsg:
		if msg.dev != "" && msg.dev != m.deviceID {
			return m, nil
		}
		if !msg.quiet {
			m.loading = false
		}
		if msg.err != nil && !msg.quiet {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		st, ok := m.session.apply(msg)
		if !ok {
			return m, nil
		}
		oldStatus := m.status
		m.status = st
		if !msg.quiet || oldStatus.Spec.ID != st.Spec.ID {
			m.bindPreset()
		}
		if m.controlModel() == modelGrid {
			switch {
			case m.evo.spec.ID == "":
				m.evoEnter()
				if m.top() == scrMixer {
					m.evo.setWindow(evoWinMixer)
				}
			case m.evo.spec.ID != msg.status.Spec.ID:
				m.evoRebindSpec()
			}
		}
		if msg.quiet {
			if m.startEvoRamps(oldStatus, st) {
				return m, evoAnimTick(m.evo.animGen)
			}
			return m, nil
		}
		m.evo.clearAnims()
		idx := m.picker.Index()
		m.syncPicker()
		if idx < 0 {
			idx = 0
		}
		m.picker = m.picker.SelectIndex(idx)
		return m, nil

	case meterStartedMsg:
		if msg.engine == nil {
			m.meterStarting = false
			m.toast, _ = m.toast.SetWarn("Meters: USB node not found")
			return m, nil
		}
		if !m.wantsMeters() {
			msg.engine.Stop()
			m.meterStarting = false
			return m, nil
		}
		m.meter = msg.engine
		m.meterStarting = false
		m.meterPeakIn, m.meterPeakOut = [evoMaxMeterChannels]float64{}, [evoMaxMeterChannels]float64{}
		m.resetClip()
		return m, waitMetersCmd(msg.engine)

	case meterSnapshotMsg:
		if m.meter == nil || m.meter != msg.engine {
			return m, nil
		}
		if m.meterFrozen {
			return m, waitMetersCmd(m.meter)
		}
		m.meterSnap = msg.snap
		copy(m.meterPeakIn[:], msg.snap.Peaks[meters.KeyInput])
		copy(m.meterPeakOut[:], msg.snap.Peaks[meters.KeyPlayback])
		if m.clip != nil {
			m.clip.Update(msg.snap, time.Now())
		}
		return m, waitMetersCmd(m.meter)

	case meterClosedMsg:
		if m.meter == msg.engine {
			m.meter = nil
		}
		return m, nil

	case applyMsg:
		m.session.wrote()
		if msg.err != nil {
			if m.controlModel() == modelGrid && (m.top() == scrControls || m.top() == scrMixer) {
				return m, m.evo.evoStatus(msg.err.Error(), true)
			}
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		if msg.what != "" {
			if m.controlModel() == modelGrid && (m.top() == scrControls || m.top() == scrMixer) {
				return m, tea.Batch(m.evo.evoStatus(msg.what, false), fetchStatus(m.deviceID))
			}
			m.toast, _ = m.toast.SetOK(msg.what)
		}
		return m, fetchStatus(m.deviceID)

	case foundationMsg:
		m.foundationLoading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Foundation: " + msg.err.Error())
			return m, nil
		}
		m.foundation = msg.state
		if m.top() == scrFoundation || m.top() == scrFoundationDefault {
			m.syncPicker()
		}
		return m, nil

	case foundationActionMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Foundation " + msg.action + ": " + msg.err.Error())
		} else {
			switch msg.action {
			case "default":
				m.toast, _ = m.toast.SetOK("Default audio interface: " + msg.id)
			case "reset":
				m.toast, _ = m.toast.SetOK("Connection history cleared")
			case "split-on":
				m.toast, _ = m.toast.SetOK(msg.id + " split on")
				m.confirm = tuikit.NewConfirm("Restart the Omarchy shell now so the audio panel lists every stereo pair?", "Cancel", "Restart now")
				m.confirmAct = func() tea.Cmd { return shellRestartCmd() }
				m.push(scrConfirm)
			case "split-off":
				m.toast, _ = m.toast.SetOK(msg.id + " split off")
				m.confirm = tuikit.NewConfirm("Restart the Omarchy shell now so the audio panel shows one EVO entry?", "Cancel", "Restart now")
				m.confirmAct = func() tea.Cmd { return shellRestartCmd() }
				m.push(scrConfirm)
			}
		}
		return m, foundationStatusCmd()

	case shellRestartMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Shell restart: " + msg.err.Error())
		} else {
			m.toast, _ = m.toast.SetOK("Omarchy shell restarted")
		}
		return m, nil

	case scanMsg:
		m.scanLoading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Scan: " + msg.err.Error())
			return m, nil
		}
		m.scanCards = msg.cards
		if m.top() == scrAddInterface {
			m.syncPicker()
		}
		return m, nil

	case betaAddMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Add interface: " + msg.err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(msg.name + " added as beta — starting guided capture")
		if m.top() == scrAddInterface {
			m.pop()
		}
		m.syncPicker()
		return m, reverseHarnessCmd(harnessArgs{
			Name: msg.name, Match: msg.match, USB: msg.usb,
			VID: msg.vid, PID: msg.pid, Caps: "volume,mute",
			Inputs: msg.inputs, Outputs: msg.outputs, Guided: true,
		})

	case reverseHarnessMsg:
		m.picker = m.picker.WithSearchState(false, "")
		m.nav = []screen{scrDevices}
		m.deviceID = defaultDevice()
		m.syncPicker()
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Reverse harness: " + msg.err.Error())
		} else {
			m.toast, _ = m.toast.SetOK("Capture saved — review with mixbay-reverse sessions")
		}
		return m, fetchStatus(m.deviceID)

	case startupMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("Startup: " + msg.err.Error())
		}
		return m, nil

	case compatNeedsMsg:
		return m.compatNeeds(msg)

	case setupDoneMsg:
		return m.setupResult(msg)

	case tuikit.InfoCopiedMsg:
		if msg.Err != nil {
			m.toast, _ = m.toast.SetErr("copy failed: " + msg.Err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(fmt.Sprintf("log copied to the clipboard (%d bytes)", msg.Bytes))
		return m, nil

	case aggregateLoadedMsg:
		m.aggregate.loading = false
		m.aggregate.err = ""
		m.aggregate.info, m.aggregate.presets = msg.info, msg.presets
		if m.aggregate.detail == nil {
			m.aggregate.graph = msg.graph
		}
		if msg.err != nil {
			m.aggregate.err = msg.err.Error()
		}
		if m.top() == scrAggregatePick {
			m.syncAggregatePick()
		} else if m.top() == scrAggregate {
			m.syncPicker()
		}
		return m, nil

	case aggregateActionMsg:
		if msg.err == nil && m.top() == scrAggregateDetail {
			m.closeAggregateDetail()
			m.pop()
		}
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
		} else {
			switch msg.what {
			case "save":
				m.resetAggregateDraft()
				if m.top() == scrAggregatePick {
					m.pop()
				}
				m.toast, _ = m.toast.SetOK("aggregate saved")
			case "activate":
				m.toast, _ = m.toast.SetOK("aggregate activated — choose the new output in the audio panel")
			case "deactivate":
				m.toast, _ = m.toast.SetOK("aggregate deactivated")
			case "delete":
				m.toast, _ = m.toast.SetOK("aggregate deleted")
			case "repair":
				m.toast, _ = m.toast.SetOK(fmt.Sprintf("aggregate links restored (%d)", msg.added))
			case "unlock":
				m.toast, _ = m.toast.SetOK("aggregate lock changed for this session")
			}
		}
		m.aggregate.loading = true
		return m, loadAggregateCmd()

	case patchbayLoadedMsg:
		m.patchbay.loading = false
		m.patchbay.err, m.patchbay.states = "", msg.states
		if msg.err != nil {
			m.patchbay.err = msg.err.Error()
		}
		if m.top() == scrAggregate {
			m.syncPicker()
		}
		return m, nil

	case patchbaySavedMsg:
		m.patchbay.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK("saved patchbay preset " + msg.name)
		m.patchbay.loading = true
		return m, loadPatchbayCmd()

	case patchbayAppliedMsg:
		m.patchbay.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
		} else if len(msg.res.Missing) > 0 {
			m.toast, _ = m.toast.SetWarn(fmt.Sprintf("%s: %d added, %d skipped", msg.name, msg.res.Added, len(msg.res.Missing)))
		} else {
			m.toast, _ = m.toast.SetOK(fmt.Sprintf("%s: %d added, %d already present", msg.name, msg.res.Added, msg.res.Present))
		}
		m.patchbay.loading = true
		return m, loadPatchbayCmd()

	case evoPresetDeletedMsg:
		u := &m.evo
		if msg.err != nil {
			return m, u.evoStatus("delete failed: "+msg.err.Error(), true)
		}
		u.fileList = m.evoScanFiles()
		if u.fileCursor >= len(u.fileList) {
			u.fileCursor = len(u.fileList) - 1
		}
		if u.fileCursor < 0 {
			u.fileCursor = 0
		}
		maxScroll := len(u.fileList) - evoPickerListH
		if maxScroll < 0 {
			maxScroll = 0
		}
		if u.fileScroll > maxScroll {
			u.fileScroll = maxScroll
		}
		if u.fileCursor < len(u.fileList) {
			u.fileInput = strings.TrimSuffix(u.fileList[u.fileCursor], ".json")
		} else {
			u.fileInput = ""
		}
		return m, u.evoStatus("deleted "+msg.name, false)

	case tuikit.PickerResultMsg:
		if msg.Canceled {
			if m.top() == scrDevices {
				m.evoQuitConfirm()
				return m, nil
			}
			m.pop()
			return m, nil
		}

	case tea.KeyMsg:
		return m.updateKey(msg)
	}

	if m.top() == scrInput {
		if res, ok := msg.(tuikit.InputResultMsg); ok {
			act := m.textAct
			m.textAct = nil
			m.pop()
			if res.Canceled || act == nil {
				return m, nil
			}
			return m, act(res.Value)
		}
		var cmd tea.Cmd
		m.text, cmd = m.text.Update(msg)
		return m, cmd
	}

	if m.top() == scrDevices || m.top() == scrControls || m.top() == scrMixer || m.top() == scrSettings || m.top() == scrAggregate || m.top() == scrFoundation || m.top() == scrFoundationDefault || m.top() == scrAddInterface || m.top() == scrLibrary {
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd
	}
	if m.top() == scrConfirm {
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			act := m.confirmAct
			m.confirmAct = nil
			log := m.confirmLog
			m.confirmLog = ""
			m.pop()
			if !res.Canceled && res.Yes {
				if log != "" {
					m.info = tuikit.NewLogInfo(readSetupLog(log)).SetSize(m.contentSize()).ScrollToRecap()
					m.push(scrInfo)
					return m, nil
				}
				if act != nil {
					return m, act()
				}
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd
	}
	if m.top() == scrInfo {
		if k, ok := msg.(tea.KeyMsg); ok && (k.String() == "esc" || k.String() == "h" || k.String() == "backspace" || k.String() == "enter" || k.String() == "l" || k.String() == "q") {
			m.pop()
			return m, nil
		}
		var cmd tea.Cmd
		m.info, cmd = m.info.Update(msg)
		return m, cmd
	}
	return m, nil
}

func (m model) updateKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	k := msg.String()
	if m.top() == scrInput {
		var cmd tea.Cmd
		m.text, cmd = m.text.Update(msg)
		return m, cmd
	}
	if k == "ctrl+c" {
		if len(m.nav) == 1 {
			m.quit = true
			return m, tea.Quit
		}
		m.pop()
		return m, nil
	}
	if m.searchablePage() && (m.picker.Searching() || k == "ctrl+k" || k == "/") {
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd
	}
	if m.top() == scrConfirm {
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd
	}
	if m.top() == scrInfo {
		if k == "esc" || k == "h" || k == "backspace" || k == "enter" || k == "l" || k == "q" {
			m.pop()
			return m, nil
		}
		var cmd tea.Cmd
		m.info, cmd = m.info.Update(msg)
		return m, cmd
	}
	if m.top() == scrLibrary {
		return m.libraryKey(msg)
	}
	switch m.controlModel() {
	case modelGrid:
		if m.top() == scrControls || m.top() == scrMixer {
			return m, m.evoKey(k)
		}
	case modelSingle:
		if m.top() == scrControls {
			return m, m.ugmKey(k)
		}
	case modelLevels:
		if m.top() == scrControls {
			return m, m.moveKey(k)
		}
	}
	if m.top() == scrAggregate {
		return m.aggregateKey(msg)
	}
	if m.top() == scrAggregatePick {
		return m.aggregatePickKey(msg)
	}
	if m.top() == scrAggregateDetail {
		return m.aggregateDetailKey(msg)
	}
	switch m.top() {
	case scrDevices:
		switch k {
		case "r":
			m.syncPicker()
			m.toast, _ = m.toast.SetOK("Connection status refreshed")
			return m, trackConnectionsCmd()
		case "enter", "l":
			if m.picker.SelectedValue() == "quit" {
				m.confirm = tuikit.NewConfirm("Quit mosquito-mixbay?", "No", "Yes")
				m.confirmAct = func() tea.Cmd {
					m.quit = true
					return tea.Quit
				}
				m.push(scrConfirm)
				return m, nil
			}
			if m.picker.SelectedValue() == "settings" {
				m.ui = loadUIPrefs()
				m.push(scrSettings)
				m.syncPicker()
				if !m.profileChecked {
					m.profileChecked = true
					m.profileChecking = true
					m.libraryLoading = m.libraryIndex.SchemaVersion == 0
					return m, libraryIndexCmd()
				}
				return m, nil
			}
			if m.picker.SelectedValue() == "aggregate" {
				if !aggregate.Available() {
					m.toast, _ = m.toast.SetWarn("Aggregate devices need pw-cli and pw-dump")
					return m, nil
				}
				m.aggregate.loading, m.aggregate.err = true, ""
				m.patchbay.loading, m.patchbay.err = true, ""
				m.push(scrAggregate)
				m.syncPicker()
				return m, tea.Batch(loadAggregateCmd(), loadPatchbayCmd())
			}
			m.deviceID = m.picker.SelectedValue()
			m.loading = true
			m.bindPreset()
			m.session.selectDevice()
			m.status = drivers.Status{}
			if m.meter != nil {
				m.meter.Stop()
				m.meter = nil
			}
			m.meterStarting = false
			m.meterSnap = meters.Snapshot{}
			m.meterPeakIn, m.meterPeakOut = [evoMaxMeterChannels]float64{}, [evoMaxMeterChannels]float64{}
			m.resetClip()
			m.meterFrozen = false
			m.evo.spec = drivers.Spec{}
			m.evo.setWindow(evoWinControls)
			m.push(scrControls)
			m.syncPicker()
			return m, tea.Batch(fetchStatus(m.deviceID), m.compatPrompt(m.deviceID))
		case "q", "esc", "backspace", "h":
			m.confirm = tuikit.NewConfirm("Quit mosquito-mixbay?", "No", "Yes")
			m.confirmAct = func() tea.Cmd {
				m.quit = true
				return tea.Quit
			}
			m.push(scrConfirm)
			return m, nil
		}
	case scrControls:
		switch k {
		case "esc", "backspace", "h":
			if m.numBuf != "" {
				if k == "backspace" {
					m.numBuf = m.numBuf[:len(m.numBuf)-1]
				} else {
					m.cancelNumeric()
				}
				return m, nil
			}
			m.pop()
			return m, fetchStatus(m.deviceID)
		case "tab":
			if !m.status.Spec.Caps.Mixer {
				m.toast, _ = m.toast.SetWarn("No loopback mixer on this interface")
				return m, nil
			}
			m.push(scrMixer)
			m.syncPicker()
			return m, nil
		case "?":
			m.info = tuikit.NewInfo(helpText()).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		case "m":
			if !m.status.Spec.Caps.Mixer {
				m.toast, _ = m.toast.SetWarn("No loopback mixer on this interface")
				return m, nil
			}
			m.push(scrMixer)
			m.syncPicker()
			return m, nil
		case "s":
			if !hasControls(m.status) {
				m.toast, _ = m.toast.SetWarn("No TUI controls on this interface — the mixer owns them")
				return m, nil
			}
			return m, m.applyCmd(m.deviceID, func(d drivers.Driver) error { return d.Save() }, "state saved")
		case "o":
			if !hasControls(m.status) {
				m.toast, _ = m.toast.SetWarn("No TUI controls on this interface — the mixer owns them")
				return m, nil
			}
			m.confirmTitle = "Reload the saved state onto the hardware?"
			m.confirm = tuikit.NewConfirm(m.confirmTitle, "Cancel", "Reload")
			m.confirmAct = func() tea.Cmd {
				return m.applyCmd(m.deviceID, func(d drivers.Driver) error { return d.Load() }, "saved state re-applied")
			}
			m.push(scrConfirm)
			return m, nil
		case "p":
			v := m.picker.SelectedValue()
			if strings.HasPrefix(v, "phantom:") {
				return m, m.activateControl(v)
			}
			m.toast, _ = m.toast.SetWarn("phantom only on an input row")
			return m, nil
		case "r":
			return m, fetchStatus(m.deviceID)
		case "enter", "l":
			return m, m.activateControl(m.picker.SelectedValue())
		case "left", "right", "[", "]":
			if m.numBuf != "" {
				m.cancelNumeric()
				return m, nil
			}
			up := k == "right" || k == "]"
			return m, m.nudgeControl(m.picker.SelectedValue(), up)
		case "shift+left", "shift+right", "{", "}":
			up := k == "shift+right" || k == "}"
			return m, m.nudgeControlBig(m.picker.SelectedValue(), up)
		default:
			if m.startNumeric(k, m.picker.SelectedValue()) {
				return m, nil
			}
		}
	case scrMixer:
		switch k {
		case "esc", "backspace", "h":
			if m.numBuf != "" {
				if k == "backspace" {
					m.numBuf = m.numBuf[:len(m.numBuf)-1]
				} else {
					m.cancelNumeric()
				}
				return m, nil
			}
			m.pop()
			return m, nil
		case "tab":
			m.pop()
			return m, nil
		case "?":
			m.info = tuikit.NewInfo(helpText()).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		case "s":
			return m, m.applyCmd(m.deviceID, func(d drivers.Driver) error { return d.Save() }, "state saved")
		case "r":
			return m, fetchStatus(m.deviceID)
		case "enter", "l":
			return m, m.activateMixer(m.picker.SelectedValue())
		case "[", "]":
			return m, m.nudgeMixer(m.picker.SelectedValue(), map[string]string{"[": "left", "]": "right"}[k])
		case "{", "}":
			return m, m.nudgeMixer(m.picker.SelectedValue(), map[string]string{"{": ",", "}": "."}[k])
		case "left", "right", ",", ".":
			if m.numBuf != "" {
				m.cancelNumeric()
				return m, nil
			}
			return m, m.nudgeMixer(m.picker.SelectedValue(), k)
		default:
			if m.startNumeric(k, m.picker.SelectedValue()) {
				return m, nil
			}
		}
	case scrInfo:
		if k == "esc" || k == "h" || k == "enter" || k == "l" || k == "backspace" || k == "q" {
			m.pop()
			return m, nil
		}
		var cmd tea.Cmd
		m.info, cmd = m.info.Update(msg)
		return m, cmd
	case scrSettings:
		switch k {
		case "esc", "backspace", "h":
			m.pop()
			return m, nil
		case "enter", "l", "left", "right":
			var post tea.Cmd
			switch m.picker.SelectedValue() {
			case "back":
				m.pop()
				return m, nil
			case "allow_native":
				if liveVolumeLock() {
					m.toast, _ = m.toast.SetWarn("Output volume is locked by Live Mode")
					return m, nil
				}
				if !levelsGuardEnabled() {
					m.toast, _ = m.toast.SetWarn("Volume controls are always free without Levels Guard")
					return m, nil
				}
				m.ui.AllowNativeVolume = !m.ui.AllowNativeVolume
			case "listed":
				m.ui.Listed = nextListed(m.ui.Listed)
			case "launch_startup":
				m.ui.LaunchAtStartup = !m.ui.LaunchAtStartup
				post = startupApplyCmd()
			case "launch_scratchpad":
				m.ui.LaunchInScratchpad = !m.ui.LaunchInScratchpad
				post = tea.Batch(startupApplyCmd(), startupPlaceCmd())
			case "external_windows":
				m.ui.HandleExternalWindows = !m.ui.HandleExternalWindows
			case "detect_cards":
				if !m.ui.watcherOff() {
					m.ui.DetectCards = !m.ui.DetectCards
					if m.ui.DetectCards {
						post = hotplugCheckCmd()
					}
				}
			case "notify_cards":
				if !m.ui.watcherOff() && m.ui.DetectCards {
					m.ui.NotifyCards = !m.ui.NotifyCards
				}
			case "notify_disconnected":
				if !m.ui.watcherOff() && m.ui.DetectCards {
					m.ui.NotifyDisconnected = !m.ui.NotifyDisconnected
				}
			case "notify_sticky":
				if !m.ui.watcherOff() && m.ui.DetectCards {
					m.ui.NotifySticky = !m.ui.NotifySticky
				}
			case "watcher_mode":
				m.ui.WatcherMode = nextWatcher(m.ui.WatcherMode)
				if !m.ui.watcherOff() && m.ui.DetectCards {
					post = hotplugCheckCmd()
				}
			case "allow_aggregate_volume":
				if liveVolumeLock() {
					m.toast, _ = m.toast.SetWarn("Output volume is locked by Live Mode")
					return m, nil
				}
				if !levelsGuardEnabled() {
					m.toast, _ = m.toast.SetWarn("Volume controls are always free without Levels Guard")
					return m, nil
				}
				m.ui.AllowAggregateVolume = !m.ui.AllowAggregateVolume
			case "foundation":
				m.foundationLoading = true
				m.push(scrFoundation)
				m.syncPicker()
				return m, foundationStatusCmd()
			case "profiles":
				return m, m.openLibrary()
			case "add_interface":
				m.scanCards = nil
				m.scanLoading = true
				m.push(scrAddInterface)
				m.syncPicker()
				return m, scanCardsCmd()
			}
			if err := saveUIPrefs(m.ui); err != nil {
				m.toast, _ = m.toast.SetErr("Could not save settings: " + err.Error())
				return m, nil
			}
			m.syncPicker()
			m.toast, _ = m.toast.SetOK("Settings saved")
			return m, post
		}
	case scrFoundation:
		switch k {
		case "esc", "backspace", "h":
			m.pop()
			return m, nil
		case "r":
			m.foundationLoading = true
			return m, foundationStatusCmd()
		case "d":
			m.push(scrFoundationDefault)
			m.syncPicker()
			return m, nil
		case "s":
			c, ok := m.selectedSplitCard()
			if !ok {
				return m, nil
			}
			on := "on"
			if c.Split == "on" {
				on = "off"
			}
			m.confirm = tuikit.NewConfirm(
				fmt.Sprintf("Turn the %s split %s? This only changes the Omarchy audio panel: on lists every stereo pair, off leaves one EVO entry. Routing is unchanged.", c.Name, on),
				"Cancel", "Split "+on)
			id := c.ID
			m.confirmAct = func() tea.Cmd { return foundationSplitCmd(on, id) }
			m.push(scrConfirm)
			return m, nil
		case "enter", "l":
			val := m.picker.SelectedValue()
			switch {
			case val == "back":
				m.pop()
				return m, nil
			case val == "refresh":
				m.foundationLoading = true
				return m, foundationStatusCmd()
			case val == "reset-history":
				m.confirm = tuikit.NewConfirm("Forget every interface ever connected? Installed splits/udev rules and the default card are kept; the card/default lists repopulate when interfaces reconnect.", "Cancel", "Reset history")
				m.confirmAct = func() tea.Cmd { return foundationResetHistoryCmd() }
				m.push(scrConfirm)
				return m, nil
			case val == "default":
				m.push(scrFoundationDefault)
				m.syncPicker()
				return m, nil
			case strings.HasPrefix(val, "card:"):
				id := strings.TrimPrefix(val, "card:")
				c, ok := m.foundationCardByID(id)
				if !ok {
					return m, nil
				}
				action := "apply"
				label := "Install"
				if c.Installed {
					action, label = "remove", "Remove"
				}
				if action == "apply" && !m.foundationConnected(c.ID) {
					m.toast, _ = m.toast.SetWarn(c.Name + " has not been connected yet — plug it in once, then install its foundation.")
					return m, nil
				}
				var msg string
				if action == "apply" && c.ID == "fireface-ucx2" {
					msg = "Install the audio foundation for RME Fireface UCX II? oscmix (engine + GTK mixer) is installed first, then the shared system floor. Nothing is written to the interface."
				} else if action == "apply" {
					msg = fmt.Sprintf("Install the audio foundation for %s? This writes udev/WirePlumber/PipeWire config and restarts the audio graph briefly.", c.Name)
				} else if c.ID == "ssl12" {
					msg = "Remove SSL 12? This uninstalls douze (service, udev rule, PipeWire split and Omarchy360 plugin). Mixer state in ~/.config/sslctl is kept."
				} else if c.ID == "fireface-ucx2" {
					msg = "Remove the foundation for RME Fireface UCX II? oscmix is uninstalled with it and the shared floor stays if another card uses it. The interface is untouched."
				} else {
					msg = fmt.Sprintf("Remove the audio foundation for %s? Its split/udev/default mapping is removed; the shared WirePlumber floor stays if another card uses it. Audio restarts briefly.", c.Name)
				}
				m.confirm = tuikit.NewConfirm(msg, "Cancel", label)
				m.confirmAct = func() tea.Cmd { return foundationActionCmd(action, id) }
				m.push(scrConfirm)
				return m, nil
			}
		}
	case scrFoundationDefault:
		switch k {
		case "esc", "backspace", "h":
			m.pop()
			return m, nil
		case "enter", "l":
			val := m.picker.SelectedValue()
			if val == "back" {
				m.pop()
				return m, nil
			}
			if strings.HasPrefix(val, "card:") {
				id := strings.TrimPrefix(val, "card:")
				m.pop()
				return m, foundationSetDefaultCmd(id)
			}
		}
	case scrAddInterface:
		switch k {
		case "esc", "backspace", "h":
			m.pop()
			return m, nil
		case "r":
			m.scanLoading = true
			return m, scanCardsCmd()
		case "enter", "l":
			val := m.picker.SelectedValue()
			switch {
			case val == "back":
				m.pop()
				return m, nil
			case val == "refresh":
				m.scanLoading = true
				return m, scanCardsCmd()
			case strings.HasPrefix(val, "scan:"):
				var i int
				if _, err := fmt.Sscanf(strings.TrimPrefix(val, "scan:"), "%d", &i); err != nil || i < 0 || i >= len(m.scanCards) {
					return m, nil
				}
				c := m.scanCards[i]
				m.confirm = tuikit.NewConfirm("Add "+c.Name+" as a beta interface and start the guided capture? Mixbay will discover its channels, walk each control, ask for a final confirmation, then return here. Capture needs sudo (usbmon); nothing is written to the card.", "Cancel", "Add + capture")
				m.confirmAct = func() tea.Cmd { return betaAddCmd(c.Name, c.Match, c.USB, c.VID, c.PID) }
				m.push(scrConfirm)
				return m, nil
			}
		}
	}
	var cmd tea.Cmd
	m.picker, cmd = m.picker.Update(msg)
	return m, cmd
}

func numericRowKind(val string) string {
	switch {
	case strings.HasPrefix(val, "vol:"),
		strings.HasPrefix(val, "gain:"),
		val == "monitor",
		strings.HasPrefix(val, "mix:"):
		return val
	}
	return ""
}

func (m *model) startNumeric(k, val string) bool {
	if len(k) != 1 {
		return false
	}
	c := k[0]
	if (c < '0' || c > '9') && c != '-' && c != '.' {
		return false
	}
	if numericRowKind(val) == "" {
		return false
	}
	if m.numRow != "" && m.numRow != val {
		m.cancelNumeric()
	}
	if m.numRow == "" {
		m.numBuf = k
		m.numRow = val
		m.numTitle = m.picker.SelectedValue()
	} else {
		m.numBuf += k
	}
	return true
}

func (m *model) cancelNumeric() {
	m.numBuf, m.numRow, m.numTitle = "", "", ""
}

func (m *model) finishNumeric() tea.Cmd {
	v, err := strconv.ParseFloat(m.numBuf, 64)
	row := m.numRow
	m.cancelNumeric()
	if err != nil {
		m.toast, _ = m.toast.SetWarn("Not a number: " + m.numBuf)
		return nil
	}
	dev := m.deviceID
	switch {
	case strings.HasPrefix(row, "vol:"):
		var pair int
		fmt.Sscanf(strings.TrimPrefix(row, "vol:"), "%d", &pair)
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetVolume(pair, v) }, "")
	case strings.HasPrefix(row, "gain:"):
		t := strings.TrimPrefix(row, "gain:")
		var n int
		fmt.Sscanf(t, "input%d", &n)
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetGain(n, v) }, "")
	case row == "monitor":
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetMonitor(int(v)) }, "")
	case strings.HasPrefix(row, "mix:"):
		src := strings.TrimPrefix(row, "mix:")
		cell, ok := m.status.Mixer[src]
		if !ok {
			m.toast, _ = m.toast.SetWarn("Unknown mixer route " + src)
			return nil
		}
		return m.applyCmd(dev, func(dd drivers.Driver) error { return setMixerSource(dd, src, v, cell.Pan, m.mixBus) }, "")
	}
	return nil
}

func (m *model) drv() (drivers.Driver, error) { return drivers.Open(m.deviceID) }

func (m *model) activateControl(val string) tea.Cmd {
	dev := m.deviceID
	if m.numBuf != "" && val == m.numTitle {
		return m.finishNumeric()
	}
	m.cancelNumeric()
	switch {
	case val == "back":
		m.pop()
		return fetchStatus(dev)
	case val == "goto:mixer":
		m.push(scrMixer)
		m.syncPicker()
		return nil
	case val == "save":
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.Save() }, "state saved")
	case val == "load":
		m.confirmTitle = "Reload the saved state onto the hardware?"
		m.confirm = tuikit.NewConfirm(m.confirmTitle, "Cancel", "Reload")
		m.confirmAct = func() tea.Cmd {
			return m.applyCmd(m.deviceID, func(d drivers.Driver) error { return d.Load() }, "saved state re-applied")
		}
		m.push(scrConfirm)
		return nil
	case val == "ssl12:omarchy360":
		if err := exec.Command("omarchy-shell", "shell", "toggle", "fenrirrhogar.omarchy360").Start(); err != nil {
			m.toast, _ = m.toast.SetWarn("Omarchy360 is not available — install it from Set up SSL 12")
		} else {
			m.toast, _ = m.toast.SetOK("Omarchy360 opened")
		}
		return nil
	case val == "ssl12:setup":
		m.confirm = tuikit.NewConfirm("Set up SSL 12 (douze): udev access, user service, PipeWire split and Omarchy360 plugin. Audio may restart for a second. Continue?", "Cancel", "Set up")
		m.confirmAct = func() tea.Cmd {
			return setupCmd("SSL 12 setup", fetchStatus(dev), "mixbay-setup-ssl12")
		}
		m.push(scrConfirm)
		return nil
	case strings.HasPrefix(val, "ui:"):
		id := strings.TrimPrefix(val, "ui:")
		bin, ok := uiLaunchers[id]
		if !ok {
			return nil
		}
		if err := openExternal(bin); err != nil {
			m.toast, _ = m.toast.SetWarn(uiLabel(m.cardUIs(), id) + ": run Set up / repair oscmix first (" + err.Error() + ")")
		}
		return nil
	case val == uiRowValue:
		return m.cycleDefaultUI(1)
	case val == "oscmix:setup":
		m.confirm = tuikit.NewConfirm("Set up oscmix (engine + GTK mixer) for "+m.status.Spec.Display+"? Build dependencies are installed with pacman. Nothing is written to the interface. Continue?", "Cancel", "Set up")
		m.confirmAct = func() tea.Cmd {
			return setupCmd("oscmix setup", fetchStatus(dev), "mixbay-audio-foundation", "--setup", "--device", dev)
		}
		m.push(scrConfirm)
		return nil
	case val == "beta:reverse":
		name := m.status.Spec.Display
		match := name
		if len(m.status.Spec.CardMatch) > 0 {
			match = m.status.Spec.CardMatch[0]
		}
		m.confirm = tuikit.NewConfirm("Start the guided USB reverse-engineering harness for "+name+"? It captures a quiet baseline, then one action you perform, and saves the observed transfers. Nothing on the card is written until you replay and confirm. Capture needs sudo (usbmon).", "Cancel", "Start capture")
		spec := m.status.Spec
		m.confirmAct = func() tea.Cmd {
			return reverseHarnessCmd(harnessArgs{
				Name: name, Match: match, VID: spec.USBVID, PID: spec.USBPID,
				Caps:   specCaps(spec.Caps),
				Inputs: spec.NumInputs, Outputs: spec.NumOutPairs * 2, Guided: true,
			})
		}
		m.push(scrConfirm)
		return nil
	case strings.HasPrefix(val, "mute:"):
		t := strings.TrimPrefix(val, "mute:")
		cur := findMute(m.status, t)
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetMute(t, !cur) }, muteToast(t, !cur))
	case strings.HasPrefix(val, "phantom:"):
		t := strings.TrimPrefix(val, "phantom:")
		var n int
		fmt.Sscanf(t, "input%d", &n)
		cur := findPhantom(m.status, t)
		if cur {
			return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetPhantom(n, false) }, t+" 48V off")
		}
		m.confirm = tuikit.NewConfirm(t+": enable 48V phantom power? (only with condenser mics, monitors muted)", "Cancel", "Enable 48V")
		m.confirmAct = func() tea.Cmd {
			return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetPhantom(n, true) }, t+" 48V on")
		}
		m.push(scrConfirm)
		return nil
	}
	return nil
}

func (m *model) nudgeControl(val string, up bool) tea.Cmd {
	return m.nudgeControlStep(val, up, 1)
}

func (m *model) nudgeControlBig(val string, up bool) tea.Cmd {
	return m.nudgeControlStep(val, up, 5)
}

func (m *model) nudgeControlStep(val string, up bool, step float64) tea.Cmd {
	dev := m.deviceID
	if !up {
		step = -step
	}
	switch {
	case strings.HasPrefix(val, "vol:"):
		var pair int
		fmt.Sscanf(strings.TrimPrefix(val, "vol:"), "%d", &pair)
		if pair < 0 || pair >= len(m.status.Outputs) {
			m.toast, _ = m.toast.SetWarn("No such output pair")
			return nil
		}
		cur := m.status.Outputs[pair].VolumeDb
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetVolume(pair, cur+step) }, "")
	case strings.HasPrefix(val, "gain:"):
		t := strings.TrimPrefix(val, "gain:")
		var n int
		fmt.Sscanf(t, "input%d", &n)
		cur := findGain(m.status, t)
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetGain(n, cur+step) }, "")
	case val == "monitor" && m.status.Monitor != nil:
		cur := *m.status.Monitor
		d := 1
		if !up {
			d = -1
		}
		return m.applyCmd(dev, func(dd drivers.Driver) error { return dd.SetMonitor(cur + d*5) }, "")
	case strings.HasPrefix(val, "mute:"):
		return m.activateControl(val)
	case strings.HasPrefix(val, "phantom:"):
		return m.activateControl(val)
	case val == uiRowValue:
		delta := -1
		if up {
			delta = 1
		}
		return m.cycleDefaultUI(delta)
	}
	return nil
}

func (m *model) nudgeMixer(val, key string) tea.Cmd {
	dev := m.deviceID
	if val == "bus" {
		n := drivers.MixBuses(m.status.Spec)
		if n < 1 {
			n = 1
		}
		if key == "left" || key == "," {
			m.mixBus = (m.mixBus - 1 + n) % n
		} else {
			m.mixBus = (m.mixBus + 1) % n
		}
		m.syncPicker()
		return nil
	}
	if !strings.HasPrefix(val, "mix:") {
		return nil
	}
	src := strings.TrimPrefix(val, "mix:")
	cell, ok := m.status.Mixer[src]
	if !ok {
		m.toast, _ = m.toast.SetWarn("Unknown mixer route " + src)
		return nil
	}
	switch key {
	case "left", "right":
		d := 1.0
		if key == "left" {
			d = -1
		}
		return m.applyCmd(dev, func(dd drivers.Driver) error { return setMixerSource(dd, src, cell.VolumeDb+d, cell.Pan, m.mixBus) }, "")
	case ",", ".":
		d := 5.0
		if key == "," {
			d = -5
		}
		return m.applyCmd(dev, func(dd drivers.Driver) error { return setMixerSource(dd, src, cell.VolumeDb, cell.Pan+d, m.mixBus) }, "")
	}
	return nil
}

func (m *model) activateMixer(val string) tea.Cmd {
	if m.numBuf != "" && val == m.numTitle {
		return m.finishNumeric()
	}
	m.cancelNumeric()
	switch val {
	case "bus":
		return m.nudgeMixer(val, "right")
	case "back":
		m.pop()
		return nil
	}
	return nil
}

func setMixerSource(d drivers.Driver, src string, vol, pan float64, bus int) error {
	var n int
	if _, err := fmt.Sscanf(src, "input%d", &n); err == nil {
		return d.SetMixerInput(n, vol, pan, bus)
	}
	var l, r int
	if _, err := fmt.Sscanf(src, "output%d_%d", &l, &r); err == nil && r == l+1 && l%2 == 1 {
		return d.SetMixerOutput((l-1)/2, vol, pan, pan, bus)
	}
	return fmt.Errorf("unknown mixer source %q", src)
}

func findMute(st drivers.Status, t string) bool {
	for _, o := range st.Outputs {
		if o.Name == t {
			return o.Muted
		}
	}
	for _, i := range st.Inputs {
		if i.Name == t {
			return i.Muted
		}
	}
	return false
}
func findPhantom(st drivers.Status, t string) bool {
	for _, i := range st.Inputs {
		if i.Name == t {
			return i.Phantom
		}
	}
	return false
}
func findGain(st drivers.Status, t string) float64 {
	for _, i := range st.Inputs {
		if i.Name == t {
			return i.GainDb
		}
	}
	return 0
}
func muteToast(t string, on bool) string {
	if on {
		return t + " muted"
	}
	return t + " unmuted"
}

func helpText() string {
	return "mosquitomixbay — EVO 8 first\n\n" +
		"Devices: pick your interface (EVO 8 first). [demo] = no hardware,\n" +
		"persistent simulated state for rehearsals and live-mode prep.\n\n" +
		"EVO movement vs adjustment (CONTROLS and MIXER):\n" +
		"  plain arrows or h/j/k/l move the cursor — h/l column/source, j/k row\n" +
		"  Ctrl+←/→ (or Ctrl+h/l): volume/gain/monitor ±5, pan ±25\n" +
		"  Ctrl+Shift+←/→: volume/gain/monitor ±1, pan ±5\n" +
		"  digits type a value, Enter applies · Space cycles pan/volume\n" +
		"  Tab switches CONTROLS/MIXER · m mute or mix · P 48V\n" +
		"  r reset · R reset all · s save · o load · q close\n\n" +
		"Mixer page (loopback bus, write-only on EVO — shadowed on disk):\n" +
		"  the same movement/adjustment rules apply; the first row switches the\n" +
		"MIX bus (MIX 1|2, MIX 3|4 on EVO 8). Values refresh from the hardware\n" +
		"every 0.5 s while the window is focused.\n\n" +
		"48V asks first (condenser mics only, monitors down).\n" +
		"Same commands exist non-interactively: mosquito-mixbay-actions --help"
}
