package main

import (
	"fmt"
	"strings"

	"github.com/charmbracelet/lipgloss"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	tuikit "mosquitomarchy.local/tui-kit"
)

var appVersion = ""

func versionRow(w int) string {
	ver := tuikit.StyleHelp.Render("v" + appVersion)
	pad := w - lipgloss.Width(ver)
	if pad < 0 {
		pad = 0
	}
	return ver + strings.Repeat(" ", pad)
}

func (m model) View() string {
	if m.quit {
		return ""
	}

	var b strings.Builder
	w, h := m.contentSize()

	switch m.top() {
	case scrDevices:
		title, rows := m.screenBudget(h)
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.statusLine(w))
	case scrControls:
		switch m.controlModel() {
		case modelGrid:
			return m.evoView()
		case modelSingle:
			return m.ugmView()
		case modelLevels:
			if m.isMoveDevice() {
				return m.moveView()
			}
			return m.levelsOnlyView("")
		}
		titleText := "Controls"
		if m.status.Spec.Display != "" {
			titleText = m.status.Spec.Display
			if m.status.Spec.Version != "" {
				titleText += " - " + m.status.Spec.Version
			}
			if hasControls(m.status) {
				titleText += " — controls"
			}
		}
		title, rows := m.accentBudget(h, titleText)
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.statusLine(w))
	case scrMixer:
		if m.controlModel() == modelGrid {
			return m.evoView()
		}
		titleText := "Loopback mixer"
		if m.status.Spec.Display != "" {
			titleText = m.status.Spec.Display
			if m.status.Spec.Version != "" {
				titleText += " - " + m.status.Spec.Version
			}
			titleText += " — " + drivers.BusLabelFor(m.status.Spec, m.mixBus)
		}
		title, rows := m.accentBudget(h, titleText)
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.statusLine(w))
	case scrSettings:
		title, rows := m.settingsBudget(h)
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrAggregate:
		title, rows := m.accentBudget(h, "Aggregate devices")
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrAggregatePick, scrAggregateDetail:
		ver := versionRow(w)
		heading := "Pick the interfaces to aggregate"
		if m.top() == scrAggregateDetail && m.aggregate.detail != nil {
			heading = "Aggregate — " + m.aggregate.detail.name
		}
		title, _ := m.accentBudget(h, heading)
		body := centerBlock(title, w) + "\n" + centerBlock(m.aggregatePickView(w, h), w)
		used := 1 + strings.Count(body, "\n") + 1
		gap := h - used - tuikit.BarRows
		if gap < 0 {
			gap = 0
		}
		return ver + "\n" + body + strings.Repeat("\n", gap+1) + m.footer(w, "")
	case scrFoundation:
		title, rows := m.accentBudget(h, "Audio foundation settings")
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrFoundationDefault:
		title, rows := m.accentBudget(h, "Default audio interface")
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrAddInterface:
		title, rows := m.accentBudget(h, "Add an audio interface")
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrLibrary:
		title, rows := m.accentBudget(h-1, "Audio interface profiles")
		m.picker = m.picker.SetSize(w, rows)
		b.WriteString(centerBlock(title, w))
		b.WriteString("\n")
		b.WriteString(m.libraryTabs(w))
		b.WriteString("\n")
		b.WriteString(m.picker.View())
		b.WriteString("\n")
		b.WriteString(m.footer(w, ""))
	case scrInput:
		return centerModal(m.text.View(), w, h)
	case scrInfo:
		rows := h - 1
		if rows < 1 {
			rows = 1
		}
		m.info = m.info.SetSize(w, rows)
		hint := m.info.ShortcutsHint()
		if notify := m.toast.View(); notify != "" {
			hint = notify
		}
		return centerModal(m.info.View(), w, rows) + "\n" + centerTrunc(hint, w)
	case scrConfirm:
		return centerModal(m.confirm.View(), w, h)
	}

	content := strings.TrimRight(b.String(), " \t\n")
	lines := strings.Count(content, "\n") + 1

	ver := ""
	if m.top() == scrDevices || m.top() == scrSettings || m.top() == scrAggregate || m.top() == scrAggregatePick || m.top() == scrAggregateDetail || m.top() == scrFoundation || m.top() == scrFoundationDefault || m.top() == scrAddInterface {
		ver = versionRow(w)
		ch := h - 1
		if ch < 1 {
			ch = 1
		}
		if h > lines {
			align := lipgloss.Center
			if m.top() == scrAggregatePick {
				align = lipgloss.Top
			}
			content = lipgloss.PlaceVertical(ch, align, content)
		}
		return ver + "\n" + content
	}

	if h > lines {
		content = lipgloss.PlaceVertical(h, lipgloss.Center, content)
	}

	return content
}

func titleLadder(width int) tuikit.TitleLadder {
	return tuikit.StackedLadder(tuikit.BoxedMosquito(), "mixbay", width)
}

func (m model) titleRows() int {
	w, _ := m.contentSize()
	l := tuikit.LayoutForLadder(w, m.h, titleLadder(w))
	return l.TitleRows
}

func screenBudgetConst() int { return statusRows() + pickerChromeRows() + 2 }

