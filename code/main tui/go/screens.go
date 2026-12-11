package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
	tuikit "mosquitomarchy.local/tui-kit"
)

// searchNorm makes the live filter tolerant to the way names are written:
// "hyprland autofocus" must find "hyprland-autofocus" (and vice versa), and
// case/extra spaces must not matter.
func searchNorm(s string) string {
	s = strings.ToLower(s)
	s = strings.ReplaceAll(s, "-", " ")
	s = strings.ReplaceAll(s, "_", " ")
	return strings.Join(strings.Fields(s), " ")
}

func searchMatch(text, query string) bool {
	q := searchNorm(query)
	return q == "" || strings.Contains(searchNorm(text), q)
}

// sortSetupItems keeps every tree screen alphabetical, folder by folder. The
// backend mostly sorts already, but Backup content appends the modules the
// current tree does not list (flea, menu entries, …) after its sorted output,
// so the display layer is the one place that can guarantee the order.
func sortSetupItems(items []SetupItemRec, folders []FolderRec) {
	pos := make(map[string]int, len(folders))
	for i, f := range folders {
		pos[f.Folder] = i
	}
	sort.SliceStable(items, func(i, j int) bool {
		pi, iok := pos[items[i].Folder]
		pj, jok := pos[items[j].Folder]
		if !iok {
			pi = len(folders)
		}
		if !jok {
			pj = len(folders)
		}
		if pi != pj {
			return pi < pj
		}
		a, b := strings.ToLower(items[i].Label), strings.ToLower(items[j].Label)
		if a != b {
			return a < b
		}
		return items[i].Key < items[j].Key
	})
}

// firstRunMsg is delivered once, at startup, when the "add a shortcut?" question
// has never been answered (marker file absent).
type firstRunMsg struct{}

// abletonUninstallMsg reports that the Ableton module's own interactive
// uninstall (edition choice + confirmation + clean removal) has exited and the
// terminal is ours again.
type abletonUninstallMsg struct{ err error }

// abletonInstallMsg reports that the Ableton module's own interactive install
// has exited and the terminal is ours again.
type abletonInstallMsg struct{ err error }

func shortcutMarkerPath() string {
	return filepath.Join(os.Getenv("HOME"), ".local/state/mosquitomarchy/shortcut-prompted")
}

func firstRunCmd() tea.Cmd {
	return func() tea.Msg {
		if _, err := os.Stat(shortcutMarkerPath()); err == nil {
			return nil
		}
		// Never asked AND both already present (synced configs, reinstall
		// over an existing desktop): asking would offer to create what
		// exists. Record and stay silent.
		if launcherShortcutPresent() && launcherMenuEntryPresent() {
			markShortcutPrompted("present")
			return nil
		}
		return firstRunMsg{}
	}
}

// launcherShortcutPresent reports whether the SUPER + ALT + M binding already
// opens mosquitOmarchy.
func launcherShortcutPresent() bool {
	cfg := os.Getenv("XDG_CONFIG_HOME")
	if cfg == "" {
		cfg = filepath.Join(os.Getenv("HOME"), ".config")
	}
	b, err := os.ReadFile(filepath.Join(cfg, "hypr", "bindings.lua"))
	if err != nil {
		return false
	}
	return strings.Contains(string(b), "SUPER + ALT + M") && strings.Contains(strings.ToLower(string(b)), "mosquitomarchy")
}

// launcherMenuEntryPresent reports whether the manager row is already in the
// Omarchy menu.
func launcherMenuEntryPresent() bool {
	cfg := os.Getenv("XDG_CONFIG_HOME")
	if cfg == "" {
		cfg = filepath.Join(os.Getenv("HOME"), ".config")
	}
	b, err := os.ReadFile(filepath.Join(cfg, "omarchy", "extensions", "omarchy-menu.jsonc"))
	if err != nil {
		return false
	}
	return strings.Contains(string(b), `"setup.mosquito.manager"`)
}

// markShortcutPrompted records that the first-run shortcut question was asked,
// so it is never asked again.
func markShortcutPrompted(state string) {
	_ = os.MkdirAll(filepath.Dir(shortcutMarkerPath()), 0o755)
	_ = os.WriteFile(shortcutMarkerPath(), []byte(state+"\n"), 0o644)
}

// blinkMsg drives the "mosquito" row's blink while the Setup tree is open.
// A dedicated, fast tick (rather than the 2 s theme poll) so the highlight is
// actually visible.
type blinkMsg struct{}

const blinkInterval = 600 * time.Millisecond

func blinkCmd() tea.Cmd {
	return tea.Tick(blinkInterval, func(time.Time) tea.Msg { return blinkMsg{} })
}

// loadingTickMsg animates the startup check spinners on the main menu. It
// stops itself as soon as both checks are done; nothing else is redrawn.
type loadingTickMsg struct{}

func loadingTickCmd() tea.Cmd {
	return tea.Tick(500*time.Millisecond, func(time.Time) tea.Msg { return loadingTickMsg{} })
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if em, ok := msg.(tuikit.ToastExpireMsg); ok {
		m.toast = m.toast.Expire(em.Gen)
		return m, nil
	}
	before := m.toast.Gen()
	var cmd tea.Cmd
	wasMain := m.top() == scrMain
	m, cmd = m.update(msg)
	if m.toast.Gen() != before {
		cmd = tea.Batch(cmd, m.toast.ExpireCmd())
	}
	// Flush whatever a branch could not return itself, so a deferCmd() call
	// survives the early returns of the update() switch.
	if m.deferred != nil {
		cmd = tea.Batch(cmd, m.deferred.Cmd)
		m.deferred = nil
	}
	// Every return to the home screen re-asks the backend for pending updates
	// and health findings. The Update row and the status badge are only as
	// fresh as the last check, and a machine can drift while the user sits in
	// a sub-screen (repo moved, module broken, Omarchy update appeared).
	if wasMain != (m.top() == scrMain) && m.top() == scrMain {
		cmd = tea.Batch(cmd, fetchUpdateCheckCmd(), fetchHealthCmd())
	}
	return m, cmd
}

