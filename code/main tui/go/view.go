package main

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

// appVersion is the version of this SCRIPT (the mosquitOmarchy module), shown
// top-left on the first page. It is not the version of anything it installs.
// The installers inject the root VERSION with -X main.appVersion. An
// un-injected local build shows no version at all, never "vdev".
var appVersion = ""

// contentPolicy is the shared sizing policy (tuikit.ManagerContent). Declared
// here once so the setup TUI and the four managers agree on how wide and how
// tall a panel is allowed to be.
var contentPolicy = tuikit.ManagerContent

// setupRowHint prefixes the keys that only act on the highlighted Setup row:
// P for DaVinci's drivers, REAPER's config and Ableton's Move step, and the
// hidden p for a patch only when that app actually ships a patch script.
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

// header renders the mosquitomarchy banner at a rung that FITS maxW.
//
// It used to be tuikit.MosquitOmarchyTitle(maxW), which rendered the
// 121-column wordmark and let lipgloss wrap it — in every tile narrower than
// 121 columns, which is most tiles, the wordmark was shredded into glyph
// fragments. Now the ladder picks the biggest form that fits and the title
// degrades: full wordmark, then a compact box, then plain text. Never wrapped.
func header(maxW int) string {
	return titleLadder(maxW).Render(maxW, 9)
}

// homeBannerReserve is how many rows the home title actually occupies RIGHT
// NOW. It used to be a hardcoded 14 (8 banner + 5 subtitle + 1 blank) chosen
// by a magic w<74 || h<24 threshold, which meant the reserve and the drawn
// title could disagree — and when they did, the title was what got clipped.
// It is now measured off the rung the ladder chose.
func (m *model) homeBannerReserve() int {
	return m.homeLayout().TitleRows
}

// filterZoneRows is the height of the framed search box (top border, text,
// bottom border). The same number of blank rows is reserved while it is shut,
// so opening the search replaces empty space and never moves the list.
const filterZoneRows = 3

// isSearchScreen names the screens whose bottom bar carries the filter zone.
func isSearchScreen(s screen) bool {
	switch s {
	case scrSetup, scrSetupCat, scrAddons, scrBackupApps:
		return true
	}
	return false
}

// filterBarLine is the search box shared by Setup, Uninstall and Addons. It
// keeps its three rows even when closed, so opening it never moves the list.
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

