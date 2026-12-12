package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"

	tuikit "mosquitomarchy.local/tui-kit"
)

func actionsBin() string {
	exe, err := os.Executable()
	if err == nil {
		dir := filepath.Dir(exe)
		for _, cand := range []string{
			filepath.Join(dir, "mosquitomarchy-actions"),
			filepath.Join(dir, "..", "mosquitomarchy-actions"), // repo tests: go/ -> manager dir
		} {
			if _, statErr := os.Stat(cand); statErr == nil {
				return cand
			}
		}
	}
	return "mosquitomarchy-actions" // fall back to PATH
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

type StatusRec struct {
	Id       string `json:"id"`
	Label    string `json:"label"`
	State    string `json:"state"`
	Detail   string `json:"detail"`
	Category string `json:"category"`
	Excluded bool   `json:"excluded"`
}

type CatRec struct {
	Id    string `json:"id"`
	Label string `json:"label"`
}

func fetchMenuEntriesCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("menu-entries", "list")
		if err != nil {
			return menuEntriesMsg{err: err}
		}
		var rows []MenuEntryRec
		for _, line := range bytes.Split(bytes.TrimSpace(out), []byte("\n")) {
			if len(bytes.TrimSpace(line)) == 0 {
				continue
			}
			parts := strings.SplitN(string(line), "\t", 3)
			if len(parts) != 3 {
				continue
			}
			rows = append(rows, MenuEntryRec{Name: parts[0], Present: parts[1] == "true", Label: parts[2]})
		}
		return menuEntriesMsg{rows: rows}
	}
}

type menuEntriesMsg struct {
	rows []MenuEntryRec
	err  error
}

func fetchCrashNotifyCmd() tea.Cmd {
	return func() tea.Msg {
		return crashNotifyMsg{on: crashNotify()}
	}
}

type crashNotifyMsg struct{ on bool }

func crashNotifyApplyCmd(on bool) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("crash-notify", boolWord(on)); err != nil {
			return tuikit.ToggleOptionResultMsg{Value: crashNotifyValue, On: !on, Failed: true, Err: err}
		}
		return tuikit.ToggleOptionResultMsg{Value: crashNotifyValue, On: on}
	}
}

func boolWord(on bool) string {
	if on {
		return "on"
	}
	return "off"
}

type WebappBrowserRec struct {
	ID      string `json:"id"`
	Label   string `json:"label"`
	Current bool   `json:"current"`
}

func fetchWebappBrowsersCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("webapp-browsers", "list")
		if err != nil {
			return webappBrowsersMsg{err: err}
		}
		rows, err := decodeJSONLines[WebappBrowserRec](out)
		return webappBrowsersMsg{rows: rows, err: err}
	}
}

type webappBrowsersMsg struct {
	rows []WebappBrowserRec
	err  error
}

func webappBrowserSetCmd(id, label string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("webapp-browsers", "set", id); err != nil {
			return webappBrowserSetMsg{err: err}
		}
		return webappBrowserSetMsg{label: label}
	}
}

type webappBrowserSetMsg struct {
	label string
	err   error
}

func menuEntriesApplyCmd(name string, restore bool) tea.Cmd {
	verb := "strip"
	if restore {
		verb = "restore"
	}
	return func() tea.Msg {
		if _, err := runQuick("menu-entries", verb, name); err != nil {
			return menuEntriesMsg{err: err}
		}
		return menuEntriesMsg{}
	}
}

type PreinstallRec struct {
	Name      string `json:"name"`
	Label     string `json:"label"`
	Installed bool   `json:"installed"`
	Protected bool   `json:"protected"`
	Removable bool   `json:"removable"`
}

func fetchPreinstallsCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("preinstalls")
		if err != nil {
			return preinstallsMsg{err: err}
		}
		var rows []PreinstallRec
		for _, line := range bytes.Split(bytes.TrimSpace(out), []byte("\n")) {
			if len(bytes.TrimSpace(line)) == 0 {
				continue
			}
			var r PreinstallRec
			if err := json.Unmarshal(line, &r); err != nil {
				continue
			}
			rows = append(rows, r)
		}
		return preinstallsMsg{rows: rows}
	}
}

type preinstallsMsg struct {
	rows []PreinstallRec
	done string // backend output of an install/removal, shown in the runner
	err  error
}

