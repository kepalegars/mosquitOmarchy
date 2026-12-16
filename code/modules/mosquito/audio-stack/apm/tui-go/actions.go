package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"

	tuikit "mosquitomarchy.local/tui-kit"
)

func actionsBin() string {
	exe, err := os.Executable()
	if err == nil {
		cand := filepath.Join(filepath.Dir(exe), "mosquito-audio-plugin-manager-actions")
		if _, statErr := os.Stat(cand); statErr == nil {
			return cand
		}
	}
	return "mosquito-audio-plugin-manager-actions"
}

func runQuickStdin(stdin string, args ...string) ([]byte, error) {
	cmd := exec.Command(actionsBin(), args...)
	cmd.Stdin = strings.NewReader(stdin)
	var out, errb bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &errb
	if err := cmd.Run(); err != nil {
		if errb.Len() > 0 {
			return nil, errAction{msg: errb.String()}
		}
		return nil, err
	}
	return out.Bytes(), nil
}

func runQuick(args ...string) ([]byte, error) {
	cmd := exec.Command(actionsBin(), args...)
	var out, errb bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &errb
	if err := cmd.Run(); err != nil {
		if errb.Len() > 0 {
			return nil, errAction{msg: errb.String()}
		}
		return nil, err
	}
	return out.Bytes(), nil
}

type errAction struct{ msg string }

func (e errAction) Error() string { return e.msg }

type Item struct {
	Display string `json:"display"`
	Value   string `json:"value"`
	Kind    string `json:"kind"`
	Parent  string `json:"parent"`
	Formats string `json:"formats"`
	Group   string `json:"group"`
	Folder  string `json:"folder"`
	Crashes int    `json:"crashes"`
}

func (i Item) FormatSuffix() string { return formatSuffix(i.Formats) }

func formatSuffix(formats string) string {
	if formats == "" {
		return ""
	}
	parts := strings.Split(formats, ",")
	short := make([]string, 0, len(parts))
	for _, f := range parts {
		switch strings.TrimSpace(f) {
		case "vst2":
			short = append(short, "v2")
		case "vst3":
			short = append(short, "v3")
		case "clap":
			short = append(short, "clap")
		case "":
			continue
		default:
			short = append(short, f)
		}
	}
	if len(short) == 0 {
		return ""
	}
	return "  [" + strings.Join(short, " ") + "]"
}

func crashSuffix(n int) string {
	if n <= 0 {
		return ""
	}
	return fmt.Sprintf("  %d %s", n, plural(n, "crash", "crashes"))
}

type PrefixItem struct {
	Path  string `json:"path"`
	Label string `json:"label"`
}

type PrefixedPlugin struct {
	Display string `json:"display"`
	Key     string `json:"key"`
	Prefix  string `json:"prefix"`
}

type ExecToggleItem struct {
	Display string `json:"display"`
	Value   string `json:"value"`
	Shown   bool   `json:"shown"`
	Manager bool   `json:"manager"`
	Missing bool   `json:"missing"`
}

type PluginItem struct {
	Display  string `json:"display"`
	Value    string `json:"value"`
	Origin   string `json:"origin"`
	Format   string `json:"format"`
	Enabled  bool   `json:"enabled"`
	Kind     string `json:"kind"`
	Parent   string `json:"parent"`
	Group    string `json:"group"`
	Vendor   string `json:"vendor"`
	Formats  string `json:"formats"`
	Variants string `json:"variants"`
	Crashes  int    `json:"crashes"`
}

func (p PluginItem) AllValues() []string {
	seen := map[string]bool{}
	var out []string
	add := func(v string) {
		v = strings.TrimSpace(v)
		if v == "" || seen[v] {
			return
		}
		seen[v] = true
		out = append(out, v)
	}
	add(p.Value)
	for _, v := range strings.Split(p.Variants, ";") {
		add(v)
	}
	return out
}

type Status struct {
	AutoFixOn              bool     `json:"auto_fix_on"`
	FixPromptOn            bool     `json:"fix_prompt_on"`
	FilePicker             string   `json:"file_picker"`
	PluginWinHandler       string   `json:"plugin_win_handler"`
	WineRuntime            string   `json:"wine_runtime"`
	SuperfileInstalled     bool     `json:"superfile_installed"`
	HideVst2               bool     `json:"hide_vst2"`
	Hide32Bit              bool     `json:"hide_32bit"`
	SortMode               string   `json:"sort_mode"`
	DownloadsDir           string   `json:"downloads_dir"`
	WizardDone             bool     `json:"wizard_done"`
	QuarantineEntries      int      `json:"quarantine_entries"`
	QuarantineSnapshots    int      `json:"quarantine_prefix_snapshots"`
	DefaultPrefix          string   `json:"default_prefix"`
	DefaultPrefixSet       string   `json:"default_prefix_set"`
	AutoGuiInput           bool     `json:"auto_gui_input"`
	DriveAliases           int      `json:"drive_aliases"`
	DriveAliasBlocked      int      `json:"drive_alias_blocked"`
	DriveAliasBlockedNames string   `json:"drive_alias_blocked_names"`
	BackupKeep             int      `json:"backup_keep"`
	BackupCompression      string   `json:"backup_compression"`
	BackupScope            string   `json:"backup_scope"`
	BackupBeforeInstall    bool     `json:"backup_before_install"`
	BackupBeforeUninstall  bool     `json:"backup_before_uninstall"`
	CrashLogOn             bool     `json:"crash_log_on"`
	CrashLogSize           int64    `json:"crash_log_size"`
	StatePrefixes          []string `json:"state_prefixes"`
	PrefixBackupCount      int      `json:"prefix_backup_count"`
	PrefixHasDriveC        bool     `json:"prefix_has_drive_c"`
}

