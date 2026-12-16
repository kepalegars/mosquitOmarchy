package tuikit

import (
	"errors"
	"os/exec"
	"strings"

	"github.com/charmbracelet/bubbles/viewport"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

type InfoDismissedMsg struct{}

type Info struct {
	text     string
	raw      string
	w, h     int
	recapAt  int // raw line index of the recap's rule; 0 when there is none
	recapY   int // display line of that rule, recomputed on every SetSize
	viewport viewport.Model
}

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

func (i Info) SetSize(w, h int) Info {
	i.w, i.h = w, h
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
	i.text = stretchInfoRules(i.raw, vpW)
	rendered := lipgloss.NewStyle().Width(vpW).Render(i.text)
	i.viewport.SetContent(rendered)
	i.recapY = i.recapDisplayLine(vpW)
	i.viewport.SetYOffset(off)
	return i
}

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

type InfoCopiedMsg struct {
	Bytes int
	Err   error
}

func (i Info) Init() tea.Cmd { return nil }

func (i Info) Update(msg tea.Msg) (Info, tea.Cmd) {
	km, ok := msg.(tea.KeyMsg)
	if !ok {
		var cmd tea.Cmd
		i.viewport, cmd = i.viewport.Update(msg)
		return i, cmd
	}
	switch km.String() {
	case "esc", "enter", "h", "l", "q", "ctrl+c", "backspace":
		return i, func() tea.Msg { return InfoDismissedMsg{} }
	case "c":
		body := i.text
		return i, func() tea.Msg {
			n, err := copyToClipboard(body)
			return InfoCopiedMsg{Bytes: n, Err: err}
		}
	case "home", "g":
		i.viewport.GotoTop()
		return i, nil
	case "end", "G":
		i.viewport.GotoBottom()
		return i, nil
	}
	var cmd tea.Cmd
	i.viewport, cmd = i.viewport.Update(msg)
	return i, cmd
}

func copyToClipboard(text string) (int, error) {
	n := len(text)
	switch {
	case lookPath("wl-copy"):
		cmd := exec.Command("sh", "-c", "wl-copy")
		cmd.Stdin = strings.NewReader(text)
		cmd.Stdout, cmd.Stderr = nil, nil
		if err := cmd.Start(); err != nil {
			return 0, err
		}
		go func() { _ = cmd.Wait() }()
		return n, nil
	case lookPath("xclip"):
		return n, feedTo(exec.Command("xclip", "-selection", "clipboard"), text)
	case lookPath("xsel"):
		return n, feedTo(exec.Command("xsel", "--clipboard", "--input"), text)
	}
	return 0, errors.New("no clipboard tool found (install wl-clipboard, xclip or xsel)")
}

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

func (i Info) ShortcutsHint() string {
	scrollable := i.viewport.Height > 0 && i.viewport.TotalLineCount() > i.viewport.Height
	if scrollable {
		return StyleHelp.Render(ScrollHint + " · c copy · esc/h/q/enter/l to continue")
	}
	return StyleHelp.Render("c copy · esc/h/q/enter/l to continue")
}
