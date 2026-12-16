package tuikit

import (
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

type ConfirmResultMsg struct {
	Yes      bool
	Canceled bool
	Extra    bool
}

type Confirm struct {
	Message  string
	NoLabel  string
	YesLabel string

	ExtraLabel string
	ExtraKey   string

	focus int

	List        []string
	ListTitle   string
	ListMaxRows int
	listTop     int
	msgTop      int
	w, h        int
}

// SetSize caps the dialog to the host terminal so the buttons stay reachable;
// the message and the list scroll inside it.
func (c Confirm) SetSize(w, h int) Confirm {
	c.w, c.h = w, h
	return c
}

func (c Confirm) modalInnerHeight() int {
	if c.h <= 0 {
		return 0
	}
	h := c.h - 4 // border + vertical padding
	if h < 1 {
		h = 1
	}
	return h
}

func (c Confirm) effectiveListRows() int {
	n := c.ListMaxRows
	if n > len(c.List) {
		n = len(c.List)
	}
	if c.h > 0 {
		max := c.modalInnerHeight() - 4 // 1 message row, 2 blanks, 1 buttons row
		if c.ListTitle != "" {
			max--
		}
		if len(c.List) > n {
			max-- // the "… of N" line
		}
		if max < 1 {
			max = 1
		}
		if n > max {
			n = max
		}
	}
	return n
}

func (c Confirm) SetList(title string, lines []string, maxRows int) Confirm {
	c.ListTitle = title
	c.List = lines
	if maxRows < 1 {
		maxRows = 1
	}
	c.ListMaxRows = maxRows
	c.listTop = 0
	return c
}

func (c Confirm) listScrollable() bool {
	return len(c.List) > c.effectiveListRows()
}

func (c Confirm) listBounds() (from, to int) {
	if len(c.List) == 0 {
		return 0, 0
	}
	n := c.effectiveListRows()
	if n > len(c.List) {
		n = len(c.List)
	}
	from = c.listTop
	if from > len(c.List)-n {
		from = len(c.List) - n
	}
	if from < 0 {
		from = 0
	}
	return from, from + n
}

func (c Confirm) scrollList(dir int) Confirm {
	if !c.listScrollable() {
		return c
	}
	from, to := c.listBounds()
	_ = to
	if dir < 0 && from > 0 {
		c.listTop = from - 1
	}
	if dir > 0 && to < len(c.List) {
		c.listTop = from + 1
	}
	return c
}

func (c Confirm) messageWidth() int {
	w := 72
	if c.w > 0 && c.w-6 < w {
		w = c.w - 6
	}
	if w < 10 {
		w = 10
	}
	return w
}

func (c Confirm) messageLines() []string {
	return strings.Split(wrapLines(c.Message, c.messageWidth()), "\n")
}

func (c Confirm) messageRows() int {
	if c.h <= 0 {
		return len(c.messageLines())
	}
	listBlock := 0
	if len(c.List) > 0 {
		listBlock = c.effectiveListRows()
		if c.ListTitle != "" {
			listBlock++
		}
		if c.listScrollable() {
			listBlock++
		}
	}
	blanks := 1
	if len(c.List) > 0 {
		blanks = 2
	}
	rows := c.modalInnerHeight() - blanks - 1 - listBlock
	if rows < 1 {
		rows = 1
	}
	return rows
}

func (c Confirm) messageScrollable() bool {
	return len(c.messageLines()) > c.messageRows()
}

func (c Confirm) scrollMessage(dir int) Confirm {
	if !c.messageScrollable() {
		return c
	}
	max := len(c.messageLines()) - c.messageRows()
	c.msgTop += dir
	if c.msgTop > max {
		c.msgTop = max
	}
	if c.msgTop < 0 {
		c.msgTop = 0
	}
	return c
}

func (c Confirm) SetFocus(idx int) Confirm {
	if idx < 0 {
		idx = 0
	}
	if idx > c.buttonCount()-1 {
		idx = c.buttonCount() - 1
	}
	c.focus = idx
	return c
}

func NewConfirm(message, noLabel, yesLabel string) Confirm {
	if noLabel == "" {
		noLabel = "No"
	}
	if yesLabel == "" {
		yesLabel = "Yes"
	}
	return Confirm{Message: message, NoLabel: noLabel, YesLabel: yesLabel}
}

func (c Confirm) FocusYes() Confirm {
	return c.SetFocus(c.buttonCount() - 1)
}

func (c Confirm) WithExtra(label, extraKey string) Confirm {
	c.ExtraLabel = label
	c.ExtraKey = extraKey
	return c
}

func (c Confirm) hasExtra() bool { return c.ExtraLabel != "" }

func (c Confirm) buttonCount() int {
	if c.hasExtra() {
		return 3
	}
	return 2
}

func (c Confirm) Init() tea.Cmd { return nil }

func (c Confirm) scrollVertical(dir int) Confirm {
	if c.listScrollable() {
		return c.scrollList(dir)
	}
	return c.scrollMessage(dir)
}

func (c Confirm) Update(msg tea.Msg) (Confirm, tea.Cmd) {
	if mm, ok := msg.(tea.MouseMsg); ok && mm.Action == tea.MouseActionPress {
		switch mm.Button {
		case tea.MouseButtonWheelUp:
			return c.scrollVertical(-1), nil
		case tea.MouseButtonWheelDown:
			return c.scrollVertical(1), nil
		}
		return c, nil
	}
	km, ok := msg.(tea.KeyMsg)
	if !ok {
		return c, nil
	}
	if c.hasExtra() && c.ExtraKey != "" && km.String() == c.ExtraKey {
		return c, func() tea.Msg { return ConfirmResultMsg{Extra: true} }
	}
	switch km.String() {
	case "ctrl+c", "esc", "h", "q", "backspace":
		return c, func() tea.Msg { return ConfirmResultMsg{Canceled: true} }
	case "n", "N":
		return c, func() tea.Msg { return ConfirmResultMsg{Yes: false} }
	case "y", "Y":
		return c, func() tea.Msg { return ConfirmResultMsg{Yes: true} }
	case "left", "shift+tab":
		c.focus = (c.focus - 1 + c.buttonCount()) % c.buttonCount()
		return c, nil
	case "right", "tab":
		c.focus = (c.focus + 1) % c.buttonCount()
		return c, nil
	case "up", "k":
		return c.scrollVertical(-1), nil
	case "down", "j":
		return c.scrollVertical(1), nil
	case "pgup":
		return c.scrollMessage(-c.messageRows()), nil
	case "pgdown":
		return c.scrollMessage(c.messageRows()), nil
	case "home", "g":
		if c.listScrollable() {
			c.listTop = 0
		} else {
			c.msgTop = 0
		}
		return c, nil
	case "end", "G":
		if c.listScrollable() {
			c.listTop = len(c.List) - c.effectiveListRows()
		} else if c.messageScrollable() {
			c.msgTop = len(c.messageLines()) - c.messageRows()
		}
		return c, nil
	case "enter", "l":
		switch {
		case c.focus == 0:
			return c, func() tea.Msg { return ConfirmResultMsg{Yes: false} }
		case c.hasExtra() && c.focus == 1:
			return c, func() tea.Msg { return ConfirmResultMsg{Extra: true} }
		default:
			return c, func() tea.Msg { return ConfirmResultMsg{Yes: true} }
		}
	}
	return c, nil
}

func (c Confirm) messageView() string {
	lines := c.messageLines()
	rows := c.messageRows()
	if rows >= len(lines) {
		return strings.Join(lines, "\n")
	}
	top := c.msgTop
	if max := len(lines) - rows; top > max {
		top = max
	}
	if top < 0 {
		top = 0
	}
	return strings.Join(lines[top:top+rows], "\n")
}

func (c Confirm) View() string {
	btn := func(label string, focused bool) string {
		s := lipgloss.NewStyle().Padding(0, 2)
		if focused {
			s = s.Background(ColorAccent).Foreground(BestContrastOn(ColorAccent)).Bold(true)
		} else {
			s = s.Foreground(ColorOnSurface)
		}
		return s.Render(label)
	}
	parts := []string{btn(c.NoLabel, c.focus == 0)}
	if c.hasExtra() {
		parts = append(parts, btn(c.ExtraLabel, c.focus == 1))
	}
	yesFocus := c.focus == c.buttonCount()-1
	parts = append(parts, btn(c.YesLabel, yesFocus))
	buttons := lipgloss.JoinHorizontal(lipgloss.Top, intersperse(parts, "  ")...)
	// line at 72 columns (the same width the layout caps content at).
	body := lipgloss.NewStyle().Foreground(ColorOnSurface).Render(c.messageView())
	if len(c.List) > 0 {
		from, to := c.listBounds()
		rows := make([]string, 0, to-from+2)
		if c.ListTitle != "" {
			rows = append(rows, StyleMuted.Render("  "+c.ListTitle))
		}
		for _, l := range c.List[from:to] {
			rows = append(rows, "  "+l)
		}
		if c.listScrollable() {
			rows = append(rows, StyleMuted.Render(fmt.Sprintf("  … %d–%d of %d (↑/↓ to scroll)", from+1, to, len(c.List))))
		}
		body = lipgloss.JoinVertical(lipgloss.Left, body, "", strings.Join(rows, "\n"))
	}
	body = lipgloss.JoinVertical(lipgloss.Left, body, "", buttons)
	if len(c.List) == 0 {
		return StyleModal.Render(body)
	}
	width := lipgloss.Width(body)
	if c.ListTitle != "" && lipgloss.Width("  "+c.ListTitle) > width {
		width = lipgloss.Width("  " + c.ListTitle)
	}
	for _, line := range c.List {
		if rowWidth := lipgloss.Width("  " + line); rowWidth > width {
			width = rowWidth
		}
	}
	return StyleModal.Width(width).Render(body)
}

func wrapLines(s string, w int) string {
	out := make([]string, 0, 8)
	for _, line := range strings.Split(s, "\n") {
		out = append(out, wordWrap(line, w))
	}
	return strings.Join(out, "\n")
}

func wordWrap(line string, w int) string {
	if w <= 0 || lipgloss.Width(line) <= w {
		return line
	}
	var out []string
	for _, word := range strings.Fields(line) {
		for len(word) > w {
			out = append(out, word[:w])
			word = word[w:]
		}
		ww := len(word)
		if ww == 0 {
			continue
		}
		if len(out) == 0 {
			out = append(out, word)
			continue
		}
		prev := out[len(out)-1]
		if lipgloss.Width(prev)+1+ww <= w {
			out[len(out)-1] = prev + " " + word
			continue
		}
		out = append(out, word)
	}
	if len(out) == 0 {
		return line
	}
	return strings.Join(out, "\n")
}

func intersperse(parts []string, sep string) []string {
	if len(parts) <= 1 {
		return parts
	}
	out := make([]string, 0, len(parts)*2-1)
	for i, p := range parts {
		if i > 0 {
			out = append(out, sep)
		}
		out = append(out, p)
	}
	return out
}

func (c Confirm) ShortcutsHint() string {
	if c.listScrollable() {
		return StyleHelp.Render("↑/↓ scroll list · ←/→ choose · enter/l submit · esc/h/q back")
	}
	if c.messageScrollable() {
		return StyleHelp.Render(ScrollHint + " · ←/→ choose · enter/l submit · esc/h/q back")
	}
	return StyleHelp.Render("←/→ choose · enter/l submit · esc/h/q back")
}

func (c Confirm) ListBoundsForTest() (from, to int) { return c.listBounds() }