type statusMsg struct {
	status Status
	err    error
	skip   bool
}
type itemsMsg struct {
	kind  string
	items []Item
	err   error
}
type prefixesMsg struct {
	items []PrefixItem
	err   error
}
type BackupEntry struct {
	Archive string `json:"archive"`
	Prefix  string `json:"prefix"`
	Label   string `json:"label"`
	Date    string `json:"date"`
	Scope   string `json:"scope"`
	Bytes   int64  `json:"bytes"`
	Entries int    `json:"entries"`
}
type backupListMsg struct {
	items []BackupEntry
	err   error
}
type backupEstimateMsg struct {
	entries  int
	selected int64
	prefix   int64
	excluded int64
	scope    string
	err      error
}
type backupLogMsg struct {
	archive string
	text    string
	err     error
}
type prefixedPluginsMsg struct {
	items []PrefixedPlugin
	err   error
}
type execToggleMsg struct {
	items []ExecToggleItem
	err   error
}
type textMsg struct {
	kind string
	text string
	err  error
}
type pathMsg struct {
	kind string
	path string
	err  error
}
type actionOKMsg struct{ what string }
type actionErrMsg struct{ err error }

type installFixesCheckMsgVendor struct{}

type pluginListMsg struct {
	items []PluginItem
	mode  string
	err   error
}

type pluginSaveDoneMsg struct {
	what string
	err  error
}

func decodeJSONLines[T any](out []byte) ([]T, error) {
	var items []T
	sc := bufio.NewScanner(bytes.NewReader(out))
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	for sc.Scan() {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var t T
		if err := json.Unmarshal(line, &t); err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	return items, sc.Err()
}

func fetchStatus() tea.Cmd {
	return fetchStatusMsg
}

func fetchPluginFolders(kind string) tea.Cmd {
	page := "plugins"
	if kind == "uninstall" {
		page = "uninstall"
	}
	return func() tea.Msg {
		out, err := runQuick("page", page, "list-plugin-folders")
		if err != nil {
			return itemsMsg{kind: kind, err: err}
		}
		items, err := decodeJSONLines[Item](out)
		return itemsMsg{kind: kind, items: items, err: err}
	}
}

func fetchItems(kind string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return itemsMsg{kind: kind, err: err}
		}
		items, err := decodeJSONLines[Item](out)
		return itemsMsg{kind: kind, items: items, err: err}
	}
}

func fetchPrefixes() tea.Cmd {
	return prefixListCmd("")
}

func fetchBackupList() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("prefix-backup-list")
		if err != nil {
			return backupListMsg{err: err}
		}
		items, err := decodeJSONLines[BackupEntry](out)
		return backupListMsg{items: items, err: err}
	}
}

func fetchBackupEstimate(prefix, scope, label string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("prefix-backup-label-check", prefix, label); err != nil {
			return backupEstimateMsg{err: err}
		}
		out, err := runQuick("prefix-backup-estimate", prefix, scope)
		if err != nil {
			return backupEstimateMsg{err: err}
		}
		var e struct {
			Entries       int    `json:"entries"`
			SelectedBytes int64  `json:"selected_bytes"`
			PrefixBytes   int64  `json:"prefix_bytes"`
			ExcludedBytes int64  `json:"excluded_bytes"`
			Scope         string `json:"scope"`
		}
		if err := json.Unmarshal(out, &e); err != nil {
			return backupEstimateMsg{err: err}
		}
		return backupEstimateMsg{entries: e.Entries, selected: e.SelectedBytes,
			prefix: e.PrefixBytes, excluded: e.ExcludedBytes, scope: e.Scope}
	}
}

func fetchBackupLog(archive string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("prefix-backup-log", archive)
		return backupLogMsg{archive: archive, text: string(out), err: err}
	}
}

func deleteBackupAndRefetch(archive string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("prefix-backup-delete", archive); err != nil {
			return backupListMsg{err: err}
		}
		return fetchBackupList()()
	}
}

func prefixListCmd(installer string) tea.Cmd {
	return func() tea.Msg {
		args := []string{"list-prefixes"}
		if installer != "" {
			args = append(args, installer)
		}
		out, err := runQuick(args...)
		if err != nil {
			return prefixesMsg{err: err}
		}
		items, err := decodeJSONLines[PrefixItem](out)
		return prefixesMsg{items: items, err: err}
	}
}

