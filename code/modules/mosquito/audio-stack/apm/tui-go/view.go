package main

import (
	"strings"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

func header(maxW int) string {
	return titleLadder(maxW).Render(maxW, headerRows)
}

var contentPolicy = tuikit.ManagerContent

func titleLadder(width int) tuikit.TitleLadder {
	return tuikit.StackedLadder(tuikit.BoxedMosquito(), "audio plugin manager", width)
}

const headerRows = 15

func (m *model) homeLayout() tuikit.Layout {
	w := m.contentWidth()
	return tuikit.LayoutForLadder(w, m.h, titleLadder(w))
}

func (m *model) contentWidth() int {
	return contentPolicy.ContentWidth(m.w)
}

func (m *model) homeBannerReserve() int {
	return m.homeLayout().TitleRows
}

func (m *model) homeTitle() string {
	w := m.contentWidth()
	title := m.homeLayout().RenderLadder(w, titleLadder(w))
	return lipgloss.NewStyle().Width(m.w).Align(lipgloss.Center).Render(title)
}

func (m model) contentSize() (int, int) {
	if m.top() == scrMain {
		return contentPolicy.Size(m.w, m.h, m.homeLayout().TitleRows)
	}
	w, h := contentPolicy.Size(m.w, m.h, subScreenTitleRows)
	if isSearchScreen(m.top()) {
		h -= filterZoneRows
		if h < 6 {
			h = 6
		}
	}
	return w, h
}

const filterZoneRows = 3

// line as its title.
const subScreenTitleRows = 1

const appVersion = "1.0.0"

func (m model) View() string {
	if m.quit {
		return ""
	}
	m.picker = m.picker.SetSize(m.contentSize())
	m.infoConfirm = m.infoConfirm.SetSize(m.contentSize())
	var body, title, bar string
	var version string
	barLine := func(hint string) string {
		return tuikit.BottomBar(m.toast.View(), hint, m.contentSizeW())
	}

	switch m.top() {
	case scrMain:
		version = "v" + appVersion
		title = m.homeTitle()
		if m.loading && len(m.picker.Items()) == 0 {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrSettings:
		title = screenTitle("Settings", m.contentSizeW())
		body = m.picker.View()
		bar = barLine(m.picker.ShortcutsHint())
	case scrStandaloneManage:
		title = screenTitle("Registered standalones", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrInstallPick:
		title = screenTitle("Install a plugin", m.contentSizeW())
		body = "waiting for the file picker…\n\nesc/h/q goes back"
	case scrVstMenu:
		title = screenTitle("Windows VST Plugins", m.contentSizeW())
		body = m.picker.View()
		bar = barLine(m.picker.ShortcutsHint())
	case scrPluginList:
		title = screenTitleWithSub("Installed plugins",
			"sort: "+sortModeLabel(m.status.SortMode), m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.filterBarLine(m.picker.ShortcutsHint()))
		}
	case scrFixPluginPick:
		sub := "□ = no fixes applied · ■ = fixes applied · sort: " + sortModeLabel(m.status.SortMode)
		title = screenTitleWithSub("Plugin fixes", sub, m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.filterBarLine(m.picker.ShortcutsHint()))
		}
	case scrFixChoose:
		question := "Choose the fixes to apply or remove to " + m.fixScope
		if m.fixVendor != "" {
			question = "Choose the fixes to apply or remove to every " + m.fixScope + " plugin"
		}
		title = screenTitleWithSub(question,
			"sort: "+fixSortLabel(m.fixSortDesc),
			m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrUninstallPick:
		title = screenTitleWithSub("Uninstall which plugin(s)?",
			"sort: "+sortModeLabel(m.status.SortMode), m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.filterBarLine(m.picker.ShortcutsHint()))
		}
	case scrPrefixMovePluginPick:
		title = screenTitle("Manage prefixes — move a plugin", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrPrefixMoveTargetPick:
		title = screenTitle("Move to which prefix?", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrStandalonePick:
		title = screenTitle("Launch a standalone executable", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.filterBarLine(m.picker.ShortcutsHint()))
		}
	case scrExecsToggle:
		title = screenTitle("Toggle which executables appear in the menu", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrLaunchExePick:
		title = screenTitle("Launch an executable in the default prefix", m.contentSizeW())
		body = m.picker.View()
		bar = barLine(m.picker.ShortcutsHint())
	case scrLaunchExeBrowse:
		title = screenTitle("Pick an executable — "+baseName(m.launchExePrefix), m.contentSizeW())
		body = "  Waiting for the file manager…\n\n  It only chooses the file. This manager launches it\n  through wine in " + baseName(m.launchExePrefix) + "."
		bar = barLine("")
	case scrLaunchExeList:
		title = screenTitle("Launch which executable?", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrPrefixPrefPick:
		title = screenTitle("Default wine prefix", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrPrefixPrefRisk:
		title = screenTitle("Change the default wine prefix?", m.contentSizeW())
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	case scrPrefixBackupPick:
		title = screenTitle("Back up which wine prefix?", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrPrefixBackupLabel:
		title = screenTitle("Snapshot label", m.contentSizeW())
		if m.loading {
			body = "estimating the payload…"
		} else {
			body = m.input.View()
			bar = barLine(m.input.ShortcutsHint())
		}
	case scrPrefixBackups:
		title = screenTitle("Wine prefix snapshots", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrReconcileOrphansTick:
		title = screenTitle("Found on disk but not tracked", m.contentSizeW())
		if m.loading {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrInfo:
		body = m.info.View()
		bar = barLine(m.info.ShortcutsHint())
	case scrPluginHandlerConfirm:
		body = m.infoConfirm.View()
		bar = barLine(m.infoConfirm.ShortcutsHint())
	case scrReconcileMissingInfo, scrReconcileMissingRemove,
		scrUninstallConfirm, scrOrphansConfirm, scrInstallPrefixChoice, scrPrefixMoveConfirm,
		scrSuperfileInstallConfirm, scrPluginListSaveConfirm,
		scrRunnerSuccessConfirm, scrQuitConfirm,
		scrWizardRoot, scrInstallFixesConfirm, scrInstallFixesHow, scrFixApplyConfirm,
		scrCleanupConfirm, scrDriveAliasConfirm, scrPrefixTempsConfirm,
		scrQuarantineClearConfirm, scrQuarantineClearDone,
		scrPrefixBackupConfirm, scrPrefixBackupActionConfirm, scrResetAllConfirm:
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	case scrInstallPrefixName, scrPrefixMoveTargetName:
		body = m.input.View()
		bar = barLine(m.input.ShortcutsHint())
	case scrUninstalling, scrInstalling, scrMoving, scrSuperfileInstalling, scrPrefixTempsRunning, scrPrefixBackupRunning:
		title = screenTitle("Working…", m.contentSizeW())
		body = m.runner.View()
		bar = barLine(m.runner.ShortcutsHint())
	case scrWizardDaw:
		title = screenTitle("First launch — preparing yabridge", m.contentSizeW())
		body = m.runner.View()
		bar = barLine(m.runner.ShortcutsHint())
	}

	if m.w == 0 || m.h == 0 {
		return title + "\n" + body + "\n" + bar
	}
	return tuikit.FrameScreenVersion(m.w, m.h, title, body, bar, version)
}

func (m model) filterBarLine(hint string) string {
	if !m.filterOpen {
		return strings.Repeat("\n", filterZoneRows) + hint
	}
	inner := m.filterText + "▏"
	if m.filterText == "" {
		inner = lipgloss.NewStyle().Foreground(tuikit.ColorDisabled).Render("filter")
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
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(box) + "\n" + hint
}

func screenTitle(text string, maxW int) string {
	return lipgloss.NewStyle().
		Width(maxW).
		Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(text))
}

func screenTitleWithSub(title, sub string, maxW int) string {
	t := lipgloss.NewStyle().Width(maxW).Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(title))
	s := lipgloss.NewStyle().Width(maxW).Align(lipgloss.Center).
		Render(tuikit.StyleHelp.Render(sub))
	return t + "\n" + s
}

func (m model) contentSizeW() int {
	w, _ := m.contentSize()
	return w
}
