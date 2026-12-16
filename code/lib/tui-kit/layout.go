package tuikit

import (
	"strings"

	"github.com/charmbracelet/lipgloss"
)

const BarRows = 2

func BottomBar(notify, hint string, w int) string {
	if notify == "" {
		notify = " "
	}
	if hint == "" {
		return notify
	}
	if w <= 0 {
		return notify + "\n" + hint
	}
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(notify) +
		"\n" + lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(TruncateLine(hint, w))
}

func FrameScreenVersion(w, h int, title, body, bar, version string) string {
	if version == "" {
		return FrameScreen(w, h, title, body, bar)
	}
	if w <= 0 || h <= 0 {
		return version + "\n" + FrameScreen(w, h, title, body, bar)
	}
	ver := StyleHelp.Render(version)
	pad := w - lipgloss.Width(ver)
	if pad < 0 {
		pad = 0
	}
	return ver + strings.Repeat(" ", pad) + "\n" + FrameScreen(w, h-1, title, body, bar)
}

func FrameScreen(w, h int, title, body, bar string) string {
	if w <= 0 || h <= 0 {
		return title + "\n" + body + "\n" + bar
	}
	centerBlock := func(s string) string {
		if lipgloss.Width(s) == w {
			return s
		}
		return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(s)
	}
	title = centerBlock(title)
	body = centerBlock(body)
	if bar != "" {
		bar = centerBlock(bar)
	}

	titleH := lipgloss.Height(title)
	barH := lipgloss.Height(bar)
	bodyH := lipgloss.Height(body)

	avail := h - barH
	blockH := titleH
	if bodyH > 0 {
		blockH += 1 + bodyH
	}
	if blockH > avail && avail > 0 {
		bodyH = avail - titleH - 1
		if bodyH < 0 {
			bodyH = 0
		}
		if bodyH > 0 {
			body = clipToRows(body, bodyH)
		} else {
			body = ""
			bodyH = 0
		}
		blockH = titleH
		if bodyH > 0 {
			blockH += 1 + bodyH
		}
	}
	topPad := avail - blockH
	if topPad < 0 {
		topPad = 0
	}
	botPad := 0
	topPad, botPad = topPad/2, topPad-topPad/2
	out := ""
	for i := 0; i < topPad; i++ {
		out += "\n"
	}
	out += title
	if bodyH > 0 {
		out += "\n\n" + body
	}
	for i := 0; i < botPad; i++ {
		out += "\n"
	}
	if barH > 0 {
		if !strings.HasSuffix(out, "\n") {
			out += "\n"
		}
		out += bar
	}
	return out
}
