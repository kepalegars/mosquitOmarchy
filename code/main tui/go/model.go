package main

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/key"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

type screen int

const (
	scrMain screen = iota
	scrStatus
	scrSetup
	scrSetupCat
	scrUpdate
	scrHealth
	scrKB
	scrKBList
	scrKBCat
	scrKBItems
	scrKBKeys
	scrKBInput
	scrBackup
	scrBackupRestore
	scrMenuEntries
	scrSettings
	scrWebappBrowser
	scrCleanup
	scrAddons
	scrConfirm
	scrWorking
	scrPassphrase
	scrInfo
	scrBackupOptions
	scrBackupApps
	scrBackupAppSettings
	scrRestoreOptions
	scrRestoreApps
	scrPreinstalls
	scrQuickFixes
	scrBackupName
	scrThemeFolder
	scrThemeImage
	scrThemeInput
	scrThemeName
	scrThemeDone
	scrThemeUninstall
	scrThemeRestore
)

type BackupOpts struct {
	VST             string // "list" | "full" | "none"
	Keepass         bool
	KeepassSettings bool
	Zen             bool
	Mixbay          bool
	Reaper          string // "none" | "settings" | "full" (full = every dir REAPER created)
	Keybindings     string // "all" | "custom" | "no"
	Hyprland        bool
	Bar             bool
	Encrypt         bool
	Name            string // optional label for the archive, "" = the dated default
	HasKeep         bool
	HasZen          bool
	HasReaper       bool
}

type storedBackupOpts struct {
	Version         int    `json:"v,omitempty"`
	VST             string `json:"vst"`
	Keepass         bool   `json:"keepass"`
	KeepassSettings bool   `json:"keepassSettings"`
	Zen             bool   `json:"zen"`
	Mixbay          bool   `json:"mixbay"`
	Reaper          string `json:"reaper"`
	Keybindings     string `json:"keybindings"`
	Hyprland        bool   `json:"hyprland"`
	Bar             bool   `json:"bar"`
	Encrypt         bool   `json:"encrypt"`
	Name            string `json:"name"`
}

type RestoreOpts struct {
	Mode            string // "full" | "safe"
	Latest          bool
	VST             bool
	Mixbay          bool
	Reaper          bool
	Zen             bool
	Keepass         bool
	KeepassSettings bool
	Themes          bool
	OmarchyPlugins  bool
	Hyprland        bool
	Bar             bool
	Keybindings     string // "none" | "custom" | "all"
}

type BackupManifest struct {
	Config          bool                 `json:"config"`
	VST             bool                 `json:"vst"`
	VSTFiles        bool                 `json:"vst_files"`
	VSTList         bool                 `json:"vst_list"`
	Reaper          bool                 `json:"reaper"`
	Zen             bool                 `json:"zen"`
	Mixbay          bool                 `json:"mixbay"`
	Keepass         bool                 `json:"keepass"`
	KeepassSettings bool                 `json:"keepass_settings"`
	Themes          bool                 `json:"themes"`
	OmarchyPlugins  bool                 `json:"omarchy_plugins"`
	Hyprland        bool                 `json:"hyprland"`
	Bar             bool                 `json:"bar"`
	Keybindings     string               `json:"keybindings"` // "all" | "custom" | "none"
	InstallGroups   []BackupInstallGroup `json:"install_groups"`
	PkgList         bool                 `json:"pkglist"`
	AURList         bool                 `json:"aurlist"`
}

type BackupInstallGroup struct {
	Folder      string   `json:"folder"`
	FolderLabel string   `json:"folder_label,omitempty"`
	Items       []string `json:"items"`
	ItemLabels  []string `json:"item_labels,omitempty"`
}

func restoreOptsFor(mf BackupManifest) RestoreOpts {
	o := RestoreOpts{
		Mode:            "full",
		Latest:          true,
		VST:             mf.VST,
		Mixbay:          mf.Mixbay,
		Reaper:          mf.Reaper,
		Zen:             mf.Zen,
		Keepass:         mf.Keepass,
		KeepassSettings: mf.KeepassSettings,
		Themes:          mf.Themes,
		OmarchyPlugins:  mf.OmarchyPlugins,
		Hyprland:        mf.Hyprland,
		Bar:             mf.Bar,
	}
	switch mf.Keybindings {
	case "all":
		o.Keybindings = "all"
	case "custom":
		o.Keybindings = "custom"
	default:
		o.Keybindings = "none"
	}
	return o
}