func fetchPrefixedPlugins() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-prefixed-plugins")
		if err != nil {
			return prefixedPluginsMsg{err: err}
		}
		items, err := decodeJSONLines[PrefixedPlugin](out)
		return prefixedPluginsMsg{items: items, err: err}
	}
}

func fetchExecToggle() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-executables-toggle")
		if err != nil {
			return execToggleMsg{err: err}
		}
		items, err := decodeJSONLines[ExecToggleItem](out)
		return execToggleMsg{items: items, err: err}
	}
}

func fetchText(kind string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return textMsg{kind: kind, err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return textMsg{kind: kind, err: fmt.Errorf("%s: no output", args[0])}
		}
		var v struct {
			Text string `json:"text"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return textMsg{kind: kind, err: fmt.Errorf("%s: %w", args[0], err)}
		}
		return textMsg{kind: kind, text: v.Text}
	}
}

func fetchPath(kind string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return pathMsg{kind: kind, err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return pathMsg{kind: kind, err: fmt.Errorf("%s: no output", args[0])}
		}
		var v struct {
			Path string `json:"path"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return pathMsg{kind: kind, err: fmt.Errorf("%s: %w", args[0], err)}
		}
		return pathMsg{kind: kind, path: v.Path}
	}
}

func adoptPluginsCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("adopt-plugins")
		if err != nil {
			return adoptPluginsMsg{err: err}
		}
		var v struct {
			Registered int `json:"registered"`
		}
		if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
			return adoptPluginsMsg{err: err}
		}
		return adoptPluginsMsg{n: v.Registered}
	}
}

type adoptPluginsMsg struct {
	n   int
	err error
}

func existingDirOrHome(dir string) string {
	if dir != "" {
		if st, err := os.Stat(dir); err == nil && st.IsDir() {
			return dir
		}
	}
	home, _ := os.UserHomeDir()
	return home
}

func pickFileViaSuperfileEmbedded(startDir string) tea.Cmd {
	tmp, err := os.CreateTemp("", "audio-plugin-manager-pick-*")
	if err != nil {
		return func() tea.Msg { return pathMsg{kind: "pick-file", err: err} }
	}
	tmpPath := tmp.Name()
	tmp.Close()
	os.Remove(tmpPath)
	startDir = existingDirOrHome(startDir)
	cmd := exec.Command("spf", "--chooser-file", tmpPath, startDir)
	return tea.ExecProcess(cmd, func(err error) tea.Msg {
		defer os.Remove(tmpPath)
		if err != nil {
			return pathMsg{kind: "pick-file", err: err}
		}
		data, rerr := os.ReadFile(tmpPath)
		if rerr != nil || len(bytes.TrimSpace(data)) == 0 {
			return pathMsg{kind: "pick-file"}
		}
		return pathMsg{kind: "pick-file", path: strings.TrimSpace(string(data))}
	})
}

func pickFileViaSuperfileEmbeddedInPrefix(prefix string) tea.Cmd {
	start := ""
	if prefix != "" {
		start = filepath.Join(prefix, "drive_c")
		if st, err := os.Stat(start); err != nil || !st.IsDir() {
			start = prefix
		}
	}
	if start == "" {
		home, _ := os.UserHomeDir()
		start = home
	}
	return pickFileViaSuperfileEmbedded(start)
}

type reconcileMissingMsg struct {
	labels []string
	keys   []string
}

func reconcileMissingCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("reconcile-missing")
		if err != nil {
			return reconcileMissingMsg{}
		}
		type row struct {
			Key   string `json:"key"`
			Label string `json:"label"`
		}
		rows, _ := decodeJSONLines[row](out)
		labels := make([]string, len(rows))
		keys := make([]string, len(rows))
		for i, r := range rows {
			labels[i] = r.Label
			keys[i] = r.Key
		}
		return reconcileMissingMsg{labels: labels, keys: keys}
	}
}

type reconcileOrphansMsg struct{ items []Item }

func reconcileOrphansCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("reconcile-orphans")
		if err != nil {
			return reconcileOrphansMsg{}
		}
		items, _ := decodeJSONLines[Item](out)
		return reconcileOrphansMsg{items: items}
	}
}

type rescanMsg struct {
	gen    int
	labels []string
	keys   []string
	items  []Item
}

type scanTickMsg struct{}

func scanTickCmd() tea.Cmd {
	return tea.Tick(120*time.Millisecond, func(time.Time) tea.Msg {
		return scanTickMsg{}
	})
}

func rescanCmd(gen int) tea.Cmd {
	return func() tea.Msg {
		var labels, keys []string
		if out, err := runQuick("reconcile-missing"); err == nil {
			type row struct {
				Key   string `json:"key"`
				Label string `json:"label"`
			}
			rows, _ := decodeJSONLines[row](out)
			for _, r := range rows {
				labels = append(labels, r.Label)
				keys = append(keys, r.Key)
			}
		}
		var items []Item
		if out, err := runQuick("reconcile-orphans"); err == nil {
			items, _ = decodeJSONLines[Item](out)
		}
		return rescanMsg{gen: gen, labels: labels, keys: keys, items: items}
	}
}

