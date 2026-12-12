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
	return tuikit.StackedLadder(tuikit.BoxedMosquito(), "move manager", width)
}

const headerRows = 15

const statusRows = 1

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

func (m *model) contentSize() (int, int) {
	return m.contentSizeFor(m.top() == scrMain)
}

func (m *model) mainContentSize() (int, int) {
	return m.contentSizeFor(true)
}

func (m *model) contentSizeFor(isMain bool) (int, int) {
	if isMain {
		p := contentPolicy
		p.ExtraRows = statusRows
		return p.Size(m.w, m.h, m.homeLayout().TitleRows)
	}
	return contentPolicy.Size(m.w, m.h, subScreenTitleRows)
}

// line as its title.
const subScreenTitleRows = 1

const appVersion = "1.0.0"

func (m model) View() string {
	if m.quit {
		return ""
	}
	if m.discretion {
		return ""
	}
	m.mainPicker = m.mainPicker.SetSize(m.mainContentSize())
	switch m.top() {
	case scrSettings:
		m.settingsPicker = m.settingsPicker.SetSize(m.contentSize())
	case scrAbletonVersion:
		m.abletonPicker = m.abletonPicker.SetSize(m.contentSize())
	case scrBundlePick:
		m.bundlePicker = m.bundlePicker.SetSize(m.contentSize())
	case scrRoutePick:
		m.routePicker = m.routePicker.SetSize(m.contentSize())
	}
	var body, title, bar string
	var version string
	barLine := func(hint string) string {
		return tuikit.BottomBar(m.toast.View(), hint, m.contentSizeW())
	}
	switch m.top() {
	case scrMain:
		version = "v" + appVersion
		if m.loading && m.status.Host == "" {
			title = m.homeTitle()
			body = "loading…"
		} else {
			title = m.homeTitle()
			body = m.mainPicker.View() + "\n" + lipgloss.NewStyle().
				Width(m.contentSizeW()).
				Align(lipgloss.Center).
				Render(tuikit.StyleMuted.Render(headerFor(m.status, m.loading))) + "\n"
			bar = barLine(m.mainPicker.ShortcutsHint())
		}
	case scrSettings:
		title = screenTitle("Settings", m.contentSizeW())
		body = m.settingsPicker.View()
		bar = barLine(m.settingsPicker.ShortcutsHint())
	case scrAbletonVersion:
		title = screenTitle("Choose Ableton version", m.contentSizeW())
		if m.loading {
			body = "looking for Ableton installations…"
		} else {
			body = m.abletonPicker.View()
			bar = barLine(m.abletonPicker.ShortcutsHint())
		}
	case scrBundlePick:
		title = screenTitle("Pick a set", m.contentSizeW())
		if m.loading {
			body = "scanning for sets…"
		} else {
			body = m.bundlePicker.View()
			bar = barLine(m.bundlePicker.ShortcutsHint())
		}
	case scrRoutePick:
		title = screenTitle("Convert to:", m.contentSizeW())
		if m.loading {
			body = "checking for a running Ableton…"
		} else {
			body = m.routePicker.View()
			bar = barLine(m.routePicker.ShortcutsHint())
		}
	case scrConvertPresetSource:
		title = screenTitle("Convert a preset", m.contentSizeW())
		body = m.convertPresetPckr.View()
		bar = barLine(m.convertPresetPckr.ShortcutsHint())
	case scrConvertPresetPicking:
		title = screenTitle("Convert a preset", m.contentSizeW())
		if m.presetKind == "bitwig" {
			body = tuikit.StyleFrame.Render(strings.Join([]string{
				tuikit.StyleAccent.Render("● pick a Bitwig preset (.bwpreset)…"),
				"",
				"Add one or more .bwpreset files (a second prompt lets you",
				"keep adding). The converted preset lands in the Presets",
				"folder of the manager's working directory.",
			}, "\n"))
		} else {
			body = tuikit.StyleFrame.Render(strings.Join([]string{
				tuikit.StyleAccent.Render("● pick an Ableton Live preset (.adg)…"),
				"",
				"Add one or more .adg files (a second prompt lets you",
				"keep adding). They go to the preset folder of the",
				"Ableton version chosen in Settings.",
			}, "\n"))
		}
		bar = barLine(tuikit.StyleHelp.Render("esc/h/q/enter/l cancel"))
	case scrSchwungMenu:
		title = screenTitle("Schwung", m.contentSizeW())
		if m.loading {
			body = "checking the Move for Schwung…"
		} else {
			body = m.schwungPicker.View()
			bar = barLine(m.schwungPicker.ShortcutsHint())
		}
	case scrBitwigRoutes:
		title = screenTitle("Bitwig controller routes", m.contentSizeW())
		if m.loading {
			body = "checking Bitwig and the Move…"
		} else {
			body = m.bitwigRoutesPicker.View()
			bar = barLine(m.bitwigRoutesPicker.ShortcutsHint())
		}
	case scrBitwigMenu:
		title = screenTitle("Schwung route", m.contentSizeW())
		if m.loading {
			body = "checking Bitwig and the Move…"
		} else {
			body = m.bitwigPicker.View()
			bar = barLine(m.bitwigPicker.ShortcutsHint())
		}
	case scrBitwigNativeMenu:
		title = screenTitle("Native route", m.contentSizeW())
		if m.loading {
			body = "checking Bitwig and the Move…"
		} else {
			body = m.bitwigNativePicker.View()
			bar = barLine(m.bitwigNativePicker.ShortcutsHint())
		}
	case scrBitwigTipWait:
		title = screenTitle("Bitwig controller ready", m.contentSizeW())
		body = m.tipInfo.View()
		bar = barLine(tuikit.StyleHelp.Render("esc/h/q/enter/l to go back"))
	case scrBitwigGuide:
		title = screenTitle("Bitwig controller setup", m.contentSizeW())
		body = m.tipInfo.View()
		bar = barLine(m.tipInfo.ShortcutsHint())
	case scrAddress:
		title = screenTitle("Move address", m.contentSizeW())
		body = m.addressInput.View()
		bar = barLine(m.addressInput.ShortcutsHint())
	case scrClearAlsConfirm, scrQuitConfirm, scrSuperfileInstallConfirm,
		scrBundleEmptyConfirm, scrAbletonConflictConfirm,
		scrManagerDownloadConfirm, scrAbletonCloseRetryConfirm,
		scrConvertRetryConfirm, scrNoAlsConfirm, scrConvertPresetAddMore,
		scrPresetUploadConfirm,
		scrSchwungUninstallConfirm, scrBitwigUninstallConfirm,
		scrBitwigModuleUninstallConfirm, scrBitwigTipConfirm,
		scrBitwigGateConfirm, scrBitwigNativeUninstallConfirm:
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	case scrPresetUpload:
		title = screenTitle("Preset converted", m.contentSizeW())
		body = m.presetUploadView()
		bar = barLine(tuikit.StyleHelp.Render("esc/h/q/enter/l back to the main menu"))
	case scrPresetNoMove:
		title = screenTitle("Preset converted — Move not connected", m.contentSizeW())
		body = m.presetNoMovePicker.View()
		bar = barLine(m.presetNoMovePicker.ShortcutsHint())
	case scrConverting, scrWorkingDirRunning, scrSuperfileInstalling,
		scrAbletonClosing, scrBitwigOpening, scrPresetConverting,
		scrSchwungInstalling, scrSchwungUninstalling, scrBitwigInstalling,
		scrBitwigUninstalling, scrBitwigModuleUninstalling,
		scrBitwigNativeUninstalling:
		title = screenTitle("Working…", m.contentSizeW())
		body = m.runner.View()
		bar = barLine(m.runner.ShortcutsHint())
	case scrManagerWait:
		if !m.managerWaiting {
			title = screenTitle("Working…", m.contentSizeW())
			body = m.runner.View()
			bar = barLine(m.runner.ShortcutsHint())
		} else {
			title = screenTitle("Waiting for the Move Manager", m.contentSizeW())
			body = m.managerWaitView()
			bar = barLine(tuikit.StyleHelp.Render("esc/h/q/enter/l stop waiting"))
		}
	}
	if m.w == 0 || m.h == 0 {
		return title + "\n" + body + "\n" + bar
	}
	return tuikit.FrameScreenVersion(m.w, m.h, title, body, bar, version)
}

