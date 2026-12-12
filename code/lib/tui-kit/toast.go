package tuikit

import (
	"time"

	tea "github.com/charmbracelet/bubbletea"
)

const (
	toastLifetimeOK   = 10 * time.Second
	toastLifetimeWarn = 10 * time.Second
)

type ToastExpireMsg struct{ Gen int }

func ToastExpireCmd(gen int, d time.Duration) tea.Cmd {
	if d <= 0 {
		d = toastLifetimeOK
	}
	return tea.Tick(d, func(time.Time) tea.Msg { return ToastExpireMsg{Gen: gen} })
}

func toastLifetimeFor(kind toastKind) time.Duration {
	if kind == toastWarn || kind == toastErr {
		return toastLifetimeWarn
	}
	return toastLifetimeOK
}

type Toast struct {
	text string
	kind toastKind
	gen  int
}

type toastKind int

const (
	toastNone toastKind = iota
	toastOK
	toastWarn
	toastErr
)

func (t Toast) set(kind toastKind, text string) (Toast, tea.Cmd) {
	t.kind = kind
	t.text = text
	t.gen++
	return t, ToastExpireCmd(t.gen, toastLifetimeFor(kind))
}

func (t Toast) SetOK(text string) (Toast, tea.Cmd)   { return t.set(toastOK, text) }
func (t Toast) SetWarn(text string) (Toast, tea.Cmd) { return t.set(toastWarn, text) }
func (t Toast) SetErr(text string) (Toast, tea.Cmd)  { return t.set(toastErr, text) }

func (t Toast) Gen() int { return t.gen }

func (t Toast) ExpireCmd() tea.Cmd {
	if t.kind == toastNone {
		return nil
	}
	return ToastExpireCmd(t.gen, toastLifetimeFor(t.kind))
}

func (t Toast) Expire(gen int) Toast {
	if gen == t.gen {
		return t.Clear()
	}
	return t
}

func (t Toast) Clear() Toast {
	t.kind = toastNone
	t.text = ""
	return t
}

func (t Toast) ClearNonCritical() Toast {
	if t.kind == toastErr {
		return t
	}
	return t.Clear()
}

func (t Toast) Update(msg tea.Msg) Toast {
	if m, ok := msg.(ToastExpireMsg); ok {
		return t.Expire(m.Gen)
	}
	return t
}

func (t Toast) View() string {
	switch t.kind {
	case toastOK:
		return StyleOK.Render("✓ " + t.text)
	case toastWarn:
		return StyleWarn.Render("! " + t.text)
	case toastErr:
		return StyleErr.Render("✗ " + t.text)
	default:
		return ""
	}
}