func loadBackupOpts() BackupOpts {
	def := BackupOpts{VST: "list", Keepass: true, KeepassSettings: true, Zen: true, Mixbay: true, Reaper: "full", Keybindings: "no", Hyprland: false, Bar: true}
	out, err := runQuick("backup-opts", "get")
	if err != nil {
		return def
	}
	var st storedBackupOpts
	if err := json.Unmarshal(out, &st); err != nil {
		return def
	}
	switch st.VST {
	case "full", "none", "list":
		def.VST = st.VST
	}
	switch st.Reaper {
	case "none", "full", "settings":
		def.Reaper = st.Reaper
	}
	if st.VST == "" {
		return BackupOpts{VST: "list", Keepass: true, KeepassSettings: true, Zen: true, Mixbay: true, Reaper: "full", Keybindings: "no", Hyprland: false, Bar: true}
	}
	def.Keepass = st.Keepass
	def.Zen = st.Zen
	def.Encrypt = st.Encrypt
	def.Name = st.Name
	if st.Version >= 2 {
		def.Keybindings = st.Keybindings
		def.KeepassSettings = st.KeepassSettings
	}
	if st.Version >= 3 {
		def.Hyprland = st.Hyprland
	}
	if st.Version >= 4 {
		def.Bar = st.Bar
	}
	if st.Version >= 5 {
		def.Mixbay = st.Mixbay
	}
	return def
}

func saveBackupOpts(o BackupOpts) {
	payload, err := json.Marshal(storedBackupOpts{
		Version:         5,
		VST:             o.VST,
		Keepass:         o.Keepass,
		KeepassSettings: o.KeepassSettings,
		Zen:             o.Zen,
		Mixbay:          o.Mixbay,
		Reaper:          o.Reaper,
		Keybindings:     o.Keybindings,
		Hyprland:        o.Hyprland,
		Bar:             o.Bar,
		Encrypt:         o.Encrypt,
		Name:            o.Name,
	})
	if err != nil {
		return
	}
	_, _ = runQuick("backup-opts", "set", string(payload))
}

func saveBackupSelection(items []SetupItemRec, checked map[string]bool) {
	keys := make([]string, 0, len(checked))
	for _, it := range items {
		if checked[setupValue(it.Folder, it.Key)] {
			keys = append(keys, "@"+it.Folder+" "+it.Key)
		}
	}
	payload, err := json.Marshal(struct {
		Sel []string `json:"sel"`
	}{Sel: keys})
	if err != nil {
		return
	}
	_, _ = runQuick("backup-sel", "set", string(payload))
}