func (m model) update(msg tea.Msg) (model, tea.Cmd) {
	switch msg := msg.(type) {
	case abletonUninstallMsg:
		// The module's flow and clean removal ran in the terminal; the TUI is
		// back. Show the captured transcript first, exactly like a normal
		// runner action, then resume/refresh once the log is dismissed.
		// Capture the duration BEFORE takeAbletonLog clears the start time.
		if !m.abletonLogSince.IsZero() {
			m.abletonElapsed = time.Since(m.abletonLogSince)
		}
		out := abletonLogText(m.takeAbletonLog(), msg.err)
		m.lastOutput = out
		if msg.err != nil {
			reportCrash("ableton uninstall", out)
			m.toast, _ = m.toast.SetErr(m.abletonFinishedText("ableton-uninstall", true))
			return m.askAbletonLog("ableton-uninstall-err")
		}
		writeRunLog("ableton uninstall", out)
		m.toast, _ = m.toast.SetOK(m.abletonFinishedText("ableton-uninstall", false))
		return m.askAbletonLog("ableton-uninstall-ok")

	case abletonInstallMsg:
		// Same contract as install: keep the transcript in a real Info frame
		// (so `c` copies it), never drop the user straight back to the menu.
		if !m.abletonLogSince.IsZero() {
			m.abletonElapsed = time.Since(m.abletonLogSince)
		}
		out := abletonLogText(m.takeAbletonLog(), msg.err)
		m.lastOutput = out
		if msg.err != nil {
			reportCrash("ableton install", out)
			m.toast, _ = m.toast.SetErr(m.abletonFinishedText("ableton-install", true))
			return m.askAbletonLog("ableton-install-err")
		}
		writeRunLog("ableton install", out)
		m.toast, _ = m.toast.SetOK(m.abletonFinishedText("ableton-install", false))
		return m.askAbletonLog("ableton-install-ok")

	// THE SETTINGS RULE (see PickerItem.Toggle). A toggle repaints FIRST and
	// applies SECOND, so the row answers the instant it is chosen and the menu
	// never blocks on a subprocess. The write is a command, and its result is
	// reconciled against the setting that is REALLY in place, so a refused
	// write puts the row back instead of leaving the menu lying.
	case tuikit.PickerToggleOptionMsg:
		if m.top() == scrCleanup && strings.HasPrefix(msg.Value, "cleanup:") {
			id := strings.TrimPrefix(msg.Value, "cleanup:")
			if m.cleanupOpts == nil {
				m.cleanupOpts = defaultCleanupOpts()
			}
			m.cleanupOpts[id] = msg.Next
			m.cleanupPicker = m.rebuildCleanup().KeepCursor(msg.Value)
			return m, nil
		}
		if msg.Value != crashNotifyValue {
			return m, nil
		}
		m.crashNotify = msg.Next
		m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize()).SetHelpKeys(extrasHelpKeys()...).
			KeepCursor(m.pickPicker.SelectedValue())
		return m, crashNotifyApplyCmd(msg.Next)

	case tuikit.ToggleOptionResultMsg:
		if msg.Value != crashNotifyValue {
			return m, nil
		}
		if m.crashNotify != msg.On {
			m.crashNotify = msg.On
			m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize()).SetHelpKeys(extrasHelpKeys()...).
				KeepCursor(m.pickPicker.SelectedValue())
		}
		if msg.Failed {
			m.toast, _ = m.toast.SetWarn("could not change the setting — put back")
		}
		return m, nil

	case crashNotifyMsg:
		m.crashNotify = msg.on
		m.crashNotifyLoaded = true
		if m.top() == scrSettings {
			m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize()).SetHelpKeys(extrasHelpKeys()...)
		}
		return m, nil

	case webappBrowsersMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not list browsers: " + msg.err.Error())
			return m, nil
		}
		m.webappBrowsers = msg.rows
		if m.top() == scrWebappBrowser {
			m.webappPicker = m.rebuildWebappBrowsers()
		}
		return m, nil

	case webappBrowserSetMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not change the browser — " + msg.err.Error())
		} else {
			m.toast, _ = m.toast.SetOK("Web apps now open in " + msg.label)
		}
		if m.top() == scrWebappBrowser {
			m.pop()
		}
		return m, nil

	case menuEntriesMsg:
		// Handled GLOBALLY, not under scrMenuEntries: the menu blocks are now
		// listed under their own folder on the Setup page, so the fetch that
		// fills that folder arrives while Setup is the current screen. Scoped
		// to the entries screen, the result was dropped and the folder stayed
		// empty.
		return m.applyMenuEntries(msg), nil
	case addonsMsg:
		m.addonsLoaded = true
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not list addons: " + msg.err.Error())
		} else {
			m.addons = msg.rows
			m.addonsSel = map[string]bool{}
			for _, a := range msg.rows {
				m.addonsSel[a.Name] = a.Installed
			}
		}
		if m.top() == scrAddons {
			m.addonsPicker = m.rebuildAddons()
		}
		return m, nil
	case tea.WindowSizeMsg:
		m.w, m.h = msg.Width, msg.Height
		m.mainPicker = m.mainPicker.SetSize(m.mainContentSize())
		m.setupPicker = m.setupPicker.SetSize(m.contentSize())
		m.setupCatPicker = m.setupCatPicker.SetSize(m.contentSize())
		m.updatePicker = m.updatePicker.SetSize(m.contentSize())
		m.backupPicker = m.backupPicker.SetSize(m.contentSize())
		m.backupOptPicker = m.backupOptPicker.SetSize(m.contentSize())
		m.backupAppsPicker = m.backupAppsPicker.SetSize(m.contentSize())
		m.addonsPicker = m.addonsPicker.SetSize(m.contentSize())
		m.info = m.info.SetSize(m.contentSize())
		m.runner = m.runner.SetSize(m.contentSize())
		return m, nil

	case tea.KeyMsg:
		if msg.String() == "ctrl+c" {
			// Ctrl+C during a run is a manual cancel like Esc: ask first.
			if m.top() == scrWorking && !m.runner.Done() {
				return m.askCancelRun()
			}
			// Backing out of the cancel question answers No.
			if m.top() == scrConfirm && m.cancelRunAsking {
				m.cancelRunAsking = false
			}
			if len(m.nav) == 1 {
				m.quit = true
				return m, tea.Quit
			}
			m.pop()
			return m, nil
		}

	case tuikit.ThemeTickMsg:
		tuikit.ApplyTheme()
		return m, tuikit.ThemeWatchCmd()

	case loadingTickMsg:
		if !m.updateChecking && !m.healthChecking {
			return m, nil
		}
		m.loadingFrame++
		if m.top() == scrMain {
			m.mainPicker = m.rebuildMainMenu()
		}
		return m, loadingTickCmd()

	case blinkMsg:
		m.assetBlink = !m.assetBlink
		var acmd tea.Cmd
		if m.top() == scrSetup || m.top() == scrSetupCat {
			acmd = fetchAssetDownloadsCmd()
		}
		// Blink the "mosquito" row while a Setup screen is open; stop as soon
		// as Setup is left (no re-arm).
		switch m.top() {
		case scrSetup:
			// While the tree is still loading there is nothing to blink:
			// rebuilding here wiped the loading row the push had just set.
			if m.treeLoading {
				return m, tea.Batch(blinkCmd(), acmd)
			}
			// The only thing blinkOn changes is the accent on the "mosquito"
			// category. If that row is not in the visible window there is
			// nothing on screen to blink, so skip the rebuild entirely rather
			// than rebuild the whole tree twice a second for a row nobody can
			// see.
			if !m.setupPicker.RowVisible(folderValue("mosquito")) {
				m.blinkOn = !m.blinkOn
				return m, blinkCmd()
			}
			m.blinkOn = !m.blinkOn
			m.setupPicker = m.rebuildSetup()
			return m, tea.Batch(blinkCmd(), acmd)
		case scrSetupCat:
			m.blinkOn = !m.blinkOn
			m.setupCatPicker = m.rebuildSetupCat()
			return m, tea.Batch(blinkCmd(), acmd)
		case scrConfirm:
			// The disk warning uses the same 600 ms rhythm as the Setup
			// "mosquito" row, but toggles its own red fill: the theme accent
			// must never replace the red.
			if m.spaceShort {
				m.spaceBlinkOn = !m.spaceBlinkOn
				m.refreshSpaceMessage()
			}
			return m, blinkCmd()
		}
		return m, nil

	case tuikit.RunnerLineMsg, tuikit.RunnerDoneMsg:
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		if _, ok := msg.(tuikit.RunnerLineMsg); ok {
			return m, cmd
		}
		// The run finished while the cancel question was still up: the
		// question no longer applies, so close it and report normally.
		if m.cancelRunAsking && m.top() == scrConfirm {
			m.cancelRunAsking = false
			m.pop()
		}
		if m.passphraseSet {
			os.Unsetenv("OMARCHY_BACKUP_PASSPHRASE")
			m.passphraseSet = false
		}
		if m.backupSelFile != "" {
			m.cleanupBackupSelection()
		}
		if m.restoreSelFile != "" {
			_ = os.Remove(m.restoreSelFile)
			m.restoreSelFile = ""
		}
		// Runner finished: report, pop off the working screen and refresh
		// whatever screen we land back on. A success toast is shown ONLY when
		// the run really succeeded. The FINAL STATE decides: the backend is
		// authoritative (it verifies every installed piece against the disk —
		// module_state checks — and exits non-zero when something did not
		// land), so a non-zero exit is the one failure signal here. Output
		// markers (✗/ERROR) are NOT consulted: scripts print them for
		// recoverable sub-steps, which used to flag whole successful runs
		// ("installation failed" false positives).
		if m.top() == scrWorking {
			out := m.runner.Output()
			m.lastOutput = out
			hadErr := m.runner.Err() != nil
			wasAddons := m.pendingAction == "addons"
			var addonArgs []string
			if wasAddons {
				addonArgs = append([]string{}, m.pendingArgs...)
			}
			m.pop()
			if wasAddons && !hadErr {
				m.pendingAction = ""
				m.addonsSel = map[string]bool{}
				for _, name := range addonArgs {
					m.addonsSel[name] = true
				}
				for i := range m.addons {
					m.addons[i].Installed = m.addonsSel[m.addons[i].Name]
				}
				m.push(scrAddons)
				m.addonsPicker = m.rebuildAddons()
				m.toast, _ = m.toast.SetOK(m.workFinishedText(false))
				m.deferCmd(fetchAddonsCmd())
				return m, nil
			}
			if hadErr {
				// A failed stage stops the ordered install; the remaining
				// special apps are not started behind the failure.
				m.installStageQueue = nil
				if strings.Contains(out, "\"error\":\"elevation_failed\"") {
					// No command ran at all: say why, keep the ticks, and offer
					// the log instead of a generic "finished with errors".
					m.toast, _ = m.toast.SetWarn("elevation cancelled — nothing was changed")
					m.pendingAction = "elevation-failed"
					m.pendingMsg = "Elevation was cancelled or failed (sudo / polkit).\n\n" +
						"Nothing was installed or removed, and your selection is still ticked.\n\n" +
						"View the full log, or go back?"
					m.pendingNo = "Back"
					m.pendingYes = "View the log"
					m.push(scrConfirm)
					m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
					return m, nil
				}
				// One dated log per failed run + clickable AI diagnosis; the
				// exit code goes in the header so a success-looking log with
				// a non-zero exit is diagnosable on sight.
				rerr := m.runner.Err()
				if rerr != nil {
					out = fmt.Sprintf("# exit: %v\n%s", rerr, out)
				}
				if m.runCanceled {
					writeRunLog(m.workingLabel, out)
					m.toast, _ = m.toast.SetWarn("action interrupted")
				} else {
					reportCrash(m.workingLabel, out)
					m.toast, _ = m.toast.SetErr(m.workFinishedText(true))
				}
				m.pendingAction = "run-errors"
				if m.runCanceled {
					m.pendingMsg = fmt.Sprintf("%s was interrupted after %s.\n\nView the full log, or go back?", workOpOrAction(m.workOp), formatElapsed(m.workElapsed()))
				} else {
					m.pendingMsg = m.workFinishedText(true) + ".\n\nView the full log, or go back?"
				}
				m.pendingNo = "Back"
				m.pendingYes = "View the log"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
				return m, nil
			}
			m.toast, _ = m.toast.SetOK(m.workFinishedText(false))
			if m.pendingAction == "add-shortcut" {
				// First-run setup should return to the home screen, not leave the
				// user choosing between a log and a back path through the runner.
				m.pendingAction = ""
				m.replace(scrMain)
				return m, tea.Batch(fetchStatusCmd(), fetchHealthCmd())
			}
			// More special stages queued (DaVinci → Guitar Pro → Ableton):
			// run the next one instead of showing the success prompt now.
			if len(m.installStageQueue) > 0 {
				return m.runNextInstallStage()
			}
			// The selection is consumed FIRST, while pendingAction still names
			// the action: overwriting it below would make this test never match.
			wasApplyOrUninstall := m.pendingAction == "apply" || m.pendingAction == "uninstall"
			// Quick fixes/tweaks return to the Setup tree they were started
			// from; rebuild it so its rows reflect what was just applied.
			wasQuickCatalog := m.pendingAction == "quick-fixes" || m.pendingAction == "quick-tweaks"
			if m.pendingAction == "heal" {
				// The missing pieces were just re-applied: drop the stale
				// finding now (square clears instantly) and re-verify behind
				// the success confirm, so the list shows the verified state.
				m.healthItems = nil
				m.healthChecked = map[string]bool{}
				m.mainPicker = m.rebuildMainMenu()
				m.healthPicker = m.rebuildHealth()
				m.deferCmd(fetchHealthCmd())
			}
			if wasApplyOrUninstall {
				m.selected = map[string]bool{}
				// An apply/uninstall is the one thing that can change the
				// agentic-stuff answer, so ask again — in the background, as
				// ever. aiRemovedMsg rebuilds the row when it lands.
				m.deferCmd(fetchAIRemovedCmd())
				if m.top() == scrSetupCat {
					m.setupCatPicker = m.rebuildSetupCat()
				} else if m.top() == scrSetup {
					m.setupPicker = m.rebuildSetup()
				}
			}
			if wasQuickCatalog {
				// The applied repairs are consumed like an install selection:
				// re-entering the page must not offer to run them again.
				for _, it := range m.setupItems {
					if it.Folder == quickFixesFolder || it.Folder == quickTweaksFolder {
						delete(m.selected, setupValue(it.Folder, it.Key))
					}
				}
				if m.top() == scrSetupCat {
					m.setupCatPicker = m.rebuildSetupCat()
				} else if m.top() == scrSetup {
					m.setupPicker = m.rebuildSetup()
				}
			}
			// A repo update (or a modules update that included the manager)
			// rebuilds on NEXT launch, never inline — so success here
			// offers restarting straight into the new version instead of
			// going back to a stale screen. No quit button: Restart quits
			// AND relaunches, through the dispatcher so a pending rebuild
			// is applied on the way back in.
			if m.pendingAction == "update-repo" || wantsSelfRebuild(m.pendingAction, m.pendingArgs) {
				m.pendingAction = "update-reboot"
				m.pendingMsg = m.workFinishedText(false) + " — the manager rebuilds on next launch.\n\nRestart now for the new version, or see the log first?"
				m.pendingNo = "See log"
				m.pendingYes = "Restart"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
				return m, nil
			}
			// A SUCCESSFUL run used to get a bare toast and drop straight back
			// to the previous screen, with no way to read what happened and no
			// mention of the log. The failure path has always asked; success now
			// asks the same question.
			// writeRunLog, NOT reportCrash: reportCrash also raises the critical
			// "<tool> failed" notification, and calling it here fired that on every
			// successful run — a crash log full of green ticks plus an AI diagnosis
			// offer for a backup that had just worked.
			writeRunLog(m.workingLabel, out)
			m.pendingAction = "run-done-log"
			m.pendingMsg = m.workFinishedText(false) + ".\n\nView the full log, or go back?"
			m.pendingNo = "Back"
			m.pendingYes = "See log"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			// Patches are never proposed automatically: `p` on the Setup tree is
			// the one path to apply (or remove) one, so an install never stops
			// on a patch question.
			// Keybindings writes: always offer the Hyprland reload that makes
			// them live (and validates the config), then refresh the list.
			switch m.pendingAction {
			case "kb-remove":
				for _, k := range m.pendingArgs {
					delete(m.kbSel, k)
				}
				m.pendingAction = "kb-reload-ask"
				m.pendingMsg = "Reload Hyprland now to apply the change and validate the config?"
				m.pendingNo = "Cancel"
				m.pendingYes = "Reload"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
				return m, nil
			case "kb-reset":
				m.kbSel = map[string]bool{}
				m.pendingAction = "kb-reload-ask"
				m.pendingMsg = "Reload Hyprland now to apply the change and validate the config?"
				m.pendingNo = "Cancel"
				m.pendingYes = "Reload"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
				return m, nil
			case "kb-add":
				delete(m.kbSel, m.pendingArgs[0])
				m.pendingAction = "kb-reload-ask"
				m.pendingMsg = "Reload Hyprland now to apply the change and validate the config?"
				m.pendingNo = "Cancel"
				m.pendingYes = "Reload"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
				return m, nil
			case "kb-reload":
				return m, fetchKbCmd()
			case "theme-create":
				// The generator finished. Deliberately no toast and no
				// auto-apply: the whole point is that the user sees the three
				// options (log / back / apply) and applies on purpose. The
				// name screen's value is still in m.themeInput.
				m.themeCreated = m.themePendingName
				m.themeLog = defaultThemeLog()
				m.pendingAction = ""
				m.themeDonePicker = m.rebuildThemeDone()
				// REPLACE, not push. The runner screen is still underneath:
				// startWorking replaced the stack with [working], and pushing
				// here made it [working, done]. "Back" then popped the done
				// screen and landed the user back on the runner -- the raw log,
				// no frame, nothing to press. It read as "Back takes me to the
				// log and traps me there", which is exactly what it did. The
				// runner's work is finished, so its screen is what the success
				// screen should take over from: [done] over [main].
				m.replace(scrThemeDone)
				return m, nil
			}
			// A global uninstall also removes the keybindings the user ticked
			// in the Keybindings manager (the selection persists while walking
			// the other uninstall pages, so ticking them once is enough).
			if m.pendingAction == "uninstall" {
				keys := m.kbCheckedKeys()
				if len(keys) > 0 {
					m.kbSel = map[string]bool{}
					m.pendingAction = "kb-remove"
					return m.startWorking("Removing the selected keybindings", workingArgs("kb-remove", keys)...)
				}
			}
			// After an uninstall, refresh the installed-only tree so the entry
			// disappears from the list.
			if m.pendingAction == "uninstall" {
				return m, fetchTreeCmd("uninstall-tree")
			}
			switch m.top() {
			case scrMain:
				return m, fetchStatusCmd()
			case scrUpdate:
				return m, fetchUpdateCheckCmd()
			}
		}
		return m, cmd

	case themeImagesMsg:
		// Guard on the screen: a slow answer for a folder the user already
		// backed out of must not rebuild a picker that is no longer on screen.
		if m.top() != scrThemeImage {
			return m, nil
		}
		m = m.themeImagesArrived(msg)
		return m, nil

	case themeCreateMsg:
		// The apply finished. The runner screen replaced the main menu, so
		// drop it: the user is back at the menu they started from, with the
		// confirmation as a toast. Leaving the runner on the stack made Esc
		// pop an empty stack instead of the menu.
		m.nav = []screen{scrMain}
		m.themeApplyName = ""
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not apply: " + msg.err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(fmt.Sprintf("'%s' applied", msg.name))
		return m, nil

	case firstRunMsg:
		if m.top() == scrMain {
			m.pendingAction = "add-shortcut"
			m.pendingMsg = "Add a keyboard shortcut (SUPER + ALT + M) to open mosquitOmarchy at any time?"
			m.pendingNo = "Cancel"
			m.pendingYes = "Add shortcut"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		}
		return m, nil

	case aiRemovedMsg:
		// The answer only changes the greyed-out state of one row, so rebuild
		// whichever Setup-shaped screen is on top and nothing else.
		m.aiRemoved, m.aiRemovedKnown = msg.removed, msg.err == nil
		switch m.top() {
		case scrSetup:
			m.setupPicker = m.rebuildSetup()
		case scrSetupCat:
			m.setupCatPicker = m.rebuildSetupCat()
		case scrBackupOptions:
			m.backupPicker = m.rebuildBackupOptions()
		}
		return m, nil

	case setupMsg:
		m.treeLoading = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			if m.top() == scrSetup {
				m.setupPicker = m.rebuildSetup()
			}
			return m, nil
		}
		sortSetupItems(msg.items, msg.folders)
		m.setupFolders = msg.folders
		m.setupItems = msg.items
		m.setupByValue = make(map[string]SetupItemRec, len(msg.items))
		for _, it := range msg.items {
			m.setupByValue[setupValue(it.Folder, it.Key)] = it
		}
		if m.top() == scrSetup {
			m.setupPicker = m.rebuildSetup()
		}
		if m.top() == scrSetupCat {
			m.setupCatPicker = m.rebuildSetupCat()
		}
		m.learnAssets()
		return m, nil

	case backupOptionsMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			m.pop()
			return m, nil
		}
		firstBackupLoad := len(m.backupFolders) == 0
		sortSetupItems(msg.items, msg.folders)
		m.backupFolders = msg.folders
		m.backupItems = msg.items
		// All folders start folded on the FIRST load of the session. The open
		// state then lives in the model, so leaving and re-entering the page
		// keeps it; a new launch starts clean and folded. Only the selection is
		// persisted across launches.
		if firstBackupLoad {
			m.backupOpen = map[string]bool{}
		}
		m.backupChecked = map[string]bool{}
		m.backupPresent = map[string]bool{}
		for _, it := range msg.items {
			if it.Checked {
				m.backupChecked[setupValue(it.Folder, it.Key)] = true
			}
			if it.Present {
				m.backupPresent[setupValue(it.Folder, it.Key)] = true
			}
		}
		m.backupOpts.HasKeep = msg.keepass
		m.backupOpts.HasZen = msg.zen
		m.backupOpts.HasReaper = msg.reaper
		if m.top() == scrBackupOptions {
			m.backupOptPicker = m.rebuildBackupOptions()
		}
		return m, nil

	case backupManifestMsg:
		if m.top() != scrPassphrase && m.top() != scrBackupRestore {
			// The user left the restore flow while the archive was being read.
			return m, nil
		}
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not read the backup: " + msg.err.Error())
			if m.top() == scrPassphrase {
				// Wrong passphrase (or a damaged archive): keep the field so a
				// second attempt is one keystroke, not a trip back to the list.
				m.passInput = tuikit.NewPasswordInput("Passphrase for "+m.pendingFile+":", "")
				return m, m.passInput.Init()
			}
			m.backupPicker = newNavPicker("", m.backupsList()).SetSize(m.contentSize())
			if strings.HasSuffix(m.pendingFile, ".gpg") {
				os.Unsetenv("OMARCHY_BACKUP_PASSPHRASE")
				m.passphraseSet = false
				m.pendingAction = "restore-inspect"
				m.push(scrPassphrase)
				m.passInput = tuikit.NewPasswordInput("Passphrase for "+m.pendingFile+":", "")
				return m, m.passInput.Init()
			}
			return m, nil
		}
		m.restoreManifest = msg.manifest
		m.restoreManifestReady = true
		if m.top() == scrPassphrase {
			m.pop()
		}
		m.toast, _ = m.toast.SetOK("archive read — checking for updates…")
		m.restoreCheckPending = true
		return m, fetchRestoreUpdateCheckCmd()

	case restoreUpdateCheckMsg:
		m.restoreCheckPending = false
		if m.top() != scrBackupRestore {
			// The user navigated away while the update check was running.
			return m, nil
		}
		// The archive is fully read now. If the user opens Update and comes
		// back, or backs out of Restore options, show the archive list again.
		m.backupPicker = newNavPicker("", m.backupsList()).SetSize(m.contentSize())
		if msg.Err == nil && (msg.Repo || msg.Omarchy) {
			m.pendingAction = "restore-update-ask"
			var what []string
			if msg.Omarchy {
				what = append(what, "Omarchy")
			}
			if msg.Repo {
				what = append(what, "mosquitomarchy")
			}
			m.pendingMsg = "It is strongly recommended to update " + strings.Join(what, " & ") +
				" to the latest version before restoring.\n\nContinue anyway, or open the Update page first?"
			m.pendingNo = "Continue"
			m.pendingYes = "Update"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		}
		return m.openRestoreOptions()

	case queryMsg:
		switch msg.kind {
		case "status":
			if msg.err != nil {
				m.toast, _ = m.toast.SetErr(msg.err.Error())
				m.pop()
				return m, nil
			}
			m.statusRecs = msg.status
			if m.reinstallPending && m.top() == scrUpdate {
				// The "Reinstall last update" row was chosen: turn the
				// installed modules into tickable rows (all ticked, untick to
				// skip) and show them on the Update screen itself.
				m.reinstallPending = false
				m.reinstallMode = true
				m.reinstallMods = nil
				m.updateSelected = map[string]bool{}
				for _, s := range msg.status {
					if s.Excluded {
						continue
					}
					if s.State != "ok" && s.State != "partial" {
						continue
					}
					if s.Id == "" || s.Id == "apps" {
						continue
					}
					okID := true
					for _, c := range s.Id {
						if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
							okID = false
							break
						}
					}
					if !okID {
						continue
					}
					label := s.Label
					if i := strings.Index(label, " — "); i > 0 {
						label = label[:i]
					}
					if label == "" {
						label = s.Id
					}
					m.reinstallMods = append(m.reinstallMods, ItemRec{Key: s.Id, Label: label})
					m.updateSelected[s.Id] = true
				}
				m.updatePicker = m.rebuildUpdate()
				return m, nil
			}
			if m.top() == scrStatus {
				// rebuildStatus, NOT a bare statusTree(): it is the one that
				// seeds statusOpen with the categories we now know about, all
				// expanded. Calling statusTree() directly built the rows before
				// that seeding, so Status arrived with every folder collapsed
				// and the first ←/→ then flipped the whole set at once.
				m.statusPicker = m.rebuildStatus()
			}
		case "fixes":
			// The fetch existed (fetchFixesCmd) and nothing ever handled its
			// answer, so the catalog was fetched by nobody. The screen rebuilds
			// only when the list lands, which is why it opens on "loading…".
			if msg.err != nil {
				m.toast, _ = m.toast.SetErr("could not read the quick fixes: " + msg.err.Error())
				m.pop()
				return m, nil
			}
			m.quickFixes = msg.fixes
			m.quickFixLoaded = true
			if m.top() == scrQuickFixes {
				m.quickFixPicker = m.rebuildQuickFixes()
			}
		case "tweaks":
			// The tweaks catalog is informational in the TUI (the tree carries
			// the rows); storing it lets isTweakKey answer without the tree.
			if msg.err == nil {
				m.tweaks = msg.tweaks
			}
		case "backups":
			if msg.err != nil {
				m.toast, _ = m.toast.SetErr(msg.err.Error())
				m.pop()
				return m, nil
			}
			m.backupRecs = m.backupRecs[:0]
			for _, b := range msg.backups {
				if b.BackupDir != "" {
					m.backupPath = b.BackupDir
				}
				if b.File != "" {
					m.backupRecs = append(m.backupRecs, b)
				}
			}
			if m.top() == scrBackupRestore {
				m.backupPicker = newNavPicker("", m.backupsList()).SetSize(m.contentSize())
			}
		case "update":
			m.updateChecking = false
			m.updateLoaded = msg.err == nil
			if msg.err != nil {
				m.toast, _ = m.toast.SetErr(msg.err.Error())
				m.mainPicker = m.rebuildMainMenu()
				m.pop()
				return m, nil
			}
			m.updateRec = msg.update
			// A fresh check supersedes reinstall mode: real pending updates
			// go back to the normal Update screen.
			m.reinstallMode, m.reinstallPending, m.reinstallMods = false, false, nil
			// The main menu's Update square is the one place a pending update
			// is visible without opening anything, so it is rebuilt on EVERY
			// check result, not only when the menu is on top: gating on
			// scrMain meant results landing anywhere else never redrew the
			// square (late appearance), and results landing under the
			// post-run confirm never cleared it (stuck square after apply).
			// rebuildMainMenu keeps the cursor, so rebuilding unseen is free.
			m.mainPicker = m.rebuildMainMenu()
			// Everything found changed is preselected: the Update screen
			// lists the modules with ● marks and the user can un-tick any
			// module they want to skip before pressing Update.
			m.preselectUpdate()
			// Same staleness one level down: after an apply the confirm sits
			// on top, so gating on scrUpdate left the page behind it showing
			// the just-applied modules. Rebuild always (cursor + ticks kept).
			m.updatePicker = m.rebuildUpdate()
			if m.top() == scrHealth {
				m.healthPicker = m.rebuildHealth()
			}
			if m.top() == scrKBList {
				m.kbListPicker = m.rebuildKBList()
			}
			if m.top() == scrSetup {
				m.setupPicker = m.rebuildSetup()
			}
		}
		return m, nil

	case themeImagePickedMsg:
		// An image chosen in the external chooser (Theming → Select Image…).
		// Empty means the window was closed without choosing, which is a cancel
		// and must leave the screen exactly as it was — not an error to report.
		if msg.path == "" {
			return m, nil
		}
		m.themeDir = msg.dir
		m.themeImage = filepath.Base(msg.path)
		// Straight to the name: the folder is settled by having picked a file
		// inside it, so the folder and image screens have nothing left to ask.
		return m, m.themeAskName(stripImageExt(m.themeImage), "")

	case themeFolderPickedMsg:
		if msg.path == "" {
			return m, nil
		}
		return m, setThemeDefaultDirCmd(msg.path)

	case themeListMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetWarn("could not list the themes: " + msg.err.Error())
			return m, nil
		}
		m.themeList = msg.themes
		m.themeChecked = map[string]bool{}
		m.push(scrThemeUninstall)
		m.themeUninstallPicker = m.rebuildThemeUninstall()
		return m, nil

	case themeStockMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetWarn("could not read the stock themes: " + msg.err.Error())
			return m, nil
		}
		m.themeStock = msg.present
		m.push(scrThemeRestore)
		m.themeRestorePicker = m.rebuildThemeRestore()
		return m, nil

	case toastThemeMsg:
		m.toast, _ = m.toast.SetOK(msg.text)
		return m, nil

	case themePickErrMsg:
		m.toast, _ = m.toast.SetWarn(msg.err.Error())
		return m, nil

	case assetWatchMsg:
		// Presence is a glob + stat per gated key, once a second; the backend
		// is only asked when a candidate's size+mtime stopped moving.
		if (m.top() == scrSetup || m.top() == scrSetupCat) && len(m.asset.globs) > 0 {
			return m, tea.Batch(scanAssetsCmd(m.asset.globs, m.asset.sig, m.asset.stable, m.asset.checked),
				assetWatchTickCmd())
		}
		return m, assetWatchTickCmd()

	case assetScanMsg:
		m.asset.sig = msg.sig
		m.asset.stable = msg.stable
		m.asset.checked = msg.checked
		for _, key := range msg.gone {
			m.setAssetGated(key)
		}
		if len(msg.verify) > 0 {
			return m, fetchAssetReadyCmd(msg.verify)
		}
		return m, nil

	case assetReadyMsg:
		if msg.err != nil {
			return m, nil
		}
		for _, key := range msg.keys {
			m.setAssetReady(key)
		}
		return m, nil

	case assetMissingMsg:
		if m.top() != scrConfirm || m.pendingAction != "download-assets-prompt" {
			return m, nil
		}
		// A fast Enter/Esc/Enter leaves an older fetch in flight: it must not
		// repaint the prompt now asking about another module.
		if len(m.pendingArgs) > 0 && msg.key != m.pendingArgs[0] {
			return m, nil
		}
		if msg.err != nil {
			m.pendingMsg = "Could not read the required archives: " + msg.err.Error()
			m.confirm.Message = m.pendingMsg
			return m, nil
		}
		if len(msg.items) == 0 {
			m.pendingMsg = "No missing archive detected for " + msg.key + "."
			m.confirm.Message = m.pendingMsg
			return m, nil
		}
		message, canDownload, page := assetPromptMessage(msg.key, msg.items)
		m.pendingMsg = message
		m.confirm = tuikit.NewConfirm(m.pendingMsg, "Cancel", "Download")
		if page != "" {
			m.confirm = m.confirm.WithExtra("Open download page", "o")
		}
		if !canDownload {
			// No direct URL: the page is the only action, so it sits on the
			// Yes button. Mark it so Yes opens the browser instead of running
			// a download that does not exist.
			m.confirm = tuikit.NewConfirm(m.pendingMsg, "Cancel", "Open download page")
			m.pendingArgs = []string{msg.key, "page"}
		}
		return m, nil

	case assetDownloadsMsg:
		var finished []string
		if msg.err == nil {
			if m.assetDL == nil {
				m.assetDL = make(map[string]AssetDownloadRec)
			}
			for _, r := range msg.items {
				if r.Status == "active" || r.Status == "done" || r.Status == "failed" {
					m.assetDL[r.Key] = r
				}
				if r.Status == "done" {
					finished = append(finished, r.Key)
				}
			}
			switch m.top() {
			case scrSetup:
				m.setupPicker = m.rebuildSetup()
			case scrSetupCat:
				m.setupCatPicker = m.rebuildSetupCat()
			case scrConfirm:
				if m.pendingAction == "download-assets-prompt" && len(m.pendingArgs) > 0 {
					key := m.pendingArgs[0]
					if d, ok := m.assetDL[key]; ok {
						m.pendingMsg = "Archive download in progress for " + key +
							fmt.Sprintf("\n\n%s — %d%%\n\nWait here, or leave: the download continues.", d.Name, d.Pct)
						m.confirm.Message = m.pendingMsg
					}
				}
			}
		}
		if len(finished) > 0 {
			return m, fetchAssetReadyCmd(finished)
		}
		return m, nil

	case spaceMsg:
		m.applySpaceMsg(msg)
		return m, nil

	case tuikit.PickerResultMsg:
		return m.screenPicked(msg)

	case tuikit.PickerToggleMsg:
		switch m.top() {
		case scrAddons:
			v := msg.Value
			if strings.HasPrefix(v, tuikit.TreeFolderPrefix) {
				cat := strings.TrimPrefix(v, tuikit.TreeFolderPrefix)
				m.addonsOpen[cat] = !m.addonsOpen[cat]
			} else if strings.HasPrefix(v, tuikit.TreeItemPrefix) {
				name := strings.TrimPrefix(v, tuikit.TreeItemPrefix)
				m.addonsSel[name] = !m.addonsSel[name]
			}
			m.addonsPicker = m.rebuildAddons().KeepCursor(v)
			return m, nil
		case scrSetupCat:
			v := msg.Value
			if strings.HasPrefix(v, "cat:") {
				m.toggleFolder(strings.TrimPrefix(v, "cat:"))
			} else if strings.HasPrefix(v, "item:") {
				m.toggle(v)
			}
			m.setupCatPicker = m.rebuildSetupCat()
		case scrBackupApps:
			v := msg.Value
			if strings.HasPrefix(v, "cat:") {
				toggleTreeFolder(m.backupItems, m.backupChecked, m.backupFolders, strings.TrimPrefix(v, "cat:"))
			} else if strings.HasPrefix(v, "item:") {
				if m.backupChecked[v] {
					delete(m.backupChecked, v)
				} else {
					m.backupChecked[v] = true
				}
			}
			// Saved HERE, on the keystroke, not when the backup runs: leaving
			// this screen and coming back has to show the same ticks, and so
			// does quitting the TUI.
			saveBackupSelection(m.backupItems, m.backupChecked)
			m.backupAppsPicker = m.rebuildBackupApps()
		case scrRestoreApps:
			if strings.HasPrefix(msg.Value, "cat:") {
				toggleTreeFolder(m.restoreItems(), m.restoreAppsChecked, m.restoreFolders(),
					strings.TrimPrefix(msg.Value, "cat:"))
			} else if strings.HasPrefix(msg.Value, "item:") {
				if m.restoreAppsChecked[msg.Value] {
					delete(m.restoreAppsChecked, msg.Value)
				} else {
					m.restoreAppsChecked[msg.Value] = true
				}
			}
			m.restoreAppsPicker = m.rebuildRestoreApps()
		case scrUpdate:
			if msg.Value == "" || msg.Value == "repo" || msg.Value == "back" || msg.Value == "apply" {
				return m, nil
			}
			m.toggleUpdate(msg.Value)
			m.updatePicker = m.rebuildUpdate()
		case scrHealth:
			// "Back" is navigation, not a healable piece: ticking it would
			// draw a selection mark on a row that has nothing to re-apply.
			if msg.Value != "back" {
				m.toggleHealth(msg.Value)
			}
			m.healthPicker = m.rebuildHealth()
		case scrSetup:
			// Tab on a FOLDER ticks the whole folder (or unticks it when
			// everything tickable already is) — the only gesture that fills
			// the folder's square. Tab on a row ticks just that row.
			if strings.HasPrefix(msg.Value, "cat:") {
				m.toggleFolder(strings.TrimPrefix(msg.Value, "cat:"))
			} else if strings.HasPrefix(msg.Value, "item:") {
				m.toggle(msg.Value)
			}
			m.setupPicker = m.rebuildSetup()
		case scrKBList:
			if strings.HasPrefix(msg.Value, "kb:") {
				v := strings.TrimPrefix(msg.Value, "kb:")
				if m.kbSel[v] {
					delete(m.kbSel, v)
				} else {
					m.kbSel[v] = true
				}
				m.kbListPicker = m.rebuildKBList()
			}
		case scrQuickFixes:
			// Same reasoning as scrMenuEntries below: this global switch runs
			// first and returns unconditionally, so a Tab branch inside the
			// screen's own case would be dead code and tab/x would do nothing.
			if m.quickFixChecked == nil {
				m.quickFixChecked = map[string]bool{}
			}
			if _, id, ok := tuikit.TreeSplit(msg.Value); ok {
				m.quickFixChecked[id] = !m.quickFixChecked[id]
				m.quickFixPicker = m.rebuildQuickFixes()
			}
			return m, nil
		case scrMenuEntries:
			// Handled HERE and not in the scrMenuEntries screen case below:
			// this global switch runs first and returned unconditionally, so
			// the screen's own PickerToggleMsg branch was dead code and tab/x
			// did nothing at all on the Menu entries screen.
			if m.menuEntryChecked != nil {
				name := strings.TrimPrefix(msg.Value, "mentry:")
				if name != msg.Value {
					// Only the DESIRED state flips here. Present stays as the
					// backend reported it, so "(installed)" keeps telling the
					// truth until the apply really ran.
					m.menuEntryChecked[name] = !m.menuEntryChecked[name]
					m.menuEntriesPicker = m.rebuildMenuEntriesPicker()
				}
			}
		}
		return m, nil

	case tuikit.PickerSortMsg:
		// Left/Right collapse/expand the folder under the cursor (the
		// audio-plugin-manager's folder convention), not a sort.
		switch m.top() {
		case scrSetup:
			// Left/Right fold the folder under the cursor, on the ONE page:
			// there is no second level to go into any more, so the arrows that
			// used to sort here have nothing else to do. "Menu entries" folds
			// like a category; its blocks open their own page on Enter.
			// Shared rule: a folder under the cursor folds itself (never its
			// parent or its own subfolders); from a leaf, ← only moves the
			// cursor up to that folder's name.
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.setupPicker.items, m.setupPicker.SelectedValue()); inTree {
				_, id, ok := tuikit.TreeSplit(fv)
				if !ok {
					return m, nil
				}
				if msg.Dir > 0 {
					m.folderOpen[id] = true
				} else if !focusOnly {
					delete(m.folderOpen, id)
				}
				m.setupPicker = m.rebuildSetup()
				m.setupPicker = m.setupPicker.KeepCursor(fv)
			}
		case scrSetupCat:
			// The level-2 category page advertises fold keys too; route them
			// through the same shared rule as the one-page Setup tree.
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.setupCatPicker.items, m.setupCatPicker.SelectedValue()); inTree {
				_, id, ok := tuikit.TreeSplit(fv)
				if !ok {
					return m, nil
				}
				if msg.Dir > 0 {
					m.folderOpen[id] = true
				} else if !focusOnly {
					delete(m.folderOpen, id)
				}
				m.setupCatPicker = m.rebuildSetupCat().KeepCursor(fv)
			}
		case scrAddons:
			// Left/Right collapse/expand the category the cursor is in, exactly
			// like Setup. Without this the arrows reached the picker's sort
			// message and did nothing on a tree.
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.addonsPicker.items, m.addonsPicker.SelectedValue()); inTree {
				_, id, ok := tuikit.TreeSplit(fv)
				if !ok {
					return m, nil
				}
				if msg.Dir > 0 {
					m.addonsOpen[id] = true
				} else if !focusOnly {
					delete(m.addonsOpen, id)
				}
				m.addonsPicker = m.rebuildAddons().KeepCursor(fv)
			}
		case scrQuickFixes:
			if m.quickFixesOpen == nil {
				m.quickFixesOpen = map[string]bool{}
			}
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.quickFixPicker.items, m.quickFixPicker.SelectedValue()); inTree {
				_, id, ok := tuikit.TreeSplit(fv)
				if !ok {
					return m, nil
				}
				// Store false rather than deleting: quickFixesList defaults an
				// unseen category to open, which would undo the collapse.
				if msg.Dir > 0 {
					m.quickFixesOpen[id] = true
				} else if !focusOnly {
					m.quickFixesOpen[id] = false
				}
				m.quickFixPicker = m.rebuildQuickFixes().KeepCursor(fv)
			}
		case scrStatus:
			// Status is a tree too. The arrows were advertised in its hint but
			// never handled, so they did nothing; `l` now folds it through the
			// same path.
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.statusPicker.Items(), m.statusPicker.SelectedValue()); inTree {
				id := strings.TrimPrefix(fv, "status-cat:")
				// Store false rather than deleting: rebuildStatus treats an
				// unseen category as open, which would re-open what we just
				// closed.
				if msg.Dir > 0 {
					m.statusOpen[id] = true
				} else if !focusOnly {
					m.statusOpen[id] = false
				}
				m.statusPicker = m.rebuildStatus().KeepCursor(fv)
			}
		case scrBackupOptions:
			// Left/Right toggles the focused option. Per-app choices live in
			// their own sub-menu; keybindings and Hyprland are direct rows.
			switch m.backupOptPicker.SelectedValue() {
			case "encrypt":
				m.backupOpts.Encrypt = !m.backupOpts.Encrypt
			case "keybindings":
				m.backupOpts.Keybindings = cycleKeybindings(m.backupOpts.Keybindings, msg.Dir)
			case "bar":
				m.backupOpts.Bar = !m.backupOpts.Bar
			case "hyprland":
				m.backupOpts.Hyprland = !m.backupOpts.Hyprland
			default:
				return m, nil
			}
			// Saved on every change, not on the way out: "retained when leaving
			// the page" also has to cover closing the TUI by any route, and a
			// save-on-leave only fires for the leave that happens to be coded.
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		case scrBackupAppSettings:
			switch m.backupAppPicker.SelectedValue() {
			case "vst":
				m.backupOpts.VST = m.cycleBackupVST(msg.Dir)
			case "keepass":
				m.backupOpts.Keepass = !m.backupOpts.Keepass
			case "keepass-settings":
				m.backupOpts.KeepassSettings = !m.backupOpts.KeepassSettings
			case "zen":
				m.backupOpts.Zen = !m.backupOpts.Zen
			case "mixbay":
				m.backupOpts.Mixbay = !m.backupOpts.Mixbay
			case "reaper":
				m.backupOpts.Reaper = cycleReaper(m.backupOpts.Reaper, msg.Dir)
			case "keybindings":
				m.backupOpts.Keybindings = cycleKeybindings(m.backupOpts.Keybindings, msg.Dir)
			default:
				return m, nil
			}
			saveBackupOpts(m.backupOpts)
			m.backupAppPicker = m.rebuildBackupAppSettings()
			return m, nil
		case scrRestoreOptions:
			switch m.restorePicker.SelectedValue() {
			case "vst":
				m.restoreOpts.VST = !m.restoreOpts.VST
			case "reaper":
				m.restoreOpts.Reaper = !m.restoreOpts.Reaper
			case "zen":
				m.restoreOpts.Zen = !m.restoreOpts.Zen
			case "mixbay":
				m.restoreOpts.Mixbay = !m.restoreOpts.Mixbay
			case "keepass":
				m.restoreOpts.Keepass = !m.restoreOpts.Keepass
			case "keepass-settings":
				m.restoreOpts.KeepassSettings = !m.restoreOpts.KeepassSettings
			case "themes":
				m.restoreOpts.Themes = !m.restoreOpts.Themes
			case "omarchy-plugins":
				m.restoreOpts.OmarchyPlugins = !m.restoreOpts.OmarchyPlugins
			case "bar":
				m.restoreOpts.Bar = !m.restoreOpts.Bar
			case "hyprland":
				m.restoreOpts.Hyprland = !m.restoreOpts.Hyprland
			case "keybindings":
				m.restoreOpts.Keybindings = cycleRestoreKeybindings(m.restoreOpts.Keybindings, m.restoreManifest.Keybindings, msg.Dir)
			case "mode":
				if m.restoreOpts.Mode == "safe" {
					m.restoreOpts.Mode = "full"
				} else {
					m.restoreOpts.Mode = "safe"
				}
				m.restoreNotice = restoreModeNotice(m.restoreOpts.Mode)
			case "latest":
				m.restoreOpts.Latest = !m.restoreOpts.Latest
			default:
				return m, nil
			}
			m.restorePicker = m.rebuildRestoreOptions()
			return m, nil
		case scrBackupApps:
			if fv, focusOnly, ok := tuikit.TreeFoldIntent(m.backupAppsPicker.items, m.backupAppsPicker.SelectedValue()); ok {
				folder := folderOfValue(fv)
				if folder == "" {
					return m, nil
				}
				if msg.Dir > 0 {
					m.backupOpen[folder] = true
				} else if !focusOnly {
					delete(m.backupOpen, folder)
				}
				m.backupAppsPicker = m.rebuildBackupApps().KeepCursor(fv)
			}
		case scrRestoreApps:
			if fv, focusOnly, ok := tuikit.TreeFoldIntent(m.restoreAppsPicker.items, m.restoreAppsPicker.SelectedValue()); ok {
				folder := folderOfValue(fv)
				if folder == "" {
					return m, nil
				}
				if msg.Dir > 0 {
					m.restoreAppsOpen[folder] = true
				} else if !focusOnly {
					delete(m.restoreAppsOpen, folder)
				}
				m.restoreAppsPicker = m.rebuildRestoreApps().KeepCursor(fv)
			}
		}
		return m, nil

	case cleanupPreviewMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetWarn("could not measure the cleanup: " + msg.err.Error())
			return m, nil
		}
		m.pendingAction = "cleanup"
		m.pendingArgs = append([]string{}, msg.ids...)
		lines := make([]string, 0, len(msg.preview.Items))
		for _, it := range msg.preview.Items {
			size := humanBytes(it.Bytes)
			if it.Bytes == 0 {
				size = "repair only"
			}
			label := cleanupLabels[it.ID]
			if label == "" {
				label = it.ID
			}
			lines = append(lines, fmt.Sprintf("%s — %s", label, size))
		}
		after := msg.preview.Free + msg.preview.Bytes
		if msg.preview.Bytes > 0 {
			m.pendingMsg = fmt.Sprintf(
				"Clean up about %s?\n\nFree space: %s now → about %s after.\n\nNothing in a VM disk, plugin folder or backup is deleted.",
				humanBytes(msg.preview.Bytes), humanBytes(msg.preview.Free), humanBytes(after))
		} else {
			m.pendingMsg = fmt.Sprintf(
				"Run the selected repairs?\n\nNo files would be deleted. Free space: %s.",
				humanBytes(msg.preview.Free))
		}
		m.pendingNo, m.pendingYes = "No", "Yes"
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
		if len(lines) > 0 {
			m.confirm = m.confirm.SetList("Selected cleanups", lines, 8)
		}
		m.push(scrConfirm)
		return m, nil

	case tuikit.ConfirmResultMsg:
		if m.top() != scrConfirm {
			return m, nil
		}
		if m.pendingAction == "download-assets-prompt" {
			key := "ableton-wires-wl"
			pageOnly := len(m.pendingArgs) > 1 && m.pendingArgs[1] == "page"
			if len(m.pendingArgs) > 0 {
				key = m.pendingArgs[0]
			}
			m.pendingArgs = nil
			m.pendingAction = ""
			if msg.Canceled {
				// Esc must leave the prompt. The old early return kept the
				// confirm up on "Checking required archives…" for good.
				m.pop()
				return m, nil
			}
			if msg.Extra || (msg.Yes && pageOnly) {
				// Open the page without a log screen or a second confirmation:
				// return to the tree and let the detached browser do the work.
				m.pop()
				return m, openDownloadPageCmd(key)
			}
			if msg.Yes {
				m.toast, _ = m.toast.SetWarn("! archive download started in the background")
				return m.startWorking("Downloading archive", workingArgs("download-assets", []string{key})...)
			}
			return m, nil
		}
		if m.pendingAction == "add-shortcut" {
			// Answered either way: never ask again. Preserve the choice so
			// Health and module updates respect an intentional skip.
			state := "skipped"
			if !msg.Canceled && msg.Yes {
				state = "accepted"
			}
			m.shortcutSkipped = state == "skipped"
			markShortcutPrompted(state)
		}
		// If REAPER is still open, keep the confirm up and re-check rather than
		// popping it and silently dropping the user's answer.
		if m.reaperRunning && !msg.Canceled && (msg.Yes || msg.Extra) && (m.pendingAction == "reaper-custom-config" || m.pendingAction == "reaper-custom-config-revert") {
			m.reaperRetryAsked = true
			return m, fetchReaperRunningCmd()
		}
		m.pop()
		if m.cancelRunAsking {
			// Only an explicit Yes stops the run; Esc/No keeps it going.
			m.cancelRunAsking = false
			if !msg.Canceled && msg.Yes {
				m.runCanceled = true
				m.runner.Cancel()
			}
			return m, nil
		}
		// P in Uninstall undoes the P install: restore the backups, drop the
		// files the install created. Its own prompt has only Yes/No.
		if m.pendingAction == "reaper-custom-config-revert" {
			if msg.Canceled || !msg.Yes {
				m.pendingAction = ""
				return m, nil
			}
			m.pendingAction = ""
			return m.startWorking("Restoring the REAPER config",
				workingArgs("reaper-custom-config-revert", nil)...)
		}
		// REAPER config: the three buttons are Cancel / Fira Sans fonts /
		// Roboto fonts (the default). Extra carries the Fira Sans choice.
		if m.pendingAction == "reaper-custom-config" {
			if msg.Canceled || (!msg.Yes && !msg.Extra) {
				m.pendingAction = ""
				return m, nil
			}
			fonts := "system"
			if msg.Extra {
				fonts = "reapertips"
			}
			m.pendingAction = ""
			return m.startWorking("Installing the Reaper config",
				workingArgs("reaper-custom-config", []string{fonts})...)
		}
		if msg.Canceled || !msg.Yes {
			if m.pendingAction == "kb-add" {
				// Back to the key entry with its text, ready to edit/resume.
				m.pendingAction = ""
				return m.resumeKeyEntry()
			}
			if m.pendingAction == "backup" {
				m.cleanupBackupSelection()
			}
			if m.pendingAction == "restore-review" {
				m.pendingAction = ""
				m.pendingArgs = nil
				if m.restoreSelFile != "" {
					_ = os.Remove(m.restoreSelFile)
					m.restoreSelFile = ""
				}
				return m, nil
			}
			if m.pendingAction == "add-shortcut" {
				m.pendingAction = ""
				return m, fetchHealthCmd()
			}
			if m.pendingAction == "restore-update-ask" {
				// Continue (the default) skips the recommendation and goes
				// straight to the restore options.
				return m.openRestoreOptions()
			}
			if m.pendingAction == "update-reboot" {
				if msg.Canceled {
					// Esc: back to the Update screen, no log, no restart.
					return m, nil
				}
				// "See log": the streamed transcript, like any finished run.
				m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
				m.push(scrInfo)
				return m, nil
			}
			if m.pendingAction == "quick-fixes" {
				// Declined: nothing runs, and the ticks stay as they were so
				// the set can be adjusted and applied straight away.
				return m, nil
			}
			if m.pendingAction == "kb-reload-ask" {
				return m, fetchKbCmd() // declined reload: refresh the list anyway
			}
			if m.pendingAction == "preinstalls-remove" || m.pendingAction == "preinstalls-install" {
				// The single confirmation covered the WHOLE selection, stock
				// apps and modules alike: "Cancel"/"Keep them" keeps all of
				// it. (Each action used to answer for itself, so declining the
				// stock half still ran the module half.)
				m.pendingInstallPlan = nil
				m.uninstallWait, m.uninstallMsg = nil, ""
				m.pendingArgs = nil
				m.pendingAction = ""
				m.toast, _ = m.toast.SetWarn("nothing changed")
				return m, nil
			}
			if strings.HasPrefix(m.pendingAction, "ableton-") {
				// "Back" (or Esc): do not open the log, but still finish the
				// Ableton flow (refresh the tree, resume batched work).
				return m.finishAbleton(m.pendingAction)
			}
			return m, nil
		}
		switch m.pendingAction {
		case "backup-reset-present":
			m.backupChecked = map[string]bool{}
			for v := range m.backupPresent {
				m.backupChecked[v] = true
			}
			saveBackupSelection(m.backupItems, m.backupChecked)
			m.backupAppsPicker = m.rebuildBackupApps()
			m.toast, _ = m.toast.SetOK(fmt.Sprintf("%d installed item(s) selected", len(m.backupChecked)))
			return m, nil
		case "add-shortcut":
			return m.startWorking("Adding the shortcut", workingArgs("add-shortcut", nil)...)
		case "restore-review":
			return m.startRestore(append([]string(nil), m.pendingArgs...))
		case "restore-update-ask":
			// The user chose Update: open the Update page. This is an explicit
			// request, so a fresh check is allowed here.
			m.push(scrUpdate)
			m.updateSelected = map[string]bool{}
			m.reinstallMode, m.reinstallPending, m.reinstallMods = false, false, nil
			m.updateLoaded = false
			m.updatePicker = newNavPicker("", []tuikit.PickerItem{{Display: "checking…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchUpdateCheckCmd()
		case "theme-remove-any":
			names := append([]string{}, m.pendingArgs...)
			m.pendingArgs = nil
			mm, cmd := m.startWorking(
				fmt.Sprintf("Removing %d theme(s)", len(names)),
				workingArgs("theme-remove-any", names)...)
			mm.themeRemoveCount = len(names)
			return mm, cmd
		case "theme-create":
			// Streamed through the runner like every other long action, so a
			// slow palette extraction is visible instead of freezing the
			// screen. The name comes from themePendingName, set when the name
			// field was submitted: TextInput has no getter, so it cannot be
			// read back here.
			name := m.themePendingName
			// Drop the WHOLE theming stack, not one screen. The flow grew a
			// step — main -> folder -> name -> confirm — and popping once left
			// folder underneath, so the runner replaced the confirm on a
			// four-deep stack. The success screen then pushed on top of that:
			// it WAS shown, but "Back" walked up through screens the user
			// thought they had already left, and the prompt to apply read as one
			// step of a wizard nobody could get out of.
			//
			// Rewinding to main and pushing the runner is what the other
			// actions do, and it makes the success screen the only thing between
			// the user and the menu.
			m.nav = []screen{scrMain}
			m.themeDonePicker = m.rebuildThemeDone()
			return m.startWorking("Creating the theme",
				workingArgs("theme-create", []string{m.themeDir, m.themeImage, name, "no"})...)
		case "quick-repairs":
			// Fixes and tweaks use different backend subcommands. The set the
			// user ticked can contain both, so run fixes first and queue the
			// tweaks as the next stage (the runner's stage queue already
			// handles "run this, then that").
			fixes := m.pendingFixIDs
			m.pendingFixIDs = nil
			tweaks := append([]string{}, m.pendingArgs...)
			m.pendingArgs = nil
			m.installStageQueue = nil
			if len(tweaks) > 0 {
				m.installStageQueue = []installStage{{kind: "tweaks", plan: tweaks}}
			}
			if len(fixes) > 0 {
				m.pendingAction = "quick-fixes"
				return m.startWorking("Applying quick fixes", workingArgs("fixes-run", fixes)...)
			}
			m.pendingAction = "quick-tweaks"
			return m.startWorking("Applying tweaks", workingArgs("tweaks-run", tweaks)...)
		case "quick-fixes":
			// Streamed like a module: the fix's own output is visible while it
			// runs, a dated log is written for the run and success ends on the
			// "finished — view the log?" confirmation. The old silent path
			// buffered everything and left no log at all.
			ids := m.pendingFixIDs
			m.pendingFixIDs = nil
			return m.startWorking("Applying quick fixes", workingArgs("fixes-run", ids)...)
		case "cleanup":
			ids := append([]string{}, m.pendingArgs...)
			m.pendingArgs = nil
			return m.startWorking("Cleaning temporary files",
				workingArgs("cleanup", []string{strings.Join(ids, ",")})...)
		case "quick-tweaks":
			// Same streamed shape as quick-fixes: a tweak that installs
			// packages or builds AUR dependencies takes minutes, and every
			// plain tweak now gets a log and a success confirmation too.
			ids := m.pendingFixIDs
			m.pendingFixIDs = nil
			return m.startWorking("Applying tweaks", workingArgs("tweaks-run", ids)...)
		case "download-assets-prompt":
			key := "ableton-wires-wl"
			if len(m.pendingArgs) > 0 {
				key = m.pendingArgs[0]
			}
			m.toast, _ = m.toast.SetWarn("! archive download started in the background")
			m.pendingArgs = nil
			return m.startWorking("Downloading archive", workingArgs("download-assets", []string{key})...)
		case "davinci-alt-drivers":
			return m.startWorking("Applying the Radeon 780M OpenCL profile",
				workingArgs("davinci-alt-drivers", nil)...)
		case "davinci-alt-drivers-revert":
			return m.startWorking("Restoring the initial DaVinci drivers",
				workingArgs("davinci-alt-drivers-revert", nil)...)
		case "ableton-move-patch":
			return m.startWorking("Applying the Ableton Move wine step",
				workingArgs("run-patch", []string{"apps", "ableton-move"})...)
		case "ableton-move-revert":
			return m.startWorking("Restoring the Ableton Move state",
				workingArgs("remove-patch", []string{"apps", "ableton-move"})...)
		case "ableton-native-move-patch":
			return m.startWorking("Applying the Ableton Move USB rule (Native)",
				workingArgs("run-patch", []string{"apps", "ableton-native-move"})...)
		case "ableton-native-move-revert":
			return m.startWorking("Restoring the Ableton Move state (Native)",
				workingArgs("remove-patch", []string{"apps", "ableton-native-move"})...)
		case "preinstalls-remove":
			// The only path that ever reaches `pacman -Rns`: an explicit "Remove
			// them". Reached from Enter AND from back, both through the same
			// confirmation.
			return m, preinstallsRemoveCmd(m.pendingArgs)
		case "preinstalls-install":
			// Setup's missing stock apps. The module half of a mixed selection
			// follows once this finishes (see resumeAfterPreinstalls).
			return m, preinstallsInstallCmd(m.pendingArgs)

		case "addons":
			args := append([]string{}, m.pendingArgs...)
			return m.startWorking("Applying addons", workingArgs("addons-apply", args)...)
		case "kb-add":
			m.kbManual = false
			return m.startWorking("Binding the key", workingArgs("kb-add", m.pendingArgs)...)
		case "kb-remove":
			return m.startWorking("Removing keybindings", workingArgs("kb-remove", m.pendingArgs)...)
		case "kb-reset":
			return m.startWorking("Resetting keybindings", workingArgs("kb-reset", nil)...)
		case "kb-reload-ask":
			return m.startWorking("Reloading Hyprland", workingArgs("kb-reload", nil)...)
		case "apply":
			// Pre-flight: some apps need a manually-downloaded installer. Check
			// BEFORE running so a missing file becomes a clear prompt naming it,
			// instead of a failure buried in the run log.
			return m, fetchMissingAssetsCmd(m.pendingArgs)
		case "update":
			return m.startWorking("Re-applying modules", workingArgs("update", m.pendingArgs)...)
		case "menu-entries":
			// Strip or restore each changed entry, then re-list so the rows
			// show what is really in the menu file instead of the state that
			// was asked for.
			for _, name := range m.pendingArgs {
				how := "strip"
				if m.menuEntryChecked[name] {
					how = "restore"
				}
				if _, eErr := runQuick("menu-entries", how, name); eErr != nil {
					m.toast, _ = m.toast.SetErr("could not apply " + name)
				}
			}
			return m, fetchMenuEntriesCmd()
		case "update-modules":
			mods := m.updateRec.Modules
			if m.reinstallMode {
				mods = m.reinstallMods
			}
			if n := m.updateSelectedCount(); n == 0 && len(mods) > 0 {
				m.toast, _ = m.toast.SetWarn("all modules skipped — press tab on the Update screen to re-include them")
				return m, nil
			}
			label := "Updating modules"
			if m.reinstallMode {
				label = "Re-applying modules"
			}
			return m.startWorking(label, workingArgs("update-modules", m.updateKeys())...)
		case "update-repo":
			return m.startWorking("Updating the repo", workingArgs("update-repo", nil)...)
		case "backup":
			if m.backupOpts.Encrypt {
				m.pendingAction = "backup-encrypted"
				m.push(scrPassphrase)
				m.passInput = tuikit.NewPasswordInput("Backup passphrase (AES-256):", "")
				return m, m.passInput.Init()
			}
			return m.startWorking("Backing up", workingArgs("backup", m.pendingArgs)...)
		case "restore":
			return m.startWorking("Restoring", workingArgs("restore", []string{m.pendingFile})...)
		case "apply-patches":
			args := append([]string{"apps"}, m.pendingPatchKeys...)
			return m.startWorking("Applying the patch", workingArgs("run-patch", args)...)
		case "remove-patches":
			args := append([]string{"apps"}, m.pendingPatchKeys...)
			return m.startWorking("Removing the patch", workingArgs("remove-patch", args)...)
		case "heal":
			return m.startWorking("Re-applying the missing pieces", workingArgs("heal", m.pendingArgs)...)
		case "uninstall":
			return m.startWorking("Uninstalling", workingArgs("uninstall", m.pendingArgs)...)
		case "close":
			m.quit = true
			return m, tea.Quit
		case "ableton-install-ok", "ableton-install-err", "ableton-uninstall-ok", "ableton-uninstall-err":
			// Same log frame as a runner action; remember which follow-up to
			// run when the frame is dismissed.
			m.abletonLogReturn = m.pendingAction
			m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
			m.push(scrInfo)
			return m, nil
		case "elevation-failed", "run-errors", "run-done-log":
			// Show the full streamed log in the scrollable Info screen; the
			// prompt itself was already popped, so closing the log returns to
			// the previous menu. "run-done-log" is the same prompt on the
			// success path — a successful run has just as much to show.
			m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
			m.push(scrInfo)
			return m, nil
		case "update-reboot":
			// Restart, not quit: main() relaunches through the dispatcher
			// (see there), so a pending rebuild is applied and the new
			// version opens instead of this stale one.
			m.restart = true
			m.quit = true
			return m, tea.Quit
		}
		return m, nil

	case tuikit.InputResultMsg:
		// The theme flow's two text screens. Handled here, before the
		// passphrase/keybinding cases, because Enter on a TextInput arrives as
		// InputResultMsg and never as a picker result.
		if m.top() == scrThemeInput {
			if msg.Canceled {
				m.pop()
				return m, nil
			}
			return m.themeInputDone(msg.Value)
		}
		if m.top() == scrThemeName {
			if msg.Canceled {
				m.pop() // back to the image list
				return m, nil
			}
			name := strings.TrimSpace(msg.Value)
			if name == "" {
				m.toast, _ = m.toast.SetWarn("a theme needs a name")
				return m, nil
			}
			m.themePendingName = name
			// Straight to the confirmation: the theme is named, the image and
			// folder are known, so this is the last decision before the build.
			m.pendingAction = "theme-create"
			m.pendingMsg = fmt.Sprintf(
				"Create the theme '%s' from %s?\n\nFolder: %s",
				name, m.themeImage, m.themeDir)
			m.pendingNo = "Cancel"
			m.pendingYes = "Create"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		}
		if m.top() == scrBackupName {
			if msg.Canceled {
				m.pop()
				return m, nil
			}
			// Trimmed, and an empty answer is a VALID answer: it means "name it
			// by its date", which is what the row said before anything was typed.
			// Refusing empty here would make the name un-clearable.
			m.backupOpts.Name = strings.TrimSpace(msg.Value)
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			m.pop()
			return m, nil
		}
		if m.top() != scrPassphrase && m.top() != scrKBInput {
			return m, nil
		}
		if m.top() == scrKBInput {
			if msg.Canceled {
				// Esc leaves the custom flow back to the categories. This
				// used to toast and stay put, so Esc could never leave this
				// screen: every press just re-toasted on the same input.
				m.kbInputStep = 0
				m.pop()
				return m, nil
			}
			if msg.Value == "" {
				m.toast, _ = m.toast.SetWarn("the label and the command are both required")
				return m, m.kbInput.Init()
			}
			if strings.Contains(msg.Value, "\"") {
				m.toast, _ = m.toast.SetWarn("quotes are not allowed")
				return m, m.kbInput.Init()
			}
			if m.kbInputStep == 2 {
				// Manual key entry from the key picker: validate and look up
				// the combo in the backend, which also says who owns it.
				combo := strings.TrimSpace(msg.Value)
				m.kbInputStep = 0
				m.kbManual = true
				m.pop()
				return m, fetchKbCheckCmd(combo)
			}
			if m.kbInputStep == 0 {
				m.kbCustomLabel = msg.Value
				m.kbInputStep = 1
				m.kbInput = tuikit.NewTextInput("Command to run:", "")
				return m, m.kbInput.Init()
			}
			m.kbPending = KbCatItem{Label: m.kbCustomLabel, Cmd: msg.Value, Type: "cmd"}
			m.kbInputStep = 0
			return m, fetchKbFreeCmd()
		}
		pass := msg.Value
		if msg.Canceled {
			m.pop()
			m.pendingPass = ""
			if m.pendingAction == "restore-inspect" {
				os.Unsetenv("OMARCHY_BACKUP_PASSPHRASE")
				m.passphraseSet = false
				m.pendingAction = ""
				m.backupPicker = newNavPicker("", m.backupsList()).SetSize(m.contentSize())
			}
			if m.pendingAction == "backup-encrypted" || m.pendingAction == "backup-encrypted-confirm" {
				m.cleanupBackupSelection()
			}
			return m, nil
		}
		switch m.pendingAction {
		case "restore-inspect":
			if pass == "" {
				m.pop()
				m.pendingAction = ""
				m.backupPicker = newNavPicker("", m.backupsList()).SetSize(m.contentSize())
				m.toast, _ = m.toast.SetWarn("empty passphrase — canceled")
				return m, nil
			}
			os.Setenv("OMARCHY_BACKUP_PASSPHRASE", pass)
			m.passphraseSet = true
			m.pop()
			m.backupPicker = newNavPicker("", []tuikit.PickerItem{{Display: "Decrypting and reading archive…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchBackupManifestCmd(m.pendingFile)
		case "backup-encrypted":
			if pass == "" {
				m.pop()
				m.cleanupBackupSelection()
				m.toast, _ = m.toast.SetWarn("empty passphrase — canceled")
				return m, nil
			}
			// Ask a second time and only encrypt when both entries match.
			m.pendingPass = pass
			m.pendingAction = "backup-encrypted-confirm"
			m.passInput = tuikit.NewPasswordInput("Confirm the passphrase:", "")
			return m, m.passInput.Init()
		case "backup-encrypted-confirm":
			m.pop()
			if pass != m.pendingPass {
				m.pendingPass = ""
				m.cleanupBackupSelection()
				m.toast, _ = m.toast.SetWarn("passphrases don't match — backup canceled")
				return m, nil
			}
			// The backend's non-interactive passphrase source is the
			// OMARCHY_BACKUP_PASSPHRASE env var (never argv), so it stays out
			// of the process list. Unset again when the run finishes.
			os.Setenv("OMARCHY_BACKUP_PASSPHRASE", m.pendingPass)
			m.passphraseSet = true
			m.pendingPass = ""
			return m.startWorking("Backing up (encrypted)", workingArgs("backup", m.pendingArgs)...)
		case "restore-encrypted":
			m.pop()
			if pass == "" {
				m.toast, _ = m.toast.SetWarn("empty passphrase — canceled")
				return m, nil
			}
			os.Setenv("OMARCHY_BACKUP_PASSPHRASE", pass)
			m.passphraseSet = true
			return m.startWorking("Restoring", workingArgs("restore", m.pendingArgs)...)
		}
		m.pop()
		return m, nil

	case tuikit.InfoCopiedMsg:
		// `c` on any Info (a log, an `i` popup): report what happened, since
		// the copy is silent and a keypress that appears to do nothing is
		// indistinguishable from one that failed.
		if msg.Err != nil {
			m.toast, _ = m.toast.SetErr("copy failed: " + msg.Err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(fmt.Sprintf("log copied to the clipboard (%d bytes)", msg.Bytes))
		return m, nil

	case tuikit.InfoDismissedMsg:
		// The Status screen pushes a real scrInfo popup for `i`, so dismissal
		// always pops scrInfo and lands back on the picker. scrStatus is no
		// longer an Info pane of its own.
		if m.top() == scrInfo {
			// Belt and braces with startWorking above: an info screen with
			// nothing underneath is a trap Esc can never leave (pop refuses
			// single-element stacks), so rewind to the main menu instead of
			// stranding there.
			if len(m.nav) <= 1 {
				m.nav = []screen{scrMain}
				m.mainPicker = m.rebuildMainMenu()
			} else {
				m.pop()
			}
		}
		if m.abletonLogReturn != "" {
			kind := m.abletonLogReturn
			m.abletonLogReturn = ""
			return m.finishAbleton(kind)
		}
		return m, nil

	case preinstallsMsg:
		// Outcome of the stock half of a selection. A mixed selection was
		// confirmed ONCE (modules and stock apps in the same recap), so the
		// module half starts right here instead of asking again. On failure it
		// still carries on, as before.
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr(msg.err.Error())
			return m.resumeAfterPreinstalls()
		}
		if msg.done != "" {
			if m.preinstallOp == "install" {
				m.toast, _ = m.toast.SetOK("preinstalls installed")
			} else {
				m.toast, _ = m.toast.SetOK("preinstalls removed")
			}
			return m.resumeAfterPreinstalls()
		}
		return m, nil

	case reaperAddonsStatusMsg:
		// The P prompt only mentions ReaPack/SWS when they cannot be obtained.
		// The check is async so opening the prompt never waits on the network.
		if msg.err != nil || m.top() != scrConfirm || m.pendingAction != "reaper-custom-config" {
			return m, nil
		}
		m.reaperAddonsMissing = msg.missing
		if m.pendingAction == "reaper-custom-config" {
			m.pendingMsg = reaperConfigPrompt(msg.missing, m.reaperRunning)
			m.confirm = m.reaperConfirm(msg.missing, m.reaperRunning)
		}
		return m, nil

	case reaperRunningMsg:
		// Never touch REAPER's config while an instance is alive.
		if msg.err != nil || m.top() != scrConfirm {
			return m, nil
		}
		switch m.pendingAction {
		case "reaper-custom-config":
			m.reaperRunning = msg.running
			m.pendingMsg = reaperConfigPrompt(m.reaperAddonsMissing, msg.running)
			m.confirm = m.reaperConfirm(m.reaperAddonsMissing, msg.running)
			if msg.running && m.reaperRetryAsked {
				m.toast, _ = m.toast.SetErr("REAPER is still open — close it, then press Retry")
			}
			m.reaperRetryAsked = false
		case "reaper-custom-config-revert":
			m.reaperRunning = msg.running
			if msg.running {
				m.confirm = tuikit.NewConfirm(reaperRunningText, "Cancel", "Retry").FocusYes()
				if m.reaperRetryAsked {
					m.toast, _ = m.toast.SetErr("REAPER is still open — close it, then press Retry")
				}
			} else {
				m.confirm = tuikit.NewConfirm(reaperRevertPrompt(), "Cancel", "Restore").FocusYes()
			}
			m.reaperRetryAsked = false
		}
		return m, nil

	case missingAssetsMsg:
		// A selection mentions an app whose manually-downloaded installer is
		// missing: name the exact file(s) and stop instead of running anything.
		if msg.err != nil || len(msg.items) == 0 {
			if len(msg.plan) == 0 {
				return m, nil
			}
			return m.stagedInstall(msg.plan)
		}
		var b strings.Builder
		b.WriteString("Cannot install — missing installer file(s).\n\n")
		b.WriteString("Download and drop them in the module folder, then retry:\n\n")
		for _, it := range msg.items {
			fmt.Fprintf(&b, "  • %s\n", it.Label)
			fmt.Fprintf(&b, "      file : %s\n", it.File)
			if it.URL != "" {
				fmt.Fprintf(&b, "      from : %s\n", it.URL)
			}
			if it.Note != "" {
				fmt.Fprintf(&b, "      note : %s\n", it.Note)
			}
			b.WriteString("\n")
		}
		m.info = tuikit.NewInfo(b.String()).SetSize(m.contentSize())
		m.push(scrInfo)
		return m, nil

	case healthMsg:
		m.healthChecking = false
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("health check failed")
			m.mainPicker = m.rebuildMainMenu()
			// If we're on the loading health screen, pop it
			if m.top() == scrHealth && m.healthItems == nil {
				m.pop()
			}
			return m, nil
		}
		if m.shortcutSkipped {
			items := msg.items[:0]
			for _, it := range msg.items {
				if it.ID != "shortcut" {
					items = append(items, it)
				}
			}
			msg.items = items
		}
		if len(msg.items) == 0 {
			// Stay on the health screen instead of popping to main. No
			// toast: the screen's own headline already says everything is
			// in place, and a second copy of the sentence is noise.
			m.healthItems = nil
			m.healthLoaded = true
			m.healthPicker = m.rebuildHealth()
			m.mainPicker = m.rebuildMainMenu()
			return m, nil
		}
		// Missing pieces are the screen's rows: every one becomes a tab-toggle
		// row (all checked, since they're all there to be re-applied). Enter
		// re-applies only the kept rows — same multi-select convention as the
		// Setup/Update lists.
		m.healthItems = msg.items
		m.healthLoaded = true
		m.healthChecked = map[string]bool{}
		for _, it := range msg.items {
			if !it.Manual {
				m.healthChecked[it.ID] = true
			}
		}
		// The square on the main menu is the notification. Never navigate to
		// Health on a result: a startup check must not steal the screen.
		m.healthPicker = m.rebuildHealth()
		m.mainPicker = m.rebuildMainMenu()
		return m, nil

	case kbMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("keybindings: " + msg.err.Error())
			if m.top() == scrKB || m.top() == scrKBList {
				m.pop()
			}
			return m, nil
		}
		m.kbItems = msg.items
		if m.top() == scrKBList {
			m.kbListPicker = m.rebuildKBList()
		}
		return m, nil

	case kbFreeMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("keybindings: " + msg.err.Error())
			return m, nil
		}
		m.kbFree = msg.keys
		m.push(scrKBKeys)
		m.kbKeyPicker = m.rebuildKBKeys()
		return m, nil

	case kbCheckMsg:
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("keybindings: " + msg.err.Error())
			return m, nil
		}
		if msg.taken && !msg.overridable {
			// The owner is declared after our block: an override would not
			// actually take effect, so don't offer a misleading "Bind anyway".
			m.toast, _ = m.toast.SetErr(fmt.Sprintf("%s is bound in %s after our block — edit that config instead", msg.combo, msg.where))
			return m.resumeKeyEntry()
		}
		return m.askBind(msg.combo, msg.taken, msg.where)

	case patchSecretMsg:
		// Secret "p": install mode proposes to PATCH every selection that has a
		// patch script; uninstall mode proposes to REMOVE only the patches that
		// are actually applied.
		var want []PatchRec
		for _, it := range msg.items {
			if msg.remove && !it.Applied {
				continue
			}
			want = append(want, it)
		}
		if len(want) == 0 {
			// No patch script (or nothing applied to remove): the key does
			// nothing at all. The row only advertises "p patch" when a patch
			// exists, so a prompt here would be noise.
			return m, nil
		}
		keys := make([]string, 0, len(want))
		labels := make([]string, 0, len(want))
		for _, it := range want {
			keys = append(keys, it.Key)
			labels = append(labels, it.Label)
		}
		m.pendingPatchKeys = keys
		if msg.remove {
			m.pendingAction = "remove-patches"
			m.pendingMsg = "Remove the patch for: " + strings.Join(labels, ", ") + "?\n\nRestores the original files."
			m.pendingYes = "Remove patch"
		} else {
			m.pendingAction = "apply-patches"
			m.pendingMsg = "Apply the patch for: " + strings.Join(labels, ", ") + "?"
			m.pendingYes = "Apply patch"
			// The native patch is a guided flow (HWID -> clipboard -> tool ->
			// .auz), not a silent binary patch. Say what pressing Enter does.
			if len(want) == 1 && want[0].Key == "ableton-native" {
				m.pendingMsg = "Patch Ableton Live 12.4.7 (Native)?\n\n" +
					"It copies the HWID from Live's native Unlock.json to the clipboard, " +
					"opens the authorization tool, and once you close it places the new " +
					".auz in the Ableton install folder."
				m.pendingYes = "Patch Ableton"
			}
		}
		m.pendingNo = "Cancel"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil
	}

	// Fall through to the active screen's picker/input updates.
	var cmd tea.Cmd
	switch m.top() {
	case scrMain:
		// `i` was free here: navpicker and the kit's own key set do not claim
		// it, and it is already the "explain this" key on six other screens, so
		// using it again is the consistent choice rather than a new one.
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			m.info = tuikit.NewInfo(m.homePageInfo()).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		m.mainPicker, cmd = m.mainPicker.Update(msg)
	case scrStatus:
		// `i` and Enter both read the module under the cursor (the detail
		// popup); Enter on a folder header or "Back" behaves like the folder
		// rows elsewhere (header = no-op, Back leaves). Status is READ-ONLY:
		// there is no action to run from here. `esc` leaves the screen.
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "esc", "h", "q":
				m.pop()
				return m, nil
			case "right", "left", "enter":
				// Categories fold/unfold exactly like Setup's folders, with
				// the same keys: right/Enter opens, left closes. They used to
				// be inert headings, so a category could not be reached at all
				// and the list could not be narrowed.
				v := m.statusPicker.SelectedValue()
				// Back first: it sits after the last folder, so the fold intent
				// below would claim it for that folder and Enter unfolded
				// instead of leaving — the "Back does nothing" bug.
				if km.String() == "enter" && v == "back" {
					m.pop()
					return m, nil
				}
				// Shared fold rule: a folder folds itself; from a module row
				// ← only moves the cursor to that category's name.
				if fv, focusOnly, ok := tuikit.TreeFoldIntent(m.statusPicker.Items(), v); ok &&
					(km.String() != "enter" || strings.HasPrefix(v, "status-cat:")) {
					cat := strings.TrimPrefix(fv, "status-cat:")
					if km.String() == "left" {
						if !focusOnly {
							m.statusOpen[cat] = false
						}
					} else {
						m.statusOpen[cat] = true
					}
					m.statusPicker = m.rebuildStatus()
					m.statusPicker = m.statusPicker.KeepCursor(fv)
					return m, nil
				}
				if km.String() == "enter" {
					if strings.HasPrefix(v, "status:") {
						m.info = tuikit.NewInfo(m.statusDetail(strings.TrimPrefix(v, "status:"))).SetSize(m.contentSize())
						m.push(scrInfo)
						return m, nil
					}
					if v == "back" {
						m.pop()
						return m, nil
					}
				}
				// left/right on a module row are the kit's sort keys; let them
				// through unchanged.
			case "i":
				if v := m.statusPicker.SelectedValue(); strings.HasPrefix(v, "status:") {
					m.info = tuikit.NewInfo(m.statusDetail(strings.TrimPrefix(v, "status:"))).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
				return m, nil
			}
		}
		m.statusPicker, cmd = m.statusPicker.Update(msg)
	case scrSetup:
		// 'f' toggles the filter zone above the shortcut bar: a rectangular
		// search input that echoes every pressed key in real time.
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
				if m.filterOpen {
					// Closing also clears the filter (list resets full).
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.setupPicker = m.rebuildSetup()
				return m, nil
			}
		}
		if m.filterOpen {
			// While the filter zone is open, printable keys update the live
			// tree filter (the list flattens to matching leaf rows) and
			// BACKSPACE refines; esc closes the zone.
			if km, ok := msg.(tea.KeyMsg); ok {
				switch {
				case km.String() == "backspace" && m.filterText != "":
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
					m.setupPicker = m.rebuildSetup()
					return m, nil
				case km.String() == "backspace":
					// Empty filter: consume the key so the picker's
					// Backspace-is-back rule does not fire while filtering.
					return m, nil
				case km.String() == "esc":
					m.filterOpen = false
					m.filterText = ""
					m.setupPicker = m.rebuildSetup()
					return m, nil
				}
				if runes := km.Runes; len(runes) == 1 && unicode.IsPrint(runes[0]) {
					m.filterText += string(runes[0])
					m.setupPicker = m.rebuildSetup()
					return m, nil
				}
			}
		}
		// "i" opens the INFO for the row under the cursor, and Enter performs
		// the action.
		//
		// It used to be the other way round: `i` re-dispatched Enter, so `i`
		// installed the selection, and the description moved to `?`. The reason
		// given at the time was that `i` had no info branch for a plain module
		// row, so it did nothing at all on the thing you actually install — but
		// the gap was a missing branch, not a wrong key. The branch exists now
		// (a module row is an "item:" row, and the handler below answers it from
		// setupByValue), so `i` can go back to doing what its help text and
		// every other screen in these apps say it does.
		// Hidden "p": patch in Setup / remove the applied patch in Uninstall.
		// A row only advertises it when a patch script ships, and with nothing
		// to patch the key stays silent — no prompt, no toast.
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "p" {
			keys := m.allSelectedKeys()
			if len(keys) == 0 {
				keys = highlightedKeyOf(m.setupPicker.SelectedValue())
			}
			if len(keys) == 0 {
				m.toast, _ = m.toast.SetWarn("nothing selected")
				return m, nil
			}
			return m, fetchPatchSecretCmd(m.treeMode == "uninstall", keys)
		}
		// P on a row that has a custom action: the Radeon 780M OpenCL profile
		// on DaVinci (apply in Setup, restore in Uninstall) and the custom
		// REAPER config (install in Setup, restore the backup in Uninstall).
		// Deliberately per-row: re-running a setup must never change the GPU
		// backend or replace the user's REAPER configuration unasked.
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "P" || km.String() == "shift+p") {
			_, key := splitSetupValue(m.setupPicker.SelectedValue())
			switch key {
			case "davinci-resolve":
				if m.treeMode == "uninstall" {
					return m.confirmAltDriversRevert()
				}
				return m.confirmAltDrivers()
			case "reaper":
				if m.treeMode == "uninstall" {
					return m.confirmReaperRevert()
				}
				return m.confirmReaperConfig()
			case "ableton-wires-wl":
				if it, ok := m.setupByValue[m.setupPicker.SelectedValue()]; ok && it.MovePatch {
					if m.treeMode == "uninstall" {
						return m.confirmMoveWineRevert()
					}
					return m.confirmMoveWine()
				}
			case "ableton-native":
				if it, ok := m.setupByValue[m.setupPicker.SelectedValue()]; ok && it.MovePatch {
					if m.treeMode == "uninstall" {
						return m.confirmMoveNativeRevert()
					}
					return m.confirmMoveNative()
				}
			}
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "i" || km.String() == "?") {
			v := m.setupPicker.SelectedValue()
			// Menu entries FIRST: it is a cat: row, but its description is not
			// built from setupItems (it has none), so the generic branch below
			// would answer "Nothing to do here right now" about a folder that
			// plainly has something in it.
			if v == tuikit.TreeValue(tuikit.TreeFolderPrefix, menuEntriesFolder) {
				m.info = tuikit.NewInfo(
					"Menu entries — every marked block mosquito installs into the\n" +
						"Omarchy menu (mega caffeine, live mode, mosquito Move Manager,\n" +
						"mosquitomarchy itself).\n\n" +
						"Each line starts from what is installed right now. The tick is what\n" +
						"Enter/l will make true: un-tick an installed entry to strip it from the\n" +
						"Omarchy menu, tick a missing one to add it back. Only the lines you\n" +
						"actually changed are applied.").SetSize(m.contentSize())
				m.push(scrInfo)
				return m, nil
			}
			if strings.HasPrefix(v, "cat:") {
				m.info = tuikit.NewInfo(m.categoryInfo(strings.TrimPrefix(v, "cat:"))).SetSize(m.contentSize())
				m.push(scrInfo)
				return m, nil
			}
			if strings.HasPrefix(v, "item:") {
				if it, ok := m.setupByValue[v]; ok {
					m.info = tuikit.NewInfo(moduleInfo(it)).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
		}
		m.setupPicker, cmd = m.setupPicker.Update(msg)
	case scrSetupCat:
		// Same filter convention as the Setup screen: 'f' opens the little
		// rectangular LIVE filter zone above the shortcut bar; typing inside
		// refines this category's rows; esc closes the zone.
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/": // SHIFT+F (or /) toggles the filter zone (esc also closes)
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.setupCatPicker = m.rebuildSetupCat()
				return m, nil
			case "backspace", "esc":
				if !m.filterOpen {
					break
				}
				if km.String() == "backspace" && m.filterText == "" {
					// Empty filter: consume the key so the picker's
					// Backspace-is-back rule does not fire while filtering.
					return m, nil
				}
				if km.String() == "backspace" {
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
				} else {
					m.filterOpen = false
					m.filterText = ""
				}
				m.setupCatPicker = m.rebuildSetupCat()
				return m, nil
			}
			if m.filterOpen {
				if runes := km.Runes; len(runes) == 1 && unicode.IsPrint(runes[0]) {
					m.filterText += string(runes[0])
					m.setupCatPicker = m.rebuildSetupCat()
					return m, nil
				}
			}
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "P" || km.String() == "shift+p") {
			_, key := splitSetupValue(m.setupCatPicker.SelectedValue())
			switch key {
			case "davinci-resolve":
				if m.treeMode == "uninstall" {
					return m.confirmAltDriversRevert()
				}
				return m.confirmAltDrivers()
			case "reaper":
				if m.treeMode == "uninstall" {
					return m.confirmReaperRevert()
				}
				return m.confirmReaperConfig()
			case "ableton-wires-wl":
				if it, ok := m.setupByValue[m.setupCatPicker.SelectedValue()]; ok && it.MovePatch {
					if m.treeMode == "uninstall" {
						return m.confirmMoveWineRevert()
					}
					return m.confirmMoveWine()
				}
			case "ableton-native":
				if it, ok := m.setupByValue[m.setupCatPicker.SelectedValue()]; ok && it.MovePatch {
					if m.treeMode == "uninstall" {
						return m.confirmMoveNativeRevert()
					}
					return m.confirmMoveNative()
				}
			}
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			if v := m.setupCatPicker.SelectedValue(); strings.HasPrefix(v, "cat:") {
				m.info = tuikit.NewInfo(m.categoryInfo(strings.TrimPrefix(v, "cat:"))).SetSize(m.contentSize())
				m.push(scrInfo)
				return m, nil
			}
			if v := m.setupCatPicker.SelectedValue(); v != "" {
				if it, ok := m.setupByValue[v]; ok {
					m.info = tuikit.NewInfo(moduleInfo(it)).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
		}
		// Hidden "p" (documented nowhere): on apps that ship a patch script,
		// propose to PATCH (Setup) or to REMOVE the applied patch (Uninstall).
		// Silent when the selection has nothing to patch.
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "p" {
			keys := m.selectedKeysOfCat(m.setupCat)
			if len(keys) == 0 {
				keys = m.highlightedKey()
			}
			if len(keys) == 0 {
				m.toast, _ = m.toast.SetWarn("nothing selected")
				return m, nil
			}
			return m, fetchPatchSecretCmd(m.treeMode == "uninstall", keys)
		}
		m.setupCatPicker, cmd = m.setupCatPicker.Update(msg)
	case scrBackupApps:
		// Same live search as Setup: F (or /) opens the framed filter
		// zone, printable keys refine the tree, Backspace trims, Esc closes.
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.backupAppsPicker = m.rebuildBackupApps()
				return m, nil
			case "esc":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
					m.backupAppsPicker = m.rebuildBackupApps()
					return m, nil
				}
			case "backspace":
				if m.filterOpen {
					if m.filterText == "" {
						return m, nil
					}
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
					m.backupAppsPicker = m.rebuildBackupApps()
					return m, nil
				}
			}
			if m.filterOpen {
				if runes := km.Runes; len(runes) == 1 && unicode.IsPrint(runes[0]) {
					m.filterText += string(runes[0])
					m.backupAppsPicker = m.rebuildBackupApps()
					return m, nil
				}
			}
		}
		if km, ok := msg.(tea.KeyMsg); ok && !m.filterOpen && km.String() == "R" {
			if len(m.backupPresent) == 0 {
				m.toast, _ = m.toast.SetWarn("nothing installed to select")
				return m, nil
			}
			m.pendingAction = "backup-reset-present"
			m.pendingMsg = fmt.Sprintf("Reset the backup selection to the %d item(s) installed on this computer?\n\nEvery current tick is replaced by what is present.", len(m.backupPresent))
			m.pendingNo = "Cancel"
			m.pendingYes = "Reset selection"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			v := m.backupAppsPicker.SelectedValue()
			if strings.HasPrefix(v, "cat:") {
				m.info = tuikit.NewInfo(categoryInfoFor(strings.TrimPrefix(v, "cat:"), m.backupFolders, m.backupItems, m.backupChecked)).SetSize(m.contentSize())
				m.push(scrInfo)
				return m, nil
			}
			folder, key := splitSetupValue(v)
			for _, it := range m.backupItems {
				if it.Folder == folder && it.Key == key {
					m.info = tuikit.NewInfo(moduleInfo(it)).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
		}
		m.backupAppsPicker, cmd = m.backupAppsPicker.Update(msg)
	case scrUpdate:
		// 'i' shows the highlighted module's own changelog when the cursor
		// is on a proposed module row; otherwise it shows exactly which
		// modules will be updated (the preselected list the user can edit
		// with tab).
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			if sel := m.updatePicker.SelectedValue(); sel != "" {
				for _, it := range m.updateRec.Modules {
					if it.Key == sel {
						m.info = tuikit.NewInfo(updateModuleInfo(it)).SetSize(m.contentSize())
						m.push(scrInfo)
						return m, nil
					}
				}
			}
			var lines []string
			if m.updateRec.RepoUpdate {
				lines = append(lines, "• mosquitOmarchy scripts repo — fast-forward to the GitHub version")
			}
			for _, key := range m.updateKeys() {
				lines = append(lines, "• "+key)
			}
			if len(lines) == 0 {
				lines = append(lines, "Nothing to update — everything is already current.")
			}
			m.info = tuikit.NewInfo(strings.Join(lines, "\n")).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		// Tab on the Update screen marks a module as SKIPPED (or re-includes
		// it).
		m.updatePicker, cmd = m.updatePicker.Update(msg)
	case scrHealth:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			if v := m.healthPicker.SelectedValue(); v != "" {
				for _, it := range m.healthItems {
					if it.ID != v {
						continue
					}
					txt := it.ID
					if it.Label != "" && it.Label != it.ID {
						txt += "\n\n" + it.Label
					}
					if it.Detail != "" {
						txt += "\n\n" + it.Detail
					}
					m.info = tuikit.NewInfo(txt).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
		}
		m.healthPicker, cmd = m.healthPicker.Update(msg)
	case scrKB:
		m.kbPicker, cmd = m.kbPicker.Update(msg)
	case scrKBList:
		m.kbListPicker, cmd = m.kbListPicker.Update(msg)
	case scrKBCat:
		m.kbCatPicker, cmd = m.kbCatPicker.Update(msg)
	case scrKBItems:
		m.kbItemPicker, cmd = m.kbItemPicker.Update(msg)
	case scrKBKeys:
		m.kbKeyPicker, cmd = m.kbKeyPicker.Update(msg)
	case scrKBInput:
		m.kbInput, cmd = m.kbInput.Update(msg)
	case scrSettings:
		m.pickPicker, cmd = m.pickPicker.Update(msg)
	case scrWebappBrowser:
		m.webappPicker, cmd = m.webappPicker.Update(msg)
	case scrAddons:
		// Same live filter convention as Setup: F opens the filter zone,
		// typing refines, esc clears. Enter still applies the ticked set.
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.addonsPicker = m.rebuildAddons()
				return m, nil
			case "esc":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
					m.addonsPicker = m.rebuildAddons()
					return m, nil
				}
			case "backspace":
				if m.filterOpen {
					if m.filterText == "" {
						return m, nil
					}
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
					m.addonsPicker = m.rebuildAddons()
					return m, nil
				}
			case "i":
				v := m.addonsPicker.SelectedValue()
				if strings.HasPrefix(v, tuikit.TreeItemPrefix) {
					name := strings.TrimPrefix(v, tuikit.TreeItemPrefix)
					for _, a := range m.addons {
						if a.Name == name {
							m.info = tuikit.NewInfo(name + "\n\n" + a.Description).SetSize(m.contentSize())
							m.push(scrInfo)
							return m, nil
						}
					}
				}
				if strings.HasPrefix(v, tuikit.TreeFolderPrefix) {
					cat := strings.TrimPrefix(v, tuikit.TreeFolderPrefix)
					names := []string{}
					for _, a := range m.addons {
						if a.Category == cat || (a.Category == "" && cat == "Other") {
							names = append(names, a.Name)
						}
					}
					m.info = tuikit.NewInfo(cat + "\n\n" + strings.Join(names, ", ")).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
			if m.filterOpen {
				if runes := km.Runes; len(runes) == 1 && unicode.IsPrint(runes[0]) {
					m.filterText += string(runes[0])
					m.addonsPicker = m.rebuildAddons()
					return m, nil
				}
			}
		}
		m.addonsPicker, cmd = m.addonsPicker.Update(msg)
	case scrCleanup:
		m.cleanupPicker, cmd = m.cleanupPicker.Update(msg)
	case scrBackup:
		m.backupPicker, cmd = m.backupPicker.Update(msg)
	case scrMenuEntries:
		// PickerToggleMsg is consumed by the global switch at the top of
		// update(), which returns before this case is ever reached.
		// Enter and Esc arrive here as PickerResultMsg and are handled by
		// screenPicked (the global case at the top of update routes them
		// there). Catching one here too would swallow it: this is the very
		// bug that made Enter do nothing on this screen.
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		m.menuEntriesPicker, cmd = m.menuEntriesPicker.Update(msg)
	case scrQuickFixes:
		// Enter and Esc arrive as PickerResultMsg and are handled by
		// screenPicked; catching one here would swallow it, which is the very
		// bug that made Enter do nothing on the menu entries screen.
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			// The fix's own long description, same key and same Info screen as
			// everywhere else. The backend already sends it in the row's `info`.
			if _, id, ok := tuikit.TreeSplit(m.quickFixPicker.SelectedValue()); ok {
				txt := id
				for _, f := range m.quickFixes {
					if f.Key == id && f.Info != "" {
						txt = f.Info
						break
					}
				}
				m.info = tuikit.NewInfo(txt).SetSize(m.contentSize())
				m.push(scrInfo)
			}
			return m, nil
		}
		m.quickFixPicker, cmd = m.quickFixPicker.Update(msg)
	case scrBackupRestore:
		m.backupPicker, cmd = m.backupPicker.Update(msg)
	case scrBackupOptions:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			m.info = tuikit.NewInfo(backupOptionInfo(m.backupOptPicker.SelectedValue())).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		m.backupOptPicker, cmd = m.backupOptPicker.Update(msg)
	case scrBackupAppSettings:
		m.backupAppPicker, cmd = m.backupAppPicker.Update(msg)
	case scrRestoreOptions:
		m.restorePicker, cmd = m.restorePicker.Update(msg)
	case scrRestoreApps:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.restoreAppsPicker = m.rebuildRestoreApps()
				return m, nil
			case "esc":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
					m.restoreAppsPicker = m.rebuildRestoreApps()
					return m, nil
				}
			case "backspace":
				if m.filterOpen {
					if m.filterText == "" {
						return m, nil
					}
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
					m.restoreAppsPicker = m.rebuildRestoreApps()
					return m, nil
				}
			}
			if m.filterOpen {
				if runes := km.Runes; len(runes) == 1 && unicode.IsPrint(runes[0]) {
					m.filterText += string(runes[0])
					m.restoreAppsPicker = m.rebuildRestoreApps()
					return m, nil
				}
			}
		}
		m.restoreAppsPicker, cmd = m.restoreAppsPicker.Update(msg)
	case scrThemeFolder:
		// Needed: without a case here the picker never receives the KeyMsg, so
		// the screen draws its rows but arrows and Enter go nowhere — which
		// reads as a freeze, not as a missing handler.
		m.themeFolderPicker, cmd = m.themeFolderPicker.Update(msg)
	case scrThemeUninstall:
		if tl, ok := msg.(tuikit.PickerToggleMsg); ok {
			m.toggleThemeTick(tl.Value)
			m.themeUninstallPicker = m.rebuildThemeUninstall()
			return m, nil
		}
		// Enter and Esc arrive as PickerResultMsg and are handled by
		// screenPicked; catching one here would swallow it, which is the very
		// bug that made Enter (Back included) do nothing on this screen.
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		var cmd tea.Cmd
		m.themeUninstallPicker, cmd = m.themeUninstallPicker.Update(msg)
		return m, cmd

	case scrThemeRestore:
		// Same routing as above: screenPicked owns Enter/Esc.
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		var cmd tea.Cmd
		m.themeRestorePicker, cmd = m.themeRestorePicker.Update(msg)
		return m, cmd

	case scrThemeImage:
		m.themeImagePicker, cmd = m.themeImagePicker.Update(msg)
	case scrThemeDone:
		m.themeDonePicker, cmd = m.themeDonePicker.Update(msg)
	case scrConfirm:
		m.confirm, cmd = m.confirm.Update(msg)
	case scrPassphrase:
		m.passInput, cmd = m.passInput.Update(msg)
	case scrBackupName:
		m.backupNameInput, cmd = m.backupNameInput.Update(msg)
	case scrThemeInput, scrThemeName:
		// Both text screens share one field; themeInputStep says which question
		// it is answering, and scrThemeInput's Enter is handled in the
		// InputResultMsg case rather than here.
		m.themeInput, cmd = m.themeInput.Update(msg)
	case scrInfo:
		m.info, cmd = m.info.Update(msg)
	case scrWorking:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "esc", "backspace", "h", "q", "enter", "l":
				if m.runner.Done() {
					// A run launched straight from the main menu leaves the
					// runner alone on the stack (startWorking replaces), and
					// pop() refuses single-element stacks — so Esc stranded
					// there forever on the frameless finished log. Rewind to
					// the main menu instead of stranding.
					if len(m.nav) <= 1 {
						m.nav = []screen{scrMain}
						m.mainPicker = m.rebuildMainMenu()
						return m, nil
					}
					m.pop()
					return m, nil
				}
				if km.String() == "esc" || km.String() == "backspace" || km.String() == "h" || km.String() == "q" {
					return m.askCancelRun()
				}
			}
		}
		m.runner, cmd = m.runner.Update(msg)
	}
	return m, cmd
}

