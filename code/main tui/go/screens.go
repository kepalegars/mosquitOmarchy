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

type firstRunMsg struct{}

type abletonUninstallMsg struct{ err error }

type abletonInstallMsg struct{ err error }

func shortcutMarkerPath() string {
	return filepath.Join(os.Getenv("HOME"), ".local/state/mosquitomarchy/shortcut-prompted")
}

func firstRunCmd() tea.Cmd {
	return func() tea.Msg {
		if _, err := os.Stat(shortcutMarkerPath()); err == nil {
			return nil
		}
		if launcherShortcutPresent() && launcherMenuEntryPresent() {
			markShortcutPrompted("present")
			return nil
		}
		return firstRunMsg{}
	}
}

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

func markShortcutPrompted(state string) {
	_ = os.MkdirAll(filepath.Dir(shortcutMarkerPath()), 0o755)
	_ = os.WriteFile(shortcutMarkerPath(), []byte(state+"\n"), 0o644)
}

type blinkMsg struct{}

const blinkInterval = 600 * time.Millisecond

func blinkCmd() tea.Cmd {
	return tea.Tick(blinkInterval, func(time.Time) tea.Msg { return blinkMsg{} })
}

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
	if m.deferred != nil {
		cmd = tea.Batch(cmd, m.deferred.Cmd)
		m.deferred = nil
	}
	if wasMain != (m.top() == scrMain) && m.top() == scrMain {
		cmd = tea.Batch(cmd, fetchUpdateCheckCmd(), fetchHealthCmd())
	}
	return m, cmd
}