type cleanupReport struct {
	Kept       []string `json:"kept"`
	Registered []string `json:"registered"`
	Desktops   []string `json:"desktops"`
	Deduped    []string `json:"deduped"`
}

type cleanupMsg struct {
	report cleanupReport
	err    error
}

func cleanupCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("cleanup")
		if err != nil {
			return cleanupMsg{err: err}
		}
		var report cleanupReport
		lines := bytes.Split(bytes.TrimSpace(out), []byte{'\n'})
		if n := len(lines); n > 0 {
			_ = json.Unmarshal(bytes.TrimSpace(lines[n-1]), &report)
		}
		return cleanupMsg{report: report}
	}
}

type driveAliasRemoved struct {
	Prefix string `json:"prefix"`
	Link   string `json:"link"`
	Target string `json:"target"`
	Reason string `json:"reason"`
}

type driveAliasSkipped struct {
	Prefix  string `json:"prefix"`
	Pending int    `json:"pending"`
	Reason  string `json:"reason"`
}

type driveCleanupReport struct {
	Removed []driveAliasRemoved `json:"removed"`
	Count   int                 `json:"count"`
	Skipped []driveAliasSkipped `json:"skipped"`
}

type driveCleanupMsg struct {
	report driveCleanupReport
	err    error
}

func driveCleanupCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("cleanup-drive-aliases")
		if err != nil {
			return driveCleanupMsg{err: err}
		}
		var report driveCleanupReport
		lines := bytes.Split(bytes.TrimSpace(out), []byte{'\n'})
		if n := len(lines); n > 0 {
			_ = json.Unmarshal(bytes.TrimSpace(lines[n-1]), &report)
		}
		return driveCleanupMsg{report: report}
	}
}

type prefixTempEntry struct {
	Prefix string `json:"prefix"`
	Count  int    `json:"count"`
}

type prefixTempsReport struct {
	Removed []prefixTempEntry   `json:"removed"`
	Count   int                 `json:"count"`
	Skipped []driveAliasSkipped `json:"skipped"`
}

type quarantineDirReport struct {
	Dir     string `json:"dir"`
	Removed int    `json:"removed"`
	Bytes   int64  `json:"bytes"`
}

type quarantineReport struct {
	Dirs []quarantineDirReport `json:"dirs"`
}

type quarantineClearMsg struct {
	report quarantineReport
	out    []byte
	err    error
}

func quarantineClearCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("empty-quarantine")
		if err != nil {
			return quarantineClearMsg{err: err}
		}
		var report quarantineReport
		lines := bytes.Split(bytes.TrimSpace(out), []byte{'\n'})
		if n := len(lines); n > 0 {
			_ = json.Unmarshal(bytes.TrimSpace(lines[n-1]), &report)
		}
		return quarantineClearMsg{report: report, out: out}
	}
}

func humanBytes(n int64) string {
	const unit = 1024
	if n < unit {
		return strconv.FormatInt(n, 10) + " B"
	}
	div, exp := int64(unit), 0
	for m := n / unit; m >= unit; m /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %cB", float64(n)/float64(div), "KMGTPE"[exp])
}

type reconcileDoneMsg struct {
	what string
	err  error
}

func removeMissingCmd(what string, keys []string) tea.Cmd {
	return func() tea.Msg {
		args := append([]string{"remove-missing"}, keys...)
		if _, err := runQuick(args...); err != nil {
			return reconcileDoneMsg{err: err}
		}
		return reconcileDoneMsg{what: what}
	}
}

func toggleExecAndRefetch(exe string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("toggle-executable", exe)
		out, err := runQuick("list-executables-toggle")
		if err != nil {
			return execToggleMsg{err: err}
		}
		items, _ := decodeJSONLines[ExecToggleItem](out)
		return execToggleMsg{items: items}
	}
}

type reconcileResultMsg struct {
	ok  string
	err error
}

func addOrphans(files []string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(append([]string{"add-orphan"}, files...)...)
		if err != nil {
			return reconcileResultMsg{err: err}
		}
		what := strings.TrimSpace(string(out))
		if what == "" {
			what = fmt.Sprintf("tracked %d plugin(s)", len(files))
		}
		return reconcileResultMsg{ok: what}
	}
}

func setFilePickerAndRefetch(mode string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("set-file-picker", mode)
		return fetchStatusMsg()
	}
}

func setDownloadsDirAndRefetch(dir string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("set-downloads-dir", dir)
		return fetchStatusMsg()
	}
}

func setDefaultPrefixAndRefetch(prefix string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("set-default-prefix", prefix)
		return fetchStatusMsg()
	}
}

func setWineRuntimeAndRefetch(runtime string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("set-wine-runtime", runtime)
		return fetchStatusMsg()
	}
}

func yesNo(on bool) string {
	if on {
		return "yes"
	}
	return "no"
}

func setBackupPrefAndRefetch(action, value string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick(action, value)
		return fetchStatusMsg()
	}
}