func preinstallsRemoveCmd(pkgs []string) tea.Cmd {
	return func() tea.Msg {
		if len(pkgs) == 0 {
			return preinstallsMsg{err: fmt.Errorf("nothing selected — every stock preinstall is kept")}
		}
		args := append([]string{"preinstalls-remove"}, pkgs...)
		out, err := runQuick(args...)
		if err != nil {
			return preinstallsMsg{err: err}
		}
		return preinstallsMsg{done: strings.TrimSpace(string(out))}
	}
}

func preinstallsInstallCmd(entries []string) tea.Cmd {
	return func() tea.Msg {
		if len(entries) == 0 {
			return preinstallsMsg{err: fmt.Errorf("nothing selected — no stock preinstall to install")}
		}
		args := append([]string{"preinstalls-install"}, entries...)
		out, err := runQuick(args...)
		if err != nil {
			return preinstallsMsg{err: err}
		}
		return preinstallsMsg{done: strings.TrimSpace(string(out))}
	}
}

type MenuEntryRec struct {
	Name    string `json:"name"`
	Present bool   `json:"present"`
	Label   string `json:"label"`
}

type ItemRec struct {
	Key     string   `json:"key"`
	Label   string   `json:"label"`
	Cat     string   `json:"cat"`
	Info    string   `json:"info"`
	Reason  string   `json:"reason"`
	Version string   `json:"version"`
	Base    string   `json:"base"`
	Applied string   `json:"applied"`
	Files   []string `json:"files"`
	Changes []string `json:"changes"`
}

type BackupRec struct {
	File      string `json:"file"`
	Size      string `json:"size"`
	Date      string `json:"date"`
	BackupDir string `json:"backup_dir"`
}

type UpdateRec struct {
	RepoUpdate  bool      `json:"repo_update"`
	RepoVersion string    `json:"repo_version"`
	Modules     []ItemRec `json:"modules"`
}

type FolderRec struct {
	Folder string `json:"folder"`
	Label  string `json:"label"`
	Accent bool   `json:"accent"`
	Parent string `json:"parent"`
	Bundle bool   `json:"bundle"`
}

type SetupItemRec struct {
	Folder     string   `json:"folder"`
	Key        string   `json:"key"`
	Label      string   `json:"label"`
	Info       string   `json:"info"`
	Group      string   `json:"group"`
	Checked    bool     `json:"checked"`
	Disabled   bool     `json:"disabled"`
	Present    bool     `json:"present"`
	Patch      bool     `json:"patch"`
	MovePatch  bool     `json:"move_patch"`
	Needs      string   `json:"needs"`
	NeedsFiles []string `json:"needs_files"`
	NeedsNote  string   `json:"needs_note"`
}

type backupOptionsMsg struct {
	folders []FolderRec
	items   []SetupItemRec
	keepass bool
	zen     bool
	reaper  bool
	err     error
}

type backupManifestMsg struct {
	manifest BackupManifest
	err      error
}

func fetchBackupManifestCmd(file string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("backup-manifest", file)
		if err != nil {
			return backupManifestMsg{err: err}
		}
		var mf BackupManifest
		if err := json.Unmarshal(bytes.TrimSpace(out), &mf); err != nil {
			return backupManifestMsg{err: err}
		}
		return backupManifestMsg{manifest: mf}
	}
}

type restoreUpdateCheckMsg struct {
	Repo    bool `json:"repo_update"`
	Omarchy bool `json:"omarchy_update"`
	Err     error
}

func fetchRestoreUpdateCheckCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("restore-update-check")
		if err != nil {
			return restoreUpdateCheckMsg{Err: err}
		}
		var v struct {
			Repo    bool `json:"repo_update"`
			Omarchy bool `json:"omarchy_update"`
		}
		if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
			return restoreUpdateCheckMsg{Err: err}
		}
		return restoreUpdateCheckMsg{Repo: v.Repo, Omarchy: v.Omarchy}
	}
}

func fetchBackupOptionsCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("backup-options")
		if err != nil {
			return backupOptionsMsg{err: err}
		}
		var folders []FolderRec
		var items []SetupItemRec
		keepass, zen, reaper := false, false, false
		sc := bufio.NewScanner(bytes.NewReader(out))
		sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
		for sc.Scan() {
			line := bytes.TrimSpace(sc.Bytes())
			if len(line) == 0 {
				continue
			}
			var probe struct {
				Key  string `json:"key"`
				Opts bool   `json:"opts"`
			}
			if err := json.Unmarshal(line, &probe); err != nil {
				return backupOptionsMsg{err: err}
			}
			switch {
			case probe.Opts:
				var o struct {
					Keepass bool `json:"keepass"`
					Zen     bool `json:"zen"`
					Reaper  bool `json:"reaper"`
				}
				if err := json.Unmarshal(line, &o); err != nil {
					return backupOptionsMsg{err: err}
				}
				keepass, zen, reaper = o.Keepass, o.Zen, o.Reaper
			case probe.Key != "":
				var it SetupItemRec
				if err := json.Unmarshal(line, &it); err != nil {
					return backupOptionsMsg{err: err}
				}
				items = append(items, it)
			default:
				var f FolderRec
				if err := json.Unmarshal(line, &f); err != nil {
					return backupOptionsMsg{err: err}
				}
				folders = append(folders, f)
			}
		}
		if err := sc.Err(); err != nil {
			return backupOptionsMsg{err: err}
		}
		return backupOptionsMsg{folders: folders, items: items, keepass: keepass, zen: zen, reaper: reaper}
	}
}

func warmCacheCmd() tea.Cmd {
	return func() tea.Msg {
		time.Sleep(1500 * time.Millisecond)
		_, _ = runQuick("uninstall-tree")
		_, _ = runQuick("backup-options")
		return nil
	}
}

type cleanupPreviewItem struct {
	ID    string `json:"id"`
	Bytes int64  `json:"bytes"`
}

type cleanupPreview struct {
	Bytes int64                `json:"bytes"`
	Free  int64                `json:"free"`
	Items []cleanupPreviewItem `json:"items"`
}

type cleanupPreviewMsg struct {
	preview cleanupPreview
	ids     []string
	err     error
}

func fetchCleanupPreviewCmd(ids []string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("cleanup-preview", strings.Join(ids, ","))
		if err != nil {
			return cleanupPreviewMsg{ids: ids, err: err}
		}
		var p cleanupPreview
		if err := json.Unmarshal(bytes.TrimSpace(out), &p); err != nil {
			return cleanupPreviewMsg{ids: ids, err: err}
		}
		return cleanupPreviewMsg{preview: p, ids: ids}
	}
}

type setupMsg struct {
	folders []FolderRec
	items   []SetupItemRec
	err     error
}

type aiRemovedMsg struct {
	removed bool
	err     error
}

func fetchAIRemovedCmd() tea.Cmd {
	return func() tea.Msg {
		removed, err := aiRemovedQuery()
		return aiRemovedMsg{removed: removed, err: err}
	}
}

func fetchTreeCmd(sub string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(sub)
		if err != nil {
			return setupMsg{err: err}
		}
		var folders []FolderRec
		var items []SetupItemRec
		sc := bufio.NewScanner(bytes.NewReader(out))
		sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
		for sc.Scan() {
			line := bytes.TrimSpace(sc.Bytes())
			if len(line) == 0 {
				continue
			}
			var probe struct {
				Key string `json:"key"`
			}
			if err := json.Unmarshal(line, &probe); err != nil {
				return setupMsg{err: err}
			}
			if probe.Key == "" {
				var f FolderRec
				if err := json.Unmarshal(line, &f); err != nil {
					return setupMsg{err: err}
				}
				folders = append(folders, f)
			} else {
				var it SetupItemRec
				if err := json.Unmarshal(line, &it); err != nil {
					return setupMsg{err: err}
				}
				items = append(items, it)
			}
		}
		if err := sc.Err(); err != nil {
			return setupMsg{err: err}
		}
		return setupMsg{folders: folders, items: items}
	}
}

type DiskRec struct {
	FreeKB       int64 `json:"free_kb"`
	NeedKB       int64 `json:"need_kb"`
	FreedKB      int64 `json:"freed_kb"`
	FreeUnknown  bool  `json:"free_unknown"`
	NeedUnknown  bool  `json:"need_unknown"`
	FreedUnknown bool  `json:"freed_unknown"`
	TempShort    bool  `json:"temp_short"`
}

type spaceMsg struct {
	seq int
	rec DiskRec
	err error
}