// planHasDavinci reports whether an install plan contains the davinci module
// (the spektrFilm question applies).
func planHasDavinci(plan []string) bool {
	for _, group := range plan {
		for _, k := range strings.Split(group, "\t") {
			if k == "davinci-resolve" {
				return true
			}
		}
	}
	return false
}

// isAbletonKey covers both installs and the legacy "ableton" id, which maps
// to the Wine module (the id was split into ableton-wires-wl/ableton-native).
func isAbletonKey(k string) bool {
	return k == "ableton" || k == "ableton-wires-wl" || k == "ableton-wires-x11" || k == "ableton-native"
}

// abletonScript is the module script the TUI hands the terminal for an
// interactive install/uninstall of one Ableton variant.
func abletonScript(key string) string {
	sub, name := "wires", "setup-ableton-wires.sh"
	if key == "ableton-native" {
		sub, name = "native", "setup-ableton-native.sh"
	}
	return filepath.Join(repoRoot(), "code/modules/Apps/ableton", sub, name)
}

// planHasAbleton reports whether an install plan contains an Ableton module
// (it needs the terminal for its own prompts).
func planHasAbleton(plan []string) bool {
	for _, group := range plan {
		for _, k := range strings.Split(group, "\t") {
			if isAbletonKey(k) {
				return true
			}
		}
	}
	return false
}

// installStage is one special app install that must run after everything else:
// prompt, install, next. The Ableton stages are always the last ones.
type installStage struct {
	kind string // "davinci" | "guitarpro" | "ableton-wires-wl" | "ableton-wires-x11" | "ableton-native"
	plan []string
}

func splitInstallStages(plan []string) (first []string, stages []installStage) {
	special := map[string]string{
		"davinci":           "davinci",
		"davinci-resolve":   "davinci",
		"guitarpro":         "guitarpro",
		"ableton":           "ableton-wires-wl",
		"ableton-wires-wl":  "ableton-wires-wl",
		"ableton-wires-x11": "ableton-wires-x11",
		"ableton-native":    "ableton-native",
	}
	byKind := map[string][]string{}
	for _, group := range plan {
		parts := strings.Split(group, "\t")
		if len(parts) == 0 {
			continue
		}
		folder := parts[0]
		var keep []string
		for _, k := range parts[1:] {
			if kind, ok := special[k]; ok {
				byKind[kind] = append(byKind[kind], folder+"\t"+k)
				continue
			}
			keep = append(keep, k)
		}
		if len(keep) > 0 {
			first = append(first, folder+"\t"+strings.Join(keep, "\t"))
		}
	}
	for _, kind := range []string{"davinci", "guitarpro", "ableton-wires-wl", "ableton-wires-x11", "ableton-native"} {
		if len(byKind[kind]) > 0 {
			stages = append(stages, installStage{kind: kind, plan: byKind[kind]})
		}
	}
	return first, stages
}

// stagedInstall runs the ordinary modules first, then the special prompt+install
// stages. This is what puts DaVinci, Guitar Pro and finally Ableton in order.
func (m model) stagedInstall(plan []string) (model, tea.Cmd) {
	first, stages := splitInstallStages(plan)
	m.installStageQueue = stages
	if len(first) > 0 {
		m.pendingAction = "apply"
		return m.startWorking("Applying the selection", workingArgs("apply", first)...)
	}
	return m.runNextInstallStage()
}

