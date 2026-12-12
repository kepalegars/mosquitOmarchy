package main

import (
	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

func header(maxW int) string {
	return titleLadder(maxW).Render(maxW, headerRowsCap)
}

var contentPolicy = tuikit.ManagerContent

func titleLadder(width int) tuikit.TitleLadder {
	return tuikit.StackedLadder(tuikit.BoxedMosquito(), "live mode manager", width)
}

const (
	// line, the shortcut bar, and the picker's own frame. The last two come
	chromeRows    = 1 + tuikit.BarRows + tuikit.FrameRows
	headerRowsCap = 15
)

func (m model) homeHeaderRows(w int) int {
	return m.homeLayout().TitleRows
}

func (m model) homeLayout() tuikit.Layout {
	w := m.bannerWidth()
	return tuikit.LayoutForLadder(w, m.h, titleLadder(w))
}

func (m model) contentWidth() int {
	return contentPolicy.ContentWidth(m.w)
}

func (m model) bannerWidth() int {
	w := m.w - 2
	if w < 40 {
		w = m.w
	}
	return w
}

func (m model) homeBannerReserve() int {
	return m.homeHeaderRows(m.bannerWidth())
}

// line as its title.
const subScreenTitleRows = 1

func (m model) homeTitle() string {
	w := m.bannerWidth()
	title := m.homeLayout().RenderLadder(w, titleLadder(w))
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(title)
}

const appVersion = "1.0.0"

func (m model) View() string {
	if m.quit {
		return ""
	}
	m.picker = m.picker.SetSize(m.contentSize())
	m.appsPicker = m.appsPicker.SetSize(m.contentSize())
	var body, title, bar string
	var version string
	barLine := func(hint string) string {
		return tuikit.BottomBar(m.toast.View(), hint, m.contentSizeW())
	}
	switch m.top() {
	case scrMain:
		version = "v" + appVersion
		title = m.homeTitle()
		if m.w == 0 || m.h == 0 {
			body = "loading…"
		} else {
			body = m.picker.View()
			bar = barLine(m.picker.ShortcutsHint())
		}
	case scrApps:
		title = lipgloss.NewStyle().Width(m.contentSizeW()).Align(lipgloss.Center).
			Render(tuikit.StyleAccent.Bold(true).Render("Background apps — Enter/l removes · + adds"))
		body = m.appsPicker.View()
		bar = barLine(m.appsPicker.ShortcutsHint())
	case scrAppAdd:
		title = lipgloss.NewStyle().Width(m.contentSizeW()).Align(lipgloss.Center).
			Render(tuikit.StyleAccent.Bold(true).Render("Add background apps — Tab toggles · Enter/l saves"))
		body = m.appsPicker.View()
		bar = barLine(m.appsPicker.ShortcutsHint())
	case scrQuit, scrConfirm:
		title = ""
		body = m.confirm.View()
		bar = barLine(m.confirm.ShortcutsHint())
	}
	if m.w == 0 || m.h == 0 {
		return title + "\n" + body + "\n" + bar
	}
	return tuikit.FrameScreenVersion(m.w, m.h, title, body, bar, version)
}

func (m model) contentSizeW() int {
	w, _ := m.contentSize()
	return w
}

func (m model) contentSize() (int, int) {
	if m.top() != scrMain {
		return contentPolicy.Size(m.w, m.h, subScreenTitleRows)
	}
	return contentPolicy.Size(m.w, m.h, m.homeLayout().TitleRows)
}
