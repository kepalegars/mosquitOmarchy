package tuikit

import (
	"strings"

	"github.com/charmbracelet/lipgloss"
)

type Layout struct {
	W, H      int
	TitleRows int
	BarRows   int
	FrameRows int

	bodyRows int
	chosen   int
}

func NewLayout(w, h, titleRows int) Layout {
	l := Layout{W: w, H: h, TitleRows: titleRows, BarRows: BarRows, FrameRows: FrameRows}
	n := h - titleRows - l.BarRows - l.FrameRows
	if n < 1 {
		l.FrameRows = 0
		n = h - titleRows - l.BarRows
	}
	if n < 1 {
		n = 1
	}
	l.bodyRows = n
	return l
}

func (l Layout) BodyRows() int { return l.bodyRows }

func (l Layout) ContentWidth() int {
	w := l.W - 2
	if w < 8 {
		w = l.W
	}
	if w < 8 {
		w = 8
	}
	return w
}

func (l Layout) ContentSize() (int, int) {
	return l.ContentWidth(), l.bodyRows
}

func (l Layout) TitleFits(w, h int) bool {
	return w <= l.ContentWidth() && h <= l.H-l.BarRows-1
}

func LayoutForLadder(w, h int, ladder TitleLadder) Layout {
	avail := h - BarRows - 1
	if avail < 0 {
		avail = 0
	}
	cw := NewLayout(w, h, 0).ContentWidth()
	best := -1
	for i, f := range ladder {
		if f.Width <= cw && f.Rows <= avail {
			best = i
			break
		}
	}
	if best < 0 {
		best = len(ladder) - 1
	}
	l := NewLayout(w, h, ladder[best].Rows)
	l.chosen = best
	return l
}

func (l Layout) chosenRung() int { return l.chosen }

func (l Layout) RenderLadder(w int, ladder TitleLadder) string {
	avail := l.H - l.BarRows - 1
	if avail < 0 {
		avail = 0
	}
	cw := l.ContentWidth()
	i := l.chosen
	if i < 0 || i >= len(ladder) {
		i = len(ladder) - 1
	}
	f := ladder[i]
	if f.Width <= cw && f.Rows <= avail {
		return f.Art
	}
	if f.Width <= cw {
		for _, g := range ladder {
			if g.Width <= cw && g.Rows <= avail {
				return g.Art
			}
		}
		return TruncateLine(strings.Split(f.Art, "\n")[0], cw)
	}
	return TruncateLine(f.Art, cw)
}

type TitleForm struct {
	Art   string
	Width int
	Rows  int
}

func NewTitleForm(art string) TitleForm {
	return TitleForm{Art: art, Width: lipgloss.Width(art), Rows: lipgloss.Height(art)}
}

type TitleLadder []TitleForm

func NewTitleLadder(arts ...string) TitleLadder {
	var l TitleLadder
	for _, a := range arts {
		if strings.TrimSpace(a) == "" {
			continue
		}
		l = append(l, NewTitleForm(a))
	}
	return l
}

func (t TitleLadder) Render(w, h int) string {
	if len(t) == 0 {
		return ""
	}
	for _, f := range t {
		if f.Width <= w && f.Rows <= h {
			return f.Art
		}
	}
	last := t[len(t)-1]
	if last.Width <= w {
		return last.Art
	}
	return TruncateLine(last.Art, w)
}

func (t TitleLadder) Rows(w, h int) int {
	if len(t) == 0 {
		return 0
	}
	for _, f := range t {
		if f.Width <= w && f.Rows <= h {
			return f.Rows
		}
	}
	last := t[len(t)-1]
	if last.Width <= w {
		return last.Rows
	}
	return 1
}

func TruncateLine(s string, w int) string {
	if w <= 0 {
		return ""
	}
	if lipgloss.Width(s) <= w {
		return s
	}
	var b strings.Builder
	used := 0
	for _, r := range s {
		rw := lipgloss.Width(string(r))
		if used+rw > w {
			break
		}
		b.WriteRune(r)
		used += rw
	}
	return b.String()
}

func CompactTitle(text string) string {
	inner := lipgloss.Width(text) + 2
	if inner < 3 {
		inner = 3
	}
	top := "┌" + strings.Repeat("─", inner) + "┐"
	mid := "│" + StyleAccent.Bold(true).Render(" "+text+" ") + "│"
	bot := "└" + strings.Repeat("─", inner) + "┘"
	total := inner + 2
	return padLines(top, total) + "\n" + mid + "\n" + padLines(bot, total)
}

func padLines(s string, w int) string {
	lines := strings.Split(s, "\n")
	for i, l := range lines {
		if pad := w - lipgloss.Width(l); pad > 0 {
			lines[i] = l + strings.Repeat(" ", pad)
		}
	}
	return strings.Join(lines, "\n")
}

func MosquitOmarchyTitleLadder() TitleLadder {
	return NewTitleLadder(
		BoxedMosquitOmarchy(),
		CompactTitle("mosquitomarchy"),
		StyleAccent.Bold(true).Render("mosquitomarchy"),
	)
}

func MosquitoTitleLadder() TitleLadder {
	return NewTitleLadder(
		BoxedMosquito(),
		CompactTitle("mosquito"),
		StyleAccent.Bold(true).Render("mosquito"),
	)
}

func SubtitleLadder(text string, maxW int) TitleLadder {
	return NewTitleLadder(
		MosquitoSubtitle(text, maxW),
		StyleMuted.Render(text),
	)
}

func clipToRows(s string, n int) string {
	if n <= 0 {
		return ""
	}
	lines := strings.Split(s, "\n")
	if len(lines) <= n {
		return s
	}
	return strings.Join(lines[:n], "\n")
}

type ContentPolicy struct {
	MaxW      int
	MaxH      int
	WidthPad  int
	SpareRows int
	ExtraRows int
}

var ManagerContent = ContentPolicy{MaxW: 92, MaxH: 26, WidthPad: 8, SpareRows: 2}

func (p ContentPolicy) Layout(w, h, titleRows int) Layout {
	return NewLayout(w, h, titleRows+p.ExtraRows)
}

func (p ContentPolicy) Size(w, h, titleRows int) (int, int) {
	cw := w - p.WidthPad
	if cw > p.MaxW {
		cw = p.MaxW
	}
	if cw < 20 {
		cw = w
	}
	if cw < 20 && w < 20 {
		cw = w
	}
	l := p.Layout(w, h, titleRows)
	ch := l.BodyRows() - p.SpareRows
	if ch > p.MaxH {
		ch = p.MaxH
	}
	if ch < 1 {
		ch = 1
	}
	return cw, ch
}

func StackedLadder(art, subtitle string, width int) TitleLadder {
	return NewTitleLadder(
		MosquitoStackedHeader(art, subtitle, width),
		MosquitoSubtitle(subtitle, width),
		StyleAccent.Bold(true).Render(subtitle),
	)
}

func (p ContentPolicy) ContentWidth(w int) int {
	cw := w - p.WidthPad
	if cw > p.MaxW {
		cw = p.MaxW
	}
	if cw < 20 {
		cw = w
	}
	if cw < 1 {
		cw = 1
	}
	return cw
}