func (m *model) contentSizeW() int {
	w, _ := m.contentSize()
	return w
}

func (m *model) homeTitle() string {
	w := m.contentWidth()
	title := m.homeLayout().RenderLadder(w, titleLadder(w))
	return lipgloss.NewStyle().Width(m.w).Align(lipgloss.Center).Render(title)
}

func screenTitle(text string, maxW int) string {
	return lipgloss.NewStyle().
		Width(maxW).
		Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(text))
}

func (m model) managerWaitView() string {
	body := tuikit.StyleFrame.Render(strings.Join([]string{
		tuikit.StyleAccent.Render("● Waiting for the Move Manager…"),
		"",
		"Download a set on the Move and let it finish:",
		"  • the moment one appears, a prompt offers to close the Manager",
		"    and continue with it here, or",
		"  • close the Manager window yourself to jump straight to the",
		"    bundle picker.",
		"", "", "", "", "", "", "", "", "", "",
	}, "\n"))
	return body
}

func (m model) presetUploadView() string {
	lines := []string{
		tuikit.StyleAccent.Render("● preset converted — upload it to the Move"),
		"",
		"Move Manager upload path:",
	}
	if len(m.presetOutputs) == 0 {
		lines = append(lines, "  "+m.presetDir)
	} else {
		for _, p := range m.presetOutputs {
			lines = append(lines, "  "+p)
		}
	}
	lines = append(lines,
		"",
		"In the Move Manager, use its upload / import action and pick the",
		"file above to copy the preset onto the Move.",
	)
	return tuikit.StyleFrame.Render(strings.Join(lines, "\n"))
}
