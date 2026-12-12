package main

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

var appVersion = ""

var contentPolicy = tuikit.ManagerContent

func (m model) setupRowHint(v string) string {
	it := m.setupByValue[v]
	patch := ""
	if it.Patch {
		patch = "p patch · "
	}
	switch _, key := splitSetupValue(v); key {
	case "davinci-resolve":
		if m.treeMode == "uninstall" {
			return patch + "P restore drivers · "
		}
		return patch + "P 780M drivers · "
	case "reaper":
		if m.treeMode == "uninstall" {
			return patch + "P restore config · "
		}
		return patch + "P custom config · "
	case "ableton-wires-wl", "ableton-wires-x11":
		if it.MovePatch {
			if m.treeMode == "uninstall" {
				return patch + "P restore Move · "
			}
			return patch + "P Move patch · "
		}
	case "ableton-native":
		if it.MovePatch {
			if m.treeMode == "uninstall" {
				return patch + "P restore Move · "
			}
			return patch + "P Move (native) · "
		}
	}
	return patch
}

func header(maxW int) string {
	return titleLadder(maxW).Render(maxW, 9)
}

func (m *model) homeBannerReserve() int {
	return m.homeLayout().TitleRows
}

const filterZoneRows = 3

func isSearchScreen(s screen) bool {
	switch s {
	case scrSetup, scrSetupCat, scrAddons, scrBackupApps:
		return true
	}
	return false
}

func (m model) filterBarLine() string {
	if !m.filterOpen {
		return strings.Join([]string{" ", " ", " "}, "\n")
	}
	inner := m.filterText + "▏"
	if m.filterText == "" {
		inner = lipgloss.NewStyle().Foreground(tuikit.ColorDisabled).Render("search")
	}
	fieldW := 44
	if w := m.contentSizeW() - 12; fieldW > w {
		fieldW = w
	}
	if fieldW < 20 {
		fieldW = 20
	}
	inner = lipgloss.NewStyle().Width(fieldW).Align(lipgloss.Center).Render(inner)
	box := lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(tuikit.ColorAccent).
		Foreground(tuikit.ColorAccent).
		Padding(0, 4).
		Render(inner)
	w := m.contentSizeW()
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(box)
}

func (m model) searchBar(hint string) string {
	return m.filterBarLine() + "\n" + tuikit.BottomBar(m.toast.View(), hint, m.contentSizeW())
}