func fetchSpaceCmd(op string, keys []string, seq int) tea.Cmd {
	args := append([]string{"space", op}, keys...)
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return spaceMsg{seq: seq, err: err}
		}
		var r DiskRec
		if err := json.Unmarshal(bytes.TrimSpace(out), &r); err != nil {
			return spaceMsg{seq: seq, err: err}
		}
		return spaceMsg{seq: seq, rec: r}
	}
}

type queryMsg struct {
	kind    string // "status" | "categories" | "candidates" | "fixes" | "tweaks" | "backups" | "update"
	status  []StatusRec
	cats    []CatRec
	items   []ItemRec
	fixes   []ItemRec
	tweaks  []ItemRec
	backups []BackupRec
	update  UpdateRec
	err     error
}

func fetch(kind string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return queryMsg{kind: kind, err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return queryMsg{kind: kind}
		}
		switch kind {
		case "status":
			recs, err := decodeJSONLines[StatusRec](out)
			return queryMsg{kind: kind, status: recs, err: err}
		case "categories":
			recs, err := decodeJSONLines[CatRec](out)
			return queryMsg{kind: kind, cats: recs, err: err}
		case "candidates", "update":
			recs, err := decodeJSONLines[ItemRec](out)
			return queryMsg{kind: kind, items: recs, err: err}
		case "fixes":
			recs, err := decodeJSONLines[ItemRec](out)
			return queryMsg{kind: kind, fixes: recs, err: err}
		case "tweaks":
			recs, err := decodeJSONLines[ItemRec](out)
			return queryMsg{kind: kind, tweaks: recs, err: err}
		case "backups":
			recs, err := decodeJSONLines[BackupRec](out)
			return queryMsg{kind: kind, backups: recs, err: err}
		}
		return queryMsg{kind: kind, err: fmt.Errorf("fetch: unknown kind %q", kind)}
	}
}

func updateCheckJSON(out []byte) (UpdateRec, error) {
	var u UpdateRec
	if err := json.Unmarshal(out, &u); err != nil {
		return UpdateRec{}, err
	}
	return u, nil
}

func fetchStatusCmd() tea.Cmd             { return fetch("status", "status") }
func fetchCatsCmd() tea.Cmd               { return fetch("categories", "categories") }
func fetchCandidatesCmd(c string) tea.Cmd { return fetch("candidates", "candidates", c) }
func fetchFixesCmd() tea.Cmd              { return fetch("fixes", "fixes") }
func fetchTweaksCmd() tea.Cmd             { return fetch("tweaks", "tweaks") }
func fetchBackupsCmd() tea.Cmd            { return fetch("backups", "backups") }

type MissingAssetRec struct {
	Folder string `json:"folder"`
	Key    string `json:"key"`
	Label  string `json:"label"`
	File   string `json:"file"`
	URL    string `json:"url"`
	Note   string `json:"note"`
}

type missingAssetsMsg struct {
	items []MissingAssetRec
	plan  []string
	err   error
}

func fetchMissingAssetsCmd(plan []string) tea.Cmd {
	return func() tea.Msg {
		var items []MissingAssetRec
		for _, group := range plan {
			parts := strings.Split(group, "\t")
			if len(parts) < 2 {
				continue
			}
			out, err := runQuick(append([]string{"missing-assets", parts[0]}, parts[1:]...)...)
			if err != nil {
				return missingAssetsMsg{plan: plan, err: err}
			}
			recs, err := decodeJSONLines[MissingAssetRec](out)
			if err != nil {
				return missingAssetsMsg{plan: plan, err: err}
			}
			items = append(items, recs...)
		}
		return missingAssetsMsg{items: items, plan: plan}
	}
}

type reaperAddonsStatusMsg struct {
	missing bool
	err     error
}

func fetchReaperAddonsStatusCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("reaper-addons-status")
		if err != nil {
			return reaperAddonsStatusMsg{err: err}
		}
		return reaperAddonsStatusMsg{missing: strings.TrimSpace(string(out)) == "missing"}
	}
}

type reaperRunningMsg struct {
	running bool
	err     error
}

func fetchReaperRunningCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("reaper-running")
		if err != nil {
			return reaperRunningMsg{err: err}
		}
		return reaperRunningMsg{running: strings.TrimSpace(string(out)) == "yes"}
	}
}

type HealthRec struct {
	Kind   string `json:"kind"`
	ID     string `json:"id"`
	Label  string `json:"label"`
	Detail string `json:"detail"`
	Manual bool   `json:"manual"`
}

