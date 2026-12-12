package main

import (
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

func lipglossJoin(left, right string, w int) string {
	right = lipgloss.NewStyle().Width(lipgloss.Width(right)).Render(right)
	avail := w - lipgloss.Width(right) - 1
	if avail < 4 {
		avail = 4
	}
	left = lipgloss.NewStyle().Width(avail).Render(left)
	return left + " " + right
}

var (
	styleString  = lipgloss.NewStyle().Foreground(tuikit.ColorHeader).Bold(true)
	styleFret    = lipgloss.NewStyle().Foreground(tuikit.ColorMuted)
	styleFretNum = lipgloss.NewStyle().Foreground(tuikit.ColorHeader).Bold(true)
	styleDegree  = lipgloss.NewStyle().Foreground(tuikit.ColorHeader)
	styleRoot    = lipgloss.NewStyle().Foreground(tuikit.ColorAccent).Bold(true)
)

func (m model) centerText(s string) string {
	return lipgloss.NewStyle().Width(m.w).Align(lipgloss.Center).Render(s)
}

func (m model) body() string {
	lines := []string{}
	if mark := m.logoWordmark(); mark != "" {
		lines = append(lines, mark)
	}
	lines = append(lines, m.centerLine())
	if n := m.neckView(); n != "" {
		lines = append(lines, n)
	} else {
		lines = append(lines, m.centerText(tuikit.StyleMuted.Render("no scale yet — play some music while listening")))
	}
	lines = append(lines, m.chordView())
	return strings.Join(lines, "\n")
}

func (m model) centerBlockText(s string) string {
	if s == "" || m.w <= 0 {
		return s
	}
	lines := strings.Split(s, "\n")
	maxw := 0
	for _, l := range lines {
		if w := lipgloss.Width(l); w > maxw {
			maxw = w
		}
	}
	if maxw <= 0 {
		return s
	}
	pad := (m.w - maxw) / 2
	if pad < 0 {
		pad = 0
	}
	prefix := strings.Repeat(" ", pad)
	for i := range lines {
		lines[i] = prefix + lines[i]
	}
	return strings.Join(lines, "\n")
}

func (m model) centerLine() string {
	label := m.state.Guitar.Label
	if label == "" {
		label = "—"
	}
	out := tuikit.StyleAccent.Render(label)
	return m.centerText(out)
}

func (m model) analyzeLabel() string {
	if m.hold {
		return "analyzing…"
	}
	return "hold Right Ctrl to analyze"
}

func (m model) analyzeButton() string {
	if m.hold {
		return tuikit.StyleOK.Render("⏺ " + m.analyzeLabel())
	}
	return tuikit.StyleHelp.Render(m.analyzeLabel())
}

func (m model) chordView() string {
	if m.hold {
		elapsed := time.Since(m.analyzeStart)
		if elapsed < 0 {
			elapsed = 0
		}
		txt := fmt.Sprintf("analyzing… %.1fs", elapsed.Seconds())
		return m.centerText(tuikit.StyleOK.Render(txt))
	}
	if m.state.NeedsReset {
		return m.centerText(tuikit.StyleWarn.Render("reset required before analyzing new data (press r)"))
	}
	if m.state.Analyzer.SongChanged {
		return m.centerText(tuikit.StyleWarn.Render("⟳ new song detected — press r to reset the analysis"))
	}
	chord := m.state.Analyzer.CurrentChord
	if chord == "" {
		if m.state.Analyzer.NoSignal {
			return m.centerText(tuikit.StyleMuted.Render("no music — could not find the chord"))
		}
		return m.centerText(tuikit.StyleMuted.Render("listening for a chord…"))
	}
	line := tuikit.StyleHeader.Render("CHORD ") + tuikit.StyleAccent.Render(chord)
	if notes := strings.Join(m.state.Analyzer.ChordNotes, " "); notes != "" {
		line += "   " + tuikit.StyleMuted.Render(notes)
	}
	return m.centerText(line)
}

func (m model) tunerGauge(cents int, active bool) string {
	cells := 17
	half := cells / 2
	pos := half + int((float64(cents)/50.0)*float64(half))
	if pos < 0 {
		pos = 0
	}
	if pos > cells-1 {
		pos = cells - 1
	}
	b := []rune(strings.Repeat("·", cells))
	b[half] = '│'
	if active {
		b[pos] = '●'
	}
	return "♭" + string(b) + "♯"
}

func (m model) rulerRow() string {
	builder := strings.Builder{}
	builder.WriteString("   ")
	for fret := 0; fret <= 12; fret++ {
		builder.WriteString(" ")
		builder.WriteString(styleFretNum.Render(fmt.Sprintf("%3d", fret)))
	}
	return builder.String()
}

func (m model) neckView() string {
	g := m.state.Guitar
	if len(g.Strings) != 6 {
		return ""
	}
	matrix := make([][]int, 6)
	for i := range matrix {
		matrix[i] = make([]int, 13)
	}
	for _, d := range g.Dots {
		if d.String >= 0 && d.String < 6 && d.Fret >= 0 && d.Fret <= 12 {
			matrix[d.String][d.Fret] = d.Degree
		}
	}
	ruler := m.centerText(m.rulerRow())
	rows := []string{}
	for si := 0; si < 6; si++ {
		builder := strings.Builder{}
		builder.WriteString(styleString.Render(fmt.Sprintf("%-3s", g.Strings[si].Name)))
		for fret := 0; fret <= 12; fret++ {
			deg := matrix[si][fret]
			builder.WriteString(styleFret.Render("│"))
			switch {
			case deg == 0:
				builder.WriteString(styleString.Render("───"))
			case deg == 1:
				builder.WriteString(styleRoot.Render("─R─"))
			default:
				builder.WriteString(styleDegree.Render("─" + itoa(deg) + "─"))
			}
		}
		rows = append(rows, m.centerText(builder.String()))
	}
	rows = append(rows, ruler)
	return strings.Join(rows, "\n")
}

func itoa(n int) string { return strconv.Itoa(n) }
