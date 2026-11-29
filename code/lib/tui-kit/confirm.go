package tuikit

import (
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

// ConfirmResultMsg replaces ui_confirm's "0 = yes, 1 = no/cancel" contract
// — but unlike that bash contract, Esc/Ctrl+C (Canceled) is kept distinct
// from an explicit "No" answer (Yes:false, Canceled:false). They read the
// same for a plain yes/no question, but not every confirm here is a plain
// yes/no question: some (e.g. "Install into the default wine prefix?")
// use the No button for a real, deliberate alternative path, not "abort".
// Esc must always mean "back out of this screen", never "press the button
// on the left" — a host's Update() should check Canceled before Yes.
//
// Extra carries an optional third button's choice (see Confirm.WithExtra):
// it is only ever true for a Confirm built with an ExtraLabel. Hosts that
// don't use it can keep checking only Canceled/Yes.
type ConfirmResultMsg struct {
	Yes      bool
	Canceled bool
	Extra    bool
}

// Confirm is a modal yes/no dialog. Left/Right or Tab cycles the focused
// button, Enter (or vim's `l`) submits, y/n are direct shortcuts for an
// explicit yes/no answer, ctrl+c/esc/h/q always cancel (back out, matching
// Picker's and TextInput's own ctrl+c/esc convention — never conflated with the
// No button, see ConfirmResultMsg's own doc comment).
//
// A Confirm may optionally carry a third button (WithExtra), rendered
// between No and Yes: e.g. "No / Re-check / Yes". It is purely additive —
// with no extra label the dialog is exactly the classic two-button one.
type Confirm struct {
	Message  string
	NoLabel  string
	YesLabel string

	// ExtraLabel, when non-empty, adds a third button between No and Yes.
	// ExtraKey, when non-empty, is a single-character shortcut for it (e.g.
	// "r" for "Re-check"), like y/n for Yes/No.
	ExtraLabel string
	ExtraKey   string

	// focus is the index of the focused button over the active button list
	// ([No, Extra?, Yes]).
	focus int

	// List is an optional scrollable list shown between the message and the
	// buttons: the answer together with the evidence it is based on. A confirm
	// that says "this will touch 21 plugins" without naming them is a confirm
	// nobody can answer, and one that prints all 21 pushes the modal off the
	// screen — so the list is a window that scrolls instead.
	//
	// ListMaxRows is how many rows that window shows. The host sets it from the
	// space it can give the dialog, because a modal is unsized and the kit
	// cannot know the terminal.
	List        []string
	ListTitle   string
	ListMaxRows int
	// listTop is the index of the first visible row.
	listTop int
}

// SetList gives the dialog a scrollable list under the message.
//
// maxRows caps the visible window: the dialog is unsized, so the host decides
// how much of the terminal the list may take. A list no longer than maxRows is
// shown whole and the dialog renders exactly as it did without the list.
//
// With no lines the call changes nothing, which is what keeps every existing
// dialog in these apps byte-identical.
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

// listScrollable reports whether the list has rows hidden below the window.
func (c Confirm) listScrollable() bool {
	return len(c.List) > c.ListMaxRows
}

// listBounds is the window of rows to draw, clamped so scrolling can never walk
// past either end — a list of 3 with a window of 5 must not show blank rows to
// fill the window.
func (c Confirm) listBounds() (from, to int) {
	if len(c.List) == 0 {
		return 0, 0
	}
	n := c.ListMaxRows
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

// scrollList moves the list window. dir is +1 for down.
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

// SetFocus focuses one of the dialog's buttons by index (0 = first, last = Yes).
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

// FocusYes starts the dialog with the Yes button focused, for prompts whose
// recommended/default answer is yes (cleanup confirmations, for example).
func (c Confirm) FocusYes() Confirm {
	return c.SetFocus(c.buttonCount() - 1)
}

// WithExtra returns a copy of the Confirm with an optional third button,
// rendered between No and Yes and reported via ConfirmResultMsg.Extra.
// An empty label leaves the Confirm unchanged (classic two-button dialog).
// extraKey is an optional single-character shortcut (empty = none).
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

func (c Confirm) Update(msg tea.Msg) (Confirm, tea.Cmd) {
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
		// Scrolling the list, not the buttons: ↑/↓ moved nothing here before,
		// and a list that cannot be scrolled is a list too long to read.
		return c.scrollList(-1), nil
	case "down", "j":
		return c.scrollList(1), nil
	case "home":
		c.listTop = 0
		return c, nil
	case "end":
		if c.listScrollable() {
			c.listTop = len(c.List) - c.ListMaxRows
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

func (c Confirm) View() string {
	btn := func(label string, focused bool) string {
		s := lipgloss.NewStyle().Padding(0, 2)
		if focused {
			// The focused answer is carried by the FILLED BACKGROUND; the
			// label itself stays a neutral instead of the lime accent, which
			// read as a status ("go!") rather than as one of the answers.
			//
			// Which neutral depends on the fill, and the fill is the ACTIVE
			// THEME's accent: ColorOnSurface (a light grey) is unreadable on a
			// pale yellow theme, and hardcoding either answer is wrong for half
			// the users. So black or white is computed from the accent's own
			// luminance by WCAG contrast ratio, and whichever scores higher
			// wins. "Close mosquitomarchy" / "See log" are unreadable with the
			// wrong one.
			s = s.Background(ColorAccent).Foreground(BestContrastOn(ColorAccent)).Bold(true)
		} else {
			// Plain foreground, not ColorSubtle: an answer you are NOT
			// currently on is still a first-class option, and the dialog body
			// (accent frame) reads as white text throughout.
			s = s.Foreground(ColorOnSurface)
		}
		return s.Render(label)
	}
	// Focus index maps over the rendered order [No, Extra?, Yes]; the No
	// button is focus 0, so `!yesFocus` becomes `focus == 0`, and the rest
	// follows.
	parts := []string{btn(c.NoLabel, c.focus == 0)}
	if c.hasExtra() {
		parts = append(parts, btn(c.ExtraLabel, c.focus == 1))
	}
	yesFocus := c.focus == c.buttonCount()-1
	parts = append(parts, btn(c.YesLabel, yesFocus))
	buttons := lipgloss.JoinHorizontal(lipgloss.Top, intersperse(parts, "  ")...)
	// Wrap the message: a modal is unsized (the host gives it the whole
	// content space), so a long single line used to push the modal past the
	// narrow default window and break its frame. Word-wrap every message
	// line at 72 columns (the same width the layout caps content at).
	body := lipgloss.NewStyle().Foreground(ColorOnSurface).Render(wrapLines(c.Message, 72))
	// The list goes between the message and the buttons, indented so it reads as
	// evidence under the question rather than as a fourth answer.
	if len(c.List) > 0 {
		from, to := c.listBounds()
		rows := make([]string, 0, to-from+2)
		if c.ListTitle != "" {
			rows = append(rows, StyleMuted.Render("  "+c.ListTitle))
		}
		for _, l := range c.List[from:to] {
			rows = append(rows, "  "+l)
		}
		// Say how much is out of view instead of letting the window look like
		// the whole list — a truncated confirmation that does not admit being
		// truncated is worse than no confirmation.
		if c.listScrollable() {
			rows = append(rows, StyleMuted.Render(fmt.Sprintf("  … %d–%d of %d (↑/↓ to scroll)", from+1, to, len(c.List))))
		}
		body = lipgloss.JoinVertical(lipgloss.Left, body, "", strings.Join(rows, "\n"))
	}
	body = lipgloss.JoinVertical(lipgloss.Left, body, "", buttons)
	if len(c.List) == 0 {
		return StyleModal.Render(body)
	}
	// Size from the WHOLE list, not only the visible window: scrolling past a
	// longer hidden row must not resize the confirmation prompt.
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

// wrapLines word-wraps the message text (left-aligned) so long lines can
// not overflow a narrow frame.
func wrapLines(s string, w int) string {
	out := make([]string, 0, 8)
	for _, line := range strings.Split(s, "\n") {
		out = append(out, wordWrap(line, w))
	}
	return strings.Join(out, "\n")
}

// wordWrap reflows one line at `w` columns (ansi-aware via lipgloss width),
// greedy: a word moves to the next line when it would not fit, and is only
// hard-split when it is alone longer than the whole width.
func wordWrap(line string, w int) string {
	if w <= 0 || lipgloss.Width(line) <= w {
		return line
	}
	var out []string
	for _, word := range strings.Fields(line) {
		// A single word longer than the whole width is hard-split.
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

// intersperse joins parts with sep between each pair (the old View used
// JoinHorizontal(..., a, "  ", b); this keeps the same layout for any
// number of buttons).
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

// ShortcutsHint returns the bottom-row shortcut hint for a Confirm:
// "←/→ choose · enter/l submit · esc/h/q back" — matches every Confirm's
// controls (Left/Right or Tab to move focus, Enter or `l` to submit, Esc/Ctrl+C
// or `h` to cancel).
func (c Confirm) ShortcutsHint() string {
	if c.listScrollable() {
		// The arrows are on the two jobs at once here, so the hint has to say
		// which is which: ↑/↓ walk the list, ←/→ pick an answer.
		return StyleHelp.Render("↑/↓ scroll list · ←/→ choose · enter/l submit · esc/h/q back")
	}
	return StyleHelp.Render("←/→ choose · enter/l submit · esc/h/q back")
}

// ListBoundsForTest exposes the visible window. A test in another module has to
// be able to assert that a long list really is capped, and that is a property
// of the widget, not of the host that filled it.
func (c Confirm) ListBoundsForTest() (from, to int) { return c.listBounds() }