func (m model) runNextInstallStage() (model, tea.Cmd) {
	if len(m.installStageQueue) == 0 {
		return m, nil
	}
	stage := m.installStageQueue[0]
	m.installStageQueue = m.installStageQueue[1:]
	switch stage.kind {
	case "davinci":
		m.pendingAction = "apply"
		return m.startWorking("Installing DaVinci Resolve", workingArgs("apply", stage.plan)...)
	case "ableton-wires-wl", "ableton-wires-x11", "ableton-native":
		return m.startAbletonInstall(stage.kind, stage.plan)
	case "tweaks":
		m.pendingAction = "quick-tweaks"
		return m.startWorking("Applying tweaks", workingArgs("tweaks-run", stage.plan)...)
	default:
		m.pendingAction = "apply"
		return m.startWorking("Installing Guitar Pro", workingArgs("apply", stage.plan)...)
	}
}

// folderOfValue returns the folder id encoded in a tree row's value (a
// folder row "cat:<id>" or one of its children "item:<id>:<key>"), or "".
func folderOfValue(v string) string {
	if strings.HasPrefix(v, "cat:") {
		return strings.TrimPrefix(v, "cat:")
	}
	if strings.HasPrefix(v, "item:") {
		rest := strings.TrimPrefix(v, "item:")
		if i := strings.Index(rest, ":"); i >= 0 {
			return rest[:i]
		}
	}
	return ""
}
func folderLabel(m model, fid string) string {
	for _, f := range m.setupFolders {
		if f.Folder == fid {
			return f.Label
		}
	}
	return fid
}

// screenPicked routes a picker's Enter result.
// quickFixesFolder is the Setup folder id the backend gives the quick fixes.
const quickFixesFolder = "fixes"

// quickTweaksFolder is the Setup folder id the backend gives the tweaks
// (preferences). Same tree treatment as the fixes: a category that opens in
// place, whose rows run their own tweak on Enter.
const quickTweaksFolder = "tweaks"

// isQuickFixKey reports whether a tree key is one of the quick fixes.
//
// The list is read from the backend's own catalog rather than hard-coded, so a
// fix added to FIXES in the setup script is recognised here without touching
// the TUI — the two lists cannot drift, which is the same reason module_version
// stopped carrying its own.
func (m model) isQuickFixKey(key string) bool {
	for _, f := range m.quickFixes {
		if f.Key == key {
			return true
		}
	}
	// Before the catalog lands, the rows on the Setup page are the only
	// evidence there is; they are already in m.setupItems.
	for _, it := range m.setupItems {
		if it.Folder == quickFixesFolder && it.Key == key {
			return true
		}
	}
	return false
}

// isTweakKey reports whether a tree key is one of the tweaks, from the Setup
// rows the backend emitted for the "tweaks" folder (the tweaks catalog is not
// fetched separately — the tree already carries every row).
func (m model) isTweakKey(key string) bool {
	for _, t := range m.tweaks {
		if t.Key == key {
			return true
		}
	}
	for _, it := range m.setupItems {
		if it.Folder == quickTweaksFolder && it.Key == key {
			return true
		}
	}
	return false
}

// openQuickFixes pushes the Quick fixes screen.
//
// The folder row used to be the ONLY entry point the shell launcher had, and
// the TUI dropped it on the floor, so this is the route that makes the ten
// fixes reachable from Setup at all.
func (m model) openQuickFixes() (tea.Model, tea.Cmd) {
	m.push(scrQuickFixes)
	m.quickFixChecked = map[string]bool{}
	m.quickFixesOpen = map[string]bool{}
	m.quickFixPicker = newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
	return m, fetchFixesCmd()
}

// quickFixesList renders the catalog, grouped by category, the way the shell
// picker groups it. The rows are ticks, not choices: Tab marks, Enter applies
// the marked set.
func (m model) quickFixesList() []tuikit.PickerItem {
	if len(m.quickFixes) == 0 {
		return []tuikit.PickerItem{{Display: "no quick fix available", Value: "", Disabled: true}}
	}
	var order []string
	byCat := map[string][]tuikit.TreeItem{}
	for _, f := range m.quickFixes {
		cat := f.Cat
		if cat == "" {
			cat = "Other"
		}
		if _, seen := byCat[cat]; !seen {
			order = append(order, cat)
		}
		byCat[cat] = append(byCat[cat], tuikit.TreeItem{
			ID:      f.Key,
			Label:   f.Label,
			Checked: m.quickFixChecked[f.Key],
			Info:    f.Info,
		})
	}
	var out []tuikit.PickerItem
	if m.quickFixesOpen == nil {
		m.quickFixesOpen = map[string]bool{}
	}
	for _, cat := range order {
		items := byCat[cat]
		// Categories start open; the fold state lives on the model so `l`
		// and ←/→ can collapse them like every other tree screen.
		if _, seen := m.quickFixesOpen[cat]; !seen {
			m.quickFixesOpen[cat] = true
		}
		out = append(out, tuikit.BuildFolderTree(
			[]tuikit.TreeFolder{{ID: cat, Label: cat, Total: len(items), Marked: m.markedFixes(items)}},
			map[string][]tuikit.TreeItem{cat: items}, m.quickFixesOpen, false)...)
	}
	return out
}

func (m model) markedFixes(items []tuikit.TreeItem) int {
	n := 0
	for _, it := range items {
		if m.quickFixChecked[it.ID] {
			n++
		}
	}
	return n
}

// tickedRepairs splits the Tab-marked Setup rows into fix and tweak ids, in
// the catalog order the tree lists them. The ticks are the selection Enter
// must act on; the cursor row is only the fallback when nothing is ticked.
func (m model) tickedRepairs() (fixes, tweaks []string) {
	for _, it := range m.setupItems {
		if !m.selected[setupValue(it.Folder, it.Key)] {
			continue
		}
		switch it.Folder {
		case quickFixesFolder:
			fixes = append(fixes, it.Key)
		case quickTweaksFolder:
			tweaks = append(tweaks, it.Key)
		}
	}
	return fixes, tweaks
}

// repairLabels resolves the human labels of the ids being confirmed, so the
// prompt names what will run instead of the backend's internal keys.
func (m model) repairLabels(folder string, ids []string) []string {
	out := make([]string, 0, len(ids))
	for _, id := range ids {
		label := id
		if it, ok := m.setupByValue[setupValue(folder, id)]; ok && it.Label != "" {
			label = it.Label
		}
		out = append(out, label)
	}
	return out
}

// promptQuickRepairs is the one confirmation for fixes and tweaks together:
// "Apply fix?" for one, "Apply N fixes?"/"tweaks?" for one kind, and
// "Apply N fixes and tweaks?" when both are ticked.
func (m model) promptQuickRepairs(fixes, tweaks []string) (model, tea.Cmd) {
	lines := append(m.repairLabels(quickFixesFolder, fixes), m.repairLabels(quickTweaksFolder, tweaks)...)
	n := len(lines)
	var what string
	switch {
	case n == 1 && len(fixes) == 1:
		what = "Apply fix?"
	case n == 1:
		what = "Apply tweak?"
	case len(tweaks) == 0:
		what = fmt.Sprintf("Apply %d fixes?", n)
	case len(fixes) == 0:
		what = fmt.Sprintf("Apply %d tweaks?", n)
	default:
		what = fmt.Sprintf("Apply %d fixes and tweaks?", n)
	}
	switch {
	case len(fixes) > 0 && len(tweaks) > 0:
		m.pendingAction = "quick-repairs"
		m.pendingFixIDs = fixes
		m.pendingArgs = tweaks
	case len(fixes) > 0:
		m.pendingAction = "quick-fixes"
		m.pendingFixIDs = fixes
		m.pendingArgs = nil
	default:
		m.pendingAction = "quick-tweaks"
		m.pendingFixIDs = tweaks
		m.pendingArgs = nil
	}
	m.pendingMsg = what + "\n\n" + strings.Join(lines, "\n")
	m.pendingNo = "Cancel"
	m.pendingYes = "Apply"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

// checkedQuickFixes is the marked set, in catalog order so the confirmation
// reads the same way every time.
func (m model) checkedQuickFixes() []string {
	var out []string
	for _, f := range m.quickFixes {
		if m.quickFixChecked[f.Key] {
			out = append(out, f.Key)
		}
	}
	return out
}

// rebuildQuickFixes re-renders the Quick fixes list under the current ticks.
func (m model) rebuildQuickFixes() navPicker {
	idx := map[string]int{}
	for i, it := range m.quickFixPicker.Items() {
		if _, id, ok := tuikit.TreeSplit(it.Value); ok {
			idx[id] = i
		}
	}
	cur := m.quickFixPicker.SelectedValue()
	return newNavPicker("", m.quickFixesList()).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "apply selection")),
		).
		WithFoldState().
		KeepCursor(cur)
}