func pickFolderCmd(kind, title, start string) tea.Cmd {
	return fetchPath(kind, "pick-folder", title, start)
}

func toggleHideVst2AndRefetch() tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("toggle-hide-vst2")
		return fetchStatusMsg()
	}
}

func toggleHide32BitAndRefetch() tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("toggle-hide-32bit")
		return fetchStatusMsg()
	}
}

func setCrashLogAndRefetch(on bool) tea.Cmd {
	return func() tea.Msg {
		mode := "off"
		if on {
			mode = "on"
		}
		_, _ = runQuick("set-crash-log", mode)
		return fetchStatusMsg()
	}
}

type crashClearedMsg struct{ err error }

func clearCrashLogCmd() tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("crash-clear-log"); err != nil {
			return crashClearedMsg{err: err}
		}
		return crashClearedMsg{}
	}
}

func fetchStatusMsg() tea.Msg {
	out, err := runQuick("status-json")
	if err != nil {
		return statusMsg{err: err}
	}
	if len(bytes.TrimSpace(out)) == 0 {
		return statusMsg{skip: true}
	}
	var s Status
	if err := json.Unmarshal(out, &s); err != nil {
		return statusMsg{err: fmt.Errorf("status-json: %w", err)}
	}
	return statusMsg{status: s}
}

func nativeInstallCmd(path string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("install-native-plugin", path)
		if err != nil {
			return actionErrMsg{err: err}
		}
		var v struct {
			Path  string   `json:"path"`
			Paths []string `json:"paths"`
		}
		_ = json.Unmarshal(out, &v)
		if len(v.Paths) > 1 {
			return actionOKMsg{what: fmt.Sprintf("%d plugins installed", len(v.Paths))}
		}
		return actionOKMsg{what: "plugin installed: " + filepath.Base(v.Path)}
	}
}

func fetchAllPlugins() tea.Cmd {
	return fetchAllPluginsFor("plugins")
}

func fetchAllPluginsFor(page string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("page", page, "list-plugin-folders")
		if err != nil {
			return pluginListMsg{err: err}
		}
		items, err := decodeJSONLines[PluginItem](out)
		return pluginListMsg{items: items, err: err}
	}
}

type manageStandalonesMsg struct {
	items []ExecToggleItem
	err   error
}

func fetchManageStandalones() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-managers")
		if err != nil {
			return manageStandalonesMsg{err: err}
		}
		managers, _ := decodeJSONLines[ExecToggleItem](out)
		out2, err2 := runQuick("list-standalones-detailed")
		if err2 != nil {
			return manageStandalonesMsg{err: err2}
		}
		items, _ := decodeJSONLines[ExecToggleItem](out2)
		for _, m := range managers {
			items = append(items, m)
		}
		return manageStandalonesMsg{items: items}
	}
}

func forgetStandaloneCmd(exe string) tea.Cmd {
	return func() tea.Msg {
		_, err := runQuick("forget-standalone", exe)
		return manageStandalonesMsg{items: nil, err: err}
	}
}

func (m model) installIsKnownManager() bool {
	if !isManagerInstallerPath(m.installFile) {
		return false
	}
	vendor := managerVendorOf(m.installFile)
	if vendor == "" {
		return false
	}
	out, err := runQuick("manager-installed", vendor)
	if err != nil {
		return false
	}
	return strings.TrimSpace(string(out)) == "yes"
}

func isManagerInstallerPath(path string) bool {
	p := strings.ToLower(baseName(path))
	return strings.Contains(p, "kilohearts") || strings.Contains(p, "collective")
}

func managerVendorOf(path string) string {
	stem := strings.TrimSuffix(baseName(path), ".exe")
	stem = strings.TrimSuffix(stem, " Installer")
	return strings.ToLower(stem)
}

func cycleSortForPage(page string) tea.Cmd {
	return func() tea.Msg {
		cur := ""
		if out, err := runQuick("get-sort", page); err == nil {
			cur = strings.TrimSpace(string(out))
		}
		next := stepSortModeFor(page, cur, 1)
		_, _ = runQuick("set-sort-for-page", page, next)
		out, err := runQuick("page", page, "list-plugin-folders")
		if err != nil {
			return pluginListMsg{err: err, mode: next}
		}
		items, err := decodeJSONLines[PluginItem](out)
		return pluginListMsg{items: items, mode: next, err: err}
	}
}

func cycleSortCmd(mode string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("set-sort-and-list", mode); err != nil {
			return pluginListMsg{err: err, mode: mode}
		}
		out, err := runQuick("list-plugin-folders")
		if err != nil {
			return pluginListMsg{err: err, mode: mode}
		}
		items, err := decodeJSONLines[PluginItem](out)
		return pluginListMsg{items: items, mode: mode, err: err}
	}
}

func targetKindPath(value string) (kind, path string) {
	switch {
	case strings.HasPrefix(value, "vst:"):
		rest := strings.TrimPrefix(value, "vst:")
		if i := strings.IndexByte(rest, ':'); i >= 0 {
			return "vst", rest[i+1:]
		}
		return "vst", rest
	case strings.HasPrefix(value, "native:"):
		return "native", strings.TrimPrefix(value, "native:")
	}
	return "", value
}

