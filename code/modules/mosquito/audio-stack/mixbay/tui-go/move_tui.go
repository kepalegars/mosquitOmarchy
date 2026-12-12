package main

import (
	"fmt"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
)

const moveContentW = 62

const moveNote = "Ableton Move is fixed at 44.1kHz. Using it beside another card at a different sample rate can conflict."

func (m model) isMoveDevice() bool {
	switch m.preset {
	case "move":
		return true
	case "":
		return m.deviceID == drivers.DevMove
	case "auto":
		return m.deviceID == drivers.DevMove
	}
	return false
}

func wrapWords(s string, width int) []string {
	if width < 8 {
		width = 8
	}
	var out []string
	line := ""
	for _, w := range splitWords(s) {
		if line == "" {
			line = w
			continue
		}
		if len([]rune(line))+1+len([]rune(w)) <= width {
			line += " " + w
			continue
		}
		out = append(out, line)
		line = w
	}
	if line != "" {
		out = append(out, line)
	}
	return out
}

func splitWords(s string) []string {
	var out []string
	cur := ""
	for _, r := range s {
		if r == ' ' {
			if cur != "" {
				out = append(out, cur)
				cur = ""
			}
			continue
		}
		cur += string(r)
	}
	if cur != "" {
		out = append(out, cur)
	}
	return out
}

func (m model) moveView() string {
	return m.levelsOnlyView(moveNote)
}

func (m model) levelsOnlyView(note string) string {
	w, h := m.contentSize()
	pal := evoPalette()
	c := newEvoCanvas(w, h)
	spec := m.status.Spec
	if spec.ID == "" {
		c.put((w-9)/2, h/2, "loading…", evoDim)
		return c.render(pal)
	}
	sectionW := moveContentW
	if sectionW > w {
		sectionW = w
	}
	noteLines := wrapWords(note, sectionW-2)
	header := 2
	totalH := header + ugmLevelRows + 2 + len(noteLines) + 1 + 2
	if w < 44 || h < totalH {
		c.put(0, 0, fmt.Sprintf("Terminal too small (%dx%d, need 44x%d)", w, h, totalH), evoVal)
		return c.render(pal)
	}
	cx := (w - sectionW) / 2
	row := (h - totalH) / 2
	if row < 0 {
		row = 0
	}
	u := m.evo
	u.statusMsg = ""
	r := &evoRender{c: c, m: m, u: &u, spec: spec}

	if header > 0 {
		r.singleTabBar(row, cx, sectionW, " Levels ")
	}

	body := row + header
	r.ugmLevelsBody(body, cx, sectionW)
	if m.hasBlock("statusBar") {
		r.drawLevelsStatusBar(body+ugmLevelRows, cx, sectionW)
	}

	ny := body + ugmLevelRows + 2
	for i, line := range noteLines {
		r.put(cx+1, ny+i, line, evoDim)
	}
	if m.hasBlock("help") {
		r.drawHelpFooter(ny+len(noteLines)+1, cx,
			[]evoHint{{key: "Space", desc: " reset peaks"}, {key: "p", desc: " freeze"}, {key: "Esc/h/q/enter/l", desc: " back"}, {key: "q", desc: " close"}}, nil)
	}
	return c.render(pal)
}

func (m *model) moveKey(k string) tea.Cmd {
	switch k {
	case "q":
		return m.evoCloseCard()
	case "p":
		m.meterFrozen = !m.meterFrozen
		return nil
	case " ":
		m.resetMeterPeaks()
		return nil
	case "esc", "backspace", "h", "enter", "l":
		m.pop()
		return fetchStatus(m.deviceID)
	}
	return nil
}