func (m model) screenPicked(res tuikit.PickerResultMsg) (model, tea.Cmd) {
	if res.Canceled {
		// Esc at the main menu asks for the same exit confirmation as Close;
		// anywhere else it backs out one level.
		if m.top() == scrMain {
			return m.closeConfirm()
		}
		m.pop()
		// Anything whose rows are DERIVED from a sub-screen has to be rebuilt on
		// the way back out, and esc is the way people actually leave.
		//
		// The Backup options screen is the one that was broken: its "N selected"
		// figure is computed from the ticks made in the Apps sub-menu, and the
		// handler that rebuilt it (`case scrBackupApps:` below) is unreachable
		// from here because Canceled returns before the switch. So esc left the
		// count stale, and it only caught up when an unrelated key in the options
		// screen happened to rebuild the picker — which is exactly the symptom
		// reported: "it does not update, then an arrow key updates it".
		switch m.top() {
		case scrSetup:
			m.setupPicker = m.rebuildSetup()
		case scrBackup:
			// Esc on the archive list lands back on the Backup / Restore page.
			// Its picker still held the archive rows, so the page title changed
			// but the body stayed the restore list — the reported "esc changes
			// the title but not the page" bug.
			was := m.backupPicker.SelectedValue()
			m.backupPicker = newNavPicker("", backupActions()).SetSize(m.contentSize())
			m.backupPicker = m.backupPicker.KeepCursor(was)
		case scrBackupOptions:
			m.backupOptPicker = m.rebuildBackupOptions()
		case scrRestoreOptions:
			// Esc returns here from the apps tree: refresh the "all / N
			// selected" figure now that the ticks changed.
			m.restorePicker = m.rebuildRestoreOptions()
		}
		return m, nil
	}
	switch m.top() {
	case scrMain:
		switch res.Value {
		case "status":
			m.push(scrStatus)
			m.statusOpen = map[string]bool{}
			m.statusPicker = newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchStatusCmd()
		case "update":
			m.push(scrUpdate)
			m.updateSelected = map[string]bool{}
			m.reinstallMode, m.reinstallPending, m.reinstallMods = false, false, nil
			if m.updateLoaded {
				// The startup check already answered; do not run it again until
				// the app is restarted (the main-menu spinner honours the same
				// rule).
				m.updatePicker = m.rebuildUpdate()
				return m, nil
			}
			m.updatePicker = newNavPicker("", []tuikit.PickerItem{{Display: "checking…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchUpdateCheckCmd()
		case "setup":
			m.treeMode = "install"
			m.selected = map[string]bool{}
			m.filterText = ""
			m.push(scrSetup)
			m.treeLoading = true
			m.setupPicker = loadingTreePicker(m)
			// The menu entries are listed under their own folder on this page,
			// so they have to be fetched here too — they used to be fetched
			// only when their screen was opened.
			m.menuEntryChecked = map[string]bool{}
			m.menuEntryOrig = map[string]bool{}
			m.menuEntries = nil
			m.menuEntriesLoaded = false
			// Auto-check for updates (mosquitomarchy scripts/repo + changed
			// apps/tuis/modules) when Setup opens, so its first screen can
			// advertise them.
			return m, tea.Batch(fetchTreeCmd("setup"), blinkCmd(), fetchMenuEntriesCmd(), fetchAIRemovedCmd())
		case "uninstall":
			// Same category/folder tree as Setup, but only the INSTALLED
			// entries, and Enter uninstalls instead of installing.
			m.treeMode = "uninstall"
			m.selected = map[string]bool{}
			m.folderOpen = map[string]bool{}
			m.filterText = ""
			m.push(scrSetup)
			m.treeLoading = true
			m.setupPicker = loadingTreePicker(m)
			return m, tea.Batch(fetchTreeCmd("uninstall-tree"), blinkCmd(), fetchAIRemovedCmd())
		case "keybindings":
			// Its own row in the main menu, next to the other tools, rather
			// than buried as one more folder inside Setup and Uninstall: the
			// two trees only ever added a hop before reaching the same screen.
			m.push(scrKB)
			m.kbPicker = m.rebuildKB()
			return m, nil
		case "theme":
			// Right after Keybindings: both are "configure the desktop", not
			// "install something", which is why neither lives under Setup.
			m.themeFolderPicker = m.rebuildThemeFolderPicker()
			m.push(scrThemeFolder)
			return m, nil
		case "health":
			m.push(scrHealth)
			m.healthPicker = m.rebuildHealth()
			m.mainPicker = m.rebuildMainMenu()
			if m.healthLoaded {
				return m, nil
			}
			// First visit and startup is still in flight: show the loading state.
			m.healthItems = nil
			m.healthChecked = map[string]bool{}
			m.healthChecking = true
			return m, fetchHealthCmd()
		case "backup":
			m.push(scrBackup)
			m.backupPicker = newNavPicker("", backupActions()).SetSize(m.contentSize())
			return m, nil
		case "settings":
			// Plugin-level toggles from the main menu (the "Extras" row
			// right before Close).
			m.push(scrSettings)
			// Show the cached value straight away, then correct it if the
			// backend says otherwise. The list is a pure function of the cache
			// now, so opening Extras costs no subprocess to draw.
			m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize()).SetHelpKeys(extrasHelpKeys()...)
			if !m.crashNotifyLoaded {
				return m, fetchCrashNotifyCmd()
			}
			return m, nil
		case "close":
			return m.closeConfirm()
		}

	case scrQuickFixes:
		// A leaf row is a TICK, not a choice: pressing Enter on it applies the
		// whole marked set, which is what the shell picker did and what a batch
		// of repairs needs. A folder row does nothing (the arrows fold it).
		if strings.HasPrefix(res.Value, tuikit.TreeFolderPrefix) {
			return m, nil
		}
		if !strings.HasPrefix(res.Value, tuikit.TreeItemPrefix) {
			return m, nil
		}
		ids := m.checkedQuickFixes()
		if len(ids) == 0 {
			// Nothing marked: the row under the cursor is the one being asked
			// about, so Enter is never a dead key.
			if _, id, ok := tuikit.TreeSplit(res.Value); ok {
				ids = []string{id}
			}
		}
		if len(ids) == 0 {
			m.toast, _ = m.toast.SetWarn("no quick fix selected")
			return m, nil
		}
		m.pendingAction = "quick-fixes"
		m.pendingFixIDs = ids
		if len(ids) == 1 {
			m.pendingMsg = fmt.Sprintf("Apply fix?\n\n%s", strings.Join(ids, "\n"))
		} else {
			m.pendingMsg = fmt.Sprintf("Apply %d fixes?\n\n%s", len(ids), strings.Join(ids, "\n"))
		}
		m.pendingNo = "Cancel"
		m.pendingYes = "Apply"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil

	case scrSetup:
		// Level 1: the category options. Entering one opens its folder tree;
		// the "Menu entry" option runs the menu registration directly.
		// The typing-filter view (m.filterText != "") is the ONLY case whose
		// rows are bare "item:<folder>:<key>" leaves: there Enter acts on the
		// ticked set. In the normal tree the item rows are handled further
		// down, so without this guard the filter branch swallowed every module
		// press.
		if m.filterText != "" && strings.HasPrefix(res.Value, "item:") {
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
			return m.confirmInstallSelection()
		}
		if res.Value == "updates" {
			// Jump to the Update screen (repo update + changed modules).
			m.push(scrUpdate)
			m.updatePicker = m.rebuildUpdate()
			return m, fetchUpdateCheckCmd()
		}
		// Back closes the page, exactly as before.
		if res.Value == "back" {
			m.pop()
			return m, nil
		}
		// Enter on a folder applies the Tab-checked rows, never the folder
		// itself and never the row under the cursor. Folding stays on the
		// left/right arrows. Menu entries has its own screen, recognised
		// before the generic folder path below: it must be matched on the
		// TREE value ("cat:menu-entries"), not the bare id.
		if res.Value == tuikit.TreeValue(tuikit.TreeFolderPrefix, menuEntriesFolder) {
			m.push(scrMenuEntries)
			m.menuEntryChecked = map[string]bool{}
			m.menuEntryOrig = map[string]bool{}
			m.menuEntries = nil
			m.menuEntriesLoaded = false
			return m, fetchMenuEntriesCmd()
		}
		// Fixes are NOT a sub-screen. The backend already returns every fix as a
		// child row of the "fixes" folder, in the same tree as every other
		// category, so the folder expands where it stands and Enter on it does
		// what Enter on every other folder does: nothing but keep you on the
		// page. It used to push its own list, which was the same rows a second
		// time behind an extra keystroke — the whole point of the tree is that
		// a category opens in place.
		//
		// A fix's own row runs THAT fix (confirm, then run), because it is a
		// repair and not a module: falling through to the module path would
		// offer to "install" something that does not exist, and opening the
		// whole fixes screen for one row is a hop too many. The screen stays
		// for multi-select (tick several with Tab, Enter applies the set).
		if _, key := splitSetupValue(res.Value); key != "" && (m.isQuickFixKey(key) || m.isTweakKey(key)) {
			// In the Uninstall tree these rows are removals, never "apply this
			// fix/tweak". Falling into the apply branch below was the bug: a
			// multi-selection with the cursor on a tweak offered to install
			// that tweak instead of uninstalling the ticked set.
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
			// The Tab-marked set is the selection, not the row under the
			// cursor: Enter on any ticked repair applies every ticked repair.
			// The cursor is only the fallback when nothing is ticked, so Enter
			// stays a working key on a bare row.
			fixes, tweaks := m.tickedRepairs()
			if len(fixes)+len(tweaks) == 0 {
				if m.isTweakKey(key) {
					tweaks = []string{key}
				} else {
					fixes = []string{key}
				}
			}
			return m.promptQuickRepairs(fixes, tweaks)
		}
		if strings.HasPrefix(res.Value, tuikit.TreeFolderPrefix) {
			// Uninstall mode: a folder is a batch selector, exactly like a
			// module folder. This must come BEFORE the fixes/tweaks "folder
			// does nothing" rule, or Enter on the tweaks folder ignored the
			// ticked set.
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
			// Fixes and tweaks are not modules: their rows run repairs or
			// preference changes, never an install plan. Keep folder Enter
			// inert for them, exactly like the old catalog-folder rule.
			folder := strings.TrimPrefix(res.Value, tuikit.TreeFolderPrefix)
			if folder == quickFixesFolder || folder == quickTweaksFolder {
				return m, nil
			}
			return m.confirmInstallSelection()
		}
		// Enter on a MODULE row applies the Tab-checked set, not the row under
		// the cursor. Stock preinstall rows keep their own removal action.
		if strings.HasPrefix(res.Value, tuikit.TreeItemPrefix) {
			v := res.Value
			if _, key := splitSetupValue(v); strings.HasPrefix(key, "preinstall:") {
				// Uninstall: the row removes just that stock app. Setup: the
				// same row is a MISSING app, so it installs through the
				// selection like every other row.
				if m.treeMode == "uninstall" {
					return m.confirmPreinstallRemove([]string{strings.TrimPrefix(key, "preinstall:")})
				}
				return m.confirmInstallSelection()
			}
			if it, ok := m.setupByValue[v]; ok {
				if it.Disabled {
					if it.Needs != "" {
						m.pendingAction = "download-assets-prompt"
						m.pendingArgs = []string{it.Needs}
						m.pendingMsg = "Checking required archives…"
						m.pendingNo = "Cancel"
						m.pendingYes = "Download"
						m.push(scrConfirm)
						m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
						return m, fetchAssetMissingCmd(it.Needs)
					}
					m.toast, _ = m.toast.SetErr("nothing to do here")
					return m, nil
				}
				if m.treeMode == "uninstall" {
					return m.confirmUninstallSelection()
				}
				return m.confirmInstallSelection()
			}
		}
		m.filterText = ""
		m.setupCat = folderOfValue(res.Value)
		m.folderOpen[m.setupCat] = true
		// Keybindings is a single screen, not a category folder: open its
		// manager directly (Setup flavor here; Uninstall flavor when the tree
		// is the uninstall one).
		// Everything else on this page folds in place, and Enter applies the
		// checked set, so categories never reach here. It stays as a no-op
		// guard so a future row that somehow falls through does not push a
		// dead screen.
		return m, nil

	case scrSetupCat:
		// Level 2: the category tree. Enter applies the same Tab-checked set
		// as the flat tree: the selection, and nothing else.
		if res.Value == "back" {
			m.pop()
			m.filterText = ""
			m.setupPicker = m.rebuildSetup()
			return m, nil
		}
		if m.treeMode == "uninstall" {
			return m.confirmUninstallSelection()
		}
		return m.confirmInstallSelection()

	case scrUpdate:
		switch res.Value {
		case "update-repo":
			// Its own row so a pending fast-forward is a separate, named
			// action instead of being bundled behind "Update modules".
			m.pendingAction = "update-repo"
			m.pendingMsg = "Update mosquitOmarchy?\n\nThe local scripts repo is fast-forwarded to the GitHub version, and the setup script re-runs so the fresh scripts are the ones in use."
			m.pendingNo = "Cancel"
			m.pendingYes = "Update"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		case "reinstall":
			// No update pending: offer the installed modules for re-applying.
			// The status records may not be loaded (Update does not fetch
			// them), so fetch first and enter the mode on arrival.
			m.reinstallPending = true
			return m, fetchStatusCmd()
		case "update-modules":
			m.pendingAction = "update-modules"
			ver := m.updateRec.RepoVersion
			if ver == "" {
				// The backend sends the repo's VERSION. An empty one means the
				// fetch failed or the file is missing, and saying "v0.1.0" here
				// would state a version nothing ships any more.
				ver = "unknown"
			}
			m.pendingMsg = fmt.Sprintf("Update these modules?\n\n%s\n\nLocal scripts repo: v%s.", strings.Join(m.updateKeys(), ", "), ver)
			if m.reinstallMode {
				m.pendingMsg = fmt.Sprintf("Re-apply these modules?\n\n%s\n\nLocal scripts repo: v%s.", strings.Join(m.updateKeys(), ", "), ver)
			}
			m.pendingNo = "Cancel"
			m.pendingYes = "Update"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		case "back":
			m.pop()
			return m, nil
		}
		return m, nil

	case scrMenuEntries:
		// Enter applies the delta. This branch did not exist: Enter was handled
		// in the scrMenuEntries case of the key switch, but PickerResultMsg is
		// caught by the global case at the top of update() and routed to
		// screenPicked, which had no scrMenuEntries case — so it fell off the
		// end of the switch and did nothing. Un-ticking an entry and pressing
		// Enter silently did nothing, and the ticks reset when the screen was
		// re-entered because the backend was re-read with nothing applied.
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		changed := []string{}
		for _, e := range m.menuEntries {
			if v, ok := m.menuEntryChecked[e.Name]; ok && v != m.menuEntryOrig[e.Name] {
				changed = append(changed, e.Name)
			}
		}
		if len(changed) == 0 {
			m.toast, _ = m.toast.SetWarn("no change to apply")
			return m, nil
		}
		m.pendingAction = "menu-entries"
		m.pendingArgs = changed
		var b strings.Builder
		for i, name := range changed {
			verb := "remove from the menu"
			if m.menuEntryChecked[name] {
				verb = "add back to the menu"
			}
			if i > 0 {
				b.WriteString("\n")
			}
			b.WriteString("• " + name + " — " + verb)
		}
		m.pendingMsg = fmt.Sprintf("Apply %d menu entry change(s)?\n\n%s", len(changed), b.String())
		m.pendingNo = "Cancel"
		m.pendingYes = "Apply"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil

	case scrHealth:
		// Esc on the list backs out; Enter confirms the pieces the user kept
		// checked (tab), mirroring the Setup/Update flow down to a Confirm.
		if m.healthPicker.SelectedValue() == "back" {
			m.pop()
			return m, nil
		}
		keys := m.healthKeys()
		if len(keys) == 0 {
			m.toast, _ = m.toast.SetWarn("nothing selected — press tab to pick the pieces to re-apply")
			return m, nil
		}
		m.pendingAction = "heal"
		m.pendingArgs = keys
		m.pendingMsg = fmt.Sprintf("Re-apply the %d missing piece(s) you ticked?\n\n%s", len(keys), strings.Join(keys, ", "))
		m.pendingNo = "Cancel"
		m.pendingYes = "Re-apply"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil

	case scrKB:
		// The Keybindings menu: "Managed keybindings" lists them with the
		// removal ticks and the Reset row, "Add a keybinding" starts the flow.
		switch res.Value {
		case "managed":
			m.push(scrKBList)
			m.kbListPicker = newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchKbCmd()
		case "add":
			m.push(scrKBCat)
			m.kbCatPicker = m.rebuildKBCat()
			return m, nil
		case "back":
			m.pop()
			return m, nil
		}
		return m, nil

	case scrKBList:
		// The managed list: Enter on a ticked set removes it (confirm); Enter
		// on the Reset row (uninstall flavor) wipes the whole managed block.
		switch {
		case strings.HasPrefix(res.Value, "kb:"):
			checked := m.kbCheckedKeys()
			if len(checked) == 0 {
				m.toast, _ = m.toast.SetWarn("nothing selected — press tab to tick the bindings to remove")
				return m, nil
			}
			m.pendingAction = "kb-remove"
			m.pendingArgs = checked
			m.pendingMsg = fmt.Sprintf("Remove %d keybinding(s)?\n\n%s", len(checked), strings.Join(checked, "\n"))
			m.pendingNo = "Cancel"
			m.pendingYes = "Remove"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		case res.Value == "reset":
			m.pendingAction = "kb-reset"
			m.pendingMsg = "Reset keybindings?\n\nThis removes EVERY keybinding managed by mosquitOmarchy (the whole bindings.lua marker block). Your own bindings outside the block, and Omarchy's defaults, are untouched."
			m.pendingNo = "Cancel"
			m.pendingYes = "Reset"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		}
		return m, nil

	case scrKBCat:
		// "Add a keybinding" categories: Package app / Quick function /
		// Ableton Move / mosquito / Custom command (no prefix — the
		// header names it).
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		id := strings.TrimPrefix(res.Value, "cat:")
		for _, c := range kbCatalog {
			if c.ID != id {
				continue
			}
			if c.ID == "custom" {
				// Custom command: prompt for the label, then the command.
				m.kbInputStep = 0
				m.kbInput = tuikit.NewTextInput("Label for the new keybinding:", "")
				m.push(scrKBInput)
				return m, m.kbInput.Init()
			}
			m.kbCatItems = c.Items
			m.push(scrKBItems)
			m.kbItemPicker = m.rebuildKBItems()
			return m, nil
		}
		return m, nil

	case scrKBItems:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		var idx int
		if _, err := fmt.Sscanf(res.Value, "item:%d", &idx); err != nil || idx < 0 || idx >= len(m.kbCatItems) {
			return m, nil
		}
		m.kbPending = m.kbCatItems[idx]
		return m, fetchKbFreeCmd()

	case scrKBKeys:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		if res.Value == "manual" {
			m.kbInputStep = 2
			m.kbInput = tuikit.NewTextInput("Key combo (e.g. SUPER + ALT + M):", "")
			m.push(scrKBInput)
			return m, m.kbInput.Init()
		}
		// Same check as a manually typed combo: a combo in the free list can
		// still be owned by another hypr config file.
		return m, fetchKbCheckCmd(res.Value)

	case scrSettings:
		// A ToggleSpec row never arrives here: the kit emits
		// PickerToggleOptionMsg for it, handled below. Back and Cleanup do.
		switch res.Value {
		case "back":
			m.pop()
		case "cleanup":
			m.push(scrCleanup)
			m.cleanupPicker = m.rebuildCleanup()
		case "webapp-browser":
			m.push(scrWebappBrowser)
			// Show the last listing (or just Back) straight away, then refresh.
			m.webappPicker = m.rebuildWebappBrowsers()
			return m, fetchWebappBrowsersCmd()
		case "addons":
			m.push(scrAddons)
			m.filterOpen = false
			m.filterText = ""
			m.addonsOpen = map[string]bool{} // everything folded by default
			m.addonsLoaded = false
			m.addonsPicker = m.rebuildAddons()
			return m, fetchAddonsCmd()
		}
		return m, nil

	case scrWebappBrowser:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		label := res.Value
		for _, b := range m.webappBrowsers {
			if b.ID == res.Value {
				label = b.Label
				break
			}
		}
		return m, webappBrowserSetCmd(res.Value, label)

	case scrAddons:
		if res.Canceled || res.Value == "back" {
			m.filterOpen = false
			m.filterText = ""
			m.pop()
			return m, nil
		}
		// Enter on a row or a folder applies the whole ticked set, exactly
		// like Setup. There is no separate "Apply changes" row.
		added, removed := m.addonChanges()
		if len(added) == 0 && len(removed) == 0 {
			m.toast, _ = m.toast.SetWarn("No addon change — tick or untick one first.")
			return m, nil
		}
		m.pendingAction = "addons"
		m.pendingArgs = m.addonSelectedNames()
		m.pendingMsg = addonChangesText(added, removed)
		m.pendingNo = "Cancel"
		m.pendingYes = "Apply"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil
	case scrCleanup:
		switch res.Value {
		case "back":
			m.pop()
		case "run":
			ids := m.selectedCleanupIDs()
			if len(ids) == 0 {
				m.toast, _ = m.toast.SetWarn("Nothing selected — tick at least one item.")
				return m, nil
			}
			// Measure first: the confirmation shows what will be freed and the
			// space available, like the install confirmation.
			return m, fetchCleanupPreviewCmd(ids)
		}
		return m, nil
	case scrBackup:
		switch res.Value {
		case "backup":
			m.push(scrBackupOptions)
			m.backupOptPicker = newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchBackupOptionsCmd()
		case "restore":
			m.push(scrBackupRestore)
			m.backupPicker = newNavPicker("", []tuikit.PickerItem{{Display: "checking…", Value: "", Disabled: true}}).SetSize(m.contentSize())
			return m, fetchBackupsCmd()
		case "back":
			m.pop()
			return m, nil
		}

	case scrBackupOptions:
		switch res.Value {
		case "name":
			// Pre-filled with the current name, so editing one is an edit rather
			// than a retype, and clearing it is possible without a second key.
			m.push(scrBackupName)
			m.backupNameInput = tuikit.NewTextInput(
				"Name for this backup (empty = its date):", m.backupOpts.Name)
			return m, m.backupNameInput.Init()
		case "apps":
			m.push(scrBackupApps)
			m.filterOpen = false
			m.filterText = ""
			m.backupAppsPicker = m.rebuildBackupApps()
			return m, nil
		case "app-settings":
			m.push(scrBackupAppSettings)
			m.backupAppPicker = m.rebuildBackupAppSettings()
			return m, nil
		case "keybindings":
			m.backupOpts.Keybindings = cycleKeybindings(m.backupOpts.Keybindings, 1)
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		case "bar":
			m.backupOpts.Bar = !m.backupOpts.Bar
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		case "hyprland":
			m.backupOpts.Hyprland = !m.backupOpts.Hyprland
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		case "encrypt":
			m.backupOpts.Encrypt = !m.backupOpts.Encrypt
			saveBackupOpts(m.backupOpts)
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		case "start":
			return m.beginBackup()
		case "back":
			m.pop()
			return m, nil
		}

	case scrBackupApps:
		// Enter on any row returns to the options (the checkmarks are kept).
		m.filterOpen = false
		m.filterText = ""
		m.pop()
		m.backupOptPicker = m.rebuildBackupOptions()
		return m, nil

	case scrRestoreApps:
		// Enter on any row returns to the restore options with the ticks kept.
		m.filterOpen = false
		m.filterText = ""
		m.pop()
		m.restorePicker = m.rebuildRestoreOptions()
		return m, nil

	case scrBackupAppSettings:
		switch res.Value {
		case "vst":
			m.backupOpts.VST = m.cycleBackupVST(1)
		case "keepass":
			m.backupOpts.Keepass = !m.backupOpts.Keepass
		case "keepass-settings":
			m.backupOpts.KeepassSettings = !m.backupOpts.KeepassSettings
		case "zen":
			m.backupOpts.Zen = !m.backupOpts.Zen
		case "mixbay":
			m.backupOpts.Mixbay = !m.backupOpts.Mixbay
		case "reaper":
			m.backupOpts.Reaper = cycleReaper(m.backupOpts.Reaper, 1)
		case "keybindings":
			m.backupOpts.Keybindings = cycleKeybindings(m.backupOpts.Keybindings, 1)
		default:
			m.pop()
			m.backupOptPicker = m.rebuildBackupOptions()
			return m, nil
		}
		saveBackupOpts(m.backupOpts)
		m.backupAppPicker = m.rebuildBackupAppSettings()
		return m, nil

	case scrBackupRestore:
		if res.Value == "back" {
			// Keep the row you came back to. Returning from the restore list
			// rebuilt the picker from scratch, so the cursor went to the top and
			// walking down to the next backup meant starting over every time.
			was := m.backupPicker.SelectedValue()
			m.pop()
			m.backupPicker = newNavPicker("", backupActions()).SetSize(m.contentSize())
			m.backupPicker = m.backupPicker.KeepCursor(was)
			return m, nil
		}
		m.pendingFile = res.Value
		m.pendingAction = ""
		m.restoreManifest = BackupManifest{}
		m.restoreManifestReady = false
		m.restoreCheckPending = false
		m.backupPicker = newNavPicker("", []tuikit.PickerItem{{Display: "Reading archive…", Value: "", Disabled: true}}).SetSize(m.contentSize())
		if strings.HasSuffix(res.Value, ".gpg") {
			// An encrypted archive has to be opened before the page can know
			// which sections it contains. The passphrase is kept in the
			// environment for the manifest query and the later restore.
			m.pendingAction = "restore-inspect"
			m.push(scrPassphrase)
			m.passInput = tuikit.NewPasswordInput("Passphrase for "+res.Value+":", "")
			return m, m.passInput.Init()
		}
		return m, fetchBackupManifestCmd(res.Value)

	case scrRestoreOptions:
		switch res.Value {
		case "apps":
			m.push(scrRestoreApps)
			m.filterOpen = false
			m.filterText = ""
			m.restoreAppsPicker = m.rebuildRestoreApps()
			return m, nil
		case "vst":
			m.restoreOpts.VST = !m.restoreOpts.VST
		case "reaper":
			m.restoreOpts.Reaper = !m.restoreOpts.Reaper
		case "zen":
			m.restoreOpts.Zen = !m.restoreOpts.Zen
		case "mixbay":
			m.restoreOpts.Mixbay = !m.restoreOpts.Mixbay
		case "keepass":
			m.restoreOpts.Keepass = !m.restoreOpts.Keepass
		case "keepass-settings":
			m.restoreOpts.KeepassSettings = !m.restoreOpts.KeepassSettings
		case "themes":
			m.restoreOpts.Themes = !m.restoreOpts.Themes
		case "omarchy-plugins":
			m.restoreOpts.OmarchyPlugins = !m.restoreOpts.OmarchyPlugins
		case "bar":
			m.restoreOpts.Bar = !m.restoreOpts.Bar
		case "hyprland":
			m.restoreOpts.Hyprland = !m.restoreOpts.Hyprland
		case "keybindings":
			m.restoreOpts.Keybindings = cycleRestoreKeybindings(m.restoreOpts.Keybindings, m.restoreManifest.Keybindings, 1)
		case "mode":
			if m.restoreOpts.Mode == "safe" {
				m.restoreOpts.Mode = "full"
			} else {
				m.restoreOpts.Mode = "safe"
			}
			m.restoreNotice = restoreModeNotice(m.restoreOpts.Mode)
		case "latest":
			m.restoreOpts.Latest = !m.restoreOpts.Latest
		case "restore":
			args := []string{
				m.pendingFile,
				"--mode=" + m.restoreOpts.Mode,
				"--latest=" + yesno(m.restoreOpts.Latest),
				"--vst=" + yesno(m.restoreOpts.VST),
				"--mixbay=" + yesno(m.restoreOpts.Mixbay),
				"--reaper=" + yesno(m.restoreOpts.Reaper),
				"--zen=" + yesno(m.restoreOpts.Zen),
				"--keepass=" + yesno(m.restoreOpts.Keepass),
				"--keepass-settings=" + yesno(m.restoreOpts.KeepassSettings),
				"--themes=" + yesno(m.restoreOpts.Themes),
				"--omarchy-plugins=" + yesno(m.restoreOpts.OmarchyPlugins),
				"--keybindings=" + m.restoreOpts.Keybindings,
				"--bar=" + yesno(m.restoreOpts.Bar),
				"--hyprland=" + yesno(m.restoreOpts.Hyprland),
			}
			// The ticked modules, not the whole install.list: the backend reads
			// this file in the same format and skips whatever is not in it.
			if m.restoreAppsTotal() > 0 {
				path, err := m.writeRestoreSelection()
				if err != nil {
					m.toast, _ = m.toast.SetErr("could not write the restore selection: " + err.Error())
					return m, nil
				}
				if m.restoreSelFile != "" {
					_ = os.Remove(m.restoreSelFile)
				}
				m.restoreSelFile = path
				args = append(args, "--install-selection="+path)
			}
			m.pendingAction = "restore-review"
			m.pendingArgs = args
			lines := m.restorePlanLines()
			_, h := m.contentSize()
			maxRows := h - 10
			if maxRows > 14 {
				maxRows = 14
			}
			if maxRows < 2 {
				maxRows = 2
			}
			m.pendingMsg = "It is highly recommended to do a quick Omarchy update before starting the restore process!\n\nReview the complete restore plan below. Only listed packages are considered; Safe mode skips installed modules. Confirm to proceed."
			m.pendingNo, m.pendingYes = "Back", "Restore"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes().
				SetList("", lines, maxRows)
			return m, nil
		case "back":
			m.pop()
			return m, nil
		}
		m.restorePicker = m.rebuildRestoreOptions()
		return m, nil

	case scrThemeFolder, scrThemeImage, scrThemeDone:
		// One router for the three picker screens of the theme flow; the
		// two text screens (scrThemeInput, scrThemeName) are handled in the
		// key switch because Enter on a TextInput never arrives as a pick.
		return m.themePicked(m.top(), res)
	case scrThemeUninstall:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		// Tab ticks, so Enter on an unticked row still removes that one
		// theme: the multi-select is the convenience, not a gate.
		targets := []string{res.Value}
		if m.themeChecked[res.Value] {
			targets = targets[:0]
			for _, t := range m.themeList {
				if m.themeChecked[t.Name] {
					targets = append(targets, t.Name)
				}
			}
		}
		n := len(targets)
		m.pendingArgs = targets
		m.pendingAction = "theme-remove-any"
		m.pendingMsg = fmt.Sprintf("Delete %d theme(s)?\n\n%s\n\nNothing is kept: the theme folder is removed, not moved to a trash.",
			n, strings.Join(targets, ", "))
		m.pendingNo = "Cancel"
		m.pendingYes = "Delete"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil
	case scrThemeRestore:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
		return m.startWorking("Restoring the stock themes", "theme-restore-stock")

	}
	return m, nil
}

// closeConfirm opens the "Close mosquitOmarchy?" confirmation, shared by the
// Close row and by Esc at the main menu. Buttons are Yes/No like every other
// confirm in the mosquito TUIs (never Cancel/Close).
// altDriversPrompt spells out WHAT the 780M profile changes and its scope,
// because the action writes system files (OpenCL ICD) and the user must be
// able to decide without reading the guide.
func altDriversPrompt() string {
	return "Apply the optimized OpenCL profile for the Radeon 780M (gfx1103)?\n\n" +
		"WHAT IT CHANGES\n" +
		" • installs opencl-mesa (Mesa Rusticl) and makes Resolve use it;\n" +
		" • disables the ROCm OpenCL ICD (amdocl64.icd -> .disabled): ROCm's\n" +
		"   OpenCL is unsupported on Phoenix APUs and causes GPU resets;\n" +
		" • rewrites ~/.local/bin/davinci-resolve to force RUSTICL_ENABLE=radeonsi;\n" +
		" • moves Resolve's OpenCL shader cache aside (recompiled on next launch);\n" +
		" • disables GPU scopes in Resolve's config (Local.GPU.Scopes=0): the\n" +
		"   scopes use the CPU, freeing the iGPU for playback/grading (4K);\n" +
		" • raises amdgpu's compute watchdog from 2 s to 90 s (SpektraFilm's\n" +
		"   spectral upsampling was being killed with VK_ERROR_DEVICE_LOST).\n\n" +
		"SCOPE\n" +
		" • opencl-mesa is a system package; other OpenCL apps keep their own\n" +
		"   backend, but the ROCm ICD is disabled system-wide (reversible).\n" +
		" • the 90 s watchdog is GPU-WIDE and only active after a FULL REBOOT.\n" +
		" • No kernel/amdgpu change beyond that watchdog, no ROCm install.\n" +
		" • Reversible with: setup-davinci.sh --alt-drivers-revert (the watchdog\n" +
		"   is also its own Quick fix: amdgpu-compute-timeout).\n" +
		" • Restart Resolve afterwards; the first launch recompiles its shaders."
}

func (m model) confirmAltDrivers() (model, tea.Cmd) {
	m.pendingAction = "davinci-alt-drivers"
	m.pendingMsg = altDriversPrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Apply"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

// davinciRevertPrompt says exactly what P in Uninstall undoes. The watchdog is
// named as NOT undone: it is a GPU-wide Quick fix with its own owner.
func davinciRevertPrompt() string {
	return "Restore the initial DaVinci drivers?\n\n" +
		"WHAT IT UNDOES\n" +
		" • re-enables the ROCm OpenCL ICD (amdocl64.icd);\n" +
		" • restores the original ~/.local/bin/davinci-resolve launcher;\n" +
		" • puts back Resolve's config.dat saved before the profile was applied.\n\n" +
		"WHAT IT LEAVES ALONE\n" +
		" • opencl-mesa stays installed (other OpenCL apps may use it);\n" +
		" • the 90 s AMDGPU compute watchdog is a separate Quick fix\n" +
		"   (amdgpu-compute-timeout) and is not removed here.\n\n" +
		"Restart Resolve to reload the previous OpenCL backend."
}

func (m model) confirmAltDriversRevert() (model, tea.Cmd) {
	m.pendingAction = "davinci-alt-drivers-revert"
	m.pendingMsg = davinciRevertPrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Restore"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, nil
}

// moveWinePrompt is the optional Ableton Move step: system udev access plus a
// wine prefix override, nothing in the runtime itself.
func moveWinePrompt() string {
	return "Apply the Ableton Move control step for Live under wine?\n\n" +
		"WHAT IT DOES\n" +
		" • adds a udev rule so your user can open Ableton's USB devices\n" +
		"   (Move, Push, Note) without root;\n" +
		" • sets a prefix-wide libusb-1.0 override in ~/.wine-ableton so Live\n" +
		"   loads wine's bridge instead of Ableton's native DLL.\n\n" +
		"It replaces no wine file, and P in Uninstall restores the previous\n" +
		"state."
}

func (m model) confirmMoveWine() (model, tea.Cmd) {
	m.pendingAction = "ableton-move-patch"
	m.pendingMsg = moveWinePrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Apply"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, nil
}

func moveWineRevertPrompt() string {
	return "Restore the state before the Ableton Move wine step?\n\n" +
		"WHAT IT UNDOES\n" +
		" • removes the Ableton USB udev rule the step installed;\n" +
		" • restores the previous libusb-1.0 override in ~/.wine-ableton.\n\n" +
		"Live keeps working; the Move control falls back to wine's default\n" +
		"behaviour."
}

func (m model) confirmMoveWineRevert() (model, tea.Cmd) {
	m.pendingAction = "ableton-move-revert"
	m.pendingMsg = moveWineRevertPrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Restore"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, nil
}

func moveNativePrompt() string {
	return "Apply the Ableton Move USB step for Live 12 (Native)?\n\n" +
		"WHAT IT DOES\n" +
		" • adds a udev rule so your user can open Move/Push/Note USB devices\n" +
		"   without root.\n\n" +
		"It touches no Wine prefix and no Windows DLL: the native Linux build\n" +
		"uses its own USB stack. Whether Move is supported at all depends on\n" +
		"this build of Live. P in Uninstall removes the rule."
}

func (m model) confirmMoveNative() (model, tea.Cmd) {
	m.pendingAction = "ableton-native-move-patch"
	m.pendingMsg = moveNativePrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Apply"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, nil
}

func moveNativeRevertPrompt() string {
	return "Restore the state before the native Ableton Move step?\n\n" +
		"WHAT IT UNDOES\n" +
		" • removes the Ableton USB udev rule this step installed.\n\n" +
		"Live keeps working; the Move device falls back to default permissions."
}

func (m model) confirmMoveNativeRevert() (model, tea.Cmd) {
	m.pendingAction = "ableton-native-move-revert"
	m.pendingMsg = moveNativeRevertPrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Restore"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, nil
}

// reaperAddonsMissingText is the ONLY thing added to the prompt when ReaPack
// and SWS can be obtained neither from ~/Downloads nor from GitHub.
const reaperAddonsMissingText = "sws & reapack are neither in downloads nor in sws-2.14.0.7-Linux-x86_64.tar.xz"

// reaperRunningText is shown instead of the config action when REAPER is open:
// rewriting its ini/theme while it runs crashes the app.
const reaperRunningText = "REAPER is open — close it before applying the config, then press Retry."

// reaperConfigLines is the detail under the question. It lives in a Confirm
// list instead of the message: the dialog would otherwise be taller than the
// frame and the bottom of it would be clipped, with no way to read it.
func reaperConfigLines() []string {
	return []string{
		"WHAT IT CHANGES",
		" • installs the Reapertips theme (dark or light), its purple toolbar",
		"   icons, the REAPER 7 splash screen and the Linux window colours;",
		" • copies configs/custom/ over the REAPER resource path, when that",
		"   folder exists (scripts, plugins, settings — whatever you put there);",
		" • recolours the Reapertips theme to Omarchy's current accent ONCE;",
		" • the theme then stays fixed: later Omarchy changes do not alter it.",
		"",
		"THEME FILE",
		"The newest Reapertips Theme v*.zip in ~/Downloads is copied into",
		"code/modules/Apps/reaper/configs/ automatically — no bootstrap needed.",
		"Put it there for the complete config; the zip is not shipped.",
		"",
		"IT REPLACES THE CURRENT CONFIG",
		"The REAPER config and every file it overwrites are backed up first in",
		"code/modules/Apps/reaper/backups/<date>-install/.",
		"",
		"FONTS",
		" • Roboto fonts: Roboto, installed automatically if missing (default).",
		" • Fira Sans fonts: the Reapertips theme's own family, installed if missing.",
	}
}

func reaperConfigHead(missingAddons, running bool) string {
	var b strings.Builder
	if running {
		b.WriteString(lipgloss.NewStyle().Foreground(tuikit.ColorRed).Bold(true).Render(reaperRunningText))
		b.WriteString("\n\n")
	}
	if missingAddons {
		b.WriteString(lipgloss.NewStyle().Foreground(tuikit.ColorRed).Bold(true).Render(reaperAddonsMissingText))
		b.WriteString("\n\n")
	}
	b.WriteString("Install the Reapertips theme and the custom REAPER config?")
	return b.String()
}

// reaperConfigPrompt keeps the full text for logs/tests; the dialog itself
// shows the head and a height-capped, scrollable list of the lines.
func reaperConfigPrompt(missingAddons, running bool) string {
	return reaperConfigHead(missingAddons, running) + "\n\n" + strings.Join(reaperConfigLines(), "\n")
}

func (m model) reaperConfirm(missingAddons, running bool) tuikit.Confirm {
	if running {
		// No extra font choice while REAPER is open: the only useful action is
		// to close it and retry. Never auto-kill the app (unsaved work).
		return tuikit.NewConfirm(reaperRunningText, "Cancel", "Retry").FocusYes()
	}
	_, h := m.contentSize()
	rows := h - 11
	if rows > 14 {
		rows = 14
	}
	if rows < 3 {
		rows = 3
	}
	return tuikit.NewConfirm(reaperConfigHead(missingAddons, false), m.pendingNo, m.pendingYes).
		WithExtra("Fira Sans fonts", "r").
		FocusYes().
		SetList("", reaperConfigLines(), rows)
}

func (m model) confirmReaperConfig() (model, tea.Cmd) {
	m.pendingAction = "reaper-custom-config"
	m.reaperAddonsMissing, m.reaperRunning, m.reaperRetryAsked = false, false, false
	m.pendingMsg = reaperConfigPrompt(false, false)
	m.pendingNo = "Cancel"
	m.pendingYes = "Roboto fonts"
	m.push(scrConfirm)
	m.confirm = m.reaperConfirm(false, false)
	return m, tea.Batch(fetchReaperAddonsStatusCmd(), fetchReaperRunningCmd())
}

// reaperRevertPrompt is the Uninstall counterpart of reaperConfigPrompt: it
// says exactly what comes back and what goes away, and that the backups are
// not deleted by the restore itself.
func reaperRevertPrompt() string {
	return "Restore the REAPER config backup?\n\n" +
		"WHAT IT DOES\n" +
		" • puts the REAPER config back as it was when P was run in Setup, so the\n" +
		"   theme it loads is the one used before;\n" +
		" • removes the generated theme, its purple toolbar icons, the splash and\n" +
		"   the Linux window colours;\n" +
		" • leaves scripts, plugins, JSFX, ReaPacks, SWS and LSP plugins alone.\n\n" +
		"Before restoring, the config REAPER has right now is saved to\n" +
		"code/modules/Apps/reaper/backups/<date>-before-restore/."
}

func (m model) confirmReaperRevert() (model, tea.Cmd) {
	m.pendingAction = "reaper-custom-config-revert"
	m.reaperRunning, m.reaperRetryAsked = false, false
	m.pendingMsg = reaperRevertPrompt()
	m.pendingNo = "Cancel"
	m.pendingYes = "Restore"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
	return m, fetchReaperRunningCmd()
}

func (m model) closeConfirm() (model, tea.Cmd) {
	m.pendingAction = "close"
	m.pendingMsg = "Close mosquitomarchy?\n\nNothing is changed — you can reopen it from the Omarchy menu at any time."
	m.pendingNo = "No"
	m.pendingYes = "Yes"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

// startWorking swaps to the runner screen and starts a streamed action.
// args are the full mosquitomarchy-actions command line (subcommand first).
func (m model) startWorking(label string, args ...string) (model, tea.Cmd) {
	m.replace(scrWorking)
	m.cancelRunAsking = false
	m.runCanceled = false
	m.workingLabel = label
	m.workOp = ""
	if len(args) > 0 {
		m.workOp = operationName(args[0])
	}
	m.workStart = time.Now()
	m.runner = tuikit.NewRunner().SetSize(m.contentSize())
	var cmd tea.Cmd
	m.runner, cmd = m.runner.Start(label, actionsBin(), args...)
	return m, cmd
}

// operationName is the short, consistent name of a run, derived from the
// backend subcommand. The Working screen title and the end prompt both read
// it, so a run announced as "Uninstall…" cannot end as "The action finished".
func operationName(sub string) string {
	switch sub {
	case "apply":
		return "Setup"
	case "uninstall", "preinstalls-remove":
		return "Uninstall"
	case "restore":
		return "Restore"
	case "backup":
		return "Backup"
	case "update", "update-modules", "update-repo":
		return "Update"
	case "heal":
		return "Repair"
	case "cleanup":
		return "Cleanup"
	case "addons-apply":
		return "Addons"
	case "add-shortcut":
		return "Shortcut"
	case "kb-add", "kb-remove", "kb-reset", "kb-reload":
		return "Keybindings"
	case "theme-create", "theme-apply", "theme-remove-any", "theme-restore-stock":
		return "Theme"
	case "run-patch", "remove-patch":
		return "Patch"
	case "download-assets-prompt", "download-assets":
		return "Download"
	case "davinci-alt-drivers":
		return "DaVinci profile"
	case "davinci-alt-drivers-revert":
		return "DaVinci restore"
	case "ableton-move-patch":
		return "Ableton Move"
	case "ableton-move-revert":
		return "Ableton Move restore"
	case "ableton-native-move-patch":
		return "Ableton Move (Native)"
	case "ableton-native-move-revert":
		return "Ableton Move restore (Native)"
	case "reaper-custom-config":
		return "REAPER config"
	case "reaper-custom-config-revert":
		return "REAPER restore"
	case "tweaks-run":
		return "Tweaks"
	case "fixes-run":
		return "Quick fixes"
	}
	return ""
}

// formatElapsed is the "Xm Xs" duration shown on every end prompt.
func formatElapsed(d time.Duration) string {
	secs := int(d.Round(time.Second) / time.Second)
	if secs < 0 {
		secs = 0
	}
	if secs < 60 {
		return fmt.Sprintf("%ds", secs)
	}
	return fmt.Sprintf("%dm %02ds", secs/60, secs%60)
}

// workFinishedText is the one phrasing a run ends with: the same operation
// name the Working screen used, the outcome, and how long it took.
func (m model) workFinishedText(failed bool) string {
	text := workOpOrAction(m.workOp) + " finished"
	if failed {
		text += " with errors"
	}
	return text + " in " + formatElapsed(m.workElapsed())
}

func workOpOrAction(op string) string {
	if op == "" {
		return "Action"
	}
	return op
}

// workElapsed is zero when a run never went through startWorking (tests build
// models directly), so time.Since(zero) can never leak into a prompt.
func (m model) workElapsed() time.Duration {
	if m.workStart.IsZero() {
		return 0
	}
	return time.Since(m.workStart)
}

// askCancelRun is the one gate in front of a manual cancel: stopping a run
// kills the backend's whole process group and can leave an install half
// applied, so an accidental Esc (or Ctrl+C) must not do it silently. Every
// path that would cancel a running action goes through here.
func (m model) askCancelRun() (model, tea.Cmd) {
	if m.cancelRunAsking {
		return m, nil
	}
	m.cancelRunAsking = true
	m.pendingMsg = "Are you sure?\n\nThe running action will be stopped. Anything it already changed is left as is."
	m.pendingNo = "Keep running"
	m.pendingYes = "Stop"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

// workingArgs returns the action's full command line with a leading
// subcommand plus the given positional arguments.
func workingArgs(sub string, args []string) []string {
	out := make([]string, 0, len(args)+1)
	out = append(out, sub)
	out = append(out, args...)
	return out
}

// startUninstall routes an uninstall THROUGH the preinstalls page.
//
// Choosing which stock apps to remove used to be a row of its own in the tree.
// It is now a step that comes before the uninstallations begin: the same page
// opens, but it is opened by asking for an uninstall rather than by ticking a
// row, and the uninstall it interrupted resumes once the preinstalls step is
// done. The confirmation that was about to be shown is held in uninstallMsg
// and shown only after, so a removal can never be confirmed before the list of
// apps it is about to remove has been read.
func (m model) startUninstall(keys []string, prompt string) (model, tea.Cmd) {
	// Stock preinstall rows ("preinstall:<pkg>") remove packages, so they
	// are confirmed first; anything else waits behind and resumes after.
	// Callers hand keys over in several shapes — "reaper" from the tree row,
	// "apps:reaper" from the filter's ticked set, "WEB name|https://…" for
	// catalog entries — normalised here rather than at every call site.
	var mods []string
	for _, k := range keys {
		mods = append(mods, uninstallKey(k))
	}
	rest, pre := splitPreinstallKeys(mods)
	rest = dedupeAudioBundle(rest)
	if len(pre) > 0 {
		m.uninstallWait = rest
		m.uninstallMsg = prompt
		return m.confirmPreinstallRemove(pre)
	}
	if len(rest) == 0 {
		return m, nil
	}
	// Ableton carries its own uninstall with a step this generic confirm cannot
	// express: editions are removed one at a time, and removing the last one
	// also performs a clean runtime/prefix removal through the official
	// installer. That flow lives in the module, so hand it the terminal
	// (tea.ExecProcess) instead of extending the confirm here. Any keys batched
	// behind Ableton resume once it returns.
	if i := indexOfAbleton(rest); i >= 0 {
		m.uninstallWait = append(append([]string(nil), rest[:i]...), rest[i+1:]...)
		m.uninstallMsg = prompt
		return m.runAbletonUninstall(rest[i])
	}
	m.uninstallWait = rest
	m.uninstallMsg = prompt
	m.pendingAction = "uninstall"
	m.pendingArgs = append([]string(nil), rest...)
	m.pendingMsg = prompt
	m.pendingNo = "Cancel"
	m.pendingYes = "Uninstall"
	return m.resumeUninstall()
}

// indexOfString is a tiny helper (no slices.Index in the stdlib yet).
func indexOfString(ss []string, want string) int {
	for i, s := range ss {
		if s == want {
			return i
		}
	}
	return -1
}

// indexOfAbleton finds the first Wine or Native Ableton key in a batch.
func indexOfAbleton(ss []string) int {
	for i, s := range ss {
		if isAbletonKey(s) {
			return i
		}
	}
	return -1
}

// runAbletonUninstall suspends the TUI and runs the Ableton module's own
// `--uninstall` flow in the real terminal: one-edition-at-a-time selection, the
// confirmation, and the clean removal. Re-implementing that flow in the TUI
// would duplicate the module's logic and drift from it; this way the two are
// always the same screen.
func (m model) runAbletonUninstall(key string) (model, tea.Cmd) {
	m.pendingAction = ""
	c, logPath := abletonInteractiveCommand(key, "--uninstall")
	m.abletonLogFile = logPath
	m.abletonLogSince = time.Now()
	return m, tea.ExecProcess(c, func(err error) tea.Msg {
		return abletonUninstallMsg{err: err}
	})
}

// abletonInteractiveCommand wraps the module in script(1): the child still
// gets a real PTY (gum/read prompts keep working), while the transcript is
// written to a temp file. Without script(1) the flow still runs, just without
// a copyable log.
func abletonInteractiveCommand(key, flag string) (*exec.Cmd, string) {
	script := abletonScript(key)
	env := append(os.Environ(), "MOSQUITOMARCHY_TUI=1")
	switch key {
	case "ableton-wires-wl":
		env = append(env, "MOSQUITOMARCHY_WIRES_VARIANT=wl")
	case "ableton-wires-x11":
		env = append(env, "MOSQUITOMARCHY_WIRES_VARIANT=x11")
	}
	if scriptBin, err := exec.LookPath("script"); err == nil {
		// script(1) creates the log 0644, so put it inside a 0700 temp dir
		// instead of directly in /tmp. takeAbletonLog removes the whole dir.
		if dir, err := os.MkdirTemp("", "mosquitomarchy-ableton-*"); err == nil {
			logPath := filepath.Join(dir, "run.log")
			cmdline := "bash " + shellQuote(script) + " " + shellQuote(flag)
			c := exec.Command(scriptBin, "-q", "-e", "-c", cmdline, logPath)
			c.Env = env
			return c, logPath
		}
	}
	c := exec.Command("bash", script, flag)
	c.Env = env
	return c, ""
}

// shellQuote is single-quote shell quoting for the script(1) command string.
func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'"
}

// takeAbletonLog reads and removes the temp PTY transcript, then appends the
// native installer log the .run writes beside itself. The native log is the
// detailed one (the "failed step 4" line lives there); the PTY transcript
// covers the module's own prompts/preflight. The parent is a value receiver,
// so the field resets must happen through the pointer.
func (m *model) takeAbletonLog() string {
	var parts []string
	if path := m.abletonLogFile; path != "" {
		m.abletonLogFile = ""
		if b, err := os.ReadFile(path); err == nil {
			if clean := cleanAbletonLog(string(b)); clean != "" {
				parts = append(parts, clean)
			}
		}
		_ = os.RemoveAll(filepath.Dir(path))
	}
	if since := m.abletonLogSince; !since.IsZero() {
		m.abletonLogSince = time.Time{}
		if path, native := newestAbletonInstallerLog(since); native != "" {
			parts = append(parts, "===== Saved installer log: "+filepath.Base(path)+" =====\n\n"+native)
		}
		// The upstream native installer keeps its own install.log in the prefix.
		dataHome := os.Getenv("XDG_DATA_HOME")
		if dataHome == "" {
			dataHome = filepath.Join(os.Getenv("HOME"), ".local", "share")
		}
		logPath := filepath.Join(dataHome, "ableton-live-12", "install.log")
		if st, err := os.Stat(logPath); err == nil && st.ModTime().After(since.Add(-2*time.Second)) {
			if b, err := os.ReadFile(logPath); err == nil {
				if clean := cleanAbletonLog(string(b)); clean != "" {
					parts = append(parts, "===== Native installer log =====\n\n"+clean)
				}
			}
		}
	}
	return strings.Join(parts, "\n\n")
}

// newestAbletonInstallerLog returns the .run log written at or after since.
// The .run names it ableton-linux-installer-<timestamp>-<pid>.log next to
// itself; it records the detailed per-step failure (e.g. the winetricks task
// and exit status), which the terminal summary does not.
func newestAbletonInstallerLog(since time.Time) (string, string) {
	var dirs []string
	if repo := repoRoot(); repo != "" {
		dirs = append(dirs, filepath.Join(repo, "code/modules/Apps/ableton/wires"))
	}
	// The .run falls back to TMPDIR when its own folder is read-only.
	dirs = append(dirs, os.TempDir())
	var best string
	var bestTime time.Time
	for _, dir := range dirs {
		matches, _ := filepath.Glob(filepath.Join(dir, "ableton-linux-installer-*.log"))
		for _, path := range matches {
			st, err := os.Stat(path)
			if err != nil || st.ModTime().Before(since.Add(-2*time.Second)) {
				continue
			}
			if best == "" || st.ModTime().After(bestTime) {
				best, bestTime = path, st.ModTime()
			}
		}
	}
	if best == "" {
		return "", ""
	}
	b, err := os.ReadFile(best)
	if err != nil {
		return "", ""
	}
	return best, cleanAbletonLog(string(b))
}

// cleanAbletonLog turns script(1)'s raw PTY transcript into something that is
// readable in Info and clean on the clipboard: strip ANSI, CR and the
// script(1) header/footer.
func cleanAbletonLog(raw string) string {
	s := ansi.Strip(raw)
	s = strings.ReplaceAll(s, "\r\n", "\n")
	s = strings.ReplaceAll(s, "\r", "\n")
	lines := strings.Split(s, "\n")
	// debugfs rdump restores the UIDs stored in the image; as an unprivileged
	// user that is refused harmlessly (the files stay owned by the user, which
	// is what a home install wants). Drop the noise so the log does not read
	// as a failed step.
	kept := lines[:0]
	for _, line := range lines {
		if strings.Contains(line, "while changing ownership of") ||
			strings.HasPrefix(strings.TrimSpace(line), "debugfs 1.") {
			continue
		}
		kept = append(kept, line)
	}
	lines = kept
	for len(lines) > 0 && strings.TrimSpace(lines[0]) == "" {
		lines = lines[1:]
	}
	for len(lines) > 0 && strings.Contains(lines[0], "COMMAND=") {
		lines = lines[1:]
	}
	for len(lines) > 0 && strings.TrimSpace(lines[len(lines)-1]) == "" {
		lines = lines[:len(lines)-1]
	}
	if n := len(lines); n > 0 && strings.Contains(lines[n-1], "COMMAND_EXIT_CODE=") {
		lines = lines[:n-1]
	}
	s = strings.Join(lines, "\n")
	s = strings.Map(func(r rune) rune {
		if r == '\n' || r == '\t' || r >= 0x20 {
			return r
		}
		return -1
	}, s)
	return strings.TrimSpace(s)
}

// abletonLogText guarantees the log frame is never empty, and prefixes the
// exit error the way the runner does for a failed action.
func abletonLogText(out string, err error) string {
	if strings.TrimSpace(out) == "" {
		out = "No log captured."
	}
	if err != nil {
		return fmt.Sprintf("# exit: %v\n%s", err, out)
	}
	return out
}

// askAbletonLog is the runner's "finished / View log / Back" step for the
// module's interactive runs.
func (m model) askAbletonLog(kind string) (model, tea.Cmd) {
	m.pendingAction = kind
	failed := strings.HasSuffix(kind, "-err")
	m.pendingMsg = m.abletonFinishedText(kind, failed) + ".\n\nView the full log, or go back?"
	m.pendingNo = "Back"
	m.pendingYes = "View log"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

// abletonFinishedText names the interactive Ableton run and its duration, in
// the same words every other end prompt uses.
func (m model) abletonFinishedText(kind string, failed bool) string {
	noun := "install"
	if strings.HasPrefix(kind, "ableton-uninstall") {
		noun = "uninstall"
	}
	text := "Ableton " + noun + " finished"
	if failed {
		text += " with errors"
	}
	return text + " in " + formatElapsed(m.abletonElapsed)
}

// finishAbleton runs the follow-up after the log prompt is answered: refresh
// the tree, resume a batched install/uninstall, clear the selection.
func (m model) finishAbleton(kind string) (model, tea.Cmd) {
	m.pendingAction = ""
	m.pendingMsg, m.pendingNo, m.pendingYes = "", "", ""
	switch kind {
	case "ableton-install-ok":
		m.selected = map[string]bool{}
		m.deferCmd(fetchAIRemovedCmd())
		rest := m.abletonInstallWait
		m.abletonInstallWait = nil
		if len(rest) > 0 {
			// The runner completion handler recognises "apply" and refreshes
			// the tree/selection once the held-back part of the plan lands.
			m.pendingAction = "apply"
			return m.startWorking("Applying the rest of the selection", workingArgs("apply", rest)...)
		}
		return m, fetchTreeCmd("setup")
	case "ableton-install-err":
		m.abletonInstallWait = nil
		return m, nil
	case "ableton-uninstall-ok", "ableton-uninstall-err":
		if len(m.uninstallWait) > 0 {
			keys, pmsg := m.uninstallWait, m.uninstallMsg
			m.uninstallWait, m.uninstallMsg = nil, ""
			return m.startUninstall(keys, pmsg)
		}
		return m, fetchTreeCmd("uninstall-tree")
	}
	return m, nil
}

// startAbletonInstall runs the module's install flow in the TUI's own terminal:
// tea.ExecProcess suspends the TUI and hands it to the interactive prompts, then
// the captured PTY transcript is shown in the usual log frame. The rest of a
// batched plan is held back until Ableton returns.
func (m model) startAbletonInstall(key string, plan []string) (model, tea.Cmd) {
	var rest []string
	for _, group := range plan {
		parts := strings.Split(group, "\t")
		if len(parts) == 0 {
			continue
		}
		keys := make([]string, 0, len(parts)-1)
		for _, k := range parts[1:] {
			if !isAbletonKey(k) {
				keys = append(keys, k)
			}
		}
		if len(keys) > 0 {
			rest = append(rest, parts[0]+"\t"+strings.Join(keys, "\t"))
		}
	}
	m.abletonInstallWait = rest
	m.pendingAction = ""
	c, logPath := abletonInteractiveCommand(key, "-i")
	m.abletonLogFile = logPath
	m.abletonLogSince = time.Now()
	return m, tea.ExecProcess(c, func(err error) tea.Msg {
		return abletonInstallMsg{err: err}
	})
}

// preinstallsFolder is the tree folder holding the per-package stock
// preinstall rows (key "preinstall:<pkg>").
const preinstallsFolder = "preinstalls"

// splitPreinstallsKey separates the modules to uninstall from the preinstalls
// request, reporting whether the request was there at all.
// uninstallKey normalizes one uninstall key to what the backend's `uninstall`
// routes on. Module rows arrive bare ("reaper") or folder-prefixed
// ("apps:reaper") and the backend wants the bare module id — but catalog
// selection lines ("WEB name|https://…", APP/TUI/PLUG alike) carry URLs, so
// stripping at the first colon mangles them into "Unknown module:
// //host/…". Those keep their kind word whole: the backend routes
// "APP/TUI/WEB/PLUG …" to the apps uninstaller.
func uninstallKey(k string) string {
	k = strings.TrimPrefix(k, tuikit.TreeItemPrefix)
	for _, kind := range []string{"APP ", "TUI ", "WEB ", "PLUG "} {
		if i := strings.Index(k, kind); i >= 0 {
			return k[i:]
		}
	}
	// These prefixes are routing keys, not "<folder>:<module>" pairs: the
	// backend's cmd_uninstall dispatches on them. Stripping one handed it a
	// bare theme/fix/tweak name, which it answered with "Unknown module".
	for _, p := range []string{
		"preinstall:", "patch:", "fix:", "tweak:", "theme:", "stocktheme:", "menu:",
	} {
		if strings.HasPrefix(k, p) {
			return k
		}
	}
	if i := strings.IndexByte(k, ':'); i >= 0 {
		return k[i+1:]
	}
	return k
}

// wantsSelfRebuild reports whether a finished backend action included the
// manager module: those rebuild on next launch now, so the success confirm
// offers quitting to the new version.
func wantsSelfRebuild(action string, args []string) bool {
	if action != "update-modules" {
		return false
	}
	for _, a := range args {
		if a == "mosquitomarchy" {
			return true
		}
	}
	return false
}

// splitPreinstallKeys separates stock-preinstall package names
// ("preinstall:<pkg>" → "<pkg>") from everything else.
func splitPreinstallKeys(keys []string) (mods, pre []string) {
	mods = make([]string, 0, len(keys))
	for _, k := range keys {
		if rest, ok := strings.CutPrefix(k, "preinstall:"); ok {
			pre = append(pre, rest)
			continue
		}
		mods = append(mods, k)
	}
	return mods, pre
}

// removalExplainer is the one-line warning shared by stock-app removals and
// mixed uninstalls.
const removalExplainer = "Stock apps go through `pacman -Rns`, shipped web-app/TUI launchers lose their .desktop (settings stay on disk); modules run their own uninstall."

// preinstallSpaceKeys prefixes entries back to the key `space` resolves them
// with ("preinstall:aether", "preinstall:desktop:Game Vibes"), so a package
// gets its pacman size and a launcher is counted as a tiny file.
func preinstallSpaceKeys(entries []string) []string {
	keys := make([]string, len(entries))
	for i, e := range entries {
		keys[i] = "preinstall:" + e
	}
	return keys
}

// selectionLines renders a ticked set for a confirm's scrollable recap: one
// row per module, and the stock apps folded into a compact summary so a large
// selection cannot push the question and buttons off the screen.
func (m model) selectionLines(mods, pre []string) []string {
	lines := make([]string, 0, len(mods)+2)
	for _, k := range mods {
		label := k
		for _, it := range m.setupItems {
			if it.Key == k && it.Label != "" {
				label = it.Label
				break
			}
		}
		lines = append(lines, label)
	}
	if len(pre) > 0 {
		names := make([]string, len(pre))
		for i, p := range pre {
			names[i] = m.preinstallLabel(p)
		}
		lines = append(lines, preinstallRecapLines(names)...)
	}
	return lines
}

// preinstallLabel is the tree's own label for a stock entry, so the recap
// reads "Obsidian" like the row instead of the package id "obsidian".
func (m model) preinstallLabel(entry string) string {
	key := "preinstall:" + entry
	for _, it := range m.setupItems {
		if it.Key == key && it.Label != "" {
			return it.Label
		}
	}
	return strings.TrimPrefix(entry, "desktop:")
}

// preinstallRecapLines wraps "Omarchy stock apps (N): a, b, c…" over a few
// rows. One row per package would fill the whole recap window with launchers.
func preinstallRecapLines(pre []string) []string {
	head := fmt.Sprintf("Omarchy stock apps (%d): ", len(pre))
	lines := make([]string, 0, 2)
	cur := head
	for i, name := range pre {
		name = strings.TrimPrefix(name, "desktop:")
		sep := ""
		if i > 0 {
			sep = ", "
		}
		if lipgloss.Width(cur+sep+name) > 64 && cur != head {
			lines = append(lines, cur)
			cur = "    " + name
			continue
		}
		cur += sep + name
	}
	return append(lines, cur)
}

// recapRows is how many rows a confirm recap may show before it scrolls: the
// kit dialog is unsized, so the host owns the budget (same as restore/REAPER).
func (m model) recapRows() int {
	_, h := m.contentSize()
	n := h - 10
	if n > 14 {
		n = 14
	}
	if n < 3 {
		n = 3
	}
	return n
}

// withRecap attaches the scrollable recap to a confirm, and leaves it alone
// when there is nothing to list.
func (m model) withRecap(c tuikit.Confirm, lines []string) tuikit.Confirm {
	if len(lines) == 0 {
		return c
	}
	return c.SetList("", lines, m.recapRows())
}

// confirmPreinstallRemove asks the stock-package removal question. A mixed
// selection (modules waiting in uninstallWait) gets ONE confirm: the recap
// lists both halves, and a yes removes the stock apps then runs the uninstall,
// with no second question.
func (m model) confirmPreinstallRemove(pkgs []string) (model, tea.Cmd) {
	m.pendingAction = "preinstalls-remove"
	m.pendingArgs = pkgs
	m.preinstallOp = "remove"
	mods := m.uninstallWait
	question := fmt.Sprintf("Remove %d Omarchy preinstall(s)?", len(pkgs))
	spaceKeys := preinstallSpaceKeys(pkgs)
	m.pendingNo, m.pendingYes = "Keep them", "Remove them"
	if len(mods) > 0 {
		question = fmt.Sprintf("Uninstall %d selected item(s)?", len(mods)+len(pkgs))
		spaceKeys = append(append([]string{}, mods...), spaceKeys...)
		m.pendingNo, m.pendingYes = "Cancel", "Remove"
	}
	var cmd tea.Cmd
	m.pendingMsg, cmd = m.withSpace(question+"\n\n"+removalExplainer, "uninstall", spaceKeys)
	m.push(scrConfirm)
	// Focus "Keep them"/"Cancel": a removal must be a deliberate yes.
	m.confirm = m.withRecap(tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).SetFocus(0),
		m.selectionLines(mods, pkgs))
	return m, cmd
}

// confirmPreinstallInstall is the Setup mirror of confirmPreinstallRemove:
// Setup lists the stock apps this machine is MISSING, so ticking one means
// bringing it back. Modules ticked in the same pass wait in pendingInstallPlan;
// they share this one confirmation and start once the stock apps are in.
func (m model) confirmPreinstallInstall(pre []string) (model, tea.Cmd) {
	m.pendingAction = "preinstalls-install"
	m.pendingArgs = pre
	m.preinstallOp = "install"
	mods := planKeys(m.pendingInstallPlan)
	question := fmt.Sprintf("Install %d Omarchy preinstall(s)?", len(pre))
	spaceKeys := preinstallSpaceKeys(pre)
	if len(mods) > 0 {
		question = fmt.Sprintf("Install %d selected item(s)?", len(mods)+len(pre))
		spaceKeys = append(append([]string{}, mods...), spaceKeys...)
	}
	var cmd tea.Cmd
	m.pendingMsg, cmd = m.withSpace(question+"\n\nStock apps go through `pacman -S`; shipped web-app/TUI launchers get their .desktop back from Omarchy's install. Modules install right after.", "install", spaceKeys)
	m.pendingNo, m.pendingYes = "Cancel", "Install"
	m.push(scrConfirm)
	m.confirm = m.withRecap(tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).SetFocus(1),
		m.selectionLines(mods, pre))
	return m, cmd
}

// confirmInstallSelection installs the Tab-checked rows, and only those. An
// empty selection is a warning, not an implicit cursor install.
// learnAssets remembers how to watch every greyed row the backend just sent,
// and re-clears rows this session already proved ready (the setup cache can
// still say they are missing).
func (m *model) learnAssets() {
	for _, it := range m.setupItems {
		// Watch every archive-backed row, not only the greyed ones: a row
		// whose archive is deleted must grey itself again.
		if len(it.NeedsFiles) == 0 {
			continue
		}
		m.asset.globs[it.Key] = it.NeedsFiles
		if it.NeedsNote != "" {
			m.asset.notes[it.Key] = it.NeedsNote
		}
	}
	for key := range m.asset.ready {
		m.setAssetReady(key)
	}
}

// setAssetReady un-greys the rows of a key whose archive is present and
// complete, and drops the backend's "needs …" sentence from their info.
func (m *model) setAssetReady(key string) {
	m.asset.ready[key] = true
	changed := false
	for i := range m.setupItems {
		it := &m.setupItems[i]
		if it.Key != key || it.Needs == "" {
			continue
		}
		it.Needs = ""
		it.Disabled = false
		if j := strings.LastIndex(it.Info, " — needs "); j >= 0 {
			it.Info = it.Info[:j]
		}
		m.setupByValue[setupValue(it.Folder, it.Key)] = *it
		changed = true
	}
	if changed {
		m.refreshSetupRows()
	}
}

// setAssetGated is the reverse: the archive vanished, so the row greys again
// and Enter explains what is missing.
func (m *model) setAssetGated(key string) {
	delete(m.asset.ready, key)
	note := m.asset.notes[key]
	changed := false
	for i := range m.setupItems {
		it := &m.setupItems[i]
		if it.Key != key || it.Needs != "" {
			continue
		}
		it.Needs = key
		it.Disabled = true
		if note != "" && !strings.Contains(it.Info, note) {
			if it.Info == "" {
				it.Info = note
			} else {
				it.Info += " — " + note
			}
		}
		m.setupByValue[setupValue(it.Folder, it.Key)] = *it
		changed = true
	}
	if changed {
		m.refreshSetupRows()
	}
}

func (m *model) refreshSetupRows() {
	if m.top() == scrSetup {
		m.setupPicker = m.rebuildSetup()
	}
	if m.top() == scrSetupCat {
		m.setupCatPicker = m.rebuildSetupCat()
	}
}

func (m model) confirmInstallSelection() (model, tea.Cmd) {
	keys := dedupeAudioBundle(m.allSelectedKeys())
	if len(keys) == 0 {
		m.toast, _ = m.toast.SetWarn("nothing selected — press tab to select items")
		return m, nil
	}
	mods, pre := splitPreinstallKeys(keys)
	plan := m.applyPlan()
	if len(pre) > 0 {
		// The stock apps and the modules get ONE confirmation (see
		// confirmPreinstallInstall); the plan waits until they are installed.
		m.pendingInstallPlan = plan
		return m.confirmPreinstallInstall(pre)
	}
	// A row whose archive is missing is fully selectable, but Enter explains
	// what is missing and offers to download it instead of starting an install
	// that cannot succeed.
	for _, k := range mods {
		var hit SetupItemRec
		found := false
		for _, it := range m.setupItems {
			if it.Key == k && it.Needs != "" {
				hit, found = it, true
				break
			}
		}
		if found {
			m.pendingAction = "download-assets-prompt"
			m.pendingArgs = []string{hit.Needs}
			m.pendingMsg = "Checking required archives…"
			m.pendingNo = "Cancel"
			m.pendingYes = "Download"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, fetchAssetMissingCmd(hit.Needs)
		}
	}
	m.pendingAction = "apply"
	m.pendingArgs = plan
	var cmd tea.Cmd
	m.pendingMsg, cmd = m.withSpace(fmt.Sprintf("Install %d selected item(s)?", len(keys)), "install", planKeys(plan))
	m.pendingNo = "Cancel"
	m.pendingYes = "Install"
	m.push(scrConfirm)
	m.confirm = m.withRecap(
		tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).SetFocus(1),
		m.selectionLines(mods, nil))
	return m, cmd
}

// confirmUninstallSelection removes the Tab-checked rows, and only those.
func (m model) confirmUninstallSelection() (model, tea.Cmd) {
	keys := dedupeAudioBundle(m.allSelectedKeys())
	if len(keys) == 0 {
		m.toast, _ = m.toast.SetWarn("nothing selected — press tab to select items")
		return m, nil
	}
	return m.startUninstall(keys, fmt.Sprintf("Uninstall %d selected item(s)?", len(keys)))
}

// resumeInstallPlan starts the module half of a mixed selection whose ONE
// confirmation already covered it. Nothing stashed: nothing happens.
func (m model) resumeInstallPlan() (model, tea.Cmd) {
	plan := m.pendingInstallPlan
	m.pendingInstallPlan = nil
	if len(plan) == 0 {
		return m, nil
	}
	return m.stagedInstall(plan)
}

// resumeAfterPreinstalls runs whatever waited behind the stock half of a
// selection. The confirmation already covered both halves, so the module
// action starts here instead of asking a second time. Neither waiting: just
// refresh the tree.
func (m model) resumeAfterPreinstalls() (model, tea.Cmd) {
	if len(m.uninstallWait) > 0 {
		return m.runUninstallNow()
	}
	if len(m.pendingInstallPlan) > 0 {
		return m.resumeInstallPlan()
	}
	return m, m.refetchTree()
}

// planKeys flattens the grouped apply plan ("folder<TAB>key<TAB>key") back to
// plain keys, for the space estimate only.
func planKeys(plan []string) []string {
	var out []string
	for _, g := range plan {
		parts := strings.Split(g, "\t")
		if len(parts) < 2 {
			continue
		}
		out = append(out, parts[1:]...)
	}
	return out
}

// refetchTree reloads whichever tree the user is looking at (Setup or
// Uninstall), used after a removal that happened outside any chained flow.
func (m model) refetchTree() tea.Cmd {
	if m.treeMode == "uninstall" {
		return tea.Batch(fetchTreeCmd("uninstall-tree"), blinkCmd(), fetchAIRemovedCmd())
	}
	return tea.Batch(fetchTreeCmd("setup"), blinkCmd(), fetchAIRemovedCmd())
}

// resumeUninstall shows the uninstall confirmation that startUninstall held
// back, and forgets the preinstalls step: from here the uninstall is a plain
// uninstall again.
func (m model) resumeUninstall() (model, tea.Cmd) {
	keys, msg := m.uninstallWait, m.uninstallMsg
	m.uninstallWait, m.uninstallMsg = nil, ""
	if len(keys) == 0 {
		return m, nil
	}
	// Ableton goes through its own one-edition-at-a-time uninstall flow.
	if i := indexOfAbleton(keys); i >= 0 {
		m.uninstallWait = append(append([]string(nil), keys[:i]...), keys[i+1:]...)
		m.uninstallMsg = msg
		return m.runAbletonUninstall(keys[i])
	}
	m.pendingAction = "uninstall"
	m.pendingArgs = keys
	var cmd tea.Cmd
	m.pendingMsg, cmd = m.withSpace(msg, "uninstall", keys)
	m.pendingNo = "Cancel"
	m.pendingYes = "Uninstall"
	m.push(scrConfirm)
	m.confirm = m.withRecap(
		tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).SetFocus(1),
		m.selectionLines(keys, nil))
	return m, cmd
}

// runUninstallNow starts the module half of a mixed uninstall whose single
// confirmation already covered it: no second prompt. Ableton still gets its
// own interactive flow, with the rest of the batch held behind it.
func (m model) runUninstallNow() (model, tea.Cmd) {
	keys, msg := m.uninstallWait, m.uninstallMsg
	m.uninstallWait, m.uninstallMsg = nil, ""
	if len(keys) == 0 {
		return m, nil
	}
	if i := indexOfAbleton(keys); i >= 0 {
		m.uninstallWait = append(append([]string(nil), keys[:i]...), keys[i+1:]...)
		m.uninstallMsg = msg
		return m.runAbletonUninstall(keys[i])
	}
	m.pendingAction = "uninstall"
	m.pendingArgs = keys
	return m.startWorking("Uninstalling", workingArgs("uninstall", keys)...)
}

// rebuildSetup rebuilds the LEVEL-1 Setup picker: the categories as plain
// options. The folder tree lives one level down (rebuildSetupCat), so the
// horizontal arrows are not used here.
// rebuildFilteredSetup flattens the Setup/Uninstall tree into matching leaf
// rows only (no category folders): this is the typing-filter view. Rows keep
// their full item values ("item:<folder>:<key>"), so tab-ticking and the
// install/uninstall flows work on them unchanged.
func (m model) rebuildFilteredSetup() navPicker {
	items := make([]tuikit.PickerItem, 0, 32)
	ft := strings.ToLower(m.filterText)
	// A query matching a CATEGORY name shows the whole category: typing
	// "apps" lists every app, not just the rows with "apps" in their label.
	folderHit := map[string]bool{}
	for _, f := range m.setupFolders {
		if searchMatch(f.Label, ft) {
			folderHit[f.Folder] = true
		}
	}
	for _, f := range m.setupFolders {
		for _, it := range m.setupItemsOf(f.Folder) {
			if !folderHit[f.Folder] && !searchMatch(it.Label, ft) && !searchMatch(it.Info, ft) {
				continue
			}
			v := setupValue(f.Folder, it.Key)
			mark := "○"
			if m.selected[v] {
				mark = "●"
			}
			fid := folderOfValue(v)
			fl := folderLabel(m, fid)
			items = append(items, tuikit.PickerItem{Display: fl + " › " + it.Label, Value: v, Badge: mark})
		}
	}
	enterDesc := "install selection"
	if m.treeMode == "uninstall" {
		enterDesc = "uninstall selection"
	}
	// Quick fixes are part of the Setup tree, so they MUST participate in the
	// search: filtering "item:fixes:" out was why searching for a fix by name
	// (e.g. "hyprland autofocus") returned nothing even though the row exists.
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterDesc)))
	// Carry the cursor over from the list being replaced. This function used
	// to return the picker with no SelectIndex at all, so it always started at
	// row 0: with a filter active, the blink that repaints the mosquito row
	// fired about once a second and threw the cursor back to the first match,
	// which made the filtered list impossible to walk.
	return p.KeepCursor(m.setupPicker.SelectedValue())
}