type healthMsg struct {
	items []HealthRec
	err   error
}

func fetchHealthCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("health")
		if err != nil {
			return healthMsg{err: err}
		}
		recs, err := decodeJSONLines[HealthRec](out)
		return healthMsg{items: recs, err: err}
	}
}

type PatchRec struct {
	Folder  string `json:"folder"`
	Key     string `json:"key"`
	Label   string `json:"label"`
	Script  string `json:"script"`
	Applied bool   `json:"applied"`
}

type patchSecretMsg struct {
	items  []PatchRec
	remove bool
}

func fetchPatchSecretCmd(remove bool, keys []string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(append([]string{"patches", "apps"}, keys...)...)
		if err != nil {
			return patchSecretMsg{remove: remove}
		}
		recs, _ := decodeJSONLines[PatchRec](out)
		return patchSecretMsg{items: recs, remove: remove}
	}
}

func fetchUpdateCheckCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("update-check")
		if err != nil {
			return queryMsg{kind: "update", err: err}
		}
		u, err := updateCheckJSON(out)
		return queryMsg{kind: "update", update: u, err: err}
	}
}

func repoRoot() string {
	if r := os.Getenv("MOSQUITOMARCHY_REPO"); r != "" {
		return r
	}
	if p, err := filepath.EvalSymlinks(actionsBin()); err == nil {
		return filepath.Clean(filepath.Join(filepath.Dir(p), "..", ".."))
	}
	return ""
}

func crashLogDir() string {
	if d := os.Getenv("MOSQUITOMARCHY_LOG_DIR"); d != "" {
		return d
	}
	r := repoRoot()
	if r == "" {
		return ""
	}
	return filepath.Join(r, ".local", "crash-logs")
}

func writeRunLog(tool, output string) string {
	if strings.TrimSpace(output) == "" {
		return ""
	}
	dir := crashLogDir()
	if dir == "" {
		return ""
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return ""
	}
	if tool == "" {
		tool = "mosquitomarchy"
	}
	slug := strings.NewReplacer(" ", "-", "/", "-", "\t", "-").Replace(strings.ToLower(tool))
	path := filepath.Join(dir, time.Now().Format("2006-01-02-150405")+"-"+slug+".log")
	body := "# mosquitOmarchy run log\n# tool: " + tool +
		"\n# date: " + time.Now().Format(time.RFC3339) +
		"\n# cmd:  mosquitomarchy-actions " + tool + "\n\n" + output + "\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		return ""
	}
	return path
}

func crashToastOff() bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return true
	}
	b, err := os.ReadFile(filepath.Join(home, ".local", "state", "mosquitomarchy", "crash-notify"))
	if err != nil {
		return true
	}
	return strings.TrimSpace(string(b)) != "on"
}

func reportCrash(tool, output string) {
	path := writeRunLog(tool, output)
	if path == "" {
		return
	}
	if crashToastOff() {
		return
	}
	if _, err := exec.LookPath("omarchy-notification-send"); err != nil {
		return
	}
	agent := filepath.Join(repoRoot(), "code/main tui/mosquitomarchy-agent-crash")
	_ = exec.Command("omarchy-notification-send",
		"--urgency", "critical",
		"--glyph", "\U000f16a1",
		"mosquitomarchy: "+tool+" failed",
		"Click to diagnose with AI",
		"--exec", agent, path, tool,
	).Run()
}

type AssetDownloadRec struct {
	Key    string `json:"key"`
	Name   string `json:"name"`
	Pct    int    `json:"pct"`
	Status string `json:"status"`
	Dest   string `json:"dest"`
}

type assetDownloadsMsg struct {
	items []AssetDownloadRec
	err   error
}

func fetchAssetDownloadsCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("asset-download-status")
		if err != nil {
			return assetDownloadsMsg{err: err}
		}
		var recs []AssetDownloadRec
		if e := json.Unmarshal(out, &recs); e != nil {
			return assetDownloadsMsg{err: e}
		}
		return assetDownloadsMsg{items: recs}
	}
}

type AssetMissing struct {
	Name string `json:"name"`
	Path string `json:"path"`
	URL  string `json:"url"`
	Page string `json:"page"`
	Hint string `json:"hint"`
}

