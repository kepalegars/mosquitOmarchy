package tuikit

import (
	"github.com/charmbracelet/bubbles/viewport"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

type InfoConfirm struct {
	Message  string
	NoLabel  string
	YesLabel string
	yesFocus bool
	w, h     int
	viewport viewport.Model
}

func NewInfoConfirm(message, noLabel, yesLabel string) InfoConfirm {
	if noLabel == "" {
		noLabel = "No"
	}
	if yesLabel == "" {
		yesLabel = "Yes"
	}
	return InfoConfirm{
		Message:  message,
		NoLabel:  noLabel,
		YesLabel: yesLabel,
		viewport: viewport.New(0, 0),
	}
}

func (c InfoConfirm) SetSize(w, h int) InfoConfirm {
	c.w, c.h = w, h
	vpW := w - 6
	if vpW < 10 {
		vpW = 10
	}
	vpH := h - 8
	if vpH < 3 {
		vpH = 3
	}
	c.viewport = viewport.New(vpW, vpH)
	c.viewport.SetContent(lipgloss.NewStyle().Width(vpW).Render(c.Message))
	return c
}

func (c InfoConfirm) Init() tea.Cmd { return nil }

func (c InfoConfirm) Update(msg tea.Msg) (InfoConfirm, tea.Cmd) {
	km, ok := msg.(tea.KeyMsg)
	if !ok {
		var cmd tea.Cmd
		c.viewport, cmd = c.viewport.Update(msg)
		return c, cmd
	}
	switch km.String() {
	case "ctrl+c", "esc", "h", "q", "backspace":
		return c, func() tea.Msg { return ConfirmResultMsg{Canceled: true} }
	case "n", "N":
		return c, func() tea.Msg { return ConfirmResultMsg{Yes: false} }
	case "y", "Y":
		return c, func() tea.Msg { return ConfirmResultMsg{Yes: true} }
	case "left", "right", "tab", "shift+tab":
		c.yesFocus = !c.yesFocus
		return c, nil
	case "enter", "l":
		return c, func() tea.Msg { return ConfirmResultMsg{Yes: c.yesFocus} }
	case "home", "g":
		c.viewport.GotoTop()
		return c, nil
	case "end", "G":
		c.viewport.GotoBottom()
		return c, nil
	}
	var cmd tea.Cmd
	c.viewport, cmd = c.viewport.Update(msg)
	return c, cmd
}

func (c InfoConfirm) View() string {
	btn := func(label string, focused bool) string {
		s := lipgloss.NewStyle().Padding(0, 2)
		if focused {
			s = s.Background(ColorAccent).Foreground(BestContrastOn(ColorAccent)).Bold(true)
		} else {
			s = s.Foreground(ColorSubtle)
		}
		return s.Render(label)
	}
	buttons := lipgloss.JoinHorizontal(lipgloss.Top,
		btn(c.NoLabel, !c.yesFocus), "  ", btn(c.YesLabel, c.yesFocus))
	body := c.viewport.View() + "\n\n" + buttons
	return StyleModal.Render(body)
}

func (c InfoConfirm) ShortcutsHint() string {
	if c.viewport.Height > 0 && c.viewport.TotalLineCount() > c.viewport.Height {
		return StyleHelp.Render(ScrollHint + " · ←/→ choose · enter/l submit · esc/h/q back")
	}
	return StyleHelp.Render("←/→ choose · enter/l submit · esc/h/q back")
}