// categoryInfo composes the "i" popup for one Setup/Uninstall category: what
// the category is for, then every row in it with its own description. The leaf
// rows already had an "i" (label + Info), but the category rows answered
// nothing, so the only way to read what a category covers was to open it.
// homePageInfo is the `i` popup on the main menu: what the page UNDER THE
// CURSOR does.
//
// It used to be one wall of text describing all ten pages at once, on the
// reasoning that the rows ARE the pages so one text answered everything. It did
// answer the question, but not the one being asked: standing on Backup, the only
// line that helps is the one about Backup, and it was twenty lines up in a wall
// you had to read to find. Every other screen already scopes `i` to the row
// under the cursor — Status, Setup, Uninstall, the categories — and the home
// screen is where someone is CHOOSING which page they want, so that is exactly
// where the scoped answer is the useful one.
//
// The full map is still reachable: it is what the Close row shows, because
// "what does this page do" is a strange question to ask of the row that leaves.
func (m model) homePageInfo() string {
	return homePageInfoFor(m.mainPicker.SelectedValue())
}

// homePageInfoFor maps a main-menu row value to its explanation. An unknown
// value falls back to the whole map rather than to nothing: a page added to
// mainMenuItems without a paragraph here should still answer `i`.
func homePageInfoFor(page string) string {
	switch page {
	case "status":
		return "Status — every module, what it installed and what is missing.\n\n" +
			"Press i on a row for the detail behind its state.\n" +
			"Read-only: nothing on this page installs or changes anything."

	case "update":
		return "Update — fetch the scripts repo when a newer version exists,\n\n" +
			"then re-apply the changed installed modules. Installs nothing\n" +
			"new and never overwrites your files."

	case "setup":
		return "Setup — install, update or re-run modules, grouped in folders.\n\n" +
			"Tab ticks, Left/Right folds a folder, i explains a row, Enter/l applies\n" +
			"the whole ticked selection. Every script is idempotent, so re-running\n" +
			"one on a configured machine is safe.\n\n" +
			"A row greyed out has nothing to install: its installer file is not on\n" +
			"this machine. Enter/l on the row names the file; drop it in ~/Downloads\n" +
			"and re-run bootstrap (it files it away), then the row comes back."

	case "uninstall":
		return "Uninstall — the same tree as Setup, filtered to what is installed,\n" +
			"in reverse.\n\n" +
			"i explains a row. Uninstalling a module removes what it deployed; it\n" +
			"never touches the project data that module was working on."

	case "keybindings":
		return "Keybindings — add, remove and reset the managed SUPER shortcuts.\n\n" +
			"Every change asks whether to reload Hyprland afterwards."

	case "theme":
		return "Theming — build an Omarchy theme from an image you pick.\n\n" +
			"Choose the image, name the theme, and it is created and applied."

	case "health":
		return "Health check — the checks worth running before blaming something.\n\n" +
			"Tick the ones you want, Enter/l runs them. It re-applies any module left\n" +
			"half-installed rather than reinstalling everything."

	case "backup":
		return "Backup / Restore — DATED ARCHIVES of your configuration, written to\n" +
			"mosquitomarchy-backups/ (next to the repo) as mosquitomarchy-backup-<date>-v<Omarchy version>-<channel>.tar.gz.\n\n" +
			"  Backup  — Packages, Themes & tweaks (everything mosquitomarchy\n" +
			"            installed, grouped like Setup), App specific settings\n" +
			"            (VST, KeePassXC, Zen, REAPER), an optional name, and\n" +
			"            encryption. Encryption ASKS for a passphrase rather than\n" +
			"            storing one. The options are remembered, including when\n" +
			"            you leave the page without making a backup.\n" +
			"  Restore — pick an archive, then choose the sections to deploy and a\n" +
			"            mode. FULL (default) is for a fresh install: it OVERWRITES\n" +
			"            what the archive contains. SAFE adds to the current setup:\n" +
			"            existing files are kept and already-installed apps are\n" +
			"            skipped. The archive also carries install.list, the exact\n" +
			"            packages a restore re-installs."

	case "settings":
		return "Extras — the smaller switches: crash notifications, live mode, and\n" +
			"the other tools that do not need a page of their own."
	}
	return homePagesOverview()
}

// homePagesOverview is every page at once. It is what the Close row answers
// with, and the fallback for a page added without a paragraph above.
func homePagesOverview() string {
	var b strings.Builder
	b.WriteString("What each page does\n")
	for _, page := range []string{"status", "update", "setup", "uninstall", "keybindings",
		"theme", "health", "backup", "settings"} {
		b.WriteString("\n")
		b.WriteString(homePageInfoFor(page))
	}
	b.WriteString("\n\nClose — leave. Nothing is applied on the way out; everything in\n" +
		"this app is applied by the Enter/l you press on the row that does it.")
	return b.String()
}

// categoryPurpose answers the first question `i` on a category should answer:
// what is this group for, and what does acting on it touch? The item list
// below it is the inventory, not the explanation.
var categoryPurpose = map[string]string{
	"apps":        "Full desktop applications, one folder per entry in code/modules/Apps. Each row installs one app; removing it leaves your project files and personal settings alone.",
	"tuis":        "Terminal applications, one setup script per entry in code/modules/TUIs. They are installed as normal packages and their own configuration is kept on removal.",
	"plugins":     "Omarchy and Hyprland shell plugins plus the small desktop-hardware modules. These change the desktop itself rather than adding an app.",
	"fixes":       "Idempotent repairs for known breakage. Uninstall lists only the fixes that are actually applied; nothing is removed speculatively.",
	"tweaks":      "Optional, reversible preference changes. Nothing here is applied automatically, and each tweak has its own undo path.",
	"mosquito":    "The project's own tools, including the manager itself: the deployer, the update watchdog, and the audio and desktop helpers built for this machine.",
	"lame":        "Local language models and the switches around Omarchy's agentic layer. Model data can be large; the row that installs it is the row that explains the trade-off.",
	"themes":      "Extra Omarchy themes that can be installed and removed here. Your current theme and wallpaper are not changed by listing them.",
	"vms":         "Virtual machines for Windows and Omarchy. The disk images are large; removing a VM module keeps the images unless you explicitly remove them.",
	"preinstalls": "Stock Omarchy apps: packages and shipped launchers (Game Vibes, Google, ChatGPT…). Setup shows the ones this machine is missing, Uninstall the ones present; the backup keeps or removes the present ones on restore.",
	"patches":     "Removal rows for vendor patches that are currently applied. Each row restores the original files.",
}

func (m model) categoryInfo(folder string) string {
	return categoryInfoFor(folder, m.setupFolders, m.setupItems, m.selected)
}

func moduleInfo(it SetupItemRec) string {
	if it.Info == "" {
		return it.Label
	}
	return it.Label + "\n\n" + it.Info
}

func categoryInfoFor(folder string, folders []FolderRec, items []SetupItemRec, checked map[string]bool) string {
	if folder == "audio-stack" {
		return "audio-stack\n\n" + audioBundleInfo
	}
	label := folder
	for _, f := range folders {
		if f.Folder == folder {
			label = f.Label
			break
		}
	}
	var children []SetupItemRec
	for _, it := range items {
		if it.Folder == folder {
			children = append(children, it)
		}
	}
	var b strings.Builder
	b.WriteString(label)
	if purpose := categoryPurpose[folder]; purpose != "" {
		b.WriteString("\n\n" + purpose)
	}
	b.WriteString("\n\n")
	if n := len(children); n == 1 {
		b.WriteString("1 item")
	} else {
		fmt.Fprintf(&b, "%d items", len(children))
	}
	selected := 0
	for _, it := range children {
		if checked[setupValue(folder, it.Key)] {
			selected++
		}
	}
	if selected > 0 {
		fmt.Fprintf(&b, " — %d ticked", selected)
	}
	if len(children) == 0 {
		b.WriteString(". Nothing to do here right now.")
		return b.String()
	}
	b.WriteString(":")
	for _, it := range children {
		b.WriteString("\n• " + it.Label)
		if it.Info != "" && it.Info != it.Label {
			b.WriteString(" — " + it.Info)
		}
	}
	return b.String()
}

// rebuildSetup renders Setup and Uninstall as ONE flat page: every category is
// a folder row and its modules are right there underneath it, folded open or
// shut with Left/Right. There is no second level any more.
//
// It used to be two levels — a page of categories, Enter to descend into one,
// tick rows, back, then an "Install selection" row to apply. That cost a whole
// navigation round trip to select a single module and made the apply step a
// separate thing to remember. Now Tab ticks a module where it is listed,
// Left/Right folds the folder, and Enter applies the whole selection at once.
// loadingTreePicker is the one-row "loading…" picker shown while a tree
// fetch is in flight (set at push time, preserved by rebuilds, cleared on
// arrival). Shared so Setup and Uninstall show the exact same sign.
func loadingTreePicker(m model) navPicker {
	return newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
}

func (m model) rebuildSetup() navPicker {
	if m.treeLoading {
		return loadingTreePicker(m)
	}
	if m.filterText != "" {
		return m.rebuildFilteredSetup()
	}
	idx := m.setupPicker.Index()
	uninstall := m.treeMode == "uninstall"
	out, full := m.setupRows(uninstall)

	// Pin the row-block width to the FULL tree — every folder open — so the
	// text column is a constant of the screen instead of a function of the
	// fold state. The row block is centered, so its width IS the left margin:
	// measuring only the visible rows made opening a folder with long children
	// ("lame language models") re-center the whole page and shove every other
	// line sideways. Now folding only ever adds lines; it moves nothing.
	//
	// `full` is built alongside the visible rows rather than in a second pass:
	// rebuilding the tree to measure it was half the cost of a keystroke.
	pinned := tuikit.RowsWidth(full)
	if uninstall {
		// The install tree is the superset: a child action that still exists
		// on the install side is already gone on the uninstall side, so
		// "lame language models" contributes a long row here and no row at
		// all there. Pinning each tab to its OWN width made the row block —
		// which, once it is wider than the pane, is the left margin — differ
		// between the two tabs: the same modules sat on different columns
		// depending on which tab was open. Taking the wider of the two keeps
		// the block a constant of the screen, so switching tab moves
		// nothing. The row block is capped to the pane width at render time
		// (blockFor), so a tree wider than the terminal lays out flush left
		// on both tabs instead of overflowing.
		if _, installFull := m.setupRows(false); tuikit.RowsWidth(installFull) > pinned {
			pinned = tuikit.RowsWidth(installFull)
		}
	}

	enterHelp := "install selection"
	if uninstall {
		enterHelp = "uninstall selection"
	}
	// KeepCursor is not optional here. rebuildSetup builds a FRESH picker, so
	// without it the cursor jumped back to the top — and rebuildSetup runs on
	// every blink tick, so holding "down" fought the blink and the cursor
	// crawled. It also matters for the fold, which rebuilds the list under a
	// cursor that is sitting on the very row that caused it.
	np := newNavPicker("", out).SetSize(m.contentSize()).
		SetContentWidth(pinned).
		SetHelpKeys(
			// i goes first: it is shed from the TAIL when the bar is cramped,
			// and it is the only way to read why a greyed row is greyed.
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterHelp)),
		).
		WithFoldState().
		KeepCursor(m.setupPicker.SelectedValue()).
		// Fallback for when the row the cursor was on is genuinely gone (the
		// typing filter just hid it): land on the same index, not on row 0.
		SelectIndex(min(idx, len(out)-1))
	return np
}

// allFoldersOpen returns a copy of the fold state with every folder expanded.
// It exists only to be measured: RowsWidth needs the widest row the page can
// ever show, and a collapsed folder hides exactly the rows that would be
// widest.
func allFoldersOpen(m model) map[string]bool {
	all := make(map[string]bool, len(m.folderOpen)+len(m.setupFolders)+1)
	for k, v := range m.folderOpen {
		all[k] = v
	}
	for _, f := range m.setupFolders {
		all[f.Folder] = true
	}
	all[menuEntriesFolder] = true
	return all
}

// setupRows builds the Setup/Uninstall rows for an arbitrary fold state. It is
// split out of rebuildSetup so the width can be measured over the expanded tree
// (allFoldersOpen) while the visible rows use the real one.
// setupCategory is one folder's rows plus the two numbers its header needs.
// Everything Setup asks about a category comes from here, gathered in a single
// pass over setupItems: the rows to render, the count for the header, and the
// count of ticked ones (which also decides the accent square).
type setupCategory struct {
	rows   []tuikit.TreeItem
	total  int
	marked int
}

// trimOwnPrefix drops a leading "mosquito" (or "mosquito-") from a row label,
// but only inside the "mosquito" folder, which is the only one whose name the
// rows would otherwise just repeat:
//
//	mosquito
//	  mosquito-audio-plugin-manager - v1.0.0
//	  mosquito-jamjamjam - v1.0.0
//	  mosquito-live-mode - v1.0.0
//
// The folder header is already on screen directly above, so the prefix carries
// no information and costs four characters on every row. This is DISPLAY ONLY:
// it.Run() and the backend both dispatch on the key, never on the label, so
// "audio-plugin-manager" installs exactly the same module as
// "mosquito-audio-plugin-manager" did.
//
// Scoped to the folder on purpose. The same "mosquito-" prefix in "plugins"
// (mosquitomarchy - v1.0.0) or a "mosquito" in the middle of a name is carrying
// real information there, and stripping it globally would rename things the user
// did not ask about. The version suffix is left alone: "- v1.0.0" is what tells
// you a module can be updated.
func trimOwnPrefix(folder, label string) string {
	if folder != "mosquito" && folder != "audio-stack" {
		return label
	}
	for _, p := range []string{"mosquito-", "mosquito"} {
		if !strings.HasPrefix(label, p) {
			continue
		}
		rest := label[len(p):]
		if p == "mosquito" && rest != "" && rest[0] != ' ' && rest[0] != '-' {
			// Not a prefix but a name: "mosquitomarchy" must not render
			// as "marchy".
			continue
		}
		rest = strings.TrimLeft(rest, " -")
		// Only strip when something is left: a label that IS "mosquito"
		// must not become empty.
		if rest != "" {
			return rest
		}
	}
	return label
}

// setupIndex groups the backend records by category in ONE pass.
//
// It exists because setupRows used to ask setupItemsOf() for the same data
// three separate times per category — once for the header total, once inside
// categorySelectedCount() for the ticked count, and once more for the accent
// mark — and setupRows itself ran twice per rebuild, once to measure the full
// tree for the pinned width. On the real 46-item tree that is ~50 pointer-full
// slice allocations per keystroke, and the GC time in between is what the user
// felt as a cursor that lagged and stuttered.
func (m model) setupIndex(uninstall bool) map[string]*setupCategory {
	idx := make(map[string]*setupCategory, len(m.setupFolders)+1)
	for _, f := range m.setupFolders {
		// The quick fixes used to be skipped here and in buildSetupRows, on the
		// grounds that they are "their own category, not module rows" — and
		// nothing ever carried that category into the TUI. The backend has
		// emitted the `fixes` folder and its ten rows the whole time, so the
		// Setup page silently dropped them and no quick fix was reachable from
		// the TUI at all. They are rows like any other; the category exists and
		// is now shown.
		idx[f.Folder] = &setupCategory{}
	}
	for i := range m.setupItems {
		it := &m.setupItems[i]
		c := idx[it.Folder]
		if c == nil {
			continue
		}
		v := setupValue(it.Folder, it.Key)
		// BuildFolderTree writes the "item:" prefix itself, so the id here
		// is the value the host will look up — setupValue()'s suffix,
		// "<folder>:<key>" — with the folder in it so Enter can route a
		// single-module install back to the right category.
		row := tuikit.TreeItem{
			ID:       it.Folder + ":" + it.Key,
			Label:    it.Label,
			Checked:  m.selected[v],
			Info:     it.Info,
			Disabled: it.Disabled && it.Needs == "",
			Dim:      it.Needs != "",
		}
		row.Label = trimOwnPrefix(it.Folder, it.Label)
		if d, ok := m.assetDL[it.Key]; ok && d.Status == "active" && m.assetBlink {
			row.Label += " ■"
		}
		// "bring back omarchy's agentic stuff" only makes sense while
		// something is still missing. This used to be decided in
		// pickerTreeItems, which the flat Setup page no longer goes
		// through, so the row stayed tappable and offered a restore that
		// could change nothing.
		if it.Key == "remove-ai" && !uninstall && !m.aiRemovalLogged() {
			// The row is greyed because there is nothing to bring back, and it
			// is NOT given a sub-line saying so. The backend no longer sends a
			// description for it and neither does this: a second line under a
			// single greyed row used to be enough to make the whole Setup page
			// render two lines per option, blank band included.
			row.Disabled = true
		}
		c.rows = append(c.rows, row)
		c.total++
		if row.Checked {
			c.marked++
		}
	}
	return idx
}

// setupRows returns the Setup page twice: the FULL tree with every folder open,
// and the visible list for the current fold state.
//
// Both used to be independent calls, each building the whole tree from scratch.
// The full tree is what the pinned width is measured on, and the visible list
// is what gets rendered — building the full one and filtering it down gives
// both for the price of one.
func (m model) setupRows(uninstall bool) (visible, full []tuikit.PickerItem) {
	idx := m.setupIndex(uninstall)
	full = m.buildSetupRows(uninstall, allFoldersOpen(m), idx)
	visible = visibleSetupRows(full, m.folderOpen)
	return visible, full
}

// visibleSetupRows folds a fully-open tree down to the current fold state.
// Filtering is O(rows) and allocation-light, which is why the visible list is
// derived instead of rebuilt.
//
// The folder rows keep their label, counts and accent mark but get their Fold
// rewritten, because they were built with every folder open. Leaving that stale
// drew an EXPANDED arrow on a folder whose children had just been filtered out
// — a folder that looked open and showed nothing.
func visibleSetupRows(full []tuikit.PickerItem, open map[string]bool) []tuikit.PickerItem {
	out := make([]tuikit.PickerItem, 0, len(full))
	for _, r := range full {
		if r.Parent != "" && !open[r.Parent] {
			continue
		}
		if r.Folder {
			_, id, ok := tuikit.TreeSplit(r.Value)
			if ok {
				if open[id] {
					r.Fold = tuikit.FoldExpanded
				} else {
					r.Fold = tuikit.FoldCollapsed
				}
			}
			out = append(out, r)
			continue
		}
		_, id, ok := tuikit.TreeSplit(r.Value)
		if !ok {
			out = append(out, r) // Update / Back and any other plain row
			continue
		}
		folder := id
		if i := strings.IndexByte(id, ':'); i >= 0 {
			folder = id[:i]
		}
		if open[folder] {
			out = append(out, r)
		}
	}
	return out
}

func (m model) setupFolderByID(id string) *FolderRec {
	for i := range m.setupFolders {
		if m.setupFolders[i].Folder == id {
			return &m.setupFolders[i]
		}
	}
	return nil
}

// nestedSetupRows renders audio-stack under mosquito. It keeps the folder's
// fold/Tab/Enter behaviour, but the folder row itself uses the ordinary module
// look: its □/■ mark sits in the same column as the parent's ○/● checkboxes,
// and its children stay indented one level down.
func (m model) nestedSetupRows(parent string, open map[string]bool, idx map[string]*setupCategory) []tuikit.TreeBlock {
	var kids []FolderRec
	for _, f := range m.setupFolders {
		if f.Parent == parent && idx[f.Folder] != nil {
			kids = append(kids, f)
		}
	}
	blocks := make([]tuikit.TreeBlock, 0, len(kids))
	for _, af := range kids {
		c := idx[af.Folder]
		mark := "□"
		if c.total > 0 && c.marked == c.total {
			mark = "■"
		}
		rows := tuikit.BuildFolderTree(
			[]tuikit.TreeFolder{{ID: af.Folder, Label: af.Label, Total: c.total, Marked: c.marked}},
			map[string][]tuikit.TreeItem{af.Folder: c.rows}, open, m.blinkOn)
		for j := range rows {
			rows[j].Parent = parent
			if rows[j].Folder {
				rows[j].Flat = true
				rows[j].Suffix = ""
				rows[j].Display = "    ├─ " + mark + " " + af.Label
				continue
			}
			rows[j].Display = "    " + rows[j].Display
		}
		blocks = append(blocks, tuikit.TreeBlock{Label: af.Label, Rows: rows, Data: af})
	}
	return blocks
}

func (m model) buildSetupRows(uninstall bool, open map[string]bool, idx map[string]*setupCategory) []tuikit.PickerItem {
	out := make([]tuikit.PickerItem, 0, len(m.setupFolders)+8)

	// Setup no longer carries an Update row. The Update screen is its own entry
	// on the main menu, and the row here only ever appeared when a check had
	// already found something — so it popped in and out of the tree depending on
	// a background check, which moved every other row on the page. The update is
	// still advertised on the main menu and still one key away.

	seen := make(map[string][]tuikit.TreeItem, len(idx))
	for f, c := range idx {
		seen[f] = c.rows
	}

	// The folders are emitted one at a time above (open state applied per
	// folder), so the tree is assembled here rather than by a single
	// BuildFolderTree call: BuildFolderTree needs every folder's children up
	// front, and open state is per folder.
	for _, f := range m.setupFolders {
		if f.Parent != "" {
			continue
		}
		c := idx[f.Folder]
		if c == nil {
			continue
		}
		// Aggregate child folders so a parent (Themes over user/defaults)
		// shows the real count and fills its square when everything below is
		// ticked.
		total, marked := c.total, c.marked
		for _, cf := range m.setupFolders {
			if cf.Parent != f.Folder {
				continue
			}
			if cc := idx[cf.Folder]; cc != nil {
				total += cc.total
				marked += cc.marked
			}
		}
		tf := tuikit.TreeFolder{
			ID:     f.Folder,
			Label:  f.Label,
			Total:  total,
			Marked: marked,
			Accent: f.Accent,
		}
		if f.Folder == "keybindings" {
			tf.Total, tf.Marked = 0, 0
		}
		parentRows := tuikit.BuildFolderTree([]tuikit.TreeFolder{tf}, seen, open, m.blinkOn)
		if len(parentRows) == 0 {
			continue
		}
		// BuildFolderTree fills the square from the folder's own rows, and a
		// parent (Themes over user/defaults) has none — its children are the
		// nested folders. Set it from the aggregated counts instead.
		parentRows[0].Filled = total > 0 && marked == total
		out = append(out, parentRows[0])
		labels := map[string]string{}
		if c := idx[f.Folder]; c != nil {
			for _, it := range c.rows {
				labels[tuikit.TreeValue(tuikit.TreeItemPrefix, it.ID)] = it.Label
			}
		}
		blocks := make([]tuikit.TreeBlock, 0, len(parentRows)+len(m.setupFolders))
		for _, r := range parentRows[1:] {
			blocks = append(blocks, tuikit.TreeBlock{Label: labels[r.Value], Rows: []tuikit.PickerItem{r}})
		}
		blocks = append(blocks, m.nestedSetupRows(f.Folder, open, idx)...)
		blocks = tuikit.MergeTreeBlocks(blocks)
		for bi, b := range blocks {
			for ri, r := range b.Rows {
				branch := "├─ "
				if bi == len(blocks)-1 && ri == len(b.Rows)-1 {
					branch = "└─ "
				}
				if strings.HasPrefix(r.Display, "    ├─ ") || strings.HasPrefix(r.Display, "    └─ ") {
					rest := strings.TrimPrefix(strings.TrimPrefix(r.Display, "    ├─ "), "    └─ ")
					r.Display = "    " + branch + rest
				}
				out = append(out, r)
			}
		}
	}

	if !uninstall {
		// "Menu entries" is a folder like any other, not a lone row that
		// opened a screen of its own: the arrows fold it, and its blocks are
		// listed under it on the same page. Ticking one still happens on the
		// entries page, where the backend result lands.
		meChildren := make([]tuikit.TreeItem, 0, len(m.menuEntries))
		for _, e := range m.menuEntries {
			meChildren = append(meChildren, tuikit.TreeItem{
				// Folder-qualified, exactly like every module row
				// ("item:apps:reaper"). It used to be the bare entry name, so
				// the child came out as "item:mega": visibleSetupRows resolves
				// a leaf's owner folder from the value, found a folder called
				// "mega" that is never open, and threw the row away. The fold
				// state was being set correctly the whole time — the children
				// were simply filtered out on the way to the screen, so pressing
				// → on "Menu entries" appeared to do nothing.
				ID:      menuEntriesFolder + ":" + e.Name,
				Label:   e.Label,
				Checked: m.menuEntryChecked[e.Name],
			})
		}
		// Fold by default: the list is long, and this row is a corner of Setup
		// rather than the page's subject.
		if _, seen := open[menuEntriesFolder]; !seen {
			open[menuEntriesFolder] = false
		}
		out = append(out, tuikit.BuildFolderTree(
			[]tuikit.TreeFolder{{ID: menuEntriesFolder, Label: "Menu entries", Total: len(meChildren)}},
			map[string][]tuikit.TreeItem{menuEntriesFolder: meChildren},
			open, m.blinkOn)...)
	}
	// A category whose every tickable row is ticked carries the accent
	// square at the end of its row AND a filled folder glyph — both filled
	// by the Tab-on-folder gesture only. Anything less (including a partial
	// tick) leaves both empty, so filled always means "the whole folder
	// goes", never "something".
	full := map[string]bool{}
	out = tuikit.WithCategoryMark(out, func(v string) int {
		_, cat, ok := tuikit.TreeSplit(v)
		if !ok {
			return 0
		}
		isFull := false
		if cat == menuEntriesFolder {
			// Menu entries are not setup items — they live in their own cache
			// and are ticked on their own page.
			n := m.menuEntriesCheckedCount()
			isFull = n > 0 && n == len(m.menuEntries)
		} else if idx[cat] != nil {
			total, marked := 0, 0
			for _, it := range m.setupItemsOf(cat) {
				if it.Disabled {
					continue
				}
				total++
				if m.selected[setupValue(cat, it.Key)] {
					marked++
				}
			}
			isFull = total > 0 && marked == total
		}
		if isFull {
			full[cat] = true
			return 1
		}
		return 0
	})
	for i := range out {
		if out[i].Folder {
			if _, cat, ok := tuikit.TreeSplit(out[i].Value); ok && full[cat] {
				out[i].Filled = true
			}
		}
	}

	out = append(out, tuikit.PickerItem{Display: "Back", Value: "back"})
	return out
}