type model struct {
	w, h int

	nav []screen

	mainPicker           navPicker
	setupPicker          navPicker
	setupCatPicker       navPicker
	setupCat             string
	updatePicker         navPicker
	healthPicker         navPicker
	pickPicker           navPicker
	webappPicker         navPicker
	webappBrowsers       []WebappBrowserRec
	cleanupPicker        navPicker
	cleanupOpts          map[string]bool
	addonsPicker         navPicker
	addons               []addonRec
	addonsSel            map[string]bool
	addonsOpen           map[string]bool
	addonsLoaded         bool
	backupPicker         navPicker
	backupOptPicker      navPicker
	backupAppsPicker     navPicker
	backupAppPicker      navPicker
	restorePicker        navPicker
	restoreAppsPicker    navPicker
	restoreAppsChecked   map[string]bool
	restoreAppsOpen      map[string]bool
	restoreSelFile       string
	restoreOpts          RestoreOpts
	restoreManifest      BackupManifest
	restoreManifestReady bool
	restoreCheckPending  bool
	backupPath           string
	restoreNotice        string
	updateChecking       bool
	healthChecking       bool
	updateLoaded         bool
	healthLoaded         bool
	loadingFrame         int

	confirm         tuikit.Confirm
	runner          tuikit.Runner
	toast           tuikit.Toast
	info            tuikit.Info
	passInput       tuikit.TextInput
	backupNameInput tuikit.TextInput

	statusRecs    []StatusRec
	statusPicker  navPicker
	statusFolders []string
	statusOpen    map[string]bool
	backupRecs    []BackupRec
	updateRec     UpdateRec

	setupFolders     []FolderRec
	setupItems       []SetupItemRec
	setupByValue     map[string]SetupItemRec
	folderOpen       map[string]bool
	selected         map[string]bool
	updateSelected   map[string]bool
	reinstallMode    bool
	reinstallPending bool
	reinstallMods    []ItemRec
	healthChecked    map[string]bool
	healthItems      []HealthRec
	shortcutSkipped  bool
	blinkOn          bool
	assetBlink       bool
	assetDL          map[string]AssetDownloadRec
	asset            assetWatchState

	aiRemoved      bool
	aiRemovedKnown bool

	deferred *deferredCmd

	kbPicker           navPicker
	kbListPicker       navPicker // the "Managed keybindings" list (distinct picker: popping back to the menu must not keep showing the list)
	kbItems            []KbRec
	kbSel              map[string]bool
	uninstallWait      []string
	uninstallMsg       string
	pendingInstallPlan []string
	preinstallOp       string
	installStageQueue  []installStage
	abletonInstallWait []string
	abletonLogFile     string
	abletonLogSince    time.Time
	abletonLogReturn   string
	menuEntries        []MenuEntryRec
	menuEntriesLoaded  bool
	quickFixes         []ItemRec
	quickFixChecked    map[string]bool
	quickFixesOpen     map[string]bool
	quickFixPicker     navPicker
	quickFixLoaded     bool
	tweaks             []ItemRec
	pendingFixIDs      []string
	menuEntryChecked   map[string]bool
	menuEntryOrig      map[string]bool
	crashNotify        bool
	crashNotifyLoaded  bool
	menuEntriesPicker  navPicker

	filterText   string
	filterOpen   bool
	kbCatPicker  navPicker
	kbItemPicker navPicker
	kbCatItems   []KbCatItem
	kbKeyPicker  navPicker
	kbFree       []string
	kbPending    KbCatItem
	kbInput      tuikit.TextInput
	kbInputStep  int // 0 = label, 1 = command, 2 = manual key
	kbManual     bool

	themeDir             string
	themeImages          []ThemeImageRec
	themeImagesFetched   bool
	themeImage           string
	themeInput           tuikit.TextInput
	themeInputStep       int // 0 = folder path, 1 = theme name
	themeApplyName       string
	themeCreated         string
	themePendingName     string
	themeLog             string
	themeFolderPicker    navPicker
	themeImagePicker     navPicker
	themeDonePicker      navPicker
	themeList            []ThemeRec
	themeChecked         map[string]bool
	themeStock           map[string]bool
	themeUninstallPicker navPicker
	themeRestorePicker   navPicker
	themeRemoveCount     int
	themeApply           bool // apply immediately instead of building only
	kbCustomLabel        string

	backupFolders []FolderRec
	backupItems   []SetupItemRec
	backupChecked map[string]bool
	backupPresent map[string]bool
	backupOpen    map[string]bool
	backupOpts    BackupOpts
	backupSelFile string

	pendingAction       string // "apply" | "update" | "update-repo" | "backup" | "restore" | "menu-entries"
	pendingArgs         []string
	pendingFile         string
	pendingPass         string
	pendingMsg          string
	pendingNo           string
	pendingYes          string
	reaperAddonsMissing bool
	reaperRunning       bool
	reaperRetryAsked    bool
	cancelRunAsking     bool
	runCanceled         bool

	spaceSeq      int
	spaceOp       string
	spaceBase     string
	spaceArmed    bool
	spaceLineText string
	spaceShort    bool
	spaceBlinkOn  bool

	passphraseSet bool

	lastOutput string

	workingLabel   string
	workOp         string
	workStart      time.Time
	abletonElapsed time.Duration

	pendingPatchKeys []string

	treeMode    string
	treeLoading bool

	fatal   error
	quit    bool
	restart bool
}

