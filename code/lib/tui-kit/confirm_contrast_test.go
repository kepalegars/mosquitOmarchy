package tuikit

import (
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"
	"github.com/muesli/termenv"
)

func TestConfirmFocusedAnswerBeatsTheAccentFill(t *testing.T) {
	for _, accent := range []string{
		"#b5e61d", // the active theme: bright lime
		"#ffb454", // catppuccin-ish amber
		"#89b4fa", // pastel blue
		"#1e1e2e", // dark base
		"212",     // bare ANSI index — used to defeat every hex parser
		"231",     // bare ANSI index, near-white
	} {
		saved := ColorAccent
		ColorAccent = lipgloss.Color(accent)

		fg := BestContrastOn(ColorAccent)
		ar, ag, ab, ok := colorRGB(ColorAccent)
		if !ok {
			ColorAccent = saved
			t.Fatalf("accent %s did not resolve to RGB", accent)
		}
		won := contrastRatio(ar, ag, ab, mustRGB(t, fg, 0), mustRGB(t, fg, 1), mustRGB(t, fg, 2))
		alt := lipgloss.Color("15")
		if string(fg) == "15" {
			alt = lipgloss.Color("0")
		}
		other := contrastRatio(ar, ag, ab, mustRGB(t, alt, 0), mustRGB(t, alt, 1), mustRGB(t, alt, 2))
		if won <= other {
			t.Errorf("accent %s: chosen text %s scores %.2f, not better than %s (%.2f)", accent, fg, won, alt, other)
		}
		ColorAccent = saved
	}
}

func TestConfirmFocusedAnswerUsesTheComputedColour(t *testing.T) {
	old := lipgloss.ColorProfile()
	lipgloss.SetColorProfile(termenv.ANSI256)
	defer lipgloss.SetColorProfile(old)

	for _, accent := range []string{"#b5e61d", "#1e1e2e", "212", "231"} {
		saved := ColorAccent
		ColorAccent = lipgloss.Color(accent)
		want := BestContrastOn(ColorAccent)

		for _, focused := range []string{"Cancel", "Close"} {
			c := NewConfirm("Close mosquitomarchy?", "Cancel", "Close")
			if focused == "Close" {
				c = c.SetFocus(1)
			}
			raw := c.View()

			expected := lipgloss.NewStyle().
				Padding(0, 2).
				Background(ColorAccent).
				Foreground(want).
				Bold(true).
				Render(focused)
			if !strings.Contains(raw, expected) {
				t.Errorf("accent %s, focused %q: not painted in the computed colour %s\n want run: %q\n got render: %q",
					accent, focused, want, expected, raw)
			}

			cream := lipgloss.NewStyle().
				Padding(0, 2).
				Background(ColorAccent).
				Foreground(ColorOnSurface).
				Bold(true).
				Render(focused)
			if strings.Contains(raw, cream) {
				t.Errorf("accent %s, focused %q: still painted in ColorOnSurface (%s) on the accent fill",
					accent, focused, ColorOnSurface)
			}
		}
		ColorAccent = saved
	}
}

func TestAccentForegroundTracksTheComputedContrast(t *testing.T) {
	for _, accent := range []string{"#b5e61d", "#1e1e2e", "212", "231", "17"} {
		saved := ColorAccent
		ColorAccent = lipgloss.Color(accent)
		if got, want := accentForeground(), BestContrastOn(ColorAccent); got != want {
			t.Errorf("accent %s: accentForeground() = %s, want %s", accent, got, want)
		}
		ColorAccent = saved
	}
}