// menuEntriesCheckedCount counts the ticked menu entries, so the "Menu
// entries" folder carries the same accent square as a module category instead
// of staying bare while things inside it are ticked.
func (m model) menuEntriesCheckedCount() int {
	n := 0
	for _, e := range m.menuEntries {
		if m.menuEntryChecked[e.Name] {
			n++
		}
	}
	return n
}

// categorySelectedCount counts the checked items of one category.
func (m model) categorySelectedCount(cat string) int {
	n := 0
	for _, it := range m.setupItemsOf(cat) {
		if m.selected[setupValue(cat, it.Key)] {
			n++
		}
	}
	return n
}

// selectionSummary lists every checked item grouped by category, one line per
// category ("Category: item, item").
func (m model) selectionSummary() string {
	var b strings.Builder
	for _, f := range m.setupFolders {
		var names []string
		for _, it := range m.setupItemsOf(f.Folder) {
			if m.selected[setupValue(f.Folder, it.Key)] {
				names = append(names, it.Label)
			}
		}
		if len(names) > 0 {
			b.WriteString(f.Label + ":\n  " + strings.Join(names, "\n  ") + "\n")
		}
	}
	return strings.TrimRight(b.String(), "\n")
}

// categorySummary lists the checked items of ONE category, one per line.
func (m model) categorySummary(cat string) string {
	var names []string
	for _, it := range m.setupItemsOf(cat) {
		if m.selected[setupValue(cat, it.Key)] {
			names = append(names, it.Label)
		}
	}
	return strings.Join(names, "\n")
}

// setupCatLabel returns the display label of the open category.
func (m model) setupCatLabel() string {
	for _, f := range m.setupFolders {
		if f.Folder == m.setupCat {
			return f.Label
		}
	}
	return m.setupCat
}

// rebuildSetupCat rebuilds the LEVEL-2 folder tree for the open category,
// preserving the cursor and restoring the folder help keys.
func (m model) rebuildSetupCat() navPicker {
	idx := m.setupCatPicker.Index()
	folders := make([]FolderRec, 0, 1)
	items := make([]SetupItemRec, 0, 8)
	for _, f := range m.setupFolders {
		if f.Folder == m.setupCat {
			folders = append(folders, f)
		}
	}
	ft := strings.ToLower(m.filterText)
	for _, it := range m.setupItems {
		if it.Folder == m.setupCat {
			if !searchMatch(it.Label, ft) && !searchMatch(it.Info, ft) {
				continue
			}
			items = append(items, it)
		}
	}
	enterHelp := "install selection"
	if m.treeMode == "uninstall" {
		enterHelp = "uninstall selection"
	}
	p := newNavPicker("", pickerTreeItems(folders, items, m.selected, m.folderOpen, m.blinkOn, m.treeMode, m.aiRemovalLogged())).SetSize(m.contentSize()).
		SetHelpKeys(
			// i goes first: it is shed from the TAIL when the bar is cramped,
			// and it is the only way to read why a greyed row is greyed.
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterHelp)),
		).
		WithFoldState()
	return p.SelectIndex(idx)
}

// backupTreeItems is the same tree for the backup content selection.
func (m model) backupTreeItems() []tuikit.PickerItem {
	return pickerTreeItems(m.backupFolders, m.backupItems, m.backupChecked, m.backupOpen, false, "backup", m.aiRemovalLogged())
}

// pickerTreeItems builds the shared folder/item tree rows: a Fold glyph (drawn in
// the cursor slot by the kit), an
// aggregate ●/○ mark and the label per folder, and indented ├─/└─ children
// with their own ●/○ marks when the folder is open. blinkOn toggles the
// Accent flag on rows whose folder sets Accent (the blinking "mosquito").
// aiRemovalDone reports whether a prior remove-ai uninstall marked the state
// file (a tiny internal log inside ~/.local/state/mosquitomarchy). Setup
// shows the "bring back..." entry GREYED when nothing was ever removed.
// deferredCmd is a one-shot command slot. See model.deferred.
type deferredCmd struct{ tea.Cmd }

// deferCmd schedules a command to run once the current Update is done, for the
// branches of update() that already have to return a different command.
func (m *model) deferCmd(c tea.Cmd) {
	if c == nil {
		return
	}
	m.deferred = &deferredCmd{Cmd: c}
}

// aiRemovalLogged is the cached read used while rows are being built. It never
// forks anything: an answer that has not arrived yet counts as "nothing was
// removed", which greys the "bring back" row rather than offering a restore
// that could change nothing.
func (m model) aiRemovalLogged() bool { return m.aiRemovedKnown && m.aiRemoved }

// queryAIRemoved is the blocking backend call behind the cached answer. Only
// fetchAIRemovedCmd may call it: see the aiRemoved field on the model for why
// it must never run while rows are being built.
// aiRemovedQuery is a seam for the tests: it lets them count the backend calls
// without spawning a shell. Production code must not assign it.
var aiRemovedQuery = queryAIRemoved

func queryAIRemoved() (bool, error) {
	out, err := runQuick("ai-removed")
	if err != nil {
		return false, err
	}
	var v struct {
		Removed bool `json:"removed"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
		return false, err
	}
	return v.Removed, nil
}

func pickerTreeItems(folders []FolderRec, items []SetupItemRec, checked, open map[string]bool, blinkOn bool, mode string, aiRemoved bool) []tuikit.PickerItem {
	itemsOf := func(folder string) []SetupItemRec {
		out := make([]SetupItemRec, 0, 8)
		for _, it := range items {
			if it.Folder == folder {
				out = append(out, it)
			}
		}
		return out
	}
	childFolders := func(parent string) []FolderRec {
		out := make([]FolderRec, 0, 2)
		for _, f := range folders {
			if f.Parent == parent {
				out = append(out, f)
			}
		}
		return out
	}
	out := make([]tuikit.PickerItem, 0, len(items)+len(folders)+1)

	markFor := func(folder string, it SetupItemRec) string {
		if checked[setupValue(folder, it.Key)] {
			return "●"
		}
		return "○"
	}

	// folderStats counts a folder AND its descendant folders, so a parent row
	// (Themes over user/defaults) shows the real total instead of 0/0.
	var folderStats func(string) (int, int)
	folderStats = func(folder string) (int, int) {
		total, marked := 0, 0
		for _, it := range items {
			if it.Folder != folder || it.Disabled {
				continue
			}
			total++
			if checked[setupValue(folder, it.Key)] {
				marked++
			}
		}
		for _, cf := range childFolders(folder) {
			t, m := folderStats(cf.Folder)
			total += t
			marked += m
		}
		return total, marked
	}

	renderItem := func(f FolderRec, it SetupItemRec, indent string, last bool) {
		branch := "├─ "
		if last {
			branch = "└─ "
		}
		pmark := markFor(f.Folder, it)
		entry := tuikit.PickerItem{
			Display: indent + branch + pmark + " " + it.Label,
			Value:   setupValue(f.Folder, it.Key),
		}
		// The backend greys a row that has nothing left to do, and it stays
		// listed so the option does not silently vanish. When the backend
		// explains itself in `info`, show that as the sub-line rather than
		// leaving a dead-looking row with no reason — EXCEPT asset-gated apps,
		// whose info is "long description — needs <file> in code/modules/Apps/<dir>/":
		// the description is noise there, so the row carries "(missing
		// installation files)" in its own label and no sub-line at all.
		if it.Disabled {
			entry.Disabled = true
			if it.Info != "" {
				if idx := strings.LastIndex(it.Info, " — "); idx >= 0 {
					if note := it.Info[idx+len(" — "):]; strings.HasPrefix(note, "needs ") && strings.Contains(note, "in code/modules/Apps/") {
						entry.Display += " (missing installation files)"
					} else {
						entry.Sub = it.Info
					}
				} else {
					entry.Sub = it.Info
				}
			}
		}
		// "remove-ai" means the OPPOSITE thing in each tree, so the grey-out
		// rule has to follow the mode. Setup offers "bring back omarchy's
		// agentic stuff": nothing to bring back if no removal was ever logged,
		// hence greyed. Uninstall offers "remove omarchy's agentic stuff":
		// that is exactly what the user wants precisely when the agentic parts
		// are still present, i.e. when NO removal was logged. Backup uses it as
		// a restore-time removal, so it is always selectable there.
		if it.Key == "remove-ai" && mode == "install" && !aiRemoved {
			entry.Disabled = true
		}
		out = append(out, entry)
	}

	var renderFolder func(f FolderRec, indent, branch string, nested bool)
	renderFolder = func(f FolderRec, indent, branch string, nested bool) {
		children := itemsOf(f.Folder)
		kids := childFolders(f.Folder)
		total, marked := folderStats(f.Folder)
		fold := tuikit.FoldCollapsed
		if open[f.Folder] {
			fold = tuikit.FoldExpanded
		}
		folder := tuikit.PickerItem{
			Display: indent + f.Label,
			Value:   folderValue(f.Folder),
			Accent:  f.Accent && blinkOn,
			Fold:    fold,
			Folder:  true,
			Filled:  total > 0 && marked == total,
		}
		if nested {
			// Same look as the nested audio-stack row: a bundle row that reads
			// like a child of its parent while still folding/selecting as one.
			// The □/■ is explicit because Flat suppresses the leading glyph.
			mark := "□"
			if total > 0 && marked == total {
				mark = "■"
			}
			folder.Flat = true
			folder.Display = indent + branch + mark + " " + f.Label
		}
		if total > 0 {
			folder.Suffix = fmt.Sprintf("  (%d/%d)", marked, total)
		}
		out = append(out, folder)
		if !open[f.Folder] {
			return
		}
		// Modules and subfolders share ONE alphabetical order in every tree,
		// via the same helper the other mosquito TUIs use.
		blocks := make([]tuikit.TreeBlock, 0, len(children)+len(kids))
		for i := range children {
			blocks = append(blocks, tuikit.TreeBlock{Label: children[i].Label, Data: children[i]})
		}
		for i := range kids {
			blocks = append(blocks, tuikit.TreeBlock{Label: kids[i].Label, Data: kids[i]})
		}
		blocks = tuikit.MergeTreeBlocks(blocks)
		for i, b := range blocks {
			branch := "├─ "
			if i == len(blocks)-1 {
				branch = "└─ "
			}
			switch child := b.Data.(type) {
			case SetupItemRec:
				renderItem(f, child, indent+"    ", i == len(blocks)-1)
			case FolderRec:
				renderFolder(child, indent+"    ", branch, true)
			}
		}
	}

	for _, f := range folders {
		if f.Parent == "" {
			renderFolder(f, "", "", false)
		}
	}
	// A folder whose parent is not in the list would otherwise vanish.
	for _, f := range folders {
		if f.Parent == "" {
			continue
		}
		found := false
		for _, p := range folders {
			if p.Folder == f.Parent {
				found = true
				break
			}
		}
		if !found {
			renderFolder(f, "", "", false)
		}
	}
	out = append(out, tuikit.PickerItem{Display: "Back", Value: "back"})
	return out
}

// rebuildUpdate rebuilds the Update screen picker with ○/● checkboxes, the
// "Apply N" row and (when the repo has changes) the repo-update row.
// updateModuleLabel is the Update screen's row text: the bare module id
// plus its version, nothing else. The catalog descriptions belong to
// Setup's `i` popup — inlined here they wrapped every row over two lines,
// and the status-fed rows carried a trailing version only when their
// description happened to contain no " — " to truncate at, so some rows
// had one and some did not.
func updateModuleLabel(m model, it ItemRec) string {
	v := it.Version
	if v == "" {
		// Older/fixture records carry only the repo version.
		v = m.updateRec.RepoVersion
	}
	if v != "" {
		return it.Key + " - v" + v
	}
	return it.Key
}

// updateModuleInfo is the Update screen's per-module `i` popup: the module
// label plus the backend's local changelog (why this module is proposed,
// which owned scripts changed, and which local versions were compared).
func updateModuleInfo(it ItemRec) string {
	lines := []string{"• " + it.Key}
	if it.Label != "" {
		lines = append(lines, it.Label)
	}
	if it.Reason != "" {
		lines = append(lines, "", "Why: "+it.Reason)
	}
	version := ""
	switch {
	case it.Base != "" && it.Applied != "":
		version = "Checked base " + it.Base + " · last applied " + it.Applied
	case it.Base != "":
		version = "Checked base " + it.Base + " · no applied-version record yet"
	case it.Applied != "":
		version = "Last applied " + it.Applied
	}
	if version != "" {
		lines = append(lines, version)
	}
	if len(it.Files) > 0 {
		lines = append(lines, "", "Changed scripts:")
		for i, f := range it.Files {
			if i < len(it.Changes) && it.Changes[i] != "" {
				lines = append(lines, "• "+it.Changes[i])
			} else {
				lines = append(lines, "• "+f)
			}
		}
	} else if len(it.Changes) > 0 {
		lines = append(lines, "", "Changed scripts:")
		for _, c := range it.Changes {
			lines = append(lines, "• "+c)
		}
	} else if it.Info != "" {
		lines = append(lines, "", it.Info)
	}
	return strings.Join(lines, "\n")
}

func (m model) rebuildUpdate() navPicker {
	prev := m.updatePicker.SelectedValue()
	items := make([]tuikit.PickerItem, 0, len(m.updateRec.Modules)+3)

	// Name the source of the update. The screen used to offer a single row
	// called "Update modules" whether or not there was any module to update,
	// and the module list was only ever visible by going through the separate
	// "what updates" popup — so a pending REPO fast-forward, the thing most
	// people actually need, looked like one anonymous checkbox with no
	// indication of where it came from. This is the same square the main
	// menu and the Setup tree use for "something is waiting here".
	if m.updateRec.RepoUpdate {
		items = append(items, tuikit.PickerItem{
			Display: "Update mosquitOmarchy (repo + scripts)",
			Value:   "update-repo",
			// Trailing, like every other square in the app, so the marker
			// always sits after the label and never shifts the text column.
			TrailingBadge: "■",
			Engage:        true,
		})
	}
	// Nothing pending and not reinstalling: offer the re-apply screen
	// instead of a dead page. Picking it lists the installed modules.
	if !m.updateRec.RepoUpdate && len(m.updateRec.Modules) == 0 && !m.reinstallMode {
		items = append(items,
			tuikit.PickerItem{Display: "No updates available.", Disabled: true},
			tuikit.PickerItem{Display: "Reinstall last update…", Value: "reinstall"},
			tuikit.PickerItem{Display: "Back", Value: "back"},
		)
	} else {
		mods := m.updateRec.Modules
		if m.reinstallMode {
			mods = m.reinstallMods
			// The repo row is always offered here: re-applying pairs with
			// pulling the fresh scripts first, pending or not.
			items = append(items, tuikit.PickerItem{
				Display: "Update mosquitOmarchy (repo + scripts)",
				Value:   "update-repo",
				Engage:  true,
			})
		}
		applyLabel := "Update modules"
		if m.reinstallMode {
			applyLabel = "Re-apply modules"
		}
		upd := tuikit.PickerItem{Display: applyLabel, Value: "update-modules", Engage: true}
		if len(mods) == 0 {
			// Only the repo changed, so the apply row had nothing to do and
			// ran a no-op fast-forward that looked like the update had been
			// applied.
			upd.Disabled = true
		}
		if len(mods) > 0 {
			heading := "Modules to update (tab = skip one):"
			if m.reinstallMode {
				heading = "Installed modules (tab = skip one):"
			}
			items = append(items, tuikit.PickerItem{Display: heading, Disabled: true})
			for _, it := range mods {
				mark := "○"
				if m.updateSelected[it.Key] {
					mark = "●"
				}
				items = append(items, tuikit.PickerItem{Display: updateModuleLabel(m, it), Value: it.Key, Badge: mark})
			}
			items = append(items, tuikit.PickerItem{Display: "", Disabled: true})
		}
		items = append(items,
			upd,
			tuikit.PickerItem{Display: "Back", Value: "back"},
		)
	}
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "skip module")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "update")))
	if prev == "" {
		return p.selectFirst()
	}
	return p.KeepCursor(prev)
}

func (m model) rebuildHealth() navPicker {
	prev := m.healthPicker.SelectedValue()
	items := make([]tuikit.PickerItem, 0, len(m.healthItems)+1)
	// The rows used to be the raw module ids ("menu", "vm"), so the
	// screen read like a debug dump and the labels the backend already
	// provides were only reachable through "i". The label is what identifies
	// the piece to the user; the id only has to stay in the Value for heal.
	if len(m.healthItems) != 0 {
		for _, it := range m.healthItems {
			mark := "○"
			if it.Manual {
				mark = "!" // shown, but there is no automatic fix to tick
			} else if m.healthChecked[it.ID] {
				mark = "●"
			}
			// The catalog label is a full sentence ("Live mode — performance
			// session mode (stay-awake + thermal guard + …)"), which wraps over
			// three rows and buries the list. Show the piece's own name and keep
			// the sentence as the sub-line, where it is one truncated line.
			display, long := healthShortLabel(it)
			row := tuikit.PickerItem{Display: display, Value: it.ID, Badge: mark}
			if it.Detail != "" {
				row.Sub = it.Detail
			} else if long != "" {
				row.Sub = long
			}
			items = append(items, row)
		}
	}
	// Every other screen ends with a Back row. This one had none, so the only
	// way out was Esc, which does not read as "this is a page you can leave".
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})

	// The headline goes in as a disabled row rather than as the picker's
	// header: NewPicker's header becomes the bubbles list Title, which this
	// theme does not draw, so anything passed there is invisible.
	fixable := 0
	for _, it := range m.healthItems {
		if !it.Manual {
			fixable++
		}
	}
	head := tuikit.PickerItem{Display: healthHeadline(len(m.healthItems), fixable), Value: "", Disabled: true}
	items = append([]tuikit.PickerItem{head}, items...)

	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "apply")))
	// Keep the focused row where it was, matching by value like the Setup tree
	// does. This used to carry a raw index and decrement it by one "to
	// compensate for the headline row" — but rebuildHealth always prepends
	// that headline, so the index being read ALREADY counted it, and the
	// decrement moved the cursor up a row on every repaint. That is what made
	// ticking a fix seem to shift the selection: the mark landed one row
	// above the row you were on, and the next tick appeared to jump again.
	if prev == "" {
		// First build: there is nothing to restore yet, and index 0 is the
		// disabled headline. Selecting it put the cursor on a row that cannot
		// be acted on and drew no arrow, so the screen opened looking like it
		// had no cursor at all. Start on the first real fix, like every other
		// list.
		return p.selectFirst()
	}
	return p.KeepCursor(prev)
}

// healthHeadline states the finding in one plain sentence. The old header
// ("Files went missing on these modules :") described the mechanism rather
// than the result, and it was wrong for the infrastructure rows, which are not
// modules at all.
func healthHeadline(n, fixable int) string {
	switch {
	case n == 0:
		return "Everything is in place — nothing to re-apply."
	case fixable == 0 && n == 1:
		return "1 finding, no automatic fix (press i for details):"
	case fixable == 0:
		return fmt.Sprintf("%d findings, no automatic fix (press i for details):", n)
	case n == 1:
		return "1 piece needs attention (tick it, then Enter/l re-applies it):"
	default:
		return fmt.Sprintf("%d pieces need attention (tick the ones to re-apply, then Enter/l):", n)
	}
}

// healthShortLabel splits a catalog label into the piece's own name and the
// explanatory tail, so the row stays one line. "Live mode — performance
// session mode (…)" becomes "Live mode" + the rest as sub-text. Infra rows
// have no " — " and are already short, so they come back unchanged.
func healthShortLabel(it HealthRec) (short, long string) {
	label := it.Label
	if label == "" {
		return it.ID, ""
	}
	if i := strings.Index(label, " — "); i > 0 {
		return label[:i], label[i+3:]
	}
	return label, ""
}

func categoryItems(cats []CatRec) []tuikit.PickerItem {
	items := make([]tuikit.PickerItem, 0, len(cats)+1)
	for _, c := range cats {
		items = append(items, tuikit.PickerItem{Display: c.Label, Value: c.Id})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	return items
}

func backupActions() []tuikit.PickerItem {
	return []tuikit.PickerItem{
		{Display: "Backup", Value: "backup"},
		{Display: "Restore from a backup", Value: "restore"},
		{Display: "Back", Value: "back"},
	}
}

// rebuildBackupOptions rebuilds the "what to include" options picker. Enter
// on a row changes it (cycles/toggles) or navigates.
func (m model) rebuildBackupOptions() navPicker {
	idx := m.backupOptPicker.Index()
	nameRow := "(auto-named)"
	if m.backupOpts.Name != "" {
		nameRow = m.backupOpts.Name
	}
	items := []tuikit.PickerItem{
		{Display: "Archive name: " + nameRow, Value: "name"},
		{Display: fmt.Sprintf("Packages, Themes & tweaks: %d selected", len(m.backupChecked)), Value: "apps"},
		{Display: "App specific settings", Value: "app-settings", Disabled: !m.hasBackupAppSettings()},
		{Display: "Keybindings: " + keybindingsBackupLabel(m.backupOpts.Keybindings), Value: "keybindings"},
		{Display: "Omarchy bar: " + yesno(m.backupOpts.Bar), Value: "bar"},
		{Display: "Hyprland configs: " + yesno(m.backupOpts.Hyprland), Value: "hyprland"},
	}
	enc := "no"
	if m.backupOpts.Encrypt {
		enc = "yes — passphrase (AES-256)"
	}
	items = append(items,
		tuikit.PickerItem{Display: "Encrypt: " + enc, Value: "encrypt"},
		tuikit.PickerItem{Display: "Backup now…", Value: "start", Engage: true},
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
		)
	return p.SelectIndex(idx)
}

func backupOptionInfo(value string) string {
	switch value {
	case "name":
		return "Archive name\n\nSet a label for this dated backup. Leave it automatic to use the timestamp."
	case "apps":
		return "Packages, themes and tweaks\n\nChoose which modules to include in install.list. Restore will show this list before installing anything."
	case "app-settings":
		return "App-specific settings\n\nChoose VST inventory or full plugin files, KeePassXC data, Zen settings, MixBay interface profiles and REAPER resources."
	case "keybindings":
		return "Keybindings\n\nSave all bindings, only the mosquitOmarchy-managed bindings, or none."
	case "hyprland":
		return "Hyprland configs\n\nInclude the Hyprland configuration tree in the archive."
	case "bar":
		return "Omarchy bar\n\nSave the bar layout: widget order, which widgets and tray items are shown or hidden, and the settings of every widget in the bar (including Omarchy widgets that are off by default). Restore puts the same bar back on the target machine, dropping only widgets that are not installed there."
	case "encrypt":
		return "Encryption\n\nEncrypt the archive with AES-256. The passphrase will be required to inspect and restore it."
	case "start":
		return "Backup now\n\nBuild the archive from the selected packages, settings and optional data."
	case "back":
		return "Return to Backup / Restore."
	default:
		return "Backup options"
	}
}

// rebuildBackupAppSettings is the sub-menu holding the per-app content choices.
// It exists so the main Backup options page stays short: VST, KeePassXC, Zen and
// REAPER are settings of individual apps, not top-level backup actions.
func (m model) rebuildBackupAppSettings() navPicker {
	idx := m.backupAppPicker.Index()
	opts := m.effectiveBackupOpts()
	items := []tuikit.PickerItem{}
	if m.backupAppSelected("audio-plugin-manager") {
		vst := "list only"
		switch opts.VST {
		case "full":
			vst = "full files (~hundreds of MB)"
		case "none":
			vst = "no"
		}
		items = append(items, tuikit.PickerItem{Display: "VST plugins: " + vst, Value: "vst"})
	}
	if m.backupOpts.HasKeep && m.backupAppSelected("keepassxc") {
		items = append(items,
			tuikit.PickerItem{Display: "KeePassXC passwords: " + yesno(m.backupOpts.Keepass), Value: "keepass"},
			tuikit.PickerItem{Display: "KeePassXC settings: " + yesno(m.backupOpts.KeepassSettings), Value: "keepass-settings"},
		)
	}
	if m.backupOpts.HasZen && m.backupAppSelected("zen") {
		items = append(items, tuikit.PickerItem{Display: "Zen settings + Mods: " + yesno(m.backupOpts.Zen), Value: "zen"})
	}
	if m.backupAppSelected("mixbay") {
		items = append(items, tuikit.PickerItem{Display: "MixBay profiles + integrations: " + yesno(m.backupOpts.Mixbay), Value: "mixbay"})
	}
	if m.backupOpts.HasReaper && m.backupAppSelected("reaper") {
		items = append(items, tuikit.PickerItem{Display: "Reaper ressources: " + reaperDepthLabel(m.backupOpts.Reaper), Value: "reaper"})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
			key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
		)
	return p.SelectIndex(idx)
}

// rebuildBackupApps rebuilds the backup content tree picker.
func (m model) rebuildBackupApps() navPicker {
	if m.filterText != "" {
		return m.rebuildFilteredBackupApps()
	}
	idx := m.backupAppsPicker.Index()
	p := newNavPicker("", m.backupTreeItems()).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("R"), key.WithHelp("R", "reset to installed")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "done")),
		).
		WithFoldState()
	return p.SelectIndex(idx)
}

// rebuildFilteredBackupApps is the backup tree's typing filter: matching leaf
// rows only, prefixed by their folder, exactly like Setup's filtered view.
func (m model) rebuildFilteredBackupApps() navPicker {
	ft := strings.ToLower(m.filterText)
	labelOf := make(map[string]string, len(m.backupFolders))
	for _, f := range m.backupFolders {
		labelOf[f.Folder] = f.Label
	}
	// A query matching a folder name shows the whole folder (typing "apps"
	// lists every app row).
	folderHit := make(map[string]bool, len(m.backupFolders))
	for _, f := range m.backupFolders {
		if searchMatch(f.Label, ft) {
			folderHit[f.Folder] = true
		}
	}
	items := make([]tuikit.PickerItem, 0, len(m.backupItems))
	for _, it := range m.backupItems {
		if !folderHit[it.Folder] && !searchMatch(it.Label, ft) && !searchMatch(it.Info, ft) {
			continue
		}
		v := setupValue(it.Folder, it.Key)
		mark := "○"
		if m.backupChecked[v] {
			mark = "●"
		}
		label := labelOf[it.Folder]
		if label == "" {
			label = it.Folder
		}
		items = append(items, tuikit.PickerItem{
			Display: label + " › " + it.Label,
			Value:   v,
			Badge:   mark,
		})
	}
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("R"), key.WithHelp("R", "reset to installed")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "done")),
		)
	return p.KeepCursor(m.backupAppsPicker.SelectedValue())
}

// reaperDepthLabel is the app-settings row text for the REAPER depth.
func reaperDepthLabel(mode string) string {
	switch mode {
	case "none":
		return "no"
	case "full":
		return "everything (all REAPER folders)"
	default:
		return "settings only"
	}
}

// cycleVST / cycleReaper turn the left/right and Enter gestures into one
// implementation each: the two call sites (screenPicked and the arrow handler)
// used to carry their own copy of the order.
func cycleVST(cur string, dir int) string {
	order := []string{"list", "full", "none"}
	idx := 0
	for i, v := range order {
		if v == cur {
			idx = i
		}
	}
	if dir > 0 {
		idx = (idx + 1) % len(order)
	} else {
		idx = (idx - 1 + len(order)) % len(order)
	}
	return order[idx]
}

func (m model) cycleBackupVST(dir int) string {
	cur := m.effectiveBackupOpts().VST
	if !m.backupAppSelected("audio-plugin-manager") {
		if cur == "list" {
			return "none"
		}
		return "list"
	}
	return cycleVST(cur, dir)
}

func cycleReaper(cur string, dir int) string {
	order := []string{"settings", "full", "none"}
	idx := 0
	for i, v := range order {
		if v == cur {
			idx = i
		}
	}
	if dir > 0 {
		idx = (idx + 1) % len(order)
	} else {
		idx = (idx - 1 + len(order)) % len(order)
	}
	return order[idx]
}

func keybindingsBackupLabel(mode string) string {
	switch mode {
	case "all":
		return "all"
	case "no":
		return "no"
	default:
		return "custom only"
	}
}

func cycleKeybindings(cur string, dir int) string {
	order := []string{"custom", "all", "no"}
	idx := 0
	for i, v := range order {
		if v == cur {
			idx = i
		}
	}
	if dir > 0 {
		idx = (idx + 1) % len(order)
	} else {
		idx = (idx - 1 + len(order)) % len(order)
	}
	return order[idx]
}

// restoreModeNotice is the orange line that stays in the notification row while
// the restore-options page is open. Full is the default and carries the fresh-
// install warning; switching to safe swaps in what safe actually does.
func restoreModeNotice(mode string) string {
	if mode == "safe" {
		return "! Safe: merges into the current setup — nothing is overwritten and installed apps are skipped; only the ticked sections are added."
	}
	return "! Full: recommended on a fresh install only — it overwrites the settings and content the backup contains."
}

// rebuildRestoreOptions builds the per-archive restore page: only the sections
// present in the archive, then the red mode row (last, immediately before the
// action).
func (m model) rebuildRestoreOptions() navPicker {
	idx := m.restorePicker.Index()
	items := []tuikit.PickerItem{}
	if len(m.restoreManifest.InstallGroups) > 0 {
		items = append(items, tuikit.PickerItem{
			Display: "Packages, Themes & tweaks: " + m.restoreAppsLabel(),
			Value:   "apps",
		})
	}
	if m.restoreManifest.VST {
		items = append(items, tuikit.PickerItem{Display: "VST plugins: " + yesno(m.restoreOpts.VST), Value: "vst"})
	}
	if m.restoreManifest.Reaper {
		items = append(items, tuikit.PickerItem{Display: "REAPER settings: " + yesno(m.restoreOpts.Reaper), Value: "reaper"})
	}
	if m.restoreManifest.Zen {
		items = append(items, tuikit.PickerItem{Display: "Zen settings: " + yesno(m.restoreOpts.Zen), Value: "zen"})
	}
	if m.restoreManifest.Mixbay {
		items = append(items, tuikit.PickerItem{Display: "MixBay profiles + integrations: " + yesno(m.restoreOpts.Mixbay), Value: "mixbay"})
	}
	if m.restoreManifest.Keepass {
		items = append(items, tuikit.PickerItem{Display: "KeePassXC passwords: " + yesno(m.restoreOpts.Keepass), Value: "keepass"})
	}
	if m.restoreManifest.KeepassSettings {
		items = append(items, tuikit.PickerItem{Display: "KeePassXC settings: " + yesno(m.restoreOpts.KeepassSettings), Value: "keepass-settings"})
	}
	if m.restoreManifest.Themes {
		items = append(items, tuikit.PickerItem{Display: "Themes: " + yesno(m.restoreOpts.Themes), Value: "themes"})
	}
	if m.restoreManifest.OmarchyPlugins {
		items = append(items, tuikit.PickerItem{Display: "Omarchy plugins: " + yesno(m.restoreOpts.OmarchyPlugins), Value: "omarchy-plugins"})
	}
	if m.restoreManifest.Keybindings != "" && m.restoreManifest.Keybindings != "none" {
		items = append(items, tuikit.PickerItem{Display: "Keybindings: " + restoreKeybindingsLabel(m.restoreOpts.Keybindings), Value: "keybindings"})
	}
	if m.restoreManifest.Bar {
		items = append(items, tuikit.PickerItem{Display: "Omarchy bar: " + yesno(m.restoreOpts.Bar), Value: "bar"})
	}
	if m.restoreManifest.Hyprland {
		items = append(items, tuikit.PickerItem{Display: "Hyprland configs: " + yesno(m.restoreOpts.Hyprland), Value: "hyprland"})
	}
	modeValue := "Safe"
	if m.restoreOpts.Mode != "safe" {
		// Only the word "Full" is red; "Restore mode:" stays in the row's
		// ordinary colour.
		modeValue = tuikit.StyleErr.Render("Full")
	}
	latestLabel := "Complete update pass"
	if m.restoreManifest.Mixbay {
		latestLabel += " (mixbay profiles included)"
	}
	items = append(items,
		tuikit.PickerItem{Display: "Restore mode: " + modeValue, Value: "mode"},
		tuikit.PickerItem{Display: latestLabel + ": " + yesno(m.restoreOpts.Latest), Value: "latest"},
		tuikit.PickerItem{Display: "Restore now…", Value: "restore", Engage: true},
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
			key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
		)
	return p.SelectIndex(idx)
}

// restoreFolders / restoreItems turn the archive's install groups into the
// same folder tree the backup content screen uses. The checked map stays keyed
// by setupValue, which is what pickerTreeItems and toggleTreeFolder read.
func (m model) restoreFolderLabel(folder string) string {
	if folder == "preinstalls" {
		return "Preinstalls to remove"
	}
	for _, g := range m.restoreManifest.InstallGroups {
		if g.Folder == folder && g.FolderLabel != "" {
			return g.FolderLabel
		}
	}
	return restoreGroupLabel(folder)
}

func (m model) restoreItemLabelFor(folder, item string) string {
	for _, g := range m.restoreManifest.InstallGroups {
		if g.Folder != folder {
			continue
		}
		for i, it := range g.Items {
			if it == item && i < len(g.ItemLabels) && g.ItemLabels[i] != "" {
				return g.ItemLabels[i]
			}
		}
	}
	return restoreItemLabel(item)
}

func (m model) restoreFolders() []FolderRec {
	out := make([]FolderRec, 0, len(m.restoreManifest.InstallGroups)+1)
	hasMosquito := false
	for _, g := range m.restoreManifest.InstallGroups {
		if g.Folder == "mosquito" {
			hasMosquito = true
		}
	}
	for _, g := range m.restoreManifest.InstallGroups {
		f := FolderRec{Folder: g.Folder, Label: m.restoreFolderLabel(g.Folder)}
		if g.Folder == "audio-stack" {
			f.Parent = "mosquito"
			f.Bundle = true
		}
		out = append(out, f)
	}
	// audio-stack folds under mosquito: make sure that parent exists even when
	// the backup carried audio tools but no other mosquito module.
	for _, g := range m.restoreManifest.InstallGroups {
		if g.Folder == "audio-stack" && !hasMosquito {
			out = append(out, FolderRec{Folder: "mosquito", Label: "mosquito"})
			break
		}
	}
	return out
}

func (m model) restoreItems() []SetupItemRec {
	out := make([]SetupItemRec, 0, m.restoreAppsTotal())
	for _, g := range m.restoreManifest.InstallGroups {
		for i, it := range g.Items {
			label := restoreItemLabel(it)
			if i < len(g.ItemLabels) && g.ItemLabels[i] != "" {
				label = g.ItemLabels[i]
			}
			out = append(out, SetupItemRec{Folder: g.Folder, Key: it, Label: label})
		}
	}
	return out
}

func (m model) restoreAppsTotal() int {
	n := 0
	for _, g := range m.restoreManifest.InstallGroups {
		n += len(g.Items)
	}
	return n
}

func (m model) restoreAppsCheckedCount() int {
	n := 0
	for _, g := range m.restoreManifest.InstallGroups {
		for _, it := range g.Items {
			if m.restoreAppsChecked[setupValue(g.Folder, it)] {
				n++
			}
		}
	}
	return n
}

// restoreAppsLabel is the restore-options row text. "all" instead of "30
// selected" is what the user asked for: the default state deserves a word,
// not a count that repeats the length of the list behind it.
func (m model) restoreAppsLabel() string {
	total := m.restoreAppsTotal()
	if total == 0 {
		return "none"
	}
	checked := m.restoreAppsCheckedCount()
	switch {
	case checked == total:
		return "all"
	case checked == 0:
		return "none"
	default:
		return fmt.Sprintf("%d selected", checked)
	}
}

// rebuildRestoreApps builds the restore content tree: every module the
// archive's install.list carries, ticked by default, folded by folder exactly
// like the backup content screen. There is no Done row — Enter anywhere
// returns with the ticks kept.
func (m model) rebuildRestoreApps() navPicker {
	if m.filterText != "" {
		return m.rebuildFilteredRestoreApps()
	}
	idx := m.restoreAppsPicker.Index()
	p := newNavPicker("", pickerTreeItems(m.restoreFolders(), m.restoreItems(),
		m.restoreAppsChecked, m.restoreAppsOpen, false, "backup", m.aiRemovalLogged())).
		SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "done")),
		).
		WithFoldState()
	return p.SelectIndex(idx)
}

// rebuildFilteredRestoreApps is the restore tree's typing filter: matching
// leaf rows only, prefixed by their folder, exactly like the backup tree.
func (m model) rebuildFilteredRestoreApps() navPicker {
	ft := strings.ToLower(m.filterText)
	folderHit := map[string]bool{}
	for _, g := range m.restoreManifest.InstallGroups {
		if searchMatch(m.restoreFolderLabel(g.Folder), ft) {
			folderHit[g.Folder] = true
		}
	}
	items := make([]tuikit.PickerItem, 0, m.restoreAppsTotal())
	for _, g := range m.restoreManifest.InstallGroups {
		for i, it := range g.Items {
			label := restoreItemLabel(it)
			if i < len(g.ItemLabels) && g.ItemLabels[i] != "" {
				label = g.ItemLabels[i]
			}
			if !folderHit[g.Folder] && !searchMatch(label, ft) && !searchMatch(it, ft) && !searchMatch(m.restoreFolderLabel(g.Folder), ft) {
				continue
			}
			v := setupValue(g.Folder, it)
			mark := "○"
			if m.restoreAppsChecked[v] {
				mark = "●"
			}
			items = append(items, tuikit.PickerItem{
				Display: m.restoreFolderLabel(g.Folder) + " › " + label,
				Value:   v,
				Badge:   mark,
			})
		}
	}
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "done")),
		)
	return p.KeepCursor(m.restoreAppsPicker.SelectedValue())
}

// writeRestoreSelection writes the ticked modules as an install.list-shaped
// file. The backend reads it with restore_install_list, so skipped apps never
// reach the installer and the reaper auto-install check sees the same truth.
func (m model) writeRestoreSelection() (string, error) {
	f, err := os.CreateTemp("", "mosquitomarchy-restore-apps-")
	if err != nil {
		return "", err
	}
	var order []string
	byFolder := map[string][]string{}
	for _, g := range m.restoreManifest.InstallGroups {
		for _, it := range g.Items {
			if !m.restoreAppsChecked[setupValue(g.Folder, it)] {
				continue
			}
			if _, seen := byFolder[g.Folder]; !seen {
				order = append(order, g.Folder)
			}
			byFolder[g.Folder] = append(byFolder[g.Folder], it)
		}
	}
	fmt.Fprintln(f, "# install.list — restore selection from the mosquitOmarchy TUI")
	for _, folder := range order {
		fmt.Fprintf(f, "%s\t%s\n", folder, strings.Join(byFolder[folder], "\t"))
	}
	if err := f.Close(); err != nil {
		return "", err
	}
	return f.Name(), nil
}

// openRestoreOptions is the single entry point for the page: it initialises the
// section flags from the archive manifest (so only what exists is offered) and
// resets the mode to the Full default.
func (m model) openRestoreOptions() (model, tea.Cmd) {
	m.pendingAction = ""
	m.restoreOpts = restoreOptsFor(m.restoreManifest)
	m.restoreNotice = restoreModeNotice(m.restoreOpts.Mode)
	// A new archive starts from "everything ticked": restoring is opt-out, and
	// an unticked row is a deliberate skip rather than a remembered default.
	m.restoreAppsChecked = map[string]bool{}
	for _, g := range m.restoreManifest.InstallGroups {
		for _, it := range g.Items {
			m.restoreAppsChecked[setupValue(g.Folder, it)] = true
		}
	}
	if m.restoreSelFile != "" {
		_ = os.Remove(m.restoreSelFile)
		m.restoreSelFile = ""
	}
	m.push(scrRestoreOptions)
	m.restorePicker = m.rebuildRestoreOptions()
	return m, nil
}

func (m model) startRestore(args []string) (model, tea.Cmd) {
	if strings.HasSuffix(m.pendingFile, ".gpg") && !m.passphraseSet {
		m.pendingAction = "restore-encrypted"
		m.pendingArgs = args
		m.push(scrPassphrase)
		m.passInput = tuikit.NewPasswordInput("Passphrase for "+m.pendingFile+":", "")
		return m, m.passInput.Init()
	}
	m.pendingAction = "restore"
	m.pendingArgs = args
	return m.startWorking("Restoring", workingArgs("restore", args)...)
}

func (m model) restorePlanLines() []string {
	lines := []string{"PACKAGES from install.list"}
	if len(m.restoreManifest.InstallGroups) == 0 {
		lines = append(lines, "  • No module packages selected")
	} else {
		skipped := 0
		for _, group := range m.restoreManifest.InstallGroups {
			var kept []string
			for _, item := range group.Items {
				if m.restoreAppsChecked[setupValue(group.Folder, item)] {
					kept = append(kept, item)
				} else {
					skipped++
				}
			}
			if len(kept) == 0 {
				continue
			}
			lines = append(lines, "  "+m.restoreFolderLabel(group.Folder))
			for _, item := range kept {
				lines = append(lines, "    • "+m.restoreItemLabelFor(group.Folder, item))
			}
		}
		if m.restoreAppsCheckedCount() == 0 {
			lines = append(lines, "  • No module package left after the selection")
		} else if skipped > 0 {
			lines = append(lines, fmt.Sprintf("  • %d package(s) skipped by the selection", skipped))
		}
		lines = append(lines, "  • Sync missing Pacman databases if needed (no system upgrade)")
	}
	if m.restoreManifest.PkgList || m.restoreManifest.AURList {
		lines = append(lines, "", "System package snapshots", "  • pkglist.txt / aurlist.txt are not installed by this TUI restore")
	}

	lines = append(lines, "", "RESTORE ACTIONS")
	if m.restoreOpts.Mode == "safe" {
		lines = append(lines, "  • Mode: Safe — keep existing files and skip installed modules")
	} else {
		lines = append(lines, "  • Mode: Full — overwrite the files included in the backup")
	}
	if m.restoreOpts.Latest {
		lines = append(lines, "  • Latest versions: yes — update the restored MixBay profiles from the repo")
	} else {
		lines = append(lines, "  • Latest versions: no — restore the archived MixBay files exactly as saved")
	}
	if m.restoreManifest.Config {
		if m.restoreOpts.Mode == "safe" {
			lines = append(lines, "  • Merge config-backup.tar.gz; keep files that already exist")
		} else {
			lines = append(lines, "  • Restore config-backup.tar.gz; overwrite archived files")
		}
	}
	if m.restoreManifest.VST {
		switch {
		case !m.restoreOpts.VST:
			lines = append(lines, "  • VST plugins: skipped")
		case m.restoreManifest.VSTFiles && m.restoreManifest.VSTList:
			lines = append(lines, "  • Restore VST files and inventory list", "    Files go to the standard plugin folders; the list opens in Omawrite at the end")
		case m.restoreManifest.VSTFiles:
			lines = append(lines, "  • Restore VST files (this archive has no inventory list)")
		case m.restoreManifest.VSTList:
			lines = append(lines, "  • Restore the VST inventory only (no plugin files)", "    Saved in the APM config folder; opens in Omawrite at the end")
		}
	}
	if m.restoreManifest.Reaper {
		if m.restoreOpts.Reaper {
			lines = append(lines, "  • Restore REAPER settings and any full-data archive")
		} else {
			lines = append(lines, "  • REAPER: skipped")
		}
	}
	if m.restoreManifest.Zen {
		lines = append(lines, "  • Zen settings: "+yesno(m.restoreOpts.Zen))
	}
	if m.restoreManifest.Mixbay {
		lines = append(lines, "  • MixBay profiles + integrations: "+yesno(m.restoreOpts.Mixbay))
	}
	if m.restoreManifest.Keepass {
		lines = append(lines, "  • KeePassXC password database: "+yesno(m.restoreOpts.Keepass))
	}
	if m.restoreManifest.KeepassSettings {
		lines = append(lines, "  • KeePassXC settings: "+yesno(m.restoreOpts.KeepassSettings))
	}
	if m.restoreManifest.Themes {
		lines = append(lines, "  • Themes: "+yesno(m.restoreOpts.Themes))
	}
	if m.restoreManifest.OmarchyPlugins {
		lines = append(lines, "  • Omarchy plugins: "+yesno(m.restoreOpts.OmarchyPlugins))
	}
	if m.restoreManifest.Keybindings != "" && m.restoreManifest.Keybindings != "none" {
		lines = append(lines, "  • Keybindings: "+restoreKeybindingsLabel(m.restoreOpts.Keybindings))
	}
	if m.restoreManifest.Bar {
		lines = append(lines, "  • Omarchy bar: "+yesno(m.restoreOpts.Bar))
	}
	if m.restoreManifest.Hyprland {
		lines = append(lines, "  • Hyprland configs: "+yesno(m.restoreOpts.Hyprland))
	}
	return lines
}

func restoreGroupLabel(folder string) string {
	switch folder {
	case "apps":
		return "Apps"
	case "plugins":
		return "Plugins"
	case "tuis":
		return "TUIs"
	case "vms":
		return "VMs"
	case "mosquito":
		return "mosquitOmarchy tools"
	default:
		if folder == "" {
			return "Other"
		}
		return strings.ToUpper(folder[:1]) + folder[1:]
	}
}

func restoreItemLabel(item string) string {
	if item == "" {
		return item
	}
	name := item
	// TUI keys can carry a "|pkg — description" tail (and older archives
	// do). Keep only the human name from it; drop the "TUI " prefix either
	// way so a DAW filed under Apps never reads as a terminal tool.
	if i := strings.Index(name, "|"); i >= 0 {
		name = name[i+1:]
	}
	if i := strings.Index(name, " — "); i >= 0 {
		name = name[:i]
	}
	name = strings.TrimSpace(name)
	name = strings.TrimPrefix(name, "TUI ")
	if name == "" {
		name = item
		if i := strings.Index(name, "|"); i >= 0 {
			name = name[:i]
		}
		name = strings.TrimPrefix(name, "TUI ")
	}
	name = strings.ReplaceAll(name, "-", " ")
	return strings.ToUpper(name[:1]) + name[1:]
}

func restoreKeybindingsLabel(mode string) string {
	switch mode {
	case "all":
		return "all"
	case "custom":
		return "custom only"
	default:
		return "no"
	}
}

func cycleRestoreKeybindings(cur string, manifest string, dir int) string {
	order := []string{"custom", "none"}
	if manifest == "all" {
		order = []string{"all", "custom", "none"}
	}
	idx := 0
	for i, v := range order {
		if v == cur {
			idx = i
		}
	}
	if dir > 0 {
		idx = (idx + 1) % len(order)
	} else {
		idx = (idx - 1 + len(order)) % len(order)
	}
	return order[idx]
}

func yesno(b bool) string {
	if b {
		return "yes"
	}
	return "no"
}

func (m *model) cleanupBackupSelection() {
	if m.backupSelFile != "" {
		_ = os.Remove(m.backupSelFile)
		m.backupSelFile = ""
	}
}

// beginBackup writes the checked packages to install.list, then shows the
// summary before requesting an encryption passphrase or starting the backup.
func (m model) beginBackup() (model, tea.Cmd) {
	opts := m.effectiveBackupOpts()
	f, err := os.CreateTemp("", "mosquitomarchy-apps-selected-")
	if err != nil {
		m.toast, _ = m.toast.SetErr(err.Error())
		return m, nil
	}
	fmt.Fprintln(f, "# install.list — written by the mosquitOmarchy TUI (backup)")
	// Folder order follows backupItems, so the file is deterministic and reads
	// in the same order the tree was shown.
	var order []string
	byFolder := map[string][]string{}
	for _, it := range m.backupItems {
		checked := m.backupChecked[setupValue(it.Folder, it.Key)]
		// Preinstalls are the one inverted folder: they are backed up as an
		// exclusion list, so a tick means "keep it" and an unticked stock
		// package is what the restore removes.
		if it.Folder == "preinstalls" {
			if checked {
				continue
			}
		} else if !checked {
			continue
		}
		if _, seen := byFolder[it.Folder]; !seen {
			order = append(order, it.Folder)
		}
		byFolder[it.Folder] = append(byFolder[it.Folder], it.Key)
	}
	for _, folder := range order {
		fmt.Fprintf(f, "%s\t%s\n", folder, strings.Join(byFolder[folder], "\t"))
	}
	f.Close()
	m.backupSelFile = f.Name()
	m.pendingArgs = []string{
		"--vst=" + opts.VST,
		"--keepass=" + yesno(opts.Keepass),
		"--keepass-settings=" + yesno(opts.KeepassSettings),
		"--zen=" + yesno(opts.Zen),
		"--mixbay=" + yesno(opts.Mixbay),
		"--betterbird=" + yesno(m.backupAppSelected("betterbird")),
		"--reaper=" + opts.Reaper,
		"--keybindings=" + opts.Keybindings,
		"--bar=" + yesno(opts.Bar),
		"--hyprland=" + yesno(opts.Hyprland),
		"--selection=" + m.backupSelFile,
		// Always sent, empty or not: the backend treats an empty name as "use
		// the dated name", and omitting the flag entirely would make an edit
		// that cleared the name impossible to express.
		"--name=" + m.backupOpts.Name,
	}
	m.pendingAction = "backup"
	label := "named by its date"
	if opts.Name != "" {
		label = "named \"" + opts.Name + "\""
	}
	encryption := "no"
	if opts.Encrypt {
		encryption = "yes (AES-256)"
	}
	m.pendingMsg = fmt.Sprintf("Create a backup now?\n\nPackages: %d selected · VST: %s · KeePassXC: %s/%s · Zen: %s · REAPER: %s · Keybindings: %s · Hyprland: %s · Encryption: %s\nArchive: %s",
		len(m.backupChecked), opts.VST, yesno(opts.Keepass), yesno(opts.KeepassSettings), yesno(opts.Zen), reaperDepthLabel(opts.Reaper), keybindingsBackupLabel(opts.Keybindings), yesno(opts.Hyprland), encryption, label)
	m.pendingNo = "Cancel"
	m.pendingYes = "Backup"
	m.push(scrConfirm)
	m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
	return m, nil
}

func (m model) backupsList() []tuikit.PickerItem {
	items := make([]tuikit.PickerItem, 0, len(m.backupRecs)+1)
	// The filename is the TITLE and the "(size, date)" block is the SUFFIX.
	// Only the title is marqueed/truncated when a name is too long, so the
	// parenthetical stays fully visible. Padding the name to one width and the
	// suffix to one width keeps every "(" on the same column.
	maxName := 0
	maxSuffix := 0
	suffixes := make([]string, len(m.backupRecs))
	for i, b := range m.backupRecs {
		if len(b.File) > maxName {
			maxName = len(b.File)
		}
		suffixes[i] = fmt.Sprintf("(%s, %s)", b.Size, b.Date)
		if len(suffixes[i]) > maxSuffix {
			maxSuffix = len(suffixes[i])
		}
	}
	for i, b := range m.backupRecs {
		items = append(items, tuikit.PickerItem{
			Display: fmt.Sprintf("%-*s", maxName, b.File),
			Suffix:  "  " + fmt.Sprintf("%-*s", maxSuffix, suffixes[i]),
			Value:   b.File,
		})
	}
	if len(items) == 0 {
		items = append(items, tuikit.PickerItem{Display: "no backup found in mosquitomarchy-backups/", Value: "", Disabled: true})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	return items
}

// statusView builds the module status text with state dots.
// ── Status screen ───────────────────────────────────────────────────────────
// The Status screen used to be a static list of coloured dots dumped into a
// read-only Info pane, with a blank line between every module: no cursor, no
// per-row `i`, and the dots were the only thing on screen. It is now a real
// PICKER, laid out like Setup/Uninstall: modules grouped under their category
// folder (the backend tells us the category), a cursor you can move, and `i`
// on a module that opens its own detail. The circle is a STATUS dot, not a
// selection checkbox — nothing is ticked here.
//
//   - A row's leading circle is the module's state: ● ok, ◐ partial, ○ missing,
//     · na. It is styled with the theme colours like before, but the colour no
//     longer has to carry the meaning on its own: `i` spells the state out.
//   - `i` (or Enter) on a module shows its FULL detail — the compound state's
//     ":detail" half, e.g. "partial: missing its Omarchy menu row, its SUPER+ALT
//     keybinding" — plus the module id. It does NOT repeat the (long) module
//     description: the title in the list is already the description, and the
//     user asked for the status, not the marketing copy.
func statusDot(state string) string {
	switch state {
	case "ok":
		return tuikit.StyleOK.Render("●")
	case "partial":
		return tuikit.StyleWarn.Render("◐")
	case "missing":
		return tuikit.StyleErr.Render("○")
	default: // na
		return tuikit.StyleMuted.Render("·")
	}
}

// statusLabel renders a module's short label for the status list: the module
// id (NOT the long "what it does" description Setup shows), plus an explicit
// "uninstalled by you" marker when the user excluded it. The long description
// belongs to Setup; Status is about state, and the row stays one clean word.
func statusLabel(s StatusRec) string {
	label := s.Id
	if s.Excluded {
		label += tuikit.StyleMuted.Render("  (uninstalled by you)")
	}
	return label
}

// rebuildStatus rebuilds the Status screen's picker, preserving the cursor and
// restoring the folder help keys, exactly like rebuildSetup.
// rebuildStatus rebuilds the Status picker, preserving the cursor.
//
// EVERY category is opened first, unconditionally. Status is a health
// overview: a collapsed category hides modules the user came to read, and
// "open by default" has to hold on a REBUILD too, not only on first open —
// otherwise a collapse would be undone by the next refresh and the control
// would feel broken. A category the user has since collapsed keeps its state.
// rebuildStatus takes a POINTER receiver on purpose: it has to be able to
// create statusOpen when it is still nil. A value receiver would only seed a
// map belonging to its own copy, and the categories would stay collapsed for
// the caller — the state we were chasing when Status opened with every folder
// shut.
func (m *model) rebuildStatus() navPicker {
	idx := m.statusPicker.Index()
	if m.statusOpen == nil {
		m.statusOpen = map[string]bool{}
	}
	for _, s := range m.statusRecs {
		if s.Category != "" {
			if _, seen := m.statusOpen[s.Category]; !seen {
				m.statusOpen[s.Category] = true
			}
		}
	}
	if _, seen := m.statusOpen["other"]; !seen {
		m.statusOpen["other"] = true
	}
	return newNavPicker("", m.statusTree()).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "info")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
		).
		WithFoldState().
		SelectIndex(idx)
}

// statusCategories returns the module categories in Setup's display order, the
// backend's own CATEGORIES order, so Status is organised exactly like Setup.
// Categories that end up with no module (a folder with nothing installed) are
// dropped — a Status row for an empty category is a dead end.
func (m model) statusCategories() []string {
	seen := map[string]bool{}
	for _, s := range m.statusRecs {
		if s.Category != "" {
			seen[s.Category] = true
		}
	}
	// Reuse the Setup/Uninstall folder order when it is loaded; otherwise fall
	// back to first-seen order so the list is still deterministic.
	order := make([]string, 0, len(seen))
	added := map[string]bool{}
	for _, f := range m.setupFolders {
		if seen[f.Folder] && !added[f.Folder] {
			order = append(order, f.Folder)
			added[f.Folder] = true
		}
	}
	if len(order) == 0 {
		for _, s := range m.statusRecs {
			if s.Category != "" && !added[s.Category] {
				order = append(order, s.Category)
				added[s.Category] = true
			}
		}
	}
	return order
}

// statusTree builds the folder tree of the Status screen. Every category is
// shown OPEN (status is read-only — there is nothing to fold away and the user
// asked for the list to be browsable with a single cursor), and each child is
// a module row.
func (m model) statusTree() []tuikit.PickerItem {
	byCat := map[string][]StatusRec{}
	var loose []StatusRec // modules the backend could not place in a category
	for _, s := range m.statusRecs {
		if s.Category == "" {
			loose = append(loose, s)
			continue
		}
		byCat[s.Category] = append(byCat[s.Category], s)
	}
	cats := m.statusCategories()
	items := make([]tuikit.PickerItem, 0, len(m.statusRecs)+len(cats)+1)
	guard := liveGuardActive()

	// Children are INDENTED, with no "├─"/"└─" tree angles.
	//
	// Those angles were the file-tree convention and they read as a branch
	// hanging from the row above: on a list where a heading is inert and the
	// rows under it are the real content, a "└─" on the last child drew a line
	// back up towards the heading, which made each block look like it belonged
	// to the PREVIOUS category. Indentation alone says "these are under that
	// heading" without implying a connector.
	appendModule := func(s StatusRec) {
		label := statusLabel(s)
		if guard && liveGuardModules[s.Id] {
			label += tuikit.StyleMuted.Render("  [live guard]")
		}
		items = append(items, tuikit.PickerItem{
			Display: "    " + statusDot(s.State) + "  " + label,
			Value:   "status:" + s.Id,
		})
		// A missing/na module stays SELECTABLE (you want `i` on it); only the
		// dot communicates the state.
	}

	// Folders fold like Setup's: a real row, selected normally, with the fold
	// glyph in the cursor slot. They were inert headings, which made them
	// impossible to reach and therefore impossible to collapse.
	appendFolder := func(cat, label string, mods []StatusRec, accent bool) {
		fold := tuikit.FoldExpanded
		if !m.statusOpen[cat] {
			fold = tuikit.FoldCollapsed
		}
		items = append(items, tuikit.PickerItem{
			Display: label,
			Value:   "status-cat:" + cat,
			Accent:  accent,
			Folder:  true,
			Fold:    fold,
		})
		if !m.statusOpen[cat] {
			return
		}
		for _, s := range mods {
			appendModule(s)
		}
	}

	for _, c := range cats {
		mods := byCat[c]
		if len(mods) == 0 {
			continue
		}
		appendFolder(c, m.categoryDisplayLabel(c), mods, c == "mosquito" && m.blinkOn)
	}
	// Modules with no category (the `apps` pseudo-module) go last under
	// "Other" so nothing is ever hidden.
	if len(loose) > 0 {
		appendFolder("other", "Other", loose, false)
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	return items
}

// statusCatOf extracts the category id from a status folder row value
// ("status-cat:<id>"), reporting false for anything else (a module row, Back).
func statusCatOf(v string) (string, bool) {
	if strings.HasPrefix(v, "status-cat:") {
		return strings.TrimPrefix(v, "status-cat:"), true
	}
	return "", false
}

// categoryDisplayLabel turns a category id into the human label the backend
// published for it (Setup's own folder label), falling back to the id when the
// tree has not been loaded yet. Keeps Status headers identical to Setup's.
func (m model) categoryDisplayLabel(id string) string {
	for _, f := range m.setupFolders {
		if f.Folder == id {
			return f.Label
		}
	}
	return id
}

// statusDetail is the `i`/Enter text for ONE module: its id and its pure
// status (state word + the ":detail" half when there is one). No module
// description — the list row is already the module's name.
func (m model) statusDetail(id string) string {
	for _, s := range m.statusRecs {
		if s.Id != id {
			continue
		}
		var b strings.Builder
		b.WriteString(tuikit.StyleHeader.Render(id) + "\n\n")
		state := s.State
		if s.Excluded {
			state += "  (uninstalled by you)"
		}
		b.WriteString("Status:  " + state + "\n")
		if s.Detail != "" {
			b.WriteString("Detail:  " + s.Detail + "\n")
		}
		if s.Category != "" {
			b.WriteString("Category: " + s.Category + "\n")
		}
		return b.String()
	}
	return "unknown module: " + id
}

// crashNotify reads the crash-notification flag ONCE (cheap bash query) and
// returns its on/off state; the module item's label uses it.
func crashNotify() bool {
	out, err := runQuick("crash-notify", "get")
	if err != nil || len(bytes.TrimSpace(out)) == 0 {
		return true // default ON
	}
	var v struct {
		CrashNotify bool `json:"crashNotify"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
		return true
	}
	return v.CrashNotify
}