// searchBar keeps the filter frame above, not in place of, the notification
// row and shortcut hint.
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

	// contentSize() walks the nav stack and re-derives the budget; it was being
	// called nineteen times per frame through here and through contentSizeW(),
	// and contentSize() alone showed up as 1.8ms in a CPU profile. One call per
	// frame is enough.
	cw := w
	barLine := func(hint string) string {
		return tuikit.BottomBar(m.toast.View(), hint, cw)
	}

	// Re-size ONLY the pickers this frame can actually draw.
	//
	// This used to SetSize all seventeen of them on every frame, "defensively".
	// SetSize is not free: each call re-runs bubbles' pagination four times to
	// settle PerPage/TotalPages, so seventeen of them cost roughly sixty-eight
	// list measurements per frame. In Setup that alone was 13ms of the ~16ms
	// frame budget, which is why moving the cursor there felt like it had a
	// delay while the very same list was instant on the Status screen.
	//
	// Sizing the top screen's picker (plus the root menu, which a few overlays
	// fall back to) is enough: a picker is laid out the moment its screen is
	// entered, and a hidden one cannot be seen to be mis-sized.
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
	// The info overlay and the runner are drawn on top of whatever screen is
	// current, so they always need the current budget.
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
		// Persistent, like the Full-restore notice: the drive-letter option is
		// the one row here that can invalidate a stored path.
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
		// No greyed explainer above the rows. It said what the `i` popup now
		// says, one screen earlier than the key that explains the rest of the
		// app: this one page had instructions while every other page had none,
		// which made it read as a notice rather than as a menu. Press `i` here,
		// or from the home screen for every page at once.
		body = m.backupPicker.View()
		bar = barLine(m.backupPicker.ShortcutsHint())
	case scrMenuEntries:
		title = screenTitle("Menu entries", w)
		// The stored picker, not a fresh rebuild: pickPicker2View/…Hint each
		// called rebuildMenuEntriesPicker and discarded the result, so the rows
		// on screen were a throwaway object with no cursor and no key routing.
		// Before the first fetch lands it is empty, so fall back to a build so
		// the "loading…" row is not a blank body.
		me := m.menuEntriesPicker
		if me.Len() == 0 {
			me = m.rebuildMenuEntriesPicker()
		}
		body = me.View()
		bar = barLine(me.ShortcutsHint())
	case scrQuickFixes:
		title = screenTitle("Fixes", w)
		// The stored picker, like Menu entries above: rebuilding for the draw
		// would throw away the cursor and the tick marks the user just made.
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
			// Folder is informational only: grey, left-aligned above the list.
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
		// The mode notice must stay put (the toast would expire), so it is
		// rendered into the notification row itself.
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
		// No title on confirmation prompts: the question inside the dialog
		// IS the title ("Close mosquitomarchy?"), and a generic "Confirm"
		// header above it just repeats the obvious.
		title = ""
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	case scrInfo:
		title = screenTitle("Info", w)
		body = m.info.View()
		bar = barLine(m.info.ShortcutsHint())
	case scrWorking:
		title = screenTitle("Working…", w)
		// Same operation name the end prompt will use, so start and finish read
		// as the same run (the body keeps the more specific label).
		if m.workOp != "" {
			title = screenTitle(m.workOp+"…", w)
		}
		body = m.runner.View()
		bar = barLine(m.runner.ShortcutsHint())
		// A streamed download reports 0-100; the bar sits inside the frame,
		// directly above the shortcut legend, so it can never be scrolled off.
		if pct, ok := m.downloadPercent(); ok {
			bar = m.downloadBar(pct) + "\n" + bar
		}
	}

	if m.w == 0 || m.h == 0 {
		return title + "\n" + body + "\n" + bar
	}
	return tuikit.FrameScreenVersion(m.w, m.h, title, body, bar, version)
}

// downloadPercent reports the streamed download's 0-100, and whether the bar
// should be drawn: only while the Working screen is still running. The value
// goes away as soon as the download clears it or the frame is done.
func (m model) downloadPercent() (int, bool) {
	if m.top() != scrWorking || m.runner.Done() {
		return 0, false
	}
	return m.runner.Progress()
}

// downloadBar renders the streamed download's progress as one accent row,
// as wide as the content panel and centred in the window. Filled blocks are
// accent, the remaining track is muted.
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

// homeTitle renders the pinned-top banner on the main menu. It draws the SAME
// rung homeBannerReserve() budgeted for, so the reserved rows and the drawn
// rows are the same number by construction.
func (m *model) homeTitle() string {
	w := m.titleWidth()
	title := m.homeLayout().RenderLadder(w, titleLadder(w))
	return lipgloss.NewStyle().Width(m.w).Align(lipgloss.Center).Render(title)
}

// updateBody shows the update zone's findings above the picker.
func (m model) updateBody() string {
	// Two clear status lines: the mosquitOmarchy scripts/repo first, then the
	// installed modules (apps/tuis/…). Each says explicitly when it is current,
	// so "nothing to do" is never ambiguous (and never duplicated as a row).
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

// screenTitle renders a centered accent-colored bold title for the current
// screen (FrameScreen pins it to the top of the window).
func screenTitle(text string, maxW int) string {
	return lipgloss.NewStyle().
		Width(maxW).
		Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(text))
}

// pickPicker2View renders the menu-entries picker body.
func (m model) pickPicker2View() string {
	p := m.rebuildMenuEntriesPicker()
	return p.View()
}

func (m model) pickPicker2Hint() string {
	p := m.rebuildMenuEntriesPicker()
	return p.ShortcutsHint()
}
