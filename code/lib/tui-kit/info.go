package tuikit

import (
	"errors"
	"os/exec"
	"strings"

	"github.com/charmbracelet/bubbles/viewport"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

// InfoDismissedMsg is sent when the user dismisses an Info screen —
// replacement for ui_info's single-OK-button notice.
type InfoDismissedMsg struct{}

// Info is a single, dismissable notice — width/height-bounded and
// scrollable via a viewport, so a long body (e.g. a Readme) wraps to fit
// the terminal and scrolls instead of rendering an oversized, unbounded
// box (StyleModal has no width/height of its own — that's what used to
// make a long Info balloon past the terminal's actual size).
type Info struct {
	text     string
	raw      string
	w, h     int
	recapAt  int // raw line index of the recap's rule; 0 when there is none
	recapY   int // display line of that rule, recomputed on every SetSize
	viewport viewport.Model
}

// A line holding only this marker becomes a rule across the full width of
// the Info viewport. Backends cannot know the terminal width; the screen can.
const infoRuleMarker = "{{RULE}}"

func stretchInfoRules(text string, width int) string {
	if width <= 0 {
		return text
	}
	rule := strings.Repeat("─", width)
	lines := strings.Split(text, "\n")
	for i, line := range lines {
		if strings.TrimSpace(line) == infoRuleMarker {
			lines[i] = rule
		}
	}
	return strings.Join(lines, "\n")
}

func NewInfo(text string) Info {
	return Info{text: text, raw: text, viewport: viewport.New(0, 0)}
}

// SetSize bounds the modal to fit within a w x h terminal, matching the
// Picker/Runner convention (SetSize(m.contentSize())).
//
// The current scroll offset is PRESERVED across the resize: hosts re-size
// their Info defensively on every render (a value-copy View), and creating a
// fresh viewport each time reset YOffset to 0, which made the status screen
// impossible to scroll (each keypress scrolled, the next frame snapped back).
func (i Info) SetSize(w, h int) Info {
	i.w, i.h = w, h
	// Reserve room for the border+padding (StyleModal: 1 rounded border +
	// 2h/1v padding = 4 cols, 4 rows) and the trailing help line.
	vpW := w - 6
	if vpW < 10 {
		vpW = 10
	}
	vpH := h - 6
	if vpH < 3 {
		vpH = 3
	}
	off := i.viewport.YOffset
	i.viewport = viewport.New(vpW, vpH)
	// Re-stretch from the raw text on every resize: a rule sized for an old
	// width must not survive a window resize at that old width.
	i.text = stretchInfoRules(i.raw, vpW)
	rendered := lipgloss.NewStyle().Width(vpW).Render(i.text)
	i.viewport.SetContent(rendered)
	i.recapY = i.recapDisplayLine(vpW)
	i.viewport.SetYOffset(off)
	return i
}

// recapDisplayLine finds where the recap starts in the WRAPPED content, so
// ScrollToRecap can put the count and the first errors on screen instead of
// the last screenful of a 30-entry list.
func (i Info) recapDisplayLine(width int) int {
	if i.recapAt <= 0 {
		return 0
	}
	lines := strings.Split(i.text, "\n")
	if i.recapAt >= len(lines) {
		return 0
	}
	prefix := strings.Join(lines[:i.recapAt], "\n")
	return strings.Count(lipgloss.NewStyle().Width(width).Render(prefix), "\n") + 1
}

// InfoCopiedMsg is sent after `c` copies an Info body to the clipboard. The
// host shows the confirmation; Info itself has no toast of its own, because a
// modal that rendered its own toast would have to fight the modal for the
// screen.
type InfoCopiedMsg struct {
	Bytes int
	Err   error
}

func (i Info) Init() tea.Cmd { return nil }

func (i Info) Update(msg tea.Msg) (Info, tea.Cmd) {
	if km, ok := msg.(tea.KeyMsg); ok {
		switch km.String() {
		case "esc", "enter", "h", "l", "q", "ctrl+c", "backspace":
			return i, func() tea.Msg { return InfoDismissedMsg{} }
		case "c":
			// Copy the WHOLE body, not what the viewport happens to show: the
			// point of this shortcut is to get a log out of the TUI, and a
			// truncated copy is the one case where it is useless.
			//
			// Deliberately does not dismiss the Info: the user is reading a
			// log and wants to paste the bit they are looking at somewhere.
			body := i.text
			return i, func() tea.Msg {
				n, err := copyToClipboard(body)
				return InfoCopiedMsg{Bytes: n, Err: err}
			}
		}
		var cmd tea.Cmd
		i.viewport, cmd = i.viewport.Update(msg)
		return i, cmd
	}
	return i, nil
}

// copyToClipboard puts text on the system clipboard, trying the Wayland tool
// first and the X11 ones after, and reports how many bytes went in.
//
// wl-copy is detached on purpose: it FORKs to keep owning the selection, so
// waiting for it would hang the TUI until something else takes the clipboard.
// The byte count is measured on the input, since nothing reads it back.
func copyToClipboard(text string) (int, error) {
	n := len(text)
	switch {
	case lookPath("wl-copy"):
		// `wl-copy` with no argument reads stdin and stays in the background
		// to serve the selection; the shell backgrounds it so Info's Update
		// does not block on it.
		cmd := exec.Command("sh", "-c", "wl-copy")
		cmd.Stdin = strings.NewReader(text)
		cmd.Stdout, cmd.Stderr = nil, nil
		if err := cmd.Start(); err != nil {
			return 0, err
		}
		// Reap it in the background; a wl-copy that outlives us is normal.
		go func() { _ = cmd.Wait() }()
		return n, nil
	case lookPath("xclip"):
		return n, feedTo(exec.Command("xclip", "-selection", "clipboard"), text)
	case lookPath("xsel"):
		return n, feedTo(exec.Command("xsel", "--clipboard", "--input"), text)
	}
	return 0, errors.New("no clipboard tool found (install wl-clipboard, xclip or xsel)")
}

// feedTo pipes text into a clipboard command's stdin and waits for it.
func feedTo(cmd *exec.Cmd, text string) error {
	cmd.Stdin = strings.NewReader(text)
	return cmd.Run()
}

func lookPath(bin string) bool {
	_, err := exec.LookPath(bin)
	return err == nil
}

func (i Info) View() string {
	body := i.viewport.View()
	return StyleModal.Render(body)
}

// ShortcutsHint returns the bottom-row shortcut hint for this Info:
// "↑/↓ scroll · c copy · esc/h/q/enter/l to continue" when the body is long enough
// to scroll, "c copy · esc/h/q/enter/l to continue" otherwise. `c` is always
// offered — this is the screen that shows logs, and getting a log out of it is
// the whole point (a truncated copy would be useless, so it copies the entire
// body).
func (i Info) ShortcutsHint() string {
	scrollable := i.viewport.Height > 0 && i.viewport.TotalLineCount() > i.viewport.Height
	if scrollable {
		return StyleHelp.Render("↑/↓ scroll · c copy · esc/h/q/enter/l to continue")
	}
	return StyleHelp.Render("c copy · esc/h/q/enter/l to continue")
}