func pluginPathOf(value string) string {
	_, path := targetKindPath(value)
	return path
}

func pluginStemOf(value string) string {
	p := value
	switch {
	case strings.HasPrefix(p, "vst:"):
		p = strings.TrimPrefix(p, "vst:")
		if i := strings.IndexByte(p, ':'); i >= 0 {
			p = p[i+1:]
		}
	case strings.HasPrefix(p, "native:"):
		p = strings.TrimPrefix(p, "native:")
	case strings.HasPrefix(p, "win:"):
		p = strings.TrimPrefix(p, "win:")
	}
	if i := strings.LastIndexByte(p, '/'); i >= 0 {
		p = p[i+1:]
	}
	if i := strings.IndexByte(p, '.'); i >= 0 {
		p = p[:i]
	}
	return p
}

type appliedFixPluginsMsg struct {
	plugins map[string]bool
	err     error
}

func fetchAppliedFixPlugins() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-applied-fix-plugins")
		if err != nil {
			return appliedFixPluginsMsg{err: err}
		}
		rows, err := decodeJSONLines[struct {
			Plugin string `json:"plugin"`
		}](out)
		if err != nil {
			return appliedFixPluginsMsg{err: err}
		}
		set := map[string]bool{}
		for _, r := range rows {
			if r.Plugin != "" {
				set[r.Plugin] = true
			}
		}
		return appliedFixPluginsMsg{plugins: set}
	}
}

func saveHiddenChangesCmd(targets []string) tea.Cmd {
	return func() tea.Msg {
		var errs []string
		for _, v := range targets {
			kind, path := targetKindPath(v)
			var err error
			switch kind {
			case "vst":
				_, err = runQuick("toggle-vst-hidden", path)
			case "native":
				_, err = runQuick("toggle-native-plugin", path)
			}
			if err != nil {
				errs = append(errs, err.Error())
			}
		}
		if len(errs) > 0 {
			return pluginSaveDoneMsg{err: fmt.Errorf("%s", strings.Join(errs, "; "))}
		}
		return pluginSaveDoneMsg{what: fmt.Sprintf("%d plugin(s) updated", len(targets))}
	}
}

func runFireAndForget(what string, args ...string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick(args...); err != nil {
			return actionErrMsg{err: err}
		}
		return actionOKMsg{what: what}
	}
}

type PrefixExe struct {
	Path    string `json:"path"`
	Display string `json:"display"`
	Rel     string `json:"rel"`
}

type prefixExesMsg struct {
	prefix string
	items  []PrefixExe
	err    error
}

func fetchPrefixExes(prefix string) tea.Cmd {
	return func() tea.Msg {
		var args []string
		if prefix != "" {
			args = append(args, prefix)
		}
		out, err := runQuick(append([]string{"list-execs-in-prefix"}, args...)...)
		if err != nil {
			return prefixExesMsg{err: err}
		}
		items, err := decodeJSONLines[PrefixExe](out)
		return prefixExesMsg{prefix: prefix, items: items, err: err}
	}
}

func launchExeCmd(prefix, exe string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("launch-exe", prefix, exe); err != nil {
			return actionErrMsg{err: err}
		}
		return actionOKMsg{what: "launched " + exe}
	}
}

func setPluginHandlerCmd(mode string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("set-plugin-handler", mode); err != nil {
			return handlerErrMsg{err}
		}
		return pluginHandlerOKMsg{handler: mode}
	}
}

func togglePluginHandlerTarget(current string) string {
	if current == "classic" {
		return "hyprland"
	}
	return "classic"
}

type pluginHandlerOKMsg struct{ handler string }

type FixItem struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	Scope       string `json:"scope"`
	Description string `json:"description"`
	Category    string `json:"category"`
	Plugin      string `json:"plugin"`
	Applied     bool   `json:"applied"`
	Vst         string `json:"vst"`

	AppliedTo  []string
	Candidates int
}

func (it FixItem) IsPartial() bool {
	if it.Scope == "global" {
		return false
	}
	return it.Candidates > 1 && len(it.AppliedTo) > 0 && len(it.AppliedTo) < it.Candidates
}

func (it FixItem) IsGlobalApplied(globalApplied map[string]bool) bool {
	if it.Scope != "global" {
		return false
	}
	return globalApplied[it.ID]
}

type fixesMsg struct {
	plugin        string
	vendor        string
	items         []FixItem
	vendorPlugins []string
	err           error
}

type fixesDoneMsg struct{ what string }

type appliedGlobalFixesMsg struct {
	applied map[string]bool
	err     error
}

func fetchAppliedGlobalFixes() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-applied-global-fixes")
		if err != nil {
			return appliedGlobalFixesMsg{err: err}
		}
		rows, err := decodeJSONLines[struct {
			ID      string `json:"id"`
			Applied bool   `json:"applied"`
		}](out)
		if err != nil {
			return appliedGlobalFixesMsg{err: err}
		}
		set := map[string]bool{}
		for _, r := range rows {
			if r.ID != "" {
				set[r.ID] = r.Applied
			}
		}
		return appliedGlobalFixesMsg{applied: set}
	}
}