// crashNotifyValue is the option's stable identity, separate from its label so
// the label can change with the state without the handler losing the row.
const crashNotifyValue = "toggle-crash-notify"

func crashNotifyLabel(on bool) string {
	if on {
		return "mosquitOmarchy crash toasts (AI diagnosis only): on"
	}
	return "mosquitOmarchy crash toasts (AI diagnosis only): off"
}

// settingsItems2 backs the TOP-LEVEL Settings screen (before Close).
//
// The setting is a tuikit ToggleSpec, so the row follows the kit's rule for
// settings: it shows the state it is moving to the instant it is chosen, and
// the write happens after. It used to be a plain row whose label was rebuilt
// by shelling out to the backend — the write ran first, synchronously, and the
// new label only appeared once the subprocess was done, so flipping it froze
// the whole TUI for the duration and looked like nothing had happened.
// ── Extras → Cleanup temporary files ───────────────────────────────────────
// The order is deliberate: mosquitOmarchy's own leftovers first (its cache and
// list caches), then the biggest APM clean (quarantine), then APM log/fix
// repairs, then the opt-in drive-letter cleanup, then the other apps. The
// backend receives the ids in this same order and reports them top-down.
var cleanupOrder = []string{
	"setup-cache",
	"lists-cache",
	"apm-quarantine",
	"apm-inconsistencies",
	"apm-drives",
	"apm-prefix-temps",
	"vm-cache",
	"move-als",
	"mixbay-history",
}

var cleanupLabels = map[string]string{
	"setup-cache":         "mosquitOmarchy setup cache (interrupted installs, stray build file)",
	"lists-cache":         "TUI query cache (setup/uninstall, status, plugin lists)",
	"apm-quarantine":      "APM: quarantine (parked uninstalled files)",
	"apm-inconsistencies": "APM: inconsistencies (plugin log / orphan fixes)",
	"apm-drives":          "APM: redundant Wine drive letters",
	"apm-prefix-temps":    "APM: wine prefix temp folders",
	"vm-cache":            "VM cache (incomplete ISO / temp files)",
	"move-als":            "Move Manager: ALS working folder",
	"mixbay-history":      "Mixbay: connection history",
}

// cleanupDriveWarning is the persistent orange line under the Cleanup list,
// same role as the Full-restore notice: the one option here can invalidate a
// registry reference.
const cleanupDriveWarning = "! APM: drive letters only remove duplicate mappings; prefix temps are deleted permanently (not quarantined), and busy prefixes are skipped."

func defaultCleanupOpts() map[string]bool {
	opts := make(map[string]bool, len(cleanupOrder))
	for _, id := range cleanupOrder {
		opts[id] = true
	}
	// Off by default: one can break a stored reference, the other deletes
	// temp files permanently instead of quarantining them.
	opts["apm-drives"] = false
	opts["apm-prefix-temps"] = false
	return opts
}

func cleanupDisplay(id string, on bool) string {
	state := "off"
	if on {
		state = "on"
	}
	return cleanupLabels[id] + " : " + state
}

func humanBytes(n int64) string {
	if n < 0 {
		n = 0
	}
	switch {
	case n >= 1<<30:
		return fmt.Sprintf("%.1f GB", float64(n)/(1<<30))
	case n >= 1<<20:
		return fmt.Sprintf("%.1f MB", float64(n)/(1<<20))
	case n >= 1024:
		return fmt.Sprintf("%.0f KB", float64(n)/1024)
	default:
		return fmt.Sprintf("%d B", n)
	}
}

func (m model) rebuildCleanup() navPicker {
	if m.cleanupOpts == nil {
		m.cleanupOpts = defaultCleanupOpts()
	}
	items := make([]tuikit.PickerItem, 0, len(cleanupOrder)+2)
	for _, id := range cleanupOrder {
		on := m.cleanupOpts[id]
		label := cleanupLabels[id]
		items = append(items, tuikit.PickerItem{
			Value:   "cleanup:" + id,
			Display: cleanupDisplay(id, on),
			Toggle: &tuikit.ToggleSpec{
				On:    label + " : on",
				Off:   label + " : off",
				Value: on,
			},
		})
	}
	items = append(items,
		tuikit.PickerItem{Display: "Cleanup now!", Value: "run", Engage: true},
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
	return newNavPicker("Cleanup:", items).SetSize(m.contentSize()).
		SetHelpKeys(key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")))
}

func (m model) selectedCleanupIDs() []string {
	ids := make([]string, 0, len(cleanupOrder))
	for _, id := range cleanupOrder {
		if m.cleanupOpts[id] {
			ids = append(ids, id)
		}
	}
	return ids
}

func (m model) settingsItems2() []tuikit.PickerItem {
	return []tuikit.PickerItem{
		{
			Value:   crashNotifyValue,
			Display: crashNotifyLabel(m.crashNotify),
			Toggle: &tuikit.ToggleSpec{
				On:    crashNotifyLabel(true),
				Off:   crashNotifyLabel(false),
				Value: m.crashNotify,
			},
		},
		{Display: "Web app browser", Value: "webapp-browser"},
		{Display: "Cleanup temporary files", Value: "cleanup"},
		{Display: "Addons", Value: "addons", Engage: true},
		{Display: "Back", Value: "back"},
	}
}

// rebuildWebappBrowsers turns the backend listing into the picker rows. The
// browser already in use carries the accent badge, so one glance answers
// "which one do the web apps use now?".
func (m model) rebuildWebappBrowsers() navPicker {
	items := make([]tuikit.PickerItem, 0, len(m.webappBrowsers)+1)
	cur := ""
	for _, b := range m.webappBrowsers {
		it := tuikit.PickerItem{Display: b.Label, Value: b.ID}
		if b.Current {
			it.Badge = "●"
			cur = b.ID
		}
		items = append(items, it)
	}
	if len(m.webappBrowsers) == 0 {
		// An empty list would look like a broken screen; say why it is empty.
		// Enter on it behaves like Back.
		items = []tuikit.PickerItem{{Display: "No Chromium-based browser installed", Value: "back"}}
	} else {
		items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	}
	return newNavPicker("Web app browser:", items).SetSize(m.contentSize()).SelectValue(cur)
}

// extrasHelpKeys keeps the Extras legend identical to every other settings
// screen in the mosquitOmarchy TUIs.
func extrasHelpKeys() []key.Binding {
	return []key.Binding{
		key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
	}
}

func backupItems(items []tuikit.PickerItem) []tuikit.PickerItem { return items }

// applyMenuEntries folds a fetch result into the model: it re-seeds the tick
// baseline from what the menu file really contains, then rebuilds both the
// entries screen and the Setup folder that lists them.
//
// The baseline must be re-seeded on EVERY fetch, never only for names we have
// not seen: a fetch happens when Setup opens and again right after an apply,
// and the second one is where the old rule broke the screen — after stripping
// an entry the backend correctly said absent, but the baseline still said
// present because the name was already known, so ticking it again produced
// checked == orig and Enter answered "no changes to apply" for a restore the
// user had genuinely asked for.
//
// DEFAULT = what is installed right now. The picker applies a DELTA, so with
// everything unticked as the default only the ticked rows ever differed and
// Enter could only ever restore: the strip half of the screen was dead code.
func (m model) applyMenuEntries(me menuEntriesMsg) model {
	if me.err != nil {
		m.toast, _ = m.toast.SetErr(me.err.Error())
		m.menuEntriesLoaded = true
		return m
	}
	if len(me.rows) > 0 {
		m.menuEntries = me.rows
	}
	m.menuEntriesLoaded = true
	if m.menuEntryChecked == nil {
		m.menuEntryChecked, m.menuEntryOrig = map[string]bool{}, map[string]bool{}
	}
	for _, e := range m.menuEntries {
		m.menuEntryChecked[e.Name] = e.Present
		m.menuEntryOrig[e.Name] = e.Present
	}
	m.menuEntriesPicker = m.rebuildMenuEntriesPicker()
	// The Setup page shows them under their folder, so it has to be rebuilt
	// too or the folder keeps the list it had before the fetch.
	if m.top() == scrSetup {
		m.setupPicker = m.rebuildSetup()
	}
	return m
}

// rebuildMenuEntriesPicker renders the "Menu entries" cleaner: a tick mark =
// the marked menu block is present in the Omarchy menu. Tab/x toggle,
// Enter applies the delta (strip/restore via the backend).
func (m model) rebuildMenuEntriesPicker() navPicker {
	// rows
	items := make([]tuikit.PickerItem, 0, len(m.menuEntries)+1)
	prev := m.menuEntriesPicker.SelectedValue()
	if !m.menuEntriesLoaded {
		// Distinguishes "still fetching" and "the backend found nothing"
		// from "loaded fine": without it both cases render a lone "Back"
		// row, which is what made the screen look simply broken.
		items = append(items, tuikit.PickerItem{Display: "loading…", Value: "", Disabled: true})
	}
	for _, e := range m.menuEntries {
		// The tick is the DESIRED state (what Enter will apply) and the word is
		// the CURRENT one. They used to be the same field, so ticking an absent
		// entry made it announce itself as "installed" before anything ran.
		// The dot IS the state: ● = will be in the menu when you press Enter,
		// ○ = will be removed. The word "(installed)" used to sit beside every
		// row and only restated what the dot already said, at the cost of
		// doubling the width of the line. An entry that is currently absent
		// but ticked now (a pending restore) still reads correctly, because
		// the dot shows the DESIRED state, not the current one.
		tick := "○"
		if m.menuEntryChecked[e.Name] {
			tick = "●"
		}
		// Badge, not inline: rows are centered, so a tick baked into Display
		// gave every line a different width and none of them a shared start
		// column. Same rule as the preinstalls rows.
		items = append(items, tuikit.PickerItem{
			Display: e.Label,
			Badge:   tick,
			Value:   "mentry:" + e.Name,
		})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	p := newNavPicker("Menu entries — tick = keep in the Omarchy menu (Enter/l applies the change):", items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "apply")),
		)
	// Keep the row the user is on when this is a toggle repaint. Resetting to
	// 0 meant tab/x was not a toggle you could repeat down the list: every
	// press jumped you back to the top.
	return p.KeepCursor(prev)
}
