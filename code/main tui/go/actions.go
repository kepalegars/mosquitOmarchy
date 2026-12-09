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

// actionsBin resolves mosquitomarchy-actions next to this binary (both
// live in the same deployed bin dir, or side by side in the repo during
// development).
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

// runQuick runs a fast, non-streaming query and returns its stdout.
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

// decodeJSONLines parses one JSON object per line (the actions backend's
// query output format).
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

// StatusRec is one module's status (mosquitomarchy-setup.sh's module_state:
// ok / partial / missing / na) plus whether the user uninstalled it.
// Detail is the ":detail" half of a compound state (e.g. "missing foo bar"
// after "partial:") and Category is the Setup folder the module belongs to, so
// Status can be grouped exactly like Setup/Uninstall.
type StatusRec struct {
	Id       string `json:"id"`
	Label    string `json:"label"`
	State    string `json:"state"`
	Detail   string `json:"detail"`
	Category string `json:"category"`
	Excluded bool   `json:"excluded"`
}

// CatRec is one setup category (apps, tuis, plugins, fixes,
// mosquito, keybindings, llm, themes, vms, menu).
type CatRec struct {
	Id    string `json:"id"`
	Label string `json:"label"`
}

// ItemRec is a selectable setup/fix/update row: candidates use "key", fixes
// and update modules use "id" — the same run payload either way.

// fetchMenuEntriesCmd loads the marked mosquito menu blocks from the
// backend's menu-entries list.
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

// fetchCrashNotifyCmd reads the crash-notification setting once. The Extras
// list is built from the CACHED value, so opening the screen costs one
// subprocess instead of one per row per rebuild.
func fetchCrashNotifyCmd() tea.Cmd {
	return func() tea.Msg {
		return crashNotifyMsg{on: crashNotify()}
	}
}

type crashNotifyMsg struct{ on bool }

// crashNotifyApplyCmd writes the setting. It is only ever reached AFTER the row
// has already been repainted with the new state, so the menu never waits on it.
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

// WebappBrowserRec is one Chromium-based browser offered in Extras → Web app
// browser. Current marks the one the mosquito web apps already launch with.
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

// webappBrowserSetCmd switches every mosquito web app to one browser. The
// backend writes the choice and closes the windows already open.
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

// menuEntriesApplyCmd strips or restores one menu entry by name.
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

// PreinstallRec is one Omarchy stock app in the Uninstall ▸ Preinstalls list.
// Installed&&!protected is what makes it selectable; the rest render greyed.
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

// preinstallsRemoveCmd hands the CHECKED packages to the backend; everything
// left unchecked is simply absent from the list and therefore kept.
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

// preinstallsInstallCmd brings back the stock entries Setup lists as missing:
// packages through pacman, shipped launchers through their stored .desktop.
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

// MenuEntryRec is one row of the "Menu entries" cleaner.
type MenuEntryRec struct {
	Name    string `json:"name"`
	Present bool   `json:"present"`
	Label   string `json:"label"`
}

type ItemRec struct {
	Key   string `json:"key"`
	Label string `json:"label"`
	// Cat and Info come from the backend's `fixes` rows, which carry the fix's
	// category and its long description. Every other ItemRec user leaves them
	// empty, so this is additive.
	Cat  string `json:"cat"`
	Info string `json:"info"`
	// Update rows may also carry the update-check's local changelog: a
	// one-line reason, the checked repo base, the locally recorded applied
	// commit, the owned changed files, and one changelog line per file.
	Reason string `json:"reason"`
	// Version is this module's script version, not the repo version.
	Version string   `json:"version"`
	Base    string   `json:"base"`
	Applied string   `json:"applied"`
	Files   []string `json:"files"`
	Changes []string `json:"changes"`
}

// BackupRec is one dated archive in the backup dir.
type BackupRec struct {
	File      string `json:"file"`
	Size      string `json:"size"`
	Date      string `json:"date"`
	BackupDir string `json:"backup_dir"`
}

// UpdateRec is the update zone's check result: whether the repo's remote
// has a newer version, plus the changed installed modules that are safe to
// re-apply.
type UpdateRec struct {
	RepoUpdate  bool      `json:"repo_update"`
	RepoVersion string    `json:"repo_version"`
	Modules     []ItemRec `json:"modules"`
}

// FolderRec is one Setup folder (a setup category).
type FolderRec struct {
	Folder string `json:"folder"`
	Label  string `json:"label"`
	Accent bool   `json:"accent"`
	Parent string `json:"parent"`
	Bundle bool   `json:"bundle"`
}