func assetPromptMessage(key string, items []AssetMissing) (string, bool, string) {
	title := "Missing archive"
	if len(items) > 1 {
		title = "Missing archives"
	}
	var b strings.Builder
	fmt.Fprintf(&b, "%s for %s:\n\n", title, key)
	for _, a := range items {
		b.WriteString("• " + a.Name)
		if a.Hint != "" {
			b.WriteString(" — " + a.Hint)
		}
		b.WriteString("\n")
	}
	canDownload, page := false, ""
	for _, a := range items {
		if a.URL != "" {
			canDownload = true
		}
		if a.Page != "" {
			page = a.Page
		}
	}
	them := "it"
	if len(items) > 1 {
		them = "them"
	}
	b.WriteString("\n")
	if canDownload {
		fmt.Fprintf(&b, "Download fetches %s into %s.", them, filepath.Dir(items[0].Path))
		if page != "" {
			b.WriteString("\nOpen download page uses the vendor site instead.")
		}
	} else {
		b.WriteString("Open download page takes you to the vendor site; drop the archive in ~/Downloads and mosquitomarchy will file it away.")
	}
	return b.String(), canDownload, page
}

type assetMissingMsg struct {
	key   string
	items []AssetMissing
	err   error
}

func fetchAssetMissingCmd(key string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("asset-missing", key)
		if err != nil {
			return assetMissingMsg{key: key, err: err}
		}
		var recs []AssetMissing
		if e := json.Unmarshal(out, &recs); e != nil {
			return assetMissingMsg{key: key, err: e}
		}
		return assetMissingMsg{key: key, items: recs}
	}
}

func openDownloadPageCmd(key string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("open-download-page", key)
		return nil
	}
}

type assetReadyMsg struct {
	keys []string
	err  error
}

func fetchAssetReadyCmd(keys []string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(append([]string{"assets-ready"}, keys...)...)
		if err != nil {
			return assetReadyMsg{err: err}
		}
		var ks []string
		for _, l := range strings.Split(string(out), "\n") {
			if l = strings.TrimSpace(l); l != "" {
				ks = append(ks, l)
			}
		}
		return assetReadyMsg{keys: ks}
	}
}

type assetWatchState struct {
	globs   map[string][]string
	notes   map[string]string
	sig     map[string]string
	stable  map[string]int
	checked map[string]string
	ready   map[string]bool
}

func newAssetWatch() assetWatchState {
	return assetWatchState{
		globs:   map[string][]string{},
		notes:   map[string]string{},
		sig:     map[string]string{},
		stable:  map[string]int{},
		checked: map[string]string{},
		ready:   map[string]bool{},
	}
}

type assetWatchMsg struct{}

func assetWatchTickCmd() tea.Cmd {
	return tea.Tick(time.Second, func(time.Time) tea.Msg { return assetWatchMsg{} })
}

type assetScanMsg struct {
	verify  []string
	gone    []string
	sig     map[string]string
	stable  map[string]int
	checked map[string]string
}

func scanAssetsCmd(globs map[string][]string, sig map[string]string, stable map[string]int, checked map[string]string) tea.Cmd {
	return func() tea.Msg {
		out := assetScanMsg{
			sig:     make(map[string]string, len(sig)),
			stable:  make(map[string]int, len(stable)),
			checked: make(map[string]string, len(checked)),
		}
		for k, v := range sig {
			out.sig[k] = v
		}
		for k, v := range stable {
			out.stable[k] = v
		}
		for k, v := range checked {
			out.checked[k] = v
		}
		for key, patterns := range globs {
			cand, csig := "", ""
			for _, pat := range patterns {
				matches, _ := filepath.Glob(pat)
				for _, p := range matches {
					fi, err := os.Stat(p)
					if err != nil || fi.Size() == 0 {
						continue
					}
					cand = p
					csig = fmt.Sprintf("%s|%d|%d", p, fi.Size(), fi.ModTime().UnixNano())
					break
				}
				if cand != "" {
					break
				}
			}
			if cand == "" {
				if out.sig[key] != "" {
					out.gone = append(out.gone, key)
				}
				out.sig[key] = ""
				out.stable[key] = 0
				delete(out.checked, key)
				continue
			}
			if csig == out.sig[key] {
				out.stable[key]++
			} else {
				out.stable[key] = 0
			}
			out.sig[key] = csig
			if out.stable[key] >= 2 && out.checked[key] != csig {
				out.verify = append(out.verify, key)
				out.checked[key] = csig
			}
		}
		return out
	}
}