func fetchPluginFixes(plugin string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-plugin-fixes", plugin)
		if err != nil {
			return fixesMsg{plugin: plugin, err: err}
		}
		items, err := decodeJSONLines[FixItem](out)
		return fixesMsg{plugin: plugin, items: items, err: err}
	}
}

func fetchFixesForVendorCmd(vendor string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-vendor-plugins", vendor)
		if err != nil {
			return fixesMsg{vendor: vendor, err: err}
		}
		plugins, err := decodeJSONLines[PluginItem](out)
		if err != nil {
			return fixesMsg{vendor: vendor, err: err}
		}
		byID := map[string]FixItem{}
		appliedTo := map[string][]string{}
		reach := map[string]int{}
		var order []string
		var anyErr error
		var names []string
		for _, p := range plugins {
			name := pluginStemOf(p.Value)
			if name != "" {
				names = append(names, name)
			}
			raw, e := runQuick("list-plugin-fixes", p.Value)
			if e != nil {
				if anyErr == nil {
					anyErr = e
				}
				continue
			}
			items, e := decodeJSONLines[FixItem](raw)
			if e != nil {
				continue
			}
			for _, it := range items {
				reach[it.ID]++
				if it.Applied {
					appliedTo[it.ID] = append(appliedTo[it.ID], name)
				}
				prev, seen := byID[it.ID]
				if !seen {
					order = append(order, it.ID)
					byID[it.ID] = it
					continue
				}
				if it.Applied {
					prev.Applied = true
					byID[it.ID] = prev
				}
			}
		}
		out2 := make([]FixItem, 0, len(order))
		for _, id := range order {
			it := byID[id]
			it.AppliedTo = appliedTo[id]
			it.Candidates = reach[id]
			out2 = append(out2, it)
		}
		return fixesMsg{vendor: vendor, items: out2, vendorPlugins: names, err: anyErr}
	}
}

type installFixesCheckMsg struct {
	plugin     string
	items      []FixItem
	vendor     string
	autoFix    bool
	fixPrompt  bool
	known      bool
	pluginName string
	err        error
}

func fixPrefsCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("get-fix-prefs")
		if err != nil {
			return fixPrefsMsg{}
		}
		var v struct {
			AutoFix   string `json:"auto_fix"`
			FixPrompt string `json:"fix_prompt"`
		}
		_ = json.Unmarshal(bytes.TrimSpace(out), &v)
		return fixPrefsMsg{autoFix: v.AutoFix != "no", fixPrompt: v.FixPrompt != "no"}
	}
}

type fixPrefsMsg struct {
	autoFix, fixPrompt, autoGuiInput bool
}

func setFixPrefCmd(key string, on bool) tea.Cmd {
	return func() tea.Msg {
		v := "no"
		if on {
			v = "yes"
		}
		if _, err := runQuick("set-fix-prefs", key, v); err != nil {
			return fixPrefsMsg{autoFix: true, fixPrompt: true, autoGuiInput: true}
		}
		out, err := runQuick("get-fix-prefs")
		if err != nil {
			return fixPrefsMsg{autoFix: on, fixPrompt: true, autoGuiInput: on}
		}
		var p struct {
			AutoFix      string `json:"auto_fix"`
			FixPrompt    string `json:"fix_prompt"`
			AutoGuiInput string `json:"auto_gui_input"`
		}
		_ = json.Unmarshal(bytes.TrimSpace(out), &p)
		return fixPrefsMsg{
			autoFix:      p.AutoFix != "no",
			fixPrompt:    p.FixPrompt != "no",
			autoGuiInput: p.AutoGuiInput != "no",
		}
	}
}

func pluginVendorCmd(plugin string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("plugin-vendor", plugin)
		if err != nil {
			return installFixesCheckMsg{plugin: plugin, err: err}
		}
		return installFixesCheckMsg{plugin: plugin, vendor: strings.TrimSpace(string(out))}
	}
}

func checkInstallFixesCmd(plugin string) tea.Cmd {
	return func() tea.Msg {
		vendor := strings.TrimSpace(mustRun("plugin-vendor", plugin))
		out, err := runQuick("list-plugin-fixes", plugin)
		if err != nil {
			return installFixesCheckMsg{plugin: plugin, vendor: vendor, err: err}
		}
		items, err := decodeJSONLines[FixItem](out)
		autoFix, fixPrompt := true, true
		if out, e := runQuick("get-fix-prefs"); e == nil {
			var v struct {
				AutoFix   string `json:"auto_fix"`
				FixPrompt string `json:"fix_prompt"`
			}
			if json.Unmarshal(bytes.TrimSpace(out), &v) == nil {
				autoFix = v.AutoFix != "no"
				fixPrompt = v.FixPrompt != "no"
			}
		}
		known := strings.TrimSpace(mustRun("is-known-plugin", plugin)) != ""
		name := baseName(pluginPathOf(plugin))
		if out, e := runQuick("known-plugin-name", plugin); e == nil {
			if n := strings.TrimSpace(string(out)); n != "" {
				name = n
			}
		}
		return installFixesCheckMsg{plugin: plugin, vendor: vendor, items: items,
			autoFix: autoFix, fixPrompt: fixPrompt, known: known,
			pluginName: name, err: err}
	}
}