func initialModel() model {
	m := model{
		nav:             []screen{scrMain},
		updateChecking:  true,
		healthChecking:  true,
		selected:        map[string]bool{},
		addonsSel:       map[string]bool{},
		addonsOpen:      map[string]bool{},
		updateSelected:  map[string]bool{},
		healthChecked:   map[string]bool{},
		kbSel:           map[string]bool{},
		folderOpen:      map[string]bool{},
		statusOpen:      map[string]bool{},
		setupByValue:    map[string]SetupItemRec{},
		backupChecked:   map[string]bool{},
		backupPresent:   map[string]bool{},
		backupOpen:      map[string]bool{},
		restoreAppsOpen: map[string]bool{},
		backupOpts:      loadBackupOpts(),
		cleanupOpts:     defaultCleanupOpts(),
		treeMode:        "install",
		asset:           newAssetWatch(),
	}
	m.mainPicker = newNavPicker("", m.mainMenuItems()).
		SetHelpKeys(key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")))
	m.setupPicker = newNavPicker("", nil)
	m.setupCatPicker = newNavPicker("", nil)
	m.updatePicker = newNavPicker("", nil)
	m.backupPicker = newNavPicker("", nil)
	m.backupOptPicker = newNavPicker("", nil)
	m.backupAppsPicker = newNavPicker("", nil)
	m.backupAppPicker = newNavPicker("", nil)
	m.restorePicker = newNavPicker("", nil)
	m.cleanupPicker = newNavPicker("", nil)
	m.addonsPicker = newNavPicker("", nil)
	m.runner = tuikit.NewRunner()
	return m
}

func (m model) Init() tea.Cmd {
	return tea.Batch(tuikit.ThemeWatchCmd(), firstRunCmd(), fetchUpdateCheckCmd(),
		fetchHealthCmd(), loadingTickCmd(), warmCacheCmd(), assetWatchTickCmd())
}

func (m *model) top() screen { return m.nav[len(m.nav)-1] }

func (m *model) push(s screen) {
	if s == scrConfirm {
		if !m.spaceArmed {
			m.spaceBase = ""
		}
		m.spaceArmed = false
		m.spaceShort = false
		m.spaceBlinkOn = false
		m.spaceLineText = ""
	}
	m.nav = append(m.nav, s)
}

func (m *model) pop() {
	if len(m.nav) > 1 {
		m.nav = m.nav[:len(m.nav)-1]
		m.toast = m.toast.ClearNonCritical()
	}
}

func (m *model) replace(s screen) { m.nav[len(m.nav)-1] = s }

func (m model) mainMenuItems() []tuikit.PickerItem {
	upd := tuikit.PickerItem{Display: "Update", Value: "update"}
	switch {
	case m.updateChecking:
		upd.TrailingBadge = m.loadingGlyph()
	case m.updatePending():
		upd.TrailingBadge = "■"
	}
	health := tuikit.PickerItem{Display: "Health check", Value: "health"}
	switch {
	case m.healthChecking:
		health.TrailingBadge = m.loadingGlyph()
	case m.healthPending():
		health.TrailingBadge = "■"
	}
	return []tuikit.PickerItem{
		{Display: "Status", Value: "status"},
		upd,
		{Display: "Setup", Value: "setup"},
		{Display: "Uninstall", Value: "uninstall"},
		{Display: "Keybindings", Value: "keybindings"},
		{Display: "Theming", Value: "theme"},
		health,
		{Display: "Backup / Restore", Value: "backup"},
		{Display: "Extras", Value: "settings"},
		{Display: "Close", Value: "close"},
	}
}

func (m model) loadingGlyph() string {
	return tuikit.LoadingGlyph(m.loadingFrame)
}

func (m model) rebuildMainMenu() navPicker {
	return newNavPicker("", m.mainMenuItems()).SetSize(m.contentSize()).
		KeepCursor(m.mainPicker.SelectedValue()).
		SetHelpKeys(key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")))
}

func (m *model) contentSize() (int, int) {
	return m.contentSizeFor(m.top() == scrMain)
}

func (m *model) contentSizeFor(isMain bool) (int, int) {
	if !isMain {
		w, h := contentPolicy.Size(m.w, m.h, subScreenTitleRows)
		if isSearchScreen(m.top()) {
			h -= filterZoneRows
			if h < 6 {
				h = 6
			}
		}
		return w, h
	}
	l := m.homeLayout()
	return contentPolicy.Size(m.w, m.h, l.TitleRows)
}

func (m *model) contentWidth() int {
	return contentPolicy.ContentWidth(m.w)
}

const subScreenTitleRows = 1

func (m *model) mainContentSize() (int, int) {
	return contentPolicy.Size(m.w, m.h, m.homeLayout().TitleRows)
}

func (m *model) homeLayout() tuikit.Layout {
	w := m.titleWidth()
	return tuikit.LayoutForLadder(w, m.h, titleLadder(w))
}

func (m *model) contentSizeW() int {
	return m.contentWidth()
}

func titleLadder(width int) tuikit.TitleLadder {
	return tuikit.MosquitOmarchyTitleLadder()
}

func (m *model) titleWidth() int {
	if m.w < 1 {
		return 1
	}
	return m.w
}

func setupValue(folder, key string) string { return tuikit.TreeItemPrefix + folder + ":" + key }

const menuEntriesFolder = "menu-entries"

func splitSetupValue(v string) (folder, key string) {
	rest := strings.TrimPrefix(v, tuikit.TreeItemPrefix)
	if i := strings.Index(rest, ":"); i >= 0 {
		return rest[:i], rest[i+1:]
	}
	return "", rest
}

func folderValue(folder string) string { return "cat:" + folder }

func (m model) setupItemsOf(folder string) []SetupItemRec {
	out := make([]SetupItemRec, 0, 8)
	for _, it := range m.setupItems {
		if it.Folder == folder {
			out = append(out, it)
		}
	}
	return out
}

func (m *model) toggle(value string) {
	if m.selected[value] {
		delete(m.selected, value)
	} else {
		m.selected[value] = true
	}
}

func (m *model) toggleFolder(folder string) {
	toggleTreeFolder(m.setupItems, m.selected, m.setupFolders, folder)
}

func treeFolderChecked(items []SetupItemRec, checked map[string]bool, folder string) bool {
	n := 0
	for _, it := range items {
		if it.Folder != folder || it.Disabled {
			continue
		}
		n++
		if !checked[setupValue(folder, it.Key)] {
			return false
		}
	}
	return n > 0
}

func toggleTreeFolder(items []SetupItemRec, checked map[string]bool, tree []FolderRec, folder string) {
	folders := []string{folder}
	seen := map[string]bool{folder: true}
	for i := 0; i < len(folders); i++ {
		for _, f := range tree {
			if f.Parent == folders[i] && !seen[f.Folder] {
				seen[f.Folder] = true
				folders = append(folders, f.Folder)
			}
		}
	}
	toggleTreeFolders(items, checked, folders)
}

func (m model) backupAppSelected(id string) bool {
	for _, it := range m.backupItems {
		if !m.backupChecked[setupValue(it.Folder, it.Key)] {
			continue
		}
		key := it.Key
		if strings.HasPrefix(key, "APP ") {
			key = strings.TrimPrefix(key, "APP ")
			if i := strings.LastIndex(key, "|"); i >= 0 {
				key = key[i+1:]
			}
		}
		if strings.EqualFold(key, id) {
			return true
		}
	}
	return false
}

func (m model) effectiveBackupOpts() BackupOpts {
	opts := m.backupOpts
	if !m.backupOpts.HasKeep || !m.backupAppSelected("keepassxc") {
		opts.Keepass, opts.KeepassSettings = false, false
	}
	if !m.backupOpts.HasZen || !m.backupAppSelected("zen") {
		opts.Zen = false
	}
	if !m.backupAppSelected("mixbay") {
		opts.Mixbay = false
	}
	if !m.backupOpts.HasReaper || !m.backupAppSelected("reaper") {
		opts.Reaper = "none"
	}
	if !m.backupAppSelected("audio-plugin-manager") {
		opts.VST = "none"
	}
	return opts
}

func (m model) hasBackupAppSettings() bool {
	if m.backupAppSelected("audio-plugin-manager") || m.backupAppSelected("mixbay") {
		return true
	}
	if m.backupOpts.HasKeep && m.backupAppSelected("keepassxc") {
		return true
	}
	if m.backupOpts.HasZen && m.backupAppSelected("zen") {
		return true
	}
	return m.backupOpts.HasReaper && m.backupAppSelected("reaper")
}

func toggleTreeFolders(items []SetupItemRec, checked map[string]bool, folders []string) {
	inFolders := func(folder string) bool {
		for _, f := range folders {
			if f == folder {
				return true
			}
		}
		return false
	}
	n := 0
	anyUnchecked := false
	for _, it := range items {
		if !inFolders(it.Folder) || it.Disabled {
			continue
		}
		n++
		if !checked[setupValue(it.Folder, it.Key)] {
			anyUnchecked = true
			break
		}
	}
	if n == 0 {
		return
	}
	for _, it := range items {
		if !inFolders(it.Folder) || it.Disabled {
			continue
		}
		if anyUnchecked {
			checked[setupValue(it.Folder, it.Key)] = true
		} else {
			delete(checked, setupValue(it.Folder, it.Key))
		}
	}
}

func (m model) updatePending() bool {
	return m.updateRec.RepoUpdate || len(m.updateRec.Modules) > 0
}

func conditionalBadge(show bool) string {
	if show {
		return "■"
	}
	return ""
}

func (m model) healthPending() bool {
	return len(m.healthItems) > 0
}

func (m model) selectedCount() int {
	n := 0
	for _, v := range m.selected {
		if v {
			n++
		}
	}
	return n
}

func (m *model) toggleUpdate(key string) {
	if m.updateSelected[key] {
		delete(m.updateSelected, key)
	} else {
		m.updateSelected[key] = true
	}
}

func (m *model) toggleHealth(key string) {
	for _, it := range m.healthItems {
		if it.ID == key && it.Manual {
			return
		}
	}
	if m.healthChecked[key] {
		delete(m.healthChecked, key)
	} else {
		m.healthChecked[key] = true
	}
}

func (m model) healthKeys() []string {
	out := make([]string, 0, len(m.healthChecked))
	for _, it := range m.healthItems {
		if !it.Manual && m.healthChecked[it.ID] {
			out = append(out, it.ID)
		}
	}
	return out
}

func (m model) updateSelectedCount() int { return len(m.updateSelected) }

func (m *model) preselectUpdate() {
	for _, it := range m.updateRec.Modules {
		m.updateSelected[it.Key] = true
	}
}

func (m model) updateKeys() []string {
	mods := m.updateRec.Modules
	if m.reinstallMode {
		mods = m.reinstallMods
	}
	out := make([]string, 0, len(m.updateSelected))
	for _, it := range mods {
		if m.updateSelected[it.Key] {
			out = append(out, it.Key)
		}
	}
	return out
}

var audioStackChildren = map[string]bool{
	"audio-plugin-manager": true,
	"mixbay":               true,
	"levels-guard":         true,
	"live-mode":            true,
	"pipewire-settings":    true,
}

const audioBundleInfo = `Installs the whole EVO recording chain in one pass: the Wine/yabridge foundation and Audio Plugin Manager, Mixbay (EVO control and USB audio bay), Levels Guard (Omarchy audio panel and media-key protection), live mode, and the PipeWire Settings panel.

Installing the bundle runs all five setup scripts back to back: packages, Wine prefixes, plugin-manager data, the EVO kernel module and audio bay, the guarded panel and media keys, live-session tooling, and the PipeWire Settings panel. It is idempotent — running it again only fills gaps — and every component can still be installed or removed on its own from the rows below.

Why one bundle: all five are built around the same EVO and the same low-latency session. Installing them together avoids five hand-run installers and the usual mismatch between native volume, Mixbay levels, the plugin manager and PipeWire.`

func dedupeAudioBundle(keys []string) []string {
	hasBundle := false
	for _, k := range keys {
		if k == "audio" {
			hasBundle = true
			break
		}
	}
	if !hasBundle {
		return keys
	}
	out := keys[:0]
	for _, k := range keys {
		if !audioStackChildren[k] {
			out = append(out, k)
		}
	}
	return out
}

func (m model) applyPlan() []string {
	var order []string
	byGroup := map[string][]string{}
	for _, f := range m.setupFolders {
		for _, it := range m.setupItemsOf(f.Folder) {
			if strings.HasPrefix(it.Key, "preinstall:") {
				continue
			}
			if !m.selected[setupValue(f.Folder, it.Key)] {
				continue
			}
			group := it.Group
			if group == "" {
				group = f.Folder
			}
			if _, ok := byGroup[group]; !ok {
				order = append(order, group)
			}
			byGroup[group] = append(byGroup[group], it.Key)
		}
	}
	groups := make([]string, 0, len(order))
	for _, g := range order {
		groups = append(groups, g+"\t"+strings.Join(dedupeAudioBundle(byGroup[g]), "\t"))
	}
	return groups
}

func (m model) selectedKeysOfCat(cat string) []string {
	var keys []string
	for _, it := range m.setupItemsOf(cat) {
		if m.selected[setupValue(cat, it.Key)] {
			keys = append(keys, it.Key)
		}
	}
	return keys
}

func (m model) allSelectedKeys() []string {
	var keys []string
	for _, it := range m.setupItems {
		if m.selected[setupValue(it.Folder, it.Key)] {
			keys = append(keys, it.Key)
		}
	}
	return keys
}

func (m model) highlightedKey() []string {
	return highlightedKeyOf(m.setupCatPicker.SelectedValue())
}

func highlightedKeyOf(v string) []string {
	if !strings.HasPrefix(v, "item:") {
		return nil
	}
	rest := strings.TrimPrefix(v, "item:")
	if i := strings.Index(rest, ":"); i >= 0 {
		return []string{rest[i+1:]}
	}
	return nil
}