// SetupItemRec is one selectable Setup item inside a folder. Info is the long
// description the TUI keeps out of the row and shows behind the "i" key.
// Checked is only used by the backup-options tree (its default selection).
type SetupItemRec struct {
	Folder  string `json:"folder"`
	Key     string `json:"key"`
	Label   string `json:"label"`
	Info    string `json:"info"`
	Group   string `json:"group"`
	Checked bool   `json:"checked"`
	// Disabled greys the row and refuses Enter. The backend uses it to keep an
	// option visible in its "nothing left to do" state instead of dropping it.
	Disabled bool `json:"disabled"`
	// Present marks a row that exists on this machine. The backup tree defaults
	// its ticks to these rows and R resets the ticks to them.
	Present bool `json:"present"`
	// Patch marks an app that ships a patch script: only those rows advertise
	// the hidden "p" key.
	Patch bool `json:"patch"`
	// MovePatch marks Ableton's separate Move wine step, bound to P.
	MovePatch bool `json:"move_patch"`
	// Needs is the module key whose archive is missing; Enter explains it.
	Needs string `json:"needs"`
	// NeedsFiles are the absolute globs that would satisfy Needs, and
	// NeedsNote is the sentence shown for the greyed row. Both let the TUI
	// watch for the archive appearing/disappearing without asking the backend.
	NeedsFiles []string `json:"needs_files"`
	NeedsNote  string   `json:"needs_note"`
}

// backupOptionsMsg carries the backup content tree + environment facts.
type backupOptionsMsg struct {
	folders []FolderRec
	items   []SetupItemRec
	keepass bool
	zen     bool
	reaper  bool
	err     error
}

// backupManifestMsg carries what a chosen archive actually contains.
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

// restoreUpdateCheckMsg answers "is it worth updating before restoring?".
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

// fetchBackupOptionsCmd loads the installed TUIs (as a tree,
// pre-checked from the previous backup) and whether KeePassXC is present, so
// the Backup screen can ask the same content questions the old flow did.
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

// warmCacheCmd fills the backend's disk caches for the two screens that are
// expensive on their first visit (Uninstall detection and the Backup packages
// tree). It runs after the startup checks, in the background, so opening them
// later is instant without slowing the first frame.
func warmCacheCmd() tea.Cmd {
	return func() tea.Msg {
		time.Sleep(1500 * time.Millisecond)
		_, _ = runQuick("uninstall-tree")
		_, _ = runQuick("backup-options")
		return nil
	}
}

// ── Cleanup preview ─────────────────────────────────────────────────────────
// cleanup-preview returns one JSON object: how many bytes the selected cleans
// would free, how much space is available now, and the per-option breakdown.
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

// setupMsg carries the decoded Setup tree.
type setupMsg struct {
	folders []FolderRec
	items   []SetupItemRec
	err     error
}

// aiRemovedMsg carries the backend's answer about the agentic stuff, fetched
// off the render path.
type aiRemovedMsg struct {
	removed bool
	err     error
}

// fetchAIRemovedCmd asks the backend whether omarchy's agentic stuff is still
// there. It runs as a tea.Cmd, never inline: the answer costs ~900ms and the
// Setup rows need it to decide whether one row is greyed out.
func fetchAIRemovedCmd() tea.Cmd {
	return func() tea.Msg {
		removed, err := aiRemovedQuery()
		return aiRemovedMsg{removed: removed, err: err}
	}
}

// fetchTreeCmd loads a Setup-style tree (folders + items) in one backend call.
// `sub` is "setup" (installable tree) or "uninstall-tree" (installed only); the
// two share the exact same format, so the same screens render both.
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

// DiskRec is the backend's best-effort disk-space answer for one confirm.
// Free is exact; Need/Freed only cover what pacman could prove (stock
// preinstalls and module ids that happen to be package names), so the
// *_unknown flags are part of the answer, not an error.
type DiskRec struct {
	FreeKB       int64 `json:"free_kb"`
	NeedKB       int64 `json:"need_kb"`
	FreedKB      int64 `json:"freed_kb"`
	FreeUnknown  bool  `json:"free_unknown"`
	NeedUnknown  bool  `json:"need_unknown"`
	FreedUnknown bool  `json:"freed_unknown"`
	TempShort    bool  `json:"temp_short"`
}

// spaceMsg carries the answer back to the confirm that asked for it. seq makes
// a late answer for a confirm the user already answered a no-op.
type spaceMsg struct {
	seq int
	rec DiskRec
	err error
}

// fetchSpaceCmd asks the backend for one confirm's disk line. It is a tea.Cmd
// (not a direct call) so a slow df/pacman never freezes the UI, and the confirm
// is usable before the answer lands.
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

// queryMsg reports the outcome of one actions-backend query.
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

// fetch executes an actions-backend query and delivers a queryMsg.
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

// updateCheckJSON decodes the update-check object, which is a single JSON
// object rather than JSON-lines.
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

// MissingAssetRec is one selected app whose manually-downloaded installer is
// absent (the backend's `missing-assets` query).
type MissingAssetRec struct {
	Folder string `json:"folder"`
	Key    string `json:"key"`
	Label  string `json:"label"`
	File   string `json:"file"`
	URL    string `json:"url"`
	Note   string `json:"note"`
}