func mustRun(args ...string) string {
	out, err := runQuick(args...)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

const installedPluginValueMarker = "installed-plugin: "

func installedPluginValue(output string) string {
	for _, line := range strings.Split(output, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, installedPluginValueMarker) {
			return strings.TrimSpace(strings.TrimPrefix(line, installedPluginValueMarker))
		}
	}
	return ""
}

func installedManagerValue(output string) string {
	for _, line := range strings.Split(output, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "installed-manager:") {
			return strings.TrimSpace(strings.TrimPrefix(line, "installed-manager:"))
		}
	}
	return ""
}

type folderOpenedMsg struct {
	what string
	err  error
}

func openFolderCmd(value string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("open-folder", value)
		if err != nil {
			return folderOpenedMsg{err: err}
		}
		what := strings.TrimSpace(string(out))
		if what == "" {
			what = "opened folder"
		}
		return folderOpenedMsg{what: what}
	}
}

type handlerErrMsg struct{ err error }

type afterInstallFixesMsg struct {
	carry installFixesCheckMsg
	err   error
}

func reapplyAppliedFixesCmd(vendor, plugin string, fixIDs []string) tea.Cmd {
	return func() tea.Msg {
		known := strings.TrimSpace(mustRun("is-known-plugin", plugin)) != ""
		name := baseName(pluginPathOf(plugin))
		if out, e := runQuick("known-plugin-name", plugin); e == nil {
			if n := strings.TrimSpace(string(out)); n != "" {
				name = n
			}
		}
		carry := installFixesCheckMsg{plugin: plugin, vendor: vendor, autoFix: true,
			fixPrompt: true, known: known, pluginName: name}
		if len(fixIDs) == 0 {
			return afterInstallFixesMsg{carry: carry}
		}
		var err error
		if vendor != "" {
			_, err = runQuick(append([]string{"apply-fixes-vendor", vendor}, fixIDs...)...)
		} else {
			_, err = runQuick(append([]string{"apply-fixes", plugin}, fixIDs...)...)
		}
		return afterInstallFixesMsg{carry: carry, err: err}
	}
}

func (m model) installSuccessConfirm() tuikit.Confirm {
	return tuikit.NewConfirm("Success! The step completed without errors.", "See log", "Back")
}

func (m model) recommendedFixesConfirm() tuikit.Confirm {
	var b strings.Builder
	b.WriteString("Recommended fixes for " + m.fixPromptName + ":\n\n")
	for _, it := range m.installFixItems {
		if it.Scope == "plugin" && !it.Applied {
			b.WriteString("  • " + it.Title + "\n")
		}
	}
	if b.Len() == 0 {
		b.WriteString("  (none pending)")
	}
	b.WriteString("\n\nApply them now, or open the fixes page and decide there?")
	return tuikit.NewConfirm(b.String(), "See fixes page", "Auto apply").SetFocus(1)
}

const guiInputFixID = "wine_gui_input"

func pendingBeyondDefault(items []FixItem) []string {
	var out []string
	for _, it := range items {
		if it.Scope != "plugin" || it.Applied {
			continue
		}
		if it.ID == guiInputFixID {
			continue
		}
		out = append(out, it.ID)
	}
	return out
}

func (m model) afterInstallFixesPrompt(msg installFixesCheckMsg) (model, tea.Cmd) {
	if msg.err != nil {
		m.confirm = m.installSuccessConfirm()
		m.replace(scrRunnerSuccessConfirm)
		return m, nil
	}
	if !msg.fixPrompt {
		m.confirm = m.installSuccessConfirm()
		m.replace(scrRunnerSuccessConfirm)
		return m, nil
	}
	var toApply []string
	for _, it := range msg.items {
		if it.Scope == "plugin" && !it.Applied {
			toApply = append(toApply, it.ID)
		}
	}
	if len(pendingBeyondDefault(msg.items)) == 0 {
		m.confirm = m.installSuccessConfirm()
		m.replace(scrRunnerSuccessConfirm)
		return m, nil
	}

	name := msg.pluginName
	if name == "" {
		name = baseName(pluginPathOf(msg.plugin))
	}
	if !msg.known {
		m.confirm = m.installSuccessConfirm()
		m.replace(scrRunnerSuccessConfirm)
		return m, nil
	}
	m.fixPromptPlugin = msg.plugin
	m.fixPromptName = name
	m.installFixItems = msg.items
	m.installLog = m.runner.Output()
	m.confirm = tuikit.NewConfirm(
		name+" is part of the apm's plugin knowledge database, and has been noted as needing some fixes. Do you want to open the fixes page and apply them?",
		"Back", "Yes")
	m.replace(scrInstallFixesConfirm)
	return m, nil
}