func (m model) screenBudget(h int) (string, int) {
	w, _ := m.contentSize()
	l := tuikit.LayoutForLadder(w, h-screenBudgetConst()-2, titleLadder(w))
	title := l.RenderLadder(w, titleLadder(w))
	rows := h - (l.TitleRows + 1) - screenBudgetConst()
	if rows < 1 {
		rows = 1
	}
	return title, rows
}

func (m model) settingsBudget(h int) (string, int) {
	w, _ := m.contentSize()
	rows := h - 2 - screenBudgetConst()
	if rows < 1 {
		rows = 1
	}
	return screenTitle("Settings", w), rows
}

func (m model) accentBudget(h int, title string) (string, int) {
	w, _ := m.contentSize()
	rows := h - 2 - screenBudgetConst()
	if rows < 1 {
		rows = 1
	}
	return screenTitle(title, w), rows
}

func centerBlock(s string, w int) string {
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(s)
}

func statusRows() int { return 2 }

func pickerChromeRows() int { return 2 }

func (m model) statusLine(w int) string {
	return m.footer(w, m.statusNote())
}

func (m model) statusNote() string {
	note := m.status.Note
	if m.top() == scrDevices {
		note = ""
	}
	if note == "" {
		note = " "
	}
	if m.numBuf != "" {
		note = fmt.Sprintf("dial: %s_  (enter/l applies · esc/h/q cancels)", m.numBuf)
	}
	return note
}

func (m model) footer(w int, note string) string {
	notify := m.toast.View()
	if notify == "" && m.loading {
		notify = tuikit.StyleMuted.Render("loading...")
	}
	if notify == "" {
		notify = note
	}
	if notify == "" {
		notify = " "
	}
	return tuikit.BottomBar(notify, m.legendLine(w), w)
}

func (m model) legendLine(w int) string {
	if m.searchablePage() && m.picker.Searching() {
		return m.picker.ShortcutsHint()
	}
	var hint string
	switch m.top() {
	case scrDevices:
		hint = "↑/k up · ↓/j down · enter/l open · ctrl+k search · esc/h/q quit · r refresh"
	case scrControls:
		if hasControls(m.status) {
			if m.controlModel() == modelGrid {
				hint = "Tab mixer · j/k rows · h/l cols · enter · q close · [ ] adjust · { } big · digits dial · s/o save/load · ? help"
			} else {
				hint = "Tab mixer · ↑/k up · ↓/j down · enter/l · [ ] adjust · { } big · digits dial · esc/h/q back · s/o save/load · ? help"
			}
		} else {
			hint = "↑/k up · ↓/j down · enter/l open · ctrl+k search · esc/h/q back · r refresh · ? help"
		}
	case scrMixer:
		if m.controlModel() == modelGrid {
			hint = "Tab controls · j/k rows · h/l sources · q close · [ ] vol · { }/,/. pan · digits dial · bus row switches MIX · ? help"
		} else {
			hint = "Tab controls · ↑/k up · ↓/j down · enter/l · [ ] vol · { }/,/. pan · digits dial · ctrl+k search · bus row switches MIX · esc/h/q back · ? help"
		}
	case scrSettings:
		hint = "←/→/enter/l toggle · ctrl+k search · esc/h/q back"
	case scrAggregate:
		lock := ""
		if m.aggregate.info.Locked {
			if m.aggregate.info.Unlocked {
				lock = " · L re-lock"
			} else {
				lock = " · L unlock"
			}
		}
		hint = "n new aggregate · a activate/deactivate · d delete · p repair" + lock + " · ctrl+k search · s save links · r refresh · esc/h/q back"
	case scrAggregatePick:
		hint = "j/k row · h/←/→ column · enter fold · tab toggle · S 1↔2 link · r rename · c clear · enter/l name or Back · esc/h/q back"
	case scrAggregateDetail:
		hint = "j/k row · esc/h/q back"
	case scrFoundation:
		hint = "enter/l install/remove · d default · ctrl+k search · r refresh · esc/h/q back"
		if _, ok := m.selectedSplitCard(); ok {
			hint = "enter/l install/remove · s split on/off · d default · ctrl+k search · r refresh · esc/h/q back"
		}
	case scrFoundationDefault:
		hint = "enter/l choose · ctrl+k search · esc/h/q back"
	case scrAddInterface:
		hint = "enter/l add as beta · ctrl+k search · r rescan · esc/h/q back"
	case scrLibrary:
		if m.libraryTab == libAvailable {
			hint = "←/→/h/l tabs · tab select · enter install · ctrl+k search · O open repo · i info · r refresh · esc/h/q back"
		} else {
			hint = "←/→/h/l tabs · tab select · enter update · ctrl+k search · e export · d uninstall · i info · r refresh · esc/h/q back"
		}
	default:
		hint = "↑/k up · ↓/j down · enter/l · h/q back"
	}
	return tuikit.StyleHelp.Render(centerTrunc(hint, w))
}

func centerTrunc(s string, w int) string {
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(tuikit.TruncateLine(s, w))
}

func screenTitle(text string, maxW int) string {
	return lipgloss.NewStyle().
		Width(maxW).
		Align(lipgloss.Center).
		Render(tuikit.StyleAccent.Bold(true).Render(text))
}

func centerModal(s string, w, h int) string {
	return lipgloss.Place(w, h, lipgloss.Center, lipgloss.Center, s)
}