func (m model) View() string {
	if m.quit {
		return ""
	}
	var body, title, bar string
	var version string
	w, _ := m.contentSize()

	cw := w
	barLine := func(hint string) string {
		return tuikit.BottomBar(m.toast.View(), hint, cw)
	}

	m.mainPicker = m.mainPicker.SetSize(m.mainContentSize())
	switch m.top() {
	case scrMain, scrSettings, scrBackupRestore:
		m.pickPicker = m.pickPicker.SetSize(m.contentSize())
	case scrSetup:
		m.setupPicker = m.setupPicker.SetSize(m.contentSize())
	case scrSetupCat:
		m.setupCatPicker = m.setupCatPicker.SetSize(m.contentSize())
	case scrStatus:
		m.statusPicker = m.statusPicker.SetSize(m.contentSize())
	case scrUpdate:
		m.updatePicker = m.updatePicker.SetSize(m.contentSize())
	case scrHealth:
		m.healthPicker = m.healthPicker.SetSize(m.contentSize())
	case scrKB:
		m.kbPicker = m.kbPicker.SetSize(m.contentSize())
	case scrKBList:
		m.kbListPicker = m.kbListPicker.SetSize(m.contentSize())
	case scrKBCat:
		m.kbCatPicker = m.kbCatPicker.SetSize(m.contentSize())
	case scrKBItems:
		m.kbItemPicker = m.kbItemPicker.SetSize(m.contentSize())
	case scrKBKeys, scrKBInput:
		m.kbKeyPicker = m.kbKeyPicker.SetSize(m.contentSize())
	case scrBackup:
		m.backupPicker = m.backupPicker.SetSize(m.contentSize())
	case scrBackupOptions:
		m.backupOptPicker = m.backupOptPicker.SetSize(m.contentSize())
	case scrBackupAppSettings:
		m.backupAppPicker = m.backupAppPicker.SetSize(m.contentSize())
	case scrRestoreOptions:
		m.restorePicker = m.restorePicker.SetSize(m.contentSize())
	case scrRestoreApps:
		m.restoreAppsPicker = m.restoreAppsPicker.SetSize(m.contentSize())
	case scrBackupApps:
		m.backupAppsPicker = m.backupAppsPicker.SetSize(m.contentSize())
	case scrMenuEntries:
		m.menuEntriesPicker = m.menuEntriesPicker.SetSize(m.contentSize())
	case scrThemeFolder:
		m.themeFolderPicker = m.themeFolderPicker.SetSize(m.contentSize())
	case scrThemeImage:
		m.themeImagePicker = m.themeImagePicker.SetSize(m.contentSize())
	case scrThemeDone:
		m.themeDonePicker = m.themeDonePicker.SetSize(m.contentSize())
	}
	m.info = m.info.SetSize(m.contentSize())
	m.runner = m.runner.SetSize(m.contentSize())
	switch m.top() {
	case scrMain:
		if appVersion != "" {
			version = "v" + appVersion
		}
		title = m.homeTitle()
		body = m.mainPicker.View()
		bar = barLine(m.mainPicker.ShortcutsHint())
	case scrStatus:
		title = screenTitle("Status", w)
		body = m.statusPicker.View()
		bar = barLine(m.statusPicker.ShortcutsHint())
	case scrSetup:
		if m.treeMode == "uninstall" {
			title = screenTitle("Uninstall", w)
		} else {
			title = screenTitle("Setup", w)
		}
		body = m.setupPicker.View()
		bar = m.searchBar(m.setupRowHint(m.setupPicker.SelectedValue()) + m.setupPicker.ShortcutsHint())
	case scrSetupCat:
		if m.treeMode == "uninstall" {
			title = screenTitle("Uninstall — "+m.setupCatLabel(), w)
		} else {
			title = screenTitle("Setup — "+m.setupCatLabel(), w)
		}
		body = m.setupCatPicker.View()
		bar = m.searchBar(m.setupRowHint(m.setupCatPicker.SelectedValue()) + m.setupCatPicker.ShortcutsHint())
	case scrUpdate:
		title = screenTitle("Update", w)
		body = m.updateBody()
		bar = barLine(m.updatePicker.ShortcutsHint())
	case scrHealth:
		title = screenTitle("Health check", w)
		body = m.healthPicker.View()
		bar = barLine(m.healthPicker.ShortcutsHint())
	case scrKB:
		title = screenTitle("Keybindings", w)
		body = m.kbPicker.View()
		bar = barLine(m.kbPicker.ShortcutsHint())
	case scrKBList:
		title = screenTitle("Keybindings — managed", w)
		body = m.kbListPicker.View()
		bar = barLine(m.kbListPicker.ShortcutsHint())
	case scrKBCat:
		title = screenTitle("Keybindings — add", w)
		body = m.kbCatPicker.View()
		bar = barLine(m.kbCatPicker.ShortcutsHint())
	case scrKBItems:
		title = screenTitle("Keybindings — add", w)
		body = m.kbItemPicker.View()
		bar = barLine(m.kbItemPicker.ShortcutsHint())
	case scrKBKeys:
		title = screenTitle("Keybindings — pick a key", w)
		body = m.kbKeyPicker.View()
		bar = barLine(m.kbKeyPicker.ShortcutsHint())
	case scrKBInput:
		title = screenTitle("Keybindings — custom command", w)
		body = m.kbInput.View()
		bar = barLine(m.kbInput.ShortcutsHint())
	case scrSettings:
		title = screenTitle("Extras", w)
		body = m.pickPicker.View()
		bar = barLine(m.pickPicker.ShortcutsHint())
	case scrWebappBrowser:
		title = screenTitle("Extras — web app browser", w)
		body = m.webappPicker.View()
		bar = barLine(m.webappPicker.ShortcutsHint())
	case scrAddons:
		title = screenTitle("Addons", w)
		body = m.addonsPicker.View()
		bar = m.searchBar(m.addonsPicker.ShortcutsHint())
	case scrCleanup:
		title = screenTitle("Cleanup temporary files", w)
		body = m.cleanupPicker.View()
		bar = tuikit.BottomBar(tuikit.StyleWarn.Render(cleanupDriveWarning),
			m.cleanupPicker.ShortcutsHint(), cw)
	case scrThemeFolder:
		title = screenTitle("Create a theme from an image", w)
		body = m.themeFolderPicker.View()
		bar = barLine(m.themeFolderPicker.ShortcutsHint())
	case scrThemeImage:
		title = screenTitle("Create a theme from an image", w)
		body = m.themeImagePicker.View()
		bar = barLine(m.themeImagePicker.ShortcutsHint())
	case scrBackupName:
		title = screenTitle("Backup — archive name", w)
		body = m.backupNameInput.View()
		bar = barLine(m.backupNameInput.ShortcutsHint())
	case scrThemeInput:
		title = screenTitle("Create a theme — image folder", w)
		body = m.themeInput.View()
		bar = barLine(m.themeInput.ShortcutsHint())
	case scrThemeName:
		title = screenTitle("Create a theme — name", w)
		body = m.themeInput.View()
		bar = barLine(m.themeInput.ShortcutsHint())
	case scrThemeDone:
		title = screenTitle("Create a theme from an image", w)
		body = m.themeDonePicker.View()
		bar = barLine(m.themeDonePicker.ShortcutsHint())
	case scrThemeUninstall:
		title = screenTitle("Uninstall themes", w)
		body = m.themeUninstallPicker.View()
		bar = barLine(m.themeUninstallPicker.ShortcutsHint())
	case scrThemeRestore:
		title = screenTitle("Restore the stock Omarchy themes", w)
		body = m.themeRestorePicker.View()
		bar = barLine(m.themeRestorePicker.ShortcutsHint())
	case scrBackup:
		title = screenTitle("Backup / Restore", w)
		body = m.backupPicker.View()
		bar = barLine(m.backupPicker.ShortcutsHint())
	case scrMenuEntries:
		title = screenTitle("Menu entries", w)
		me := m.menuEntriesPicker
		if me.Len() == 0 {
			me = m.rebuildMenuEntriesPicker()
		}
		body = me.View()
		bar = barLine(me.ShortcutsHint())
	case scrQuickFixes:
		title = screenTitle("Fixes", w)
		qf := m.quickFixPicker
		if qf.Len() == 0 {
			qf = m.rebuildQuickFixes()
		}
		body = qf.View()
		bar = barLine(qf.ShortcutsHint())
	case scrBackupRestore:
		title = screenTitle("Restore a backup", w)
		body = m.backupPicker.View()
		if m.backupPath != "" {
			body = lipgloss.NewStyle().Width(cw).Align(lipgloss.Left).
				Render(tuikit.StyleMuted.Render(m.backupPath)) + "\n" + body
		}
		bar = barLine(m.backupPicker.ShortcutsHint())
	case scrBackupOptions:
		title = screenTitle("Backup options", w)
		body = m.backupOptPicker.View()
		bar = barLine(m.backupOptPicker.ShortcutsHint())
	case scrBackupAppSettings:
		title = screenTitle("Backup options — app specific settings", w)
		body = m.backupAppPicker.View()
		bar = barLine(m.backupAppPicker.ShortcutsHint())
	case scrRestoreOptions:
		title = screenTitle("Restore options", w)
		body = m.restorePicker.View()
		notify := m.toast.View()
		if m.restoreNotice != "" {
			notify = tuikit.StyleWarn.Render(m.restoreNotice)
		}
		bar = tuikit.BottomBar(notify, m.restorePicker.ShortcutsHint(), cw)
	case scrRestoreApps:
		title = screenTitle("Restore content — packages, themes & tweaks", w)
		body = m.restoreAppsPicker.View()
		bar = m.searchBar(m.restoreAppsPicker.ShortcutsHint())
	case scrBackupApps:
		title = screenTitle("Backup content — packages, themes & tweaks", w)
		body = m.backupAppsPicker.View()
		bar = m.searchBar(m.backupAppsPicker.ShortcutsHint())
	case scrPassphrase:
		title = screenTitle("Passphrase", w)
		body = m.passInput.View()
		bar = barLine(m.passInput.ShortcutsHint())
	case scrConfirm:
		title = ""
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	case scrInfo:
		title = screenTitle("Info", w)
		body = m.info.View()
		bar = barLine(m.info.ShortcutsHint())
	case scrWorking:
		title = screenTitle("Working…", w)
		if m.workOp != "" {
			title = screenTitle(m.workOp+"…", w)
		}
		body = m.runner.View()
		bar = barLine(m.runner.ShortcutsHint())
		if pct, ok := m.downloadPercent(); ok {
			bar = m.downloadBar(pct) + "\n" + bar
		}
	}

	if m.w == 0 || m.h == 0 {
		return title + "\n" + body + "\n" + bar
	}
	return tuikit.FrameScreenVersion(m.w, m.h, title, body, bar, version)
}