func (m model) update(msg tea.Msg) (model, tea.Cmd) {
	switch msg := msg.(type) {
	case abletonUninstallMsg:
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
			if m.top() == scrWorking && !m.runner.Done() {
				return m.askCancelRun()
			}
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
		switch m.top() {
		case scrSetup:
			if m.treeLoading {
				return m, tea.Batch(blinkCmd(), acmd)
			}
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
				m.installStageQueue = nil
				if strings.Contains(out, "\"error\":\"elevation_failed\"") {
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
				m.pendingAction = ""
				m.replace(scrMain)
				return m, tea.Batch(fetchStatusCmd(), fetchHealthCmd())
			}
			if len(m.installStageQueue) > 0 {
				return m.runNextInstallStage()
			}
			wasApplyOrUninstall := m.pendingAction == "apply" || m.pendingAction == "uninstall"
			wasQuickCatalog := m.pendingAction == "quick-fixes" || m.pendingAction == "quick-tweaks"
			if m.pendingAction == "heal" {
				m.healthItems = nil
				m.healthChecked = map[string]bool{}
				m.mainPicker = m.rebuildMainMenu()
				m.healthPicker = m.rebuildHealth()
				m.deferCmd(fetchHealthCmd())
			}
			if wasApplyOrUninstall {
				m.selected = map[string]bool{}
				m.deferCmd(fetchAIRemovedCmd())
				if m.top() == scrSetupCat {
					m.setupCatPicker = m.rebuildSetupCat()
				} else if m.top() == scrSetup {
					m.setupPicker = m.rebuildSetup()
				}
			}
			if wasQuickCatalog {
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
			if m.pendingAction == "update-repo" || wantsSelfRebuild(m.pendingAction, m.pendingArgs) {
				m.pendingAction = "update-reboot"
				m.pendingMsg = m.workFinishedText(false) + " — the manager rebuilds on next launch.\n\nRestart now for the new version, or see the log first?"
				m.pendingNo = "See log"
				m.pendingYes = "Restart"
				m.push(scrConfirm)
				m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).FocusYes()
				return m, nil
			}
			writeRunLog(m.workingLabel, out)
			m.pendingAction = "run-done-log"
			m.pendingMsg = m.workFinishedText(false) + ".\n\nView the full log, or go back?"
			m.pendingNo = "Back"
			m.pendingYes = "See log"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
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
				m.themeCreated = m.themePendingName
				m.themeLog = defaultThemeLog()
				m.pendingAction = ""
				m.themeDonePicker = m.rebuildThemeDone()
				m.replace(scrThemeDone)
				return m, nil
			}
			if m.pendingAction == "uninstall" {
				keys := m.kbCheckedKeys()
				if len(keys) > 0 {
					m.kbSel = map[string]bool{}
					m.pendingAction = "kb-remove"
					return m.startWorking("Removing the selected keybindings", workingArgs("kb-remove", keys)...)
				}
			}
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
		if m.top() != scrThemeImage {
			return m, nil
		}
		m = m.themeImagesArrived(msg)
		return m, nil

	case themeCreateMsg:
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
			return m, nil
		}
		if msg.err != nil {
			m.toast, _ = m.toast.SetErr("could not read the backup: " + msg.err.Error())
			if m.top() == scrPassphrase {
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
			return m, nil
		}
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
				m.statusPicker = m.rebuildStatus()
			}
		case "fixes":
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
			m.reinstallMode, m.reinstallPending, m.reinstallMods = false, false, nil
			m.mainPicker = m.rebuildMainMenu()
			m.preselectUpdate()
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
		if msg.path == "" {
			return m, nil
		}
		m.themeDir = msg.dir
		m.themeImage = filepath.Base(msg.path)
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
			if msg.Value != "back" {
				m.toggleHealth(msg.Value)
			}
			m.healthPicker = m.rebuildHealth()
		case scrSetup:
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
			if m.quickFixChecked == nil {
				m.quickFixChecked = map[string]bool{}
			}
			if _, id, ok := tuikit.TreeSplit(msg.Value); ok {
				m.quickFixChecked[id] = !m.quickFixChecked[id]
				m.quickFixPicker = m.rebuildQuickFixes()
			}
			return m, nil
		case scrMenuEntries:
			if m.menuEntryChecked != nil {
				name := strings.TrimPrefix(msg.Value, "mentry:")
				if name != msg.Value {
					m.menuEntryChecked[name] = !m.menuEntryChecked[name]
					m.menuEntriesPicker = m.rebuildMenuEntriesPicker()
				}
			}
		}
		return m, nil

	case tuikit.PickerSortMsg:
		switch m.top() {
		case scrSetup:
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
				if msg.Dir > 0 {
					m.quickFixesOpen[id] = true
				} else if !focusOnly {
					m.quickFixesOpen[id] = false
				}
				m.quickFixPicker = m.rebuildQuickFixes().KeepCursor(fv)
			}
		case scrStatus:
			if fv, focusOnly, inTree := tuikit.TreeFoldIntent(m.statusPicker.Items(), m.statusPicker.SelectedValue()); inTree {
				id := strings.TrimPrefix(fv, "status-cat:")
				if msg.Dir > 0 {
					m.statusOpen[id] = true
				} else if !focusOnly {
					m.statusOpen[id] = false
				}
				m.statusPicker = m.rebuildStatus().KeepCursor(fv)
			}
		case scrBackupOptions:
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
				m.pop()
				return m, nil
			}
			if msg.Extra || (msg.Yes && pageOnly) {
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
			state := "skipped"
			if !msg.Canceled && msg.Yes {
				state = "accepted"
			}
			m.shortcutSkipped = state == "skipped"
			markShortcutPrompted(state)
		}
		if m.reaperRunning && !msg.Canceled && (msg.Yes || msg.Extra) && (m.pendingAction == "reaper-custom-config" || m.pendingAction == "reaper-custom-config-revert") {
			m.reaperRetryAsked = true
			return m, fetchReaperRunningCmd()
		}
		m.pop()
		if m.cancelRunAsking {
			m.cancelRunAsking = false
			if !msg.Canceled && msg.Yes {
				m.runCanceled = true
				m.runner.Cancel()
			}
			return m, nil
		}
		if m.pendingAction == "reaper-custom-config-revert" {
			if msg.Canceled || !msg.Yes {
				m.pendingAction = ""
				return m, nil
			}
			m.pendingAction = ""
			return m.startWorking("Restoring the REAPER config",
				workingArgs("reaper-custom-config-revert", nil)...)
		}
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
				return m.openRestoreOptions()
			}
			if m.pendingAction == "update-reboot" {
				if msg.Canceled {
					return m, nil
				}
				m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
				m.push(scrInfo)
				return m, nil
			}
			if m.pendingAction == "quick-fixes" {
				return m, nil
			}
			if m.pendingAction == "kb-reload-ask" {
				return m, fetchKbCmd()
			}
			if m.pendingAction == "preinstalls-remove" || m.pendingAction == "preinstalls-install" {
				m.pendingInstallPlan = nil
				m.uninstallWait, m.uninstallMsg = nil, ""
				m.pendingArgs = nil
				m.pendingAction = ""
				m.toast, _ = m.toast.SetWarn("nothing changed")
				return m, nil
			}
			if strings.HasPrefix(m.pendingAction, "ableton-") {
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
			name := m.themePendingName
			m.nav = []screen{scrMain}
			m.themeDonePicker = m.rebuildThemeDone()
			return m.startWorking("Creating the theme",
				workingArgs("theme-create", []string{m.themeDir, m.themeImage, name, "no"})...)
		case "quick-repairs":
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
			ids := m.pendingFixIDs
			m.pendingFixIDs = nil
			return m.startWorking("Applying quick fixes", workingArgs("fixes-run", ids)...)
		case "cleanup":
			ids := append([]string{}, m.pendingArgs...)
			m.pendingArgs = nil
			return m.startWorking("Cleaning temporary files",
				workingArgs("cleanup", []string{strings.Join(ids, ",")})...)
		case "quick-tweaks":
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
			return m, preinstallsRemoveCmd(m.pendingArgs)
		case "preinstalls-install":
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
			return m, fetchMissingAssetsCmd(m.pendingArgs)
		case "update":
			return m.startWorking("Re-applying modules", workingArgs("update", m.pendingArgs)...)
		case "menu-entries":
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
			m.abletonLogReturn = m.pendingAction
			m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
			m.push(scrInfo)
			return m, nil
		case "elevation-failed", "run-errors", "run-done-log":
			m.info = tuikit.NewLogInfo(m.lastOutput).SetSize(m.contentSize()).ScrollToRecap()
			m.push(scrInfo)
			return m, nil
		case "update-reboot":
			m.restart = true
			m.quit = true
			return m, tea.Quit
		}
		return m, nil

	case tuikit.InputResultMsg:
		if m.top() == scrThemeInput {
			if msg.Canceled {
				m.pop()
				return m, nil
			}
			return m.themeInputDone(msg.Value)
		}
		if m.top() == scrThemeName {
			if msg.Canceled {
				m.pop()
				return m, nil
			}
			name := strings.TrimSpace(msg.Value)
			if name == "" {
				m.toast, _ = m.toast.SetWarn("a theme needs a name")
				return m, nil
			}
			m.themePendingName = name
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
		if msg.Err != nil {
			m.toast, _ = m.toast.SetErr("copy failed: " + msg.Err.Error())
			return m, nil
		}
		m.toast, _ = m.toast.SetOK(fmt.Sprintf("log copied to the clipboard (%d bytes)", msg.Bytes))
		return m, nil

	case tuikit.InfoDismissedMsg:
		if m.top() == scrInfo {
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
			m.healthItems = nil
			m.healthLoaded = true
			m.healthPicker = m.rebuildHealth()
			m.mainPicker = m.rebuildMainMenu()
			return m, nil
		}
		m.healthItems = msg.items
		m.healthLoaded = true
		m.healthChecked = map[string]bool{}
		for _, it := range msg.items {
			if !it.Manual {
				m.healthChecked[it.ID] = true
			}
		}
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
			m.toast, _ = m.toast.SetErr(fmt.Sprintf("%s is bound in %s after our block — edit that config instead", msg.combo, msg.where))
			return m.resumeKeyEntry()
		}
		return m.askBind(msg.combo, msg.taken, msg.where)

	case patchSecretMsg:
		var want []PatchRec
		for _, it := range msg.items {
			if msg.remove && !it.Applied {
				continue
			}
			want = append(want, it)
		}
		if len(want) == 0 {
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

	var cmd tea.Cmd
	switch m.top() {
	case scrMain:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			m.info = tuikit.NewInfo(m.homePageInfo()).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		m.mainPicker, cmd = m.mainPicker.Update(msg)
	case scrStatus:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "esc", "h", "q":
				m.pop()
				return m, nil
			case "right", "left", "enter":
				v := m.statusPicker.SelectedValue()
				if km.String() == "enter" && v == "back" {
					m.pop()
					return m, nil
				}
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
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
				if m.filterOpen {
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
			if km, ok := msg.(tea.KeyMsg); ok {
				switch {
				case km.String() == "backspace" && m.filterText != "":
					r := []rune(m.filterText)
					m.filterText = string(r[:len(r)-1])
					m.setupPicker = m.rebuildSetup()
					return m, nil
				case km.String() == "backspace":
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
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F", "/":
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
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		m.menuEntriesPicker, cmd = m.menuEntriesPicker.Update(msg)
	case scrQuickFixes:
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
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
		m.themeFolderPicker, cmd = m.themeFolderPicker.Update(msg)
	case scrThemeUninstall:
		if tl, ok := msg.(tuikit.PickerToggleMsg); ok {
			m.toggleThemeTick(tl.Value)
			m.themeUninstallPicker = m.rebuildThemeUninstall()
			return m, nil
		}
		if _, ok := msg.(tuikit.PickerResultMsg); ok {
			return m, nil
		}
		var cmd tea.Cmd
		m.themeUninstallPicker, cmd = m.themeUninstallPicker.Update(msg)
		return m, cmd

	case scrThemeRestore:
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
		m.themeInput, cmd = m.themeInput.Update(msg)
	case scrInfo:
		m.info, cmd = m.info.Update(msg)
	case scrWorking:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "esc", "backspace", "h", "q", "enter", "l":
				if m.runner.Done() {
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

func isAbletonKey(k string) bool {
	return k == "ableton" || k == "ableton-wires-wl" || k == "ableton-wires-x11" || k == "ableton-native"
}

func abletonScript(key string) string {
	sub, name := "wires", "setup-ableton-wires.sh"
	if key == "ableton-native" {
		sub, name = "native", "setup-ableton-native.sh"
	}
	return filepath.Join(repoRoot(), "code/modules/Apps/ableton", sub, name)
}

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

type installStage struct {
	kind string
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

const quickFixesFolder = "fixes"

const quickTweaksFolder = "tweaks"

func (m model) isQuickFixKey(key string) bool {
	for _, f := range m.quickFixes {
		if f.Key == key {
			return true
		}
	}
	for _, it := range m.setupItems {
		if it.Folder == quickFixesFolder && it.Key == key {
			return true
		}
	}
	return false
}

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

func (m model) openQuickFixes() (tea.Model, tea.Cmd) {
	m.push(scrQuickFixes)
	m.quickFixChecked = map[string]bool{}
	m.quickFixesOpen = map[string]bool{}
	m.quickFixPicker = newNavPicker("", []tuikit.PickerItem{{Display: "loading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
	return m, fetchFixesCmd()
}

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

func (m model) checkedQuickFixes() []string {
	var out []string
	for _, f := range m.quickFixes {
		if m.quickFixChecked[f.Key] {
			out = append(out, f.Key)
		}
	}
	return out
}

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
		if m.top() == scrMain {
			return m.closeConfirm()
		}
		m.pop()
		switch m.top() {
		case scrSetup:
			m.setupPicker = m.rebuildSetup()
		case scrBackup:
			was := m.backupPicker.SelectedValue()
			m.backupPicker = newNavPicker("", backupActions()).SetSize(m.contentSize())
			m.backupPicker = m.backupPicker.KeepCursor(was)
		case scrBackupOptions:
			m.backupOptPicker = m.rebuildBackupOptions()
		case scrRestoreOptions:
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
			m.menuEntryChecked = map[string]bool{}
			m.menuEntryOrig = map[string]bool{}
			m.menuEntries = nil
			m.menuEntriesLoaded = false
			return m, tea.Batch(fetchTreeCmd("setup"), blinkCmd(), fetchMenuEntriesCmd(), fetchAIRemovedCmd())
		case "uninstall":
			m.treeMode = "uninstall"
			m.selected = map[string]bool{}
			m.folderOpen = map[string]bool{}
			m.filterText = ""
			m.push(scrSetup)
			m.treeLoading = true
			m.setupPicker = loadingTreePicker(m)
			return m, tea.Batch(fetchTreeCmd("uninstall-tree"), blinkCmd(), fetchAIRemovedCmd())
		case "keybindings":
			m.push(scrKB)
			m.kbPicker = m.rebuildKB()
			return m, nil
		case "theme":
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
			m.healthItems = nil
			m.healthChecked = map[string]bool{}
			m.healthChecking = true
			return m, fetchHealthCmd()
		case "backup":
			m.push(scrBackup)
			m.backupPicker = newNavPicker("", backupActions()).SetSize(m.contentSize())
			return m, nil
		case "settings":
			m.push(scrSettings)
			m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize()).SetHelpKeys(extrasHelpKeys()...)
			if !m.crashNotifyLoaded {
				return m, fetchCrashNotifyCmd()
			}
			return m, nil
		case "close":
			return m.closeConfirm()
		}

	case scrQuickFixes:
		if strings.HasPrefix(res.Value, tuikit.TreeFolderPrefix) {
			return m, nil
		}
		if !strings.HasPrefix(res.Value, tuikit.TreeItemPrefix) {
			return m, nil
		}
		ids := m.checkedQuickFixes()
		if len(ids) == 0 {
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
		if m.filterText != "" && strings.HasPrefix(res.Value, "item:") {
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
			return m.confirmInstallSelection()
		}
		if res.Value == "updates" {
			m.push(scrUpdate)
			m.updatePicker = m.rebuildUpdate()
			return m, fetchUpdateCheckCmd()
		}
		if res.Value == "back" {
			m.pop()
			return m, nil
		}
		if res.Value == tuikit.TreeValue(tuikit.TreeFolderPrefix, menuEntriesFolder) {
			m.push(scrMenuEntries)
			m.menuEntryChecked = map[string]bool{}
			m.menuEntryOrig = map[string]bool{}
			m.menuEntries = nil
			m.menuEntriesLoaded = false
			return m, fetchMenuEntriesCmd()
		}
		if _, key := splitSetupValue(res.Value); key != "" && (m.isQuickFixKey(key) || m.isTweakKey(key)) {
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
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
			if m.treeMode == "uninstall" {
				return m.confirmUninstallSelection()
			}
			folder := strings.TrimPrefix(res.Value, tuikit.TreeFolderPrefix)
			if folder == quickFixesFolder || folder == quickTweaksFolder {
				return m, nil
			}
			return m.confirmInstallSelection()
		}
		if strings.HasPrefix(res.Value, tuikit.TreeItemPrefix) {
			v := res.Value
			if _, key := splitSetupValue(v); strings.HasPrefix(key, "preinstall:") {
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
		return m, nil

	case scrSetupCat:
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
			m.pendingAction = "update-repo"
			m.pendingMsg = "Update mosquitOmarchy?\n\nThe local scripts repo is fast-forwarded to the GitHub version, and the setup script re-runs so the fresh scripts are the ones in use."
			m.pendingNo = "Cancel"
			m.pendingYes = "Update"
			m.push(scrConfirm)
			m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
			return m, nil
		case "reinstall":
			m.reinstallPending = true
			return m, fetchStatusCmd()
		case "update-modules":
			m.pendingAction = "update-modules"
			ver := m.updateRec.RepoVersion
			if ver == "" {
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
		return m, fetchKbCheckCmd(res.Value)

	case scrSettings:
		switch res.Value {
		case "back":
			m.pop()
		case "cleanup":
			m.push(scrCleanup)
			m.cleanupPicker = m.rebuildCleanup()
		case "webapp-browser":
			m.push(scrWebappBrowser)
			m.webappPicker = m.rebuildWebappBrowsers()
			return m, fetchWebappBrowsersCmd()
		case "addons":
			m.push(scrAddons)
			m.filterOpen = false
			m.filterText = ""
			m.addonsOpen = map[string]bool{}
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
		m.filterOpen = false
		m.filterText = ""
		m.pop()
		m.backupOptPicker = m.rebuildBackupOptions()
		return m, nil

	case scrRestoreApps:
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
		return m.themePicked(m.top(), res)
	case scrThemeUninstall:
		if res.Canceled || res.Value == "back" {
			m.pop()
			return m, nil
		}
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

const reaperAddonsMissingText = "sws & reapack are neither in downloads nor in sws-2.14.0.7-Linux-x86_64.tar.xz"

const reaperRunningText = "REAPER is open — close it before applying the config, then press Retry."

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

func reaperConfigPrompt(missingAddons, running bool) string {
	return reaperConfigHead(missingAddons, running) + "\n\n" + strings.Join(reaperConfigLines(), "\n")
}

func (m model) reaperConfirm(missingAddons, running bool) tuikit.Confirm {
	if running {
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

func (m model) workElapsed() time.Duration {
	if m.workStart.IsZero() {
		return 0
	}
	return time.Since(m.workStart)
}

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

func workingArgs(sub string, args []string) []string {
	out := make([]string, 0, len(args)+1)
	out = append(out, sub)
	out = append(out, args...)
	return out
}

func (m model) startUninstall(keys []string, prompt string) (model, tea.Cmd) {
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

func indexOfString(ss []string, want string) int {
	for i, s := range ss {
		if s == want {
			return i
		}
	}
	return -1
}

func indexOfAbleton(ss []string) int {
	for i, s := range ss {
		if isAbletonKey(s) {
			return i
		}
	}
	return -1
}

func (m model) runAbletonUninstall(key string) (model, tea.Cmd) {
	m.pendingAction = ""
	c, logPath := abletonInteractiveCommand(key, "--uninstall")
	m.abletonLogFile = logPath
	m.abletonLogSince = time.Now()
	return m, tea.ExecProcess(c, func(err error) tea.Msg {
		return abletonUninstallMsg{err: err}
	})
}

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

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'"
}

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

func newestAbletonInstallerLog(since time.Time) (string, string) {
	var dirs []string
	if repo := repoRoot(); repo != "" {
		dirs = append(dirs, filepath.Join(repo, "code/modules/Apps/ableton/wires"))
	}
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

func cleanAbletonLog(raw string) string {
	s := ansi.Strip(raw)
	s = strings.ReplaceAll(s, "\r\n", "\n")
	s = strings.ReplaceAll(s, "\r", "\n")
	lines := strings.Split(s, "\n")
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

func abletonLogText(out string, err error) string {
	if strings.TrimSpace(out) == "" {
		out = "No log captured."
	}
	if err != nil {
		return fmt.Sprintf("# exit: %v\n%s", err, out)
	}
	return out
}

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

const preinstallsFolder = "preinstalls"

func uninstallKey(k string) string {
	k = strings.TrimPrefix(k, tuikit.TreeItemPrefix)
	for _, kind := range []string{"APP ", "TUI ", "WEB ", "PLUG "} {
		if i := strings.Index(k, kind); i >= 0 {
			return k[i:]
		}
	}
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

const removalExplainer = "Stock apps go through `pacman -Rns`, shipped web-app/TUI launchers lose their .desktop (settings stay on disk); modules run their own uninstall."

func preinstallSpaceKeys(entries []string) []string {
	keys := make([]string, len(entries))
	for i, e := range entries {
		keys[i] = "preinstall:" + e
	}
	return keys
}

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

func (m model) preinstallLabel(entry string) string {
	key := "preinstall:" + entry
	for _, it := range m.setupItems {
		if it.Key == key && it.Label != "" {
			return it.Label
		}
	}
	return strings.TrimPrefix(entry, "desktop:")
}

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

func (m model) withRecap(c tuikit.Confirm, lines []string) tuikit.Confirm {
	if len(lines) == 0 {
		return c
	}
	return c.SetList("", lines, m.recapRows())
}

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
	m.confirm = m.withRecap(tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes).SetFocus(0),
		m.selectionLines(mods, pkgs))
	return m, cmd
}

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

func (m *model) learnAssets() {
	for _, it := range m.setupItems {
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
		m.pendingInstallPlan = plan
		return m.confirmPreinstallInstall(pre)
	}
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

func (m model) confirmUninstallSelection() (model, tea.Cmd) {
	keys := dedupeAudioBundle(m.allSelectedKeys())
	if len(keys) == 0 {
		m.toast, _ = m.toast.SetWarn("nothing selected — press tab to select items")
		return m, nil
	}
	return m.startUninstall(keys, fmt.Sprintf("Uninstall %d selected item(s)?", len(keys)))
}

func (m model) resumeInstallPlan() (model, tea.Cmd) {
	plan := m.pendingInstallPlan
	m.pendingInstallPlan = nil
	if len(plan) == 0 {
		return m, nil
	}
	return m.stagedInstall(plan)
}

func (m model) resumeAfterPreinstalls() (model, tea.Cmd) {
	if len(m.uninstallWait) > 0 {
		return m.runUninstallNow()
	}
	if len(m.pendingInstallPlan) > 0 {
		return m.resumeInstallPlan()
	}
	return m, m.refetchTree()
}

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

func (m model) refetchTree() tea.Cmd {
	if m.treeMode == "uninstall" {
		return tea.Batch(fetchTreeCmd("uninstall-tree"), blinkCmd(), fetchAIRemovedCmd())
	}
	return tea.Batch(fetchTreeCmd("setup"), blinkCmd(), fetchAIRemovedCmd())
}

func (m model) resumeUninstall() (model, tea.Cmd) {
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

func (m model) rebuildFilteredSetup() navPicker {
	items := make([]tuikit.PickerItem, 0, 32)
	ft := strings.ToLower(m.filterText)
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
	p := newNavPicker("", items).SetSize(m.contentSize()).
		SetHelpKeys(key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterDesc)))
	return p.KeepCursor(m.setupPicker.SelectedValue())
}

func (m model) homePageInfo() string {
	return homePageInfoFor(m.mainPicker.SelectedValue())
}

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

	pinned := tuikit.RowsWidth(full)
	if uninstall {
		if _, installFull := m.setupRows(false); tuikit.RowsWidth(installFull) > pinned {
			pinned = tuikit.RowsWidth(installFull)
		}
	}

	enterHelp := "install selection"
	if uninstall {
		enterHelp = "uninstall selection"
	}
	np := newNavPicker("", out).SetSize(m.contentSize()).
		SetContentWidth(pinned).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterHelp)),
		).
		WithFoldState().
		KeepCursor(m.setupPicker.SelectedValue()).
		SelectIndex(min(idx, len(out)-1))
	return np
}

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

type setupCategory struct {
	rows   []tuikit.TreeItem
	total  int
	marked int
}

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
			continue
		}
		rest = strings.TrimLeft(rest, " -")
		if rest != "" {
			return rest
		}
	}
	return label
}

func (m model) setupIndex(uninstall bool) map[string]*setupCategory {
	idx := make(map[string]*setupCategory, len(m.setupFolders)+1)
	for _, f := range m.setupFolders {
		idx[f.Folder] = &setupCategory{}
	}
	for i := range m.setupItems {
		it := &m.setupItems[i]
		c := idx[it.Folder]
		if c == nil {
			continue
		}
		v := setupValue(it.Folder, it.Key)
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
		if it.Key == "remove-ai" && !uninstall && !m.aiRemovalLogged() {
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

func (m model) setupRows(uninstall bool) (visible, full []tuikit.PickerItem) {
	idx := m.setupIndex(uninstall)
	full = m.buildSetupRows(uninstall, allFoldersOpen(m), idx)
	visible = visibleSetupRows(full, m.folderOpen)
	return visible, full
}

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
			out = append(out, r)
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

	seen := make(map[string][]tuikit.TreeItem, len(idx))
	for f, c := range idx {
		seen[f] = c.rows
	}

	for _, f := range m.setupFolders {
		if f.Parent != "" {
			continue
		}
		c := idx[f.Folder]
		if c == nil {
			continue
		}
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
		meChildren := make([]tuikit.TreeItem, 0, len(m.menuEntries))
		for _, e := range m.menuEntries {
			meChildren = append(meChildren, tuikit.TreeItem{
				ID:      menuEntriesFolder + ":" + e.Name,
				Label:   e.Label,
				Checked: m.menuEntryChecked[e.Name],
			})
		}
		if _, seen := open[menuEntriesFolder]; !seen {
			open[menuEntriesFolder] = false
		}
		out = append(out, tuikit.BuildFolderTree(
			[]tuikit.TreeFolder{{ID: menuEntriesFolder, Label: "Menu entries", Total: len(meChildren)}},
			map[string][]tuikit.TreeItem{menuEntriesFolder: meChildren},
			open, m.blinkOn)...)
	}
	full := map[string]bool{}
	out = tuikit.WithCategoryMark(out, func(v string) int {
		_, cat, ok := tuikit.TreeSplit(v)
		if !ok {
			return 0
		}
		isFull := false
		if cat == menuEntriesFolder {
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

func (m model) menuEntriesCheckedCount() int {
	n := 0
	for _, e := range m.menuEntries {
		if m.menuEntryChecked[e.Name] {
			n++
		}
	}
	return n
}

func (m model) categorySelectedCount(cat string) int {
	n := 0
	for _, it := range m.setupItemsOf(cat) {
		if m.selected[setupValue(cat, it.Key)] {
			n++
		}
	}
	return n
}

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

func (m model) categorySummary(cat string) string {
	var names []string
	for _, it := range m.setupItemsOf(cat) {
		if m.selected[setupValue(cat, it.Key)] {
			names = append(names, it.Label)
		}
	}
	return strings.Join(names, "\n")
}

func (m model) setupCatLabel() string {
	for _, f := range m.setupFolders {
		if f.Folder == m.setupCat {
			return f.Label
		}
	}
	return m.setupCat
}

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
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("F", "/"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", enterHelp)),
		).
		WithFoldState()
	return p.SelectIndex(idx)
}

func (m model) backupTreeItems() []tuikit.PickerItem {
	return pickerTreeItems(m.backupFolders, m.backupItems, m.backupChecked, m.backupOpen, false, "backup", m.aiRemovalLogged())
}

type deferredCmd struct{ tea.Cmd }

func (m *model) deferCmd(c tea.Cmd) {
	if c == nil {
		return
	}
	m.deferred = &deferredCmd{Cmd: c}
}

func (m model) aiRemovalLogged() bool { return m.aiRemovedKnown && m.aiRemoved }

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

func updateModuleLabel(m model, it ItemRec) string {
	v := it.Version
	if v == "" {
		v = m.updateRec.RepoVersion
	}
	if v != "" {
		return it.Key + " - v" + v
	}
	return it.Key
}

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

	if m.updateRec.RepoUpdate {
		items = append(items, tuikit.PickerItem{
			Display:       "Update mosquitOmarchy (repo + scripts)",
			Value:         "update-repo",
			TrailingBadge: "■",
			Engage:        true,
		})
	}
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
	if len(m.healthItems) != 0 {
		for _, it := range m.healthItems {
			mark := "○"
			if it.Manual {
				mark = "!"
			} else if m.healthChecked[it.ID] {
				mark = "●"
			}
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
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})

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
	if prev == "" {
		return p.selectFirst()
	}
	return p.KeepCursor(prev)
}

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

func (m model) rebuildFilteredBackupApps() navPicker {
	ft := strings.ToLower(m.filterText)
	labelOf := make(map[string]string, len(m.backupFolders))
	for _, f := range m.backupFolders {
		labelOf[f.Folder] = f.Label
	}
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

func restoreModeNotice(mode string) string {
	if mode == "safe" {
		return "! Safe: merges into the current setup — nothing is overwritten and installed apps are skipped; only the ticked sections are added."
	}
	return "! Full: recommended on a fresh install only — it overwrites the settings and content the backup contains."
}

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

func (m model) openRestoreOptions() (model, tea.Cmd) {
	m.pendingAction = ""
	m.restoreOpts = restoreOptsFor(m.restoreManifest)
	m.restoreNotice = restoreModeNotice(m.restoreOpts.Mode)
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

func (m model) beginBackup() (model, tea.Cmd) {
	opts := m.effectiveBackupOpts()
	f, err := os.CreateTemp("", "mosquitomarchy-apps-selected-")
	if err != nil {
		m.toast, _ = m.toast.SetErr(err.Error())
		return m, nil
	}
	fmt.Fprintln(f, "# install.list — written by the mosquitOmarchy TUI (backup)")
	var order []string
	byFolder := map[string][]string{}
	for _, it := range m.backupItems {
		checked := m.backupChecked[setupValue(it.Folder, it.Key)]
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

func statusDot(state string) string {
	switch state {
	case "ok":
		return tuikit.StyleOK.Render("●")
	case "partial":
		return tuikit.StyleWarn.Render("◐")
	case "missing":
		return tuikit.StyleErr.Render("○")
	default:
		return tuikit.StyleMuted.Render("·")
	}
}

func statusLabel(s StatusRec) string {
	label := s.Id
	if s.Excluded {
		label += tuikit.StyleMuted.Render("  (uninstalled by you)")
	}
	return label
}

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

func (m model) statusCategories() []string {
	seen := map[string]bool{}
	for _, s := range m.statusRecs {
		if s.Category != "" {
			seen[s.Category] = true
		}
	}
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

func (m model) statusTree() []tuikit.PickerItem {
	byCat := map[string][]StatusRec{}
	var loose []StatusRec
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

	appendModule := func(s StatusRec) {
		label := statusLabel(s)
		if guard && liveGuardModules[s.Id] {
			label += tuikit.StyleMuted.Render("  [live guard]")
		}
		items = append(items, tuikit.PickerItem{
			Display: "    " + statusDot(s.State) + "  " + label,
			Value:   "status:" + s.Id,
		})
	}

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
	if len(loose) > 0 {
		appendFolder("other", "Other", loose, false)
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	return items
}

func statusCatOf(v string) (string, bool) {
	if strings.HasPrefix(v, "status-cat:") {
		return strings.TrimPrefix(v, "status-cat:"), true
	}
	return "", false
}

func (m model) categoryDisplayLabel(id string) string {
	for _, f := range m.setupFolders {
		if f.Folder == id {
			return f.Label
		}
	}
	return id
}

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

func crashNotify() bool {
	out, err := runQuick("crash-notify", "get")
	if err != nil || len(bytes.TrimSpace(out)) == 0 {
		return true
	}
	var v struct {
		CrashNotify bool `json:"crashNotify"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
		return true
	}
	return v.CrashNotify
}

const crashNotifyValue = "toggle-crash-notify"

func crashNotifyLabel(on bool) string {
	if on {
		return "mosquitOmarchy crash toasts (AI diagnosis only): on"
	}
	return "mosquitOmarchy crash toasts (AI diagnosis only): off"
}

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

const cleanupDriveWarning = "! APM: drive letters only remove duplicate mappings; prefix temps are deleted permanently (not quarantined), and busy prefixes are skipped."

func defaultCleanupOpts() map[string]bool {
	opts := make(map[string]bool, len(cleanupOrder))
	for _, id := range cleanupOrder {
		opts[id] = true
	}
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
		items = []tuikit.PickerItem{{Display: "No Chromium-based browser installed", Value: "back"}}
	} else {
		items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	}
	return newNavPicker("Web app browser:", items).SetSize(m.contentSize()).SelectValue(cur)
}

func extrasHelpKeys() []key.Binding {
	return []key.Binding{
		key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
	}
}

func backupItems(items []tuikit.PickerItem) []tuikit.PickerItem { return items }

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
	if m.top() == scrSetup {
		m.setupPicker = m.rebuildSetup()
	}
	return m
}

func (m model) rebuildMenuEntriesPicker() navPicker {
	items := make([]tuikit.PickerItem, 0, len(m.menuEntries)+1)
	prev := m.menuEntriesPicker.SelectedValue()
	if !m.menuEntriesLoaded {
		items = append(items, tuikit.PickerItem{Display: "loading…", Value: "", Disabled: true})
	}
	for _, e := range m.menuEntries {
		tick := "○"
		if m.menuEntryChecked[e.Name] {
			tick = "●"
		}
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
	return p.KeepCursor(prev)
}