// missingAssetsMsg carries the pre-install check result for a plan.
type missingAssetsMsg struct {
	items []MissingAssetRec
	plan  []string
	err   error
}

// fetchMissingAssetsCmd checks, BEFORE running a selection, whether any selected
// app needs a manually-downloaded installer that is not there yet. An empty
// result means "go ahead"; otherwise the TUI names the missing file(s).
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

// reaperAddonsStatusMsg answers the pre-prompt check for ReaPack/SWS. When
// they are missing, the config prompt leads with a short red warning; when
// both are obtainable the prompt does not mention them at all.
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

// reaperRunningMsg answers the pre-prompt check for an open REAPER process.
// Writing the config while REAPER has it open crashes the app, so the prompt
// asks the user to close it instead of starting the action.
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

// HealthRec is one drifted piece the `health` query reports: a partially
// installed module, a mosquitOmarchy artifact that went missing, or an owned
// Omarchy plugin clone whose source changed / whose files were edited.
type HealthRec struct {
	Kind   string `json:"kind"`
	ID     string `json:"id"`
	Label  string `json:"label"`
	Detail string `json:"detail"`
	// Manual marks a finding with no automatic fix (a Hyprland config-error
	// banner): it is shown, but heal cannot re-apply it.
	Manual bool `json:"manual"`
}

// healthMsg carries the health-check result.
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

// PatchRec is one selected app whose PATCH script is present (the backend's
// `patches` query) — the TUI proposes it after a successful install.
type PatchRec struct {
	Folder  string `json:"folder"`
	Key     string `json:"key"`
	Label   string `json:"label"`
	Script  string `json:"script"`
	Applied bool   `json:"applied"`
}

// patchSecretMsg carries the secret "p" check for a set of apps: install mode
// offers to patch, uninstall mode offers to remove the applied patches.
type patchSecretMsg struct {
	items  []PatchRec
	remove bool
}

// fetchPatchSecretCmd runs `patches apps <keys…>` for the secret "p" key.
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

// repoRoot resolves the mosquitOmarchy checkout: the dispatcher exports
// MOSQUITOMARCHY_REPO, and during development the actions backend is a symlink
// into <repo>/code/main tui/.
func repoRoot() string {
	if r := os.Getenv("MOSQUITOMARCHY_REPO"); r != "" {
		return r
	}
	if p, err := filepath.EvalSymlinks(actionsBin()); err == nil {
		// <repo>/code/main tui/mosquitomarchy-actions
		return filepath.Clean(filepath.Join(filepath.Dir(p), "..", ".."))
	}
	return ""
}

// crashLogDir is the repo-local, never-committed folder crash logs go to.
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

// writeRunLog stores ONE dated log for a run and returns its path. Used for
// BOTH outcomes: a successful run still offers "See log", so that log has to be
// on disk. Raising the notification is the failure path's job alone — see
// reportCrash.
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

// reportCrash logs a FAILED run and raises the clickable Omarchy notification
// that opens the default AI on the mosquitomarchy-crash skill. Best-effort:
// reporting must never break the TUI.
//
// It must only ever be called on the failure path. It used to be called on
// success too, to persist the "See log" transcript — which meant every
// successful action raised a critical "<tool> failed" notification, a crash log
// full of green ticks, and an AI diagnosis offer for a run that worked. The
// success path now calls writeRunLog directly.
// crashToastOff reports whether crash toasts are disabled. Missing state means
// off, matching the Settings toggle and lib/crash.bash on a clean install.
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

// AssetDownloadRec is one background archive download reported by the backend.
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
	// Hint is the version requirement (or "any version") for this archive.
	Hint string `json:"hint"`
}

// assetPromptMessage renders the short confirm body from the backend's current
// missing list. It is rebuilt on every Enter, so an archive that has since
// landed disappears from the text without any watcher in the prompt.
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

// openDownloadPageCmd hands the URL to the detached browser and returns at
// once: the page opening is not a run worth a log or a confirmation.
func openDownloadPageCmd(key string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("open-download-page", key)
		return nil
	}
}

// assetReadyMsg lists the gated module keys whose archives are now present
// and complete (the backend adopts a finished download from ~/Downloads).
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

// assetWatchState is the TUI-side archive watcher. Presence is decided in Go
// (a glob + stat per key, once a second); the backend is only asked to verify
// a candidate once its size+mtime have stopped moving, so a 4 GB download is
// never hashed or re-checked per tick.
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

// assetScanMsg carries what one glob pass saw: which stable candidates to
// verify, which keys lost their archive, and the updated watcher state.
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
			// Two quiet ticks (2 s) mean nothing is still writing; verify once
			// per size+mtime, never again while the file is unchanged.
			if out.stable[key] >= 2 && out.checked[key] != csig {
				out.verify = append(out.verify, key)
				out.checked[key] = csig
			}
		}
		return out
	}
}