func (m model) downloadPercent() (int, bool) {
	if m.top() != scrWorking || m.runner.Done() {
		return 0, false
	}
	return m.runner.Progress()
}

func (m model) downloadBar(pct int) string {
	if pct < 0 {
		pct = 0
	}
	if pct > 100 {
		pct = 100
	}
	inner := m.contentSizeW()
	if inner < 2 {
		inner = 2
	}
	filled := inner * pct / 100
	line := lipgloss.NewStyle().Foreground(tuikit.ColorAccent).Render(strings.Repeat("█", filled)) +
		lipgloss.NewStyle().Foreground(tuikit.ColorDisabled).Render(strings.Repeat("░", inner-filled))
	return lipgloss.NewStyle().Width(m.contentSizeW()).Align(lipgloss.Center).Render(line)
}

func (m *model) homeTitle() string {
	w := m.titleWidth()
	title := m.homeLayout().RenderLadder(w, titleLadder(w))
	return lipgloss.NewStyle().Width(m.w).Align(lipgloss.Center).Render(title)
}

func (m model) updateBody() string {
	var lines []string
	if m.updateRec.RepoUpdate {
		lines = append(lines, tuikit.StyleWarn.Render("● update available!"))
	} else {
		lines = append(lines, tuikit.StyleOK.Render("all scripts are up to date!"))
	}
	if n := len(m.updateRec.Modules); n == 0 {
		lines = append(lines, tuikit.StyleMuted.Render("nothing to re-apply for the installed modules"))
	} else {
		if n == 1 {
			lines = append(lines, tuikit.StyleAccent.Render("● 1 installed module has an update"))
		} else {
			lines = append(lines, tuikit.StyleAccent.Render(fmt.Sprintf("● %d installed modules have updates", n)))
		}
	}
	return lipgloss.JoinVertical(lipgloss.Center,
		lipgloss.NewStyle().Width(m.contentSizeW()).Align(lipgloss.Center).Render(strings.Join(lines, "\n")),
		"",
		m.updatePicker.View(),
	)
}

func screenTitle(text string, maxW int) string {
	return lipgloss.NewStyle().
		Width(maxW).
		Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(text))
}

func (m model) pickPicker2View() string {
	p := m.rebuildMenuEntriesPicker()
	return p.View()
}

func (m model) pickPicker2Hint() string {
	p := m.rebuildMenuEntriesPicker()
	return p.ShortcutsHint()
}
