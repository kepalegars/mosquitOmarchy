package main

import (
	"fmt"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"

	"bytes"
	"encoding/json"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

var (
	ansiOSC     = regexp.MustCompile("\x1b\\][^\x07\x1b]*(?:\x07|\x1b\\\\)")
	ansiCSI     = regexp.MustCompile("\x1b\\[[0-9;?$=>]*[ !\"#$%&'()*+,./-]*[@-~]")
	ansiCSIFrag = regexp.MustCompile("\x1b\\[[\x20-\x2e\x30-\x3f]*")
	ansiESC     = regexp.MustCompile("\x1b.")
	ansiC0      = regexp.MustCompile("[\x00-\x1f\x7f]")
)

func sanitizeDisplay(s string) string {
	s = ansiOSC.ReplaceAllString(s, "")
	s = ansiCSI.ReplaceAllString(s, "")
	s = ansiCSIFrag.ReplaceAllString(s, "")
	s = ansiESC.ReplaceAllString(s, "")
	return ansiC0.ReplaceAllString(s, "")
}

func shortPath(p string) string {
	p = sanitizeDisplay(p)
	home, _ := os.UserHomeDir()
	if home != "" && strings.HasPrefix(p, home) {
		p = "~" + p[len(home):]
	} else if strings.HasPrefix(p, "/run/media/") {
		parts := strings.SplitN(strings.TrimPrefix(p, "/run/media/"), "/", 3)
		if len(parts) >= 2 {
			p = parts[1] + "/" + parts[2]
		}
	} else if strings.HasPrefix(p, "/media/") {
		parts := strings.SplitN(strings.TrimPrefix(p, "/media/"), "/", 3)
		if len(parts) >= 2 {
			p = parts[1] + "/" + parts[2]
		}
	} else if strings.HasPrefix(p, "/mnt/") {
		parts := strings.SplitN(strings.TrimPrefix(p, "/mnt/"), "/", 2)
		if len(parts) >= 2 {
			p = parts[0] + "/" + parts[1]
		}
	}
	const limit = 52
	if len(p) <= limit {
		return p
	}
	segs := strings.Split(p, "/")
	if len(segs) <= 3 {
		return p[:20] + "…" + p[len(p)-20:]
	}
	return segs[0] + "/…/" + segs[len(segs)-2] + "/" + segs[len(segs)-1]
}

const settingsDwell = 800 * time.Millisecond

type settingsDwellMsg struct {
	row string
	seq int
}

func isWineInstaller(path string) bool {
	lower := strings.ToLower(path)
	return strings.HasSuffix(lower, ".exe") || strings.HasSuffix(lower, ".msi")
}

func missingPrompt(labels []string) string {
	var b strings.Builder
	b.WriteString("Listed in the log but NOT on this computer:\n")
	for _, l := range labels {
		b.WriteString("  • " + l + "\n")
	}
	b.WriteString("\nAdd them back to the shared log (keep them listed), or remove them everywhere?")
	return b.String()
}

type screen int

const (
	scrMain screen = iota
	scrSettings
	scrVstMenu
	scrResetAllConfirm
	scrPluginList
	scrPluginListSaveConfirm
	scrInfo
	scrUninstallPick
	scrUninstallConfirm
	scrUninstalling
	scrInstallPick
	scrInstallPrefixChoice
	scrInstallPrefixPick
	scrInstallPrefixName
	scrInstalling
	scrPrefixMovePluginPick
	scrPrefixMoveTargetPick
	scrPrefixMoveTargetName
	scrPrefixMoveConfirm
	scrMoving
	scrStandalonePick
	scrKnownManagerReopen
	scrStandaloneManage
	scrExecsToggle
	scrSuperfileInstallConfirm
	scrSuperfileInstalling
	scrQuitConfirm
	scrReconcileMissingInfo
	scrReconcileMissingRemove
	scrReconcileOrphansTick
	scrOrphansConfirm
	scrCleanupConfirm
	scrDriveAliasConfirm
	scrPrefixTempsConfirm
	scrPrefixTempsRunning
	scrQuarantineClearConfirm
	scrQuarantineClearDone
	scrRunnerSuccessConfirm
	scrFixApplyConfirm
	scrFixPluginPick
	scrFixChoose
	scrInstallFixesConfirm
	scrInstallFixesHow
	scrPluginHandlerConfirm

	scrWizardRoot
	scrWizardDaw

	scrLaunchExePick
	scrLaunchExeBrowse
	scrLaunchExeList
	scrPrefixPrefPick
	scrPrefixPrefRisk
	scrPrefixBackupPick
	scrPrefixBackupLabel
	scrPrefixBackupConfirm
	scrPrefixBackupRunning
	scrPrefixBackups
	scrPrefixBackupActionConfirm
)

type model struct {
	w, h int
	nav  []screen

	status  Status
	loading bool

	picker      tuikit.Picker
	confirm     tuikit.Confirm
	input       tuikit.TextInput
	info        tuikit.Info
	infoConfirm tuikit.InfoConfirm
	runner      tuikit.Runner
	toast       tuikit.Toast

	installFile              string
	installRecommendedPrefix string
	installDefaultPrefix     string
	installPrefix            string
	installNew               bool
	launchExeFile            string
	launchExePrefix          string
	prefixPrefChoice         string
	moveKey                  string
	moveFrom                 string
	moveTo                   string
	moveNew                  bool

	pluginCache   []PluginItem
	pluginChecked map[string]bool
	pluginOrig    map[string]bool

	uninstallCache   []Item
	uninstallChecked map[string]bool
	uninstallTargets []string
	standaloneCache  []Item
	orphanCache      []Item
	orphanChecked    map[string]bool
	orphanTargets    []string
	scanGen          int
	scanBusy         bool
	scanFrame        int
	folderExpanded   map[string]bool

	folderFoldedByUser map[string]bool

	fixPromptPlugin       string
	fixPromptName         string
	installFixItems       []FixItem
	pendingInstallSuccess bool
	installLog            string

	cursor *tuikit.CursorMemory

	fixPlugin         string
	fixVendor         string
	fixPluginCache    []PluginItem
	fixVendorPlugins  []string
	fixScope          string
	fixAppliedBy      map[string][]string
	fixCandidate      map[string]int
	fixAppliedPlugins map[string]bool
	fixGlobalApplied  map[string]bool
	fixOverride       map[string]int
	fixPendingApply   []string
	fixPendingRemove  []string
	fixCache          []FixItem
	fixChecked        map[string]bool
	fixOrig           map[string]bool

	settingsPending    map[string]string
	settingsDwellSeq   int
	pendingHandlerMode string
	installFixPlugin   string
	installFixVendor   string

	fixFolderExpanded map[string]bool
	fixSortDesc       bool

	reconcileChecked bool
	missingKeys      []string
	quarantineDetail string
	quit             bool

	backupPrefix   string
	backupLabel    string
	backupScope    string
	backupEstimate backupEstimateMsg
	backupCache    []BackupEntry
	backupArchive  string
	backupAction   string
	backupDeleted  bool

	wizardStarted bool
}

func initialModel() model {
	m := model{nav: []screen{scrMain}}
	// The menu is static: draw it at once, fetch the status in the background.
	m.picker = tuikit.NewPicker("", mainItems())
	m.runner = tuikit.NewRunner()
	m.cursor = tuikit.NewCursorMemory()
	return m
}

func screenKey(s screen) string { return strconv.Itoa(int(s)) }

func (m *model) push(s screen) {
	m.cursor.Remember(screenKey(m.top()), m.picker)
	m.nav = append(m.nav, s)
}

func (m *model) pop() {
	m.cursor.Remember(screenKey(m.top()), m.picker)
	if len(m.nav) > 1 {
		m.nav = m.nav[:len(m.nav)-1]
	}
	m.toast = m.toast.ClearNonCritical()
	m.syncPickerToTop()
	m.picker = m.cursor.Restore(screenKey(m.top()), m.picker)
	if m.top() == scrVstMenu {
		m.rebuildVstPicker()
	}
}

func (m model) Init() tea.Cmd { return tea.Batch(fetchStatus(), tuikit.ThemeWatchCmd()) }

func (m model) top() screen { return m.nav[len(m.nav)-1] }

// usesTextInput lists the screens where backspace edits a field instead of
// meaning "go back". Keep it in sync with every m.input usage.
func usesTextInput(s screen) bool {
	switch s {
	case scrInstallPrefixName, scrPrefixMoveTargetName, scrPrefixBackupLabel:
		return true
	}
	return false
}
func (m *model) replace(s screen) {
	m.nav[len(m.nav)-1] = s
	m.syncPickerToTop()
}

func (m *model) rebuildPicker(build func(tuikit.Picker) tuikit.Picker) {
	key := screenKey(m.top())
	old := m.picker
	next := build(old)

	if m.pickerHasRowIn(next) {
		m.cursor.Remember(key, old)
	}
	next = m.cursor.Restore(key, next)
	m.picker = carryPickerSearch(old, next)
}

func (m *model) rememberCursorHere() {
	m.cursor.Remember(screenKey(m.top()), m.picker)
}

func (m *model) pickerHasRowIn(next tuikit.Picker) bool {
	cur := m.picker.SelectedValue()
	if cur == "" {
		return false
	}
	for _, it := range next.Items() {
		if it.Value == cur {
			return true
		}
	}
	return false
}

func (m *model) syncPickerToTop() {
	switch m.top() {
	case scrMain:
		m.picker = tuikit.NewPicker("", mainItems()).SetSize(m.contentSize())
	}
}

func mainItems() []tuikit.PickerItem {
	return []tuikit.PickerItem{
		{Display: "Installed plugins", Value: "list"},
		{Display: "Install a plugin from file", Value: "install"},
		{Display: "Uninstall a plugin", Value: "uninstall"},
		{Display: "Plugin fixes", Value: "fixes"},
		{Display: "Launch a standalone executable", Value: "standalone"},
		{Display: "Windows VST Plugins", Value: "vst"},
		{Display: "Settings", Value: "settings"},
		{Display: "Close", Value: "quit"},
	}
}

func settingsItems(s Status) []tuikit.PickerItem {
	fp := "Default"
	if s.FilePicker == "superfile" {
		fp = "Superfile"
	}
	handler := "Hyprland-managed"
	if s.PluginWinHandler == "classic" {
		handler = "Classic (float + decorations)"
	}
	quarantineLabel := "Empty the quarantine"
	quarantineItem := tuikit.PickerItem{Display: quarantineLabel, Value: "empty_quarantine"}
	if s.QuarantineEntries == 0 {
		quarantineLabel = "Empty the quarantine (already empty)"
		quarantineItem = tuikit.PickerItem{
			Display:  quarantineLabel,
			Value:    "empty_quarantine",
			Disabled: true,
		}
	} else {
		quarantineLabel = fmt.Sprintf("Empty the quarantine (%d parked)", s.QuarantineEntries)
		quarantineItem.Display = quarantineLabel
	}
	autoGUI := "Off"
	if s.AutoGuiInput {
		autoGUI = "On"
	}
	autoFix, fixPrompt := "Off", "Off"
	if s.AutoFixOn {
		autoFix = "On"
	}
	if s.FixPromptOn {
		fixPrompt = "On"
	}
	prefixLabel := "automatic"
	if s.DefaultPrefixSet != "" {
		prefixLabel = baseName(s.DefaultPrefixSet)
	} else if s.DefaultPrefix != "" {
		prefixLabel = baseName(s.DefaultPrefix) + " (automatic)"
	}
	keep := s.BackupKeep
	if keep < 1 || keep > 10 {
		keep = 3
	}
	compression := s.BackupCompression
	switch compression {
	case "fastest", "smallest":
	default:
		compression = "fastest"
	}
	scope := s.BackupScope
	if scope != "full" {
		scope = "plugins"
	}
	beforeInstall := "Off"
	if s.BackupBeforeInstall {
		beforeInstall = "On"
	}
	beforeUninstall := "Off"
	if s.BackupBeforeUninstall {
		beforeUninstall = "On"
	}
	crashLog := "Off"
	if s.CrashLogOn {
		crashLog = "On"
	}
	clearCrashItem := tuikit.PickerItem{Display: "Clear the crash log", Value: "clear_crash_log"}
	if s.CrashLogSize <= 0 {
		clearCrashItem.Display = "Clear the crash log (already empty)"
		clearCrashItem.Disabled = true
	} else {
		clearCrashItem.Display = "Clear the crash log (" + humanBytes(s.CrashLogSize) + ")"
	}
	return []tuikit.PickerItem{
		{Display: "General", Heading: true, Section: true},
		{Display: "File picker: " + fp, Value: "switch_file_picker"},
		{Display: "Default plugin installation file directory: " + shortPath(s.DownloadsDir), Value: "pick_downloads_dir"},
		{Display: "Default wine prefix: " + prefixLabel, Value: "pick_default_prefix"},
		{Display: "Wine runtime: " + wineRuntimeLabel(s.WineRuntime), Value: "toggle_wine_runtime"},
		quarantineItem,
		{Display: "Plugin windows", Heading: true, Section: true},
		{Display: "Plugin window handler: " + handler, Value: "toggle_plugin_handler"},
		{Display: "Apply the wine editor input fix automatically: " + autoGUI, Value: "toggle_auto_gui_input"},
		{Display: "Fixes", Heading: true, Section: true},
		{Display: "Rewrite applied fixes when installing: " + autoFix, Value: "toggle_auto_fix"},
		{Display: "Ask \"apply fixes now?\" after an install: " + fixPrompt, Value: "toggle_fix_prompt"},
		{Display: "Plugin library", Heading: true, Section: true},
		{Display: "Track the plugins already installed", Value: "adopt_plugins"},
		{Display: "Rescan for untracked plugins", Value: "rescan"},
		{Display: "Cleanup inconsistencies", Value: "cleanup"},
		{Display: "Crash log (yabridge): " + crashLog, Value: "toggle_crash_log"},
		clearCrashItem,
		{Display: "Prefix snapshots", Heading: true, Section: true},
		{Display: backupKeepLabel(keep), Value: "backup_keep"},
		{Display: "Compression: " + compression, Value: "backup_compression"},
		{Display: "What to back up: " + backupScopeLabel(scope), Value: "backup_scope"},
		{Display: "Snapshot before each install: " + beforeInstall, Value: "toggle_backup_before_install"},
		{Display: "Snapshot before each uninstall: " + beforeUninstall, Value: "toggle_backup_before_uninstall"},
		{Display: "Back", Value: "back"},
	}
}

func plural(n int, one, many string) string {
	if n == 1 {
		return one
	}
	return many
}

func quarantineConfirmText(s Status) string {
	msg := fmt.Sprintf("Permanently delete everything in the quarantine?\n\n%d parked %s in ~/.cache/vst-quarantine and ~/.cache/audio-plugin-manager-quarantine/ will be gone for good — this cannot be undone. Open a file manager on either path to browse them first if you want to keep anything.",
		s.QuarantineEntries, plural(s.QuarantineEntries, "entry", "entries"))
	if s.QuarantineSnapshots > 0 {
		msg += fmt.Sprintf("\n\nThis includes %d prefix %s (archives + manifests) parked by the snapshot delete key — emptying the quarantine removes them too.",
			s.QuarantineSnapshots, plural(s.QuarantineSnapshots, "snapshot", "snapshots"))
	}
	return msg
}

func backupKeepLabel(keep int) string {
	return fmt.Sprintf("Keep the last: %d %s", keep, plural(keep, "snapshot", "snapshots"))
}

var backupKeepChoices = []int{1, 2, 3, 5, 10}

func nextBackupKeep(cur int) int {
	for i, v := range backupKeepChoices {
		if v == cur {
			return backupKeepChoices[(i+1)%len(backupKeepChoices)]
		}
	}
	return 3
}

func nextBackupScope(cur string) string {
	if cur == "full" {
		return "plugins"
	}
	return "full"
}

func backupScopeLabel(scope string) string {
	if scope == "full" {
		return "the whole prefix"
	}
	return "the plugins and user data"
}

func stepBackupKeep(cur int, forward bool) int {
	idx := 2 // fallback 3
	for i, v := range backupKeepChoices {
		if v == cur {
			idx = i
			break
		}
	}
	if forward {
		return backupKeepChoices[(idx+1)%len(backupKeepChoices)]
	}
	return backupKeepChoices[(idx-1+len(backupKeepChoices))%len(backupKeepChoices)]
}

var backupCompressionChoices = []string{"fastest", "smallest"}

func stepBackupCompression(cur string, forward bool) string {
	idx := 0 // fallback fastest
	for i, v := range backupCompressionChoices {
		if v == cur {
			idx = i
			break
		}
	}
	if forward {
		return backupCompressionChoices[(idx+1)%len(backupCompressionChoices)]
	}
	return backupCompressionChoices[(idx-1+len(backupCompressionChoices))%len(backupCompressionChoices)]
}

func vstMenuItems(s Status) []tuikit.PickerItem {
	hv, h32 := "Off", "Off"
	if s.HideVst2 {
		hv = "On"
	}
	if s.Hide32Bit {
		h32 = "On"
	}
	cleanable := s.DriveAliases - s.DriveAliasBlocked
	driveLabel := "Wine drive letters: clean"
	driveRow := tuikit.PickerItem{Display: driveLabel, Value: "cleanup_drive_aliases", Disabled: true}
	switch {
	case cleanable > 0 && s.DriveAliasBlocked > 0:
		driveLabel = fmt.Sprintf("Clean up redundant wine drive letters (%d now, %d after closing %s)", cleanable, s.DriveAliasBlocked, s.DriveAliasBlockedNames)
		driveRow = tuikit.PickerItem{Display: driveLabel, Value: "cleanup_drive_aliases"}
	case cleanable > 0:
		driveLabel = fmt.Sprintf("Clean up redundant wine drive letters (%d)", cleanable)
		driveRow = tuikit.PickerItem{Display: driveLabel, Value: "cleanup_drive_aliases"}
	case s.DriveAliasBlocked > 0:
		driveLabel = fmt.Sprintf("Wine drive letters: %d pending — close %s first", s.DriveAliasBlocked, s.DriveAliasBlockedNames)
		driveRow = tuikit.PickerItem{Display: driveLabel, Value: "cleanup_drive_aliases", Disabled: true}
	}
	backupNow := tuikit.PickerItem{Display: "Snapshot the wine prefix now", Value: "backup_now"}
	backupList := tuikit.PickerItem{Display: "Wine prefix snapshots", Value: "backup_list"}
	switch {
	case !s.PrefixHasDriveC:
		backupNow = tuikit.PickerItem{Display: backupNow.Display, Value: backupNow.Value, Disabled: true}
		backupList = tuikit.PickerItem{Display: backupList.Display, Value: backupList.Value, Disabled: true}
	case s.PrefixBackupCount == 0:
		backupList = tuikit.PickerItem{Display: backupList.Display + " (none yet)", Value: backupList.Value, Disabled: true}
	default:
		backupList = tuikit.PickerItem{Display: fmt.Sprintf("%s (%d)", backupList.Display, s.PrefixBackupCount), Value: backupList.Value}
	}
	return []tuikit.PickerItem{
		{Display: "Manage prefixes", Value: "prefixes"},
		{Display: "Launch an executable in the default prefix", Value: "launch_exe"},
		{Display: "Hide VST2: " + hv, Value: "toggle_hide_vst2"},
		{Display: "Hide 32-bit: " + h32, Value: "toggle_hide_32bit"},
		{Display: "Manage visible executables in Omarchy Menu", Value: "execs"},
		{Display: "Open prefix folder: " + baseName(defaultPrefixFor(s)), Value: "open_prefix"},
		backupNow,
		backupList,
		driveRow,
		{Display: "Empty wine prefix temp folders", Value: "cleanup_prefix_temps"},
		{Display: "Back", Value: "back"},
	}
}

func sortModeLabel(mode string) string {
	switch mode {
	case "name":
		return "Name"
	case "format":
		return "Format"
	case "date":
		return "Install date"
	default:
		return "Vendor"
	}
}

func sortPage(screen screen) string {
	switch screen {
	case scrPluginList:
		return "plugins"
	case scrUninstallPick:
		return "uninstall"
	case scrFixPluginPick, scrFixChoose:
		return "fixes"
	}
	return "plugins"
}

func sortModesFor(page string) []string {
	switch page {
	case "uninstall", "fixes":
		return []string{"vendor", "name"}
	}
	return []string{"vendor", "name", "format", "date"}
}

func stepSortModeFor(page, current string, dir int) string {
	order := sortModesFor(page)
	idx := 0
	for i, m := range order {
		if m == current {
			idx = i
			break
		}
	}
	idx = ((idx+dir)%len(order) + len(order)) % len(order)
	return order[idx]
}

func toggleTarget(on bool) string {
	if on {
		return "on"
	}
	return "off"
}

func settingsHelpNote() string {
	return "Manual quarantine access:\n~/.cache/vst-quarantine\n~/.cache/audio-plugin-manager-quarantine\n\nWine prefix snapshots:\n~/.local/state/audio-plugin-manager/prefix-backups"
}

func defaultPrefixFor(s Status) string {
	if p := strings.TrimSpace(s.DefaultPrefix); p != "" {
		return p
	}
	return currentDefaultPrefix()
}

// effectiveStatus applies the pending (not yet written) choices, so every
// menu shows what the user just picked before the setting is really changed.
func (m model) effectiveStatus() Status {
	s := m.status
	for row, p := range m.settingsPending {
		switch row {
		case "switch_file_picker":
			s.FilePicker = p
		case "pick_downloads_dir":
			s.DownloadsDir = p
		case "pick_default_prefix":
			s.DefaultPrefixSet = p
		case "toggle_wine_runtime":
			s.WineRuntime = p
		case "toggle_plugin_handler":
			s.PluginWinHandler = p
		case "toggle_auto_gui_input":
			s.AutoGuiInput = p == "on"
		case "toggle_auto_fix":
			s.AutoFixOn = p == "on"
		case "toggle_fix_prompt":
			s.FixPromptOn = p == "on"
		case "toggle_hide_vst2":
			s.HideVst2 = p == "on"
		case "toggle_hide_32bit":
			s.Hide32Bit = p == "on"
		case "backup_keep":
			if n, err := strconv.Atoi(p); err == nil {
				s.BackupKeep = n
			}
		case "backup_compression":
			s.BackupCompression = p
		case "backup_scope":
			s.BackupScope = p
		case "toggle_backup_before_install":
			s.BackupBeforeInstall = p == "on"
		case "toggle_backup_before_uninstall":
			s.BackupBeforeUninstall = p == "on"
		case "toggle_crash_log":
			s.CrashLogOn = p == "on"
		}
	}
	return s
}

func (m model) settingsItemsWithPending() []tuikit.PickerItem {
	return settingsItems(m.effectiveStatus())
}

func (m model) vstMenuItemsWithPending() []tuikit.PickerItem {
	return vstMenuItems(m.effectiveStatus())
}

func (m model) pendingValue(row, cur string) string {
	if p, ok := m.settingsPending[row]; ok {
		return p
	}
	return cur
}

func (m model) pendingOn(row string, cur bool) bool {
	if p, ok := m.settingsPending[row]; ok {
		return p == "on"
	}
	return cur
}

// nextSettingValue is the value a row moves to with ←/→ or Enter. Only rows
// that hold a choice are listed; action rows return ok=false.
func nextSettingValue(m model, row string, forward bool) (string, bool) {
	switch row {
	case "switch_file_picker":
		if m.pendingValue(row, m.status.FilePicker) == "superfile" {
			return "default", true
		}
		return "superfile", true
	case "toggle_wine_runtime":
		if m.pendingValue(row, m.status.WineRuntime) == "ableton" {
			return "system", true
		}
		return "ableton", true
	case "toggle_plugin_handler":
		if m.pendingValue(row, m.status.PluginWinHandler) == "classic" {
			return "hyprland", true
		}
		return "classic", true
	case "toggle_auto_gui_input":
		return toggleTarget(!m.pendingOn(row, m.status.AutoGuiInput)), true
	case "toggle_auto_fix":
		return toggleTarget(!m.pendingOn(row, m.status.AutoFixOn)), true
	case "toggle_fix_prompt":
		return toggleTarget(!m.pendingOn(row, m.status.FixPromptOn)), true
	case "toggle_hide_vst2":
		return toggleTarget(!m.pendingOn(row, m.status.HideVst2)), true
	case "toggle_hide_32bit":
		return toggleTarget(!m.pendingOn(row, m.status.Hide32Bit)), true
	case "backup_keep":
		keep := m.status.BackupKeep
		if p, ok := m.settingsPending[row]; ok {
			if n, err := strconv.Atoi(p); err == nil {
				keep = n
			}
		}
		return strconv.Itoa(stepBackupKeep(keep, forward)), true
	case "backup_compression":
		return stepBackupCompression(m.pendingValue(row, m.status.BackupCompression), forward), true
	case "backup_scope":
		if m.pendingValue(row, m.status.BackupScope) == "full" {
			return "plugins", true
		}
		return "full", true
	case "toggle_backup_before_install":
		return toggleTarget(!m.pendingOn(row, m.status.BackupBeforeInstall)), true
	case "toggle_backup_before_uninstall":
		return toggleTarget(!m.pendingOn(row, m.status.BackupBeforeUninstall)), true
	case "toggle_crash_log":
		return toggleTarget(!m.pendingOn(row, m.status.CrashLogOn)), true
	}
	return "", false
}

func defaultDownloadsDir() string {
	home, _ := os.UserHomeDir()
	return home + "/Downloads"
}

// defaultSettingValue is what "r" (and "R" for every row) puts back.
func defaultSettingValue(row string) (string, bool) {
	switch row {
	case "switch_file_picker":
		return "default", true
	case "pick_downloads_dir":
		return defaultDownloadsDir(), true
	case "pick_default_prefix":
		return "", true // automatic
	case "toggle_wine_runtime":
		return "ableton", true
	case "toggle_plugin_handler":
		return "hyprland", true
	case "toggle_auto_gui_input", "toggle_auto_fix", "toggle_fix_prompt", "toggle_backup_before_install", "toggle_crash_log":
		return "on", true
	case "toggle_hide_vst2", "toggle_hide_32bit", "toggle_backup_before_uninstall":
		return "off", true
	case "backup_keep":
		return "3", true
	case "backup_compression":
		return "fastest", true
	case "backup_scope":
		return "plugins", true
	}
	return "", false
}

func (m model) settingTargetMatchesStatus(row, target string) bool {
	switch row {
	case "switch_file_picker":
		return target == m.status.FilePicker
	case "pick_downloads_dir":
		return target == m.status.DownloadsDir
	case "pick_default_prefix":
		return target == m.status.DefaultPrefixSet
	case "toggle_wine_runtime":
		return target == m.status.WineRuntime
	case "toggle_plugin_handler":
		return target == m.status.PluginWinHandler
	case "toggle_auto_gui_input":
		return (target == "on") == m.status.AutoGuiInput
	case "toggle_auto_fix":
		return (target == "on") == m.status.AutoFixOn
	case "toggle_fix_prompt":
		return (target == "on") == m.status.FixPromptOn
	case "toggle_hide_vst2":
		return (target == "on") == m.status.HideVst2
	case "toggle_hide_32bit":
		return (target == "on") == m.status.Hide32Bit
	case "backup_keep":
		return target == strconv.Itoa(m.status.BackupKeep)
	case "backup_compression":
		return target == m.status.BackupCompression
	case "backup_scope":
		return target == m.status.BackupScope
	case "toggle_backup_before_install":
		return (target == "on") == m.status.BackupBeforeInstall
	case "toggle_backup_before_uninstall":
		return (target == "on") == m.status.BackupBeforeUninstall
	case "toggle_crash_log":
		return (target == "on") == m.status.CrashLogOn
	}
	return false
}

func (m *model) settleSettingsPending() {
	for row, target := range m.settingsPending {
		if m.settingTargetMatchesStatus(row, target) {
			delete(m.settingsPending, row)
		}
	}
}

func (m *model) applySettingPending(row string) tea.Cmd {
	target, ok := m.settingsPending[row]
	if !ok {
		return nil
	}
	if m.settingTargetMatchesStatus(row, target) {
		delete(m.settingsPending, row)
		return nil
	}
	switch row {
	case "switch_file_picker":
		if target == "superfile" && !m.status.SuperfileInstalled {
			delete(m.settingsPending, row)
			m.push(scrSuperfileInstallConfirm)
			return m.enterCmd()
		}
		return setFilePickerAndRefetch(target)
	case "pick_downloads_dir":
		return setDownloadsDirAndRefetch(target)
	case "pick_default_prefix":
		return setDefaultPrefixAndRefetch(target)
	case "toggle_wine_runtime":
		return setWineRuntimeAndRefetch(target)
	case "toggle_plugin_handler":
		return m.requestPluginHandlerChange(target)
	case "toggle_auto_gui_input":
		return setFixPrefCmd("AUTO_GUI_INPUT", target == "on")
	case "toggle_auto_fix":
		return setFixPrefCmd("AUTO_FIX", target == "on")
	case "toggle_fix_prompt":
		return setFixPrefCmd("FIX_PROMPT", target == "on")
	case "toggle_hide_vst2":
		return toggleHideVst2AndRefetch()
	case "toggle_hide_32bit":
		return toggleHide32BitAndRefetch()
	case "backup_keep":
		return setBackupPrefAndRefetch("set-backup-keep", target)
	case "backup_compression":
		return setBackupPrefAndRefetch("set-backup-compression", target)
	case "backup_scope":
		return setBackupPrefAndRefetch("set-backup-scope", target)
	case "toggle_backup_before_install":
		return setBackupPrefAndRefetch("set-backup-before-install", yesNo(target == "on"))
	case "toggle_backup_before_uninstall":
		return setBackupPrefAndRefetch("set-backup-before-uninstall", yesNo(target == "on"))
	case "toggle_crash_log":
		return setCrashLogAndRefetch(target == "on")
	}
	return nil
}

func (m *model) applyAllPending() tea.Cmd {
	var cmds []tea.Cmd
	for row := range m.settingsPending {
		if c := m.applySettingPending(row); c != nil {
			cmds = append(cmds, c)
		}
	}
	return tea.Batch(cmds...)
}

func (m *model) applyAllPendingExcept(except string) tea.Cmd {
	delete(m.settingsPending, except)
	var cmds []tea.Cmd
	for row := range m.settingsPending {
		if c := m.applySettingPending(row); c != nil {
			cmds = append(cmds, c)
		}
	}
	return tea.Batch(cmds...)
}

func (m *model) refreshSettingsHelp() {
	m.picker = m.picker.SetHelpKeys(settingsHelpKeys(m.picker.SelectedValue())...)
}

func (m *model) rebuildSettingsOrVst() {
	if m.top() == scrVstMenu {
		m.rebuildVstPicker()
	} else {
		m.rebuildSettingsPicker()
	}
}

func (m *model) rebuildSettingsPicker() {
	sidx := m.picker.Index()
	next := tuikit.NewPicker("Settings", m.settingsItemsWithPending()).
		SetSize(m.contentSize()).
		SetHelpNote(settingsHelpNote())
	m.setPickerIndex(next, sidx)
	m.refreshSettingsHelp()
}

func (m *model) rebuildVstPicker() {
	sidx := m.picker.Index()
	next := tuikit.NewPicker("Windows VST Plugins (Wine)", m.vstMenuItemsWithPending()).
		SetSize(m.contentSize())
	m.setPickerIndex(next, sidx)
	m.refreshSettingsHelp()
}

// stageSetting shows the new value at once and writes it after the dwell, so
// the menu reacts to the key press, not to the end of the action.
func (m *model) stageSetting(row, target string) tea.Cmd {
	if m.settingsPending == nil {
		m.settingsPending = map[string]string{}
	}
	m.settingsPending[row] = target
	m.rebuildSettingsOrVst()
	m.settingsDwellSeq++
	seq := m.settingsDwellSeq
	return tea.Tick(settingsDwell, func(time.Time) tea.Msg {
		return settingsDwellMsg{row: row, seq: seq}
	})
}

func (m *model) cycleLoadedSetting(dir int) (tea.Model, tea.Cmd) {
	target, ok := nextSettingValue(*m, m.picker.SelectedValue(), dir >= 0)
	if !ok {
		return *m, nil
	}
	return *m, m.stageSetting(m.picker.SelectedValue(), target)
}

func (m *model) resetSetting(row string) (tea.Model, tea.Cmd) {
	target, ok := defaultSettingValue(row)
	if !ok {
		return *m, nil
	}
	cmd := m.stageSetting(row, target)
	m.toast, _ = m.toast.SetOK("reset to default: " + m.rowLabel(row))
	return *m, cmd
}

// rowLabel is the picker label without its current value ("Compression: …").
func (m model) rowLabel(row string) string {
	for _, it := range m.picker.Items() {
		if it.Value != row {
			continue
		}
		if i := strings.Index(it.Display, ":"); i > 0 {
			return it.Display[:i]
		}
		return it.Display
	}
	return row
}

func (m *model) resetAllSettings() (tea.Model, tea.Cmd) {
	rows := []string{}
	for _, it := range m.picker.Items() {
		if _, ok := defaultSettingValue(it.Value); ok {
			rows = append(rows, it.Value)
		}
	}
	if len(rows) == 0 {
		return *m, nil
	}
	if m.settingsPending == nil {
		m.settingsPending = map[string]string{}
	}
	for _, row := range rows {
		target, _ := defaultSettingValue(row)
		m.settingsPending[row] = target
	}
	m.rebuildSettingsOrVst()
	m.toast, _ = m.toast.SetOK(fmt.Sprintf("reset all: %d values back to defaults", len(rows)))
	m.settingsDwellSeq++
	seq := m.settingsDwellSeq
	return *m, tea.Tick(settingsDwell, func(time.Time) tea.Msg {
		return settingsDwellMsg{row: "", seq: seq}
	})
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

func pickerListScreen(s screen) bool {
	switch s {
	case scrMain, scrSettings, scrStandaloneManage, scrVstMenu,
		scrPluginList, scrFixPluginPick, scrFixChoose, scrUninstallPick,
		scrPrefixMovePluginPick, scrPrefixMoveTargetPick, scrStandalonePick,
		scrExecsToggle, scrLaunchExePick, scrLaunchExeList, scrInstallPrefixPick,
		scrPrefixPrefPick, scrPrefixBackupPick, scrPrefixBackups, scrReconcileOrphansTick:
		return true
	}
	return false
}

func carryPickerSearch(old, next tuikit.Picker) tuikit.Picker {
	if !old.Searching() {
		return next
	}
	sel := old.SelectedValue()
	next = next.WithSearchState(true, old.SearchQuery())
	if sel != "" {
		found := next.SelectValue(sel)
		if found.SelectedValue() == sel {
			return found
		}
	}
	if old.SearchQuery() != "" {
		for i, it := range next.Items() {
			if it.Disabled || it.Heading || it.Section || it.Folder {
				continue
			}
			return next.SelectIndex(i)
		}
	}
	return next
}

func (m *model) setPicker(next tuikit.Picker) {
	m.picker = carryPickerSearch(m.picker, next)
}

func (m *model) setPickerIndex(next tuikit.Picker, idx int) {
	if m.picker.Searching() {
		m.picker = carryPickerSearch(m.picker, next)
		return
	}
	m.picker = next.SelectIndex(idx)
}

func (m model) update(msg tea.Msg) (tea.Model, tea.Cmd) {
	m.confirm = m.confirm.SetSize(m.contentSize())
	if km, ok := msg.(tea.KeyMsg); ok && km.String() != "ctrl+c" {
		if pickerListScreen(m.top()) && (m.picker.Searching() || km.String() == "ctrl+k" || km.String() == "/") {
			var cmd tea.Cmd
			m.picker, cmd = m.picker.Update(msg)
			return m, cmd
		}
	}
	if km, ok := msg.(tea.KeyMsg); ok && km.String() == "backspace" &&
		!usesTextInput(m.top()) {
		msg = tea.KeyMsg{Type: tea.KeyEsc}
	}
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.w, m.h = msg.Width, msg.Height
		if m.top() == scrSettings || m.top() == scrVstMenu {
			m.runner = m.runner.SetSize(m.contentSize())
			return m, nil
		}
		m.picker = m.picker.SetSize(m.contentSize())
		m.runner = m.runner.SetSize(m.contentSize())
		return m, nil

	case tea.KeyMsg:
		if msg.String() == "ctrl+c" {
			if len(m.nav) == 1 {
				m.quit = true
				return m, tea.Quit
			}
			if m.top() == scrSettings || m.top() == scrVstMenu {
				cmd := m.applyAllPending()
				if m.top() == scrSettings || m.top() == scrVstMenu {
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
		idx := m.picker.Index()
		next := m.picker
		switch m.top() {
		case scrMain:
			next = tuikit.NewPicker("", mainItems()).SetSize(m.contentSize())
		case scrSettings:
			items := m.settingsItemsWithPending()
			rowH := 1
			extra := 4
			h := len(items)*rowH + extra
			cw, ch := m.contentSize()
			if h > ch {
				h = ch
			}
			next = tuikit.NewPicker("Settings", items).
				SetSize(cw, h).
				SetHelpNote(settingsHelpNote())
		case scrVstMenu:
			next = tuikit.NewPicker("Windows VST Plugins", m.vstMenuItemsWithPending()).
				SetSize(m.contentSize())
		}
		m.setPickerIndex(next, idx)
		if m.top() == scrSettings || m.top() == scrVstMenu {
			m.refreshSettingsHelp()
		}
		if !m.status.WizardDone && !m.wizardStarted && m.top() == scrMain {
			m.wizardStarted = true
			m.confirm = tuikit.NewConfirm(
				"First launch — Windows plugins use the wine prefix's standard VST folders and native plugins use ~/.vst, ~/.vst3, ~/.clap and ~/.lv2. Configure yabridge and the installed DAWs now?",
				"Skip", "Configure")
			m.push(scrWizardRoot)
			return m, nil
		}
		if !m.reconcileChecked {
			m.reconcileChecked = true
			return m, tea.Batch(reconcileMissingCmd(), reconcileOrphansCmd())
		}
		return m, nil

	case actionOKMsg:
		m.loading = false
		m.pop()
		m.toast, _ = m.toast.SetOK(msg.what)
		return m, tea.Batch(m.enterCmd(), fetchStatus())

	case actionErrMsg:
		m.loading = false
		m.toast, _ = m.toast.SetErr(msg.err.Error())
		return m, nil

	case reconcileDoneMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(msg.what)
		return m, fetchStatus()

	case installFixesCheckMsg:
		m.installFixPlugin = msg.plugin
		m.installFixVendor = msg.vendor

		var already []string
		for _, it := range msg.items {
			if it.Scope != "plugin" {
				continue
			}
			if it.Applied || (m.status.AutoGuiInput && it.ID == guiInputFixID) {
				already = append(already, it.ID)
			}
		}
		m.loading = true
		if len(already) > 0 {
			return m, reapplyAppliedFixesCmd(msg.vendor, msg.plugin, already)
		}
		return m.afterInstallFixesPrompt(msg)

	case afterInstallFixesMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetWarn("fix re-apply failed: " + msg.err.Error())
		}
		return m.afterInstallFixesPrompt(msg.carry)

	case adoptPluginsMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not track the installed plugins: " + msg.err.Error())
			return m, nil
		}
		if msg.n == 0 {
			m.toast, _ = m.toast.SetOK("every installed plugin is already tracked")
		} else {
			m.toast, _ = m.toast.SetOK(fmt.Sprintf("%d plugin(s) now tracked — the startup sweep will stop asking", msg.n))
		}
		return m, fetchStatus()

	case fixPrefsMsg:
		return m, fetchStatus()

	case folderOpenedMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
		} else {
			m.toast, _ = m.toast.SetOK(msg.what)
		}
		return m, nil

	case handlerErrMsg:
		m.loading = false
		m.toast, _ = m.toast.SetErr(msg.err.Error())
		return m, nil

	case pluginHandlerOKMsg:
		m.toast, _ = m.toast.SetOK("plugin window handler: " + msg.handler)
		return m, fetchStatus()

	case reconcileMissingMsg:
		if len(msg.labels) > 0 {
			m.missingKeys = msg.keys
			if m.top() == scrMain {
				m.confirm = tuikit.NewConfirm(missingPrompt(msg.labels), "Add to log", "Remove everywhere")
				m.push(scrReconcileMissingInfo)
			}
		}
		return m, nil

	case reconcileOrphansMsg:
		if len(msg.items) > 0 {
			m.orphanCache = msg.items
			m.orphanChecked = map[string]bool{}
			if m.top() == scrMain {
				m.rebuildOrphanPicker()
				m.push(scrReconcileOrphansTick)
			}
		}
		return m, nil

	case cleanupMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			m.pop()
			return m, m.enterCmd()
		}
		r := msg.report
		if len(r.Kept) == 0 && len(r.Registered) == 0 && len(r.Desktops) == 0 && len(r.Deduped) == 0 {
			m.pop()
			m.toast, _ = m.toast.SetOK("Cleanup: everything already consistent")
			return m, m.enterCmd()
		}
		var b strings.Builder
		b.WriteString("Cleanup done — nothing was deleted:\n")
		if len(r.Kept) > 0 {
			b.WriteString(fmt.Sprintf("\nKept in the log (files missing, not deleted): %d\n", len(r.Kept)))
			for _, l := range r.Kept {
				b.WriteString("  • " + l + "\n")
			}
		}
		if len(r.Registered) > 0 {
			b.WriteString(fmt.Sprintf("\nUntracked files registered into the log: %d\n", len(r.Registered)))
			for _, l := range r.Registered {
				b.WriteString("  • " + l + "\n")
			}
		}
		if len(r.Deduped) > 0 {
			b.WriteString(fmt.Sprintf("\nDeduplicated cross-key file reference(s) in the log: %d\n", len(r.Deduped)))
		}
		if len(r.Desktops) > 0 {
			b.WriteString(fmt.Sprintf("\nDangling menu entries removed (standalone exe gone): %d\n", len(r.Desktops)))
			for _, l := range r.Desktops {
				b.WriteString("  • " + l + "\n")
			}
		}
		m.info = tuikit.NewInfo(b.String()).SetSize(m.contentSize())
		m.replace(scrInfo)
		return m, nil

	case driveCleanupMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		var b strings.Builder
		if msg.report.Count == 0 && len(msg.report.Skipped) == 0 {
			m.toast, _ = m.toast.SetOK("wine drive letters are already clean")
			return m, fetchStatus()
		}
		if msg.report.Count > 0 {
			b.WriteString(fmt.Sprintf("%d redundant wine drive mapping(s) removed:\n\n", msg.report.Count))
			for _, r := range msg.report.Removed {
				b.WriteString("  " + r.Prefix + "  " + r.Link + " -> " + r.Target + "  (" + r.Reason + ")\n")
			}
		}
		if len(msg.report.Skipped) > 0 {
			if b.Len() > 0 {
				b.WriteString("\n")
			}
			b.WriteString("Not cleaned — these prefixes are in use:\n")
			for _, s := range msg.report.Skipped {
				b.WriteString(fmt.Sprintf("  %s: %d mapping(s) — close it and run the cleanup again\n", s.Prefix, s.Pending))
			}
		}
		if b.Len() > 0 {
			b.WriteString("\nOnly dosdevices symlinks are touched. Registry-referenced letters, c: and z: are kept.\n")
			b.WriteString("Log: ~/.config/audio-plugin-manager/drive-aliases.log")
			m.info = tuikit.NewInfo(b.String()).SetSize(m.contentSize())
			m.push(scrInfo)
		}
		return m, fetchStatus()

	case quarantineClearMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			m.pop()
			return m, m.enterCmd()
		}
		var b strings.Builder
		total := int64(0)
		freed := int64(0)
		for _, d := range msg.report.Dirs {
			total += int64(d.Removed)
			freed += d.Bytes
		}
		if total == 0 {
			m.pop()
			m.toast, _ = m.toast.SetOK("Quarantine: nothing to delete")
			return m, m.enterCmd()
		}
		b.WriteString(fmt.Sprintf("%d %s permanently deleted, %s freed:\n", total, plural(int(total), "entry", "entries"), humanBytes(freed)))
		for _, d := range msg.report.Dirs {
			b.WriteString(fmt.Sprintf("  • %s: %d %s, %s\n", d.Dir, d.Removed, plural(d.Removed, "entry", "entries"), humanBytes(d.Bytes)))
		}
		b.WriteString("\n")
		b.Write(bytes.TrimSpace(msg.out))
		m.quarantineDetail = b.String()
		m.confirm = tuikit.NewConfirm(
			fmt.Sprintf("%d %s permanently deleted, %s freed. Quarantine is empty.", total, plural(int(total), "entry", "entries"), humanBytes(freed)),
			"See log", "OK")
		m.replace(scrQuarantineClearDone)
		return m, nil

	case scanTickMsg:
		if !m.scanBusy {
			return m, nil
		}
		m.scanFrame = (m.scanFrame + 1) % len(tuikit.BusyFrames)
		m.picker = m.picker.SetBusyGlyph(tuikit.BusyFrames[m.scanFrame])
		return m, scanTickCmd()
	case rescanMsg:
		if msg.gen != m.scanGen {
			return m, nil
		}
		m.scanBusy = false
		m.picker = m.picker.SetBusyGlyph("")
		if len(msg.labels) == 0 && len(msg.items) == 0 {
			m.toast, _ = m.toast.SetOK("No untracked plugins found")
			return m, nil
		}
		if len(msg.labels) > 0 {
			m.missingKeys = msg.keys
			m.confirm = tuikit.NewConfirm(missingPrompt(msg.labels), "Add to log", "Remove everywhere")
			m.push(scrReconcileMissingInfo)
		}
		if len(msg.items) > 0 {
			m.orphanCache = msg.items
			m.orphanChecked = map[string]bool{}
			m.rebuildOrphanPicker()
			if len(msg.labels) > 0 {
				m.push(scrReconcileOrphansTick)
			} else {
				m.replace(scrReconcileOrphansTick)
			}
		}
		return m, nil

	case pathMsg:
		m.loading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m, nil
		}
		if msg.path == "" {
			m.pop()
			return m, m.enterCmd()
		}
		switch msg.kind {
		case "pick-file":
			if msg.path == "" {
				m.pop()
				return m, m.enterCmd()
			}
			if isWineInstaller(msg.path) {
				m.installFile = msg.path
				out, eErr := runQuick("recommended-prefix", msg.path)
				if eErr == nil {
					var v struct {
						Prefix  string `json:"prefix"`
						Known   bool   `json:"known"`
						Default string `json:"default"`
					}
					_ = json.Unmarshal(bytes.TrimSpace(out), &v)
					m.installRecommendedPrefix = v.Prefix
					m.installDefaultPrefix = v.Default
				}
				m.replace(scrInstallPrefixChoice)
				return m, m.enterCmd()
			}
			m.loading = true
			return m, nativeInstallCmd(msg.path)
		case "default-prefix":
			m.installPrefix = msg.path
			m.replace(scrInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Installing", actionsBin(), "install", m.installFile, m.installPrefix)
			return m, cmd
		case "create-prefix":
			m.installPrefix = msg.path
			m.pop()
			m.replace(scrInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Installing", actionsBin(), "install", m.installFile, m.installPrefix, "new")
			return m, cmd
		case "install-into-prefix":
			m.installPrefix = msg.path
			m.pop()
			m.pop()
			m.replace(scrInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Installing", actionsBin(), "install", m.installFile, m.installPrefix)
			return m, cmd
		case "move-create-prefix":
			m.moveTo = msg.path
			m.pop()
			m.push(scrPrefixMoveConfirm)
			return m, m.enterCmd()
		case "pick-downloads-dir":
			if msg.path == "" {
				m.toast, _ = m.toast.SetWarn("no folder selected")
				return m, nil
			}
			return m, setDownloadsDirAndRefetch(msg.path)
		}
		return m.updateScreen(msg)

	case tuikit.RunnerLineMsg, tuikit.RunnerDoneMsg:
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			switch m.top() {
			case scrInstalling:
				if mgr := installedManagerValue(m.runner.Output()); mgr != "" {
					m.toast, _ = m.toast.SetOK("plugin manager installed — its plugins are registered when you close it")
					m.confirm = m.installSuccessConfirm()
					m.push(scrRunnerSuccessConfirm)
					return m, nil
				}
				if done.Err == nil {
					if v := installedPluginValue(m.runner.Output()); v != "" {
						m.installFixPlugin = v
						return m, checkInstallFixesCmd(v)
					}
					m.confirm = tuikit.NewConfirm("Success! The step completed without errors.", "See log", "OK")
				} else {
					m.confirm = tuikit.NewConfirm(
						"The step failed or was aborted — nothing was installed or changed.\nSee the log for details.",
						"See log", "OK")
				}
				m.push(scrRunnerSuccessConfirm)
			case scrPrefixTempsRunning:
				var report prefixTempsReport
				lines := bytes.Split(bytes.TrimSpace([]byte(m.runner.Output())), []byte{'\n'})
				if n := len(lines); n > 0 {
					_ = json.Unmarshal(bytes.TrimSpace(lines[n-1]), &report)
				}
				msg := fmt.Sprintf("Emptied %d temp entry(ies) in %d prefix(es).", report.Count, len(report.Removed))
				if len(report.Skipped) > 0 {
					msg += fmt.Sprintf(" Skipped %d busy prefix(es).", len(report.Skipped))
				}
				if done.Err != nil {
					msg += "\nThe backend reported an error — see the log."
				}
				msg += "\nLog: ~/.config/audio-plugin-manager/prefix-temp-cleanup.log"
				m.confirm = tuikit.NewConfirm(msg, "See log", "OK")
				m.replace(scrRunnerSuccessConfirm)
			case scrUninstalling, scrMoving:
				if done.Err == nil {
					m.confirm = tuikit.NewConfirm("Success! The step completed without errors.", "See log", "OK")
				} else {
					m.confirm = tuikit.NewConfirm(
						"The step failed or was aborted — nothing was installed or changed.\nSee the log for details.",
						"See log", "OK")
				}
				m.push(scrRunnerSuccessConfirm)
			case scrPrefixBackupRunning:
				if done.Err == nil {
					if m.backupAction == "restore" {
						m.toast, _ = m.toast.SetOK("snapshot restored — previous files kept as *.before-restore")
						m.pop()
					} else {
						m.toast, _ = m.toast.SetOK("prefix snapshot created")
						m.nav = []screen{scrMain, scrVstMenu, scrPrefixBackups}
					}
					m.loading = true
					return m, tea.Batch(fetchStatus(), fetchBackupList())
				}
				m.toast, _ = m.toast.SetErr("snapshot step failed or was cancelled — nothing changed")
				if m.backupAction == "restore" {
					m.pop()
					return m, m.enterCmd()
				}
				m.pop()
				return m, m.enterCmd()
			case scrWizardDaw:
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetOK("wizard complete — plugins use the standard system folders")
				return m, m.enterCmd()
			}
		}
		return m, cmd

	case reconcileResultMsg:
		if msg.err != nil {
			m.info = tuikit.NewInfo("Could not track the plugins:\n\n" + msg.err.Error() +
				"\n\nThe backend command failed. Run this to see it yourself:\n\n  ~/.local/bin/mosquito-audio-plugin-manager-actions add-orphan <value>").SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(msg.ok)
		return m, fetchStatus()
	}

	return m.updateScreen(msg)
}
