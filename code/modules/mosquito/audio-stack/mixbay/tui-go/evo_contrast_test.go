package main

import (
	"testing"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

func TestEVOPaletteContrastOnAccent(t *testing.T) {
	saved := tuikit.ColorAccent
	defer func() { tuikit.ColorAccent = saved }()

	for _, tc := range []struct {
		accent string
		want   lipgloss.Color
	}{
		{"#f8f8f2", lipgloss.Color("0")},
		{"#1e1e2e", lipgloss.Color("15")},
	} {
		tuikit.ColorAccent = lipgloss.Color(tc.accent)
		pal := evoPalette()
		if pal[cOnAccent] != tc.want {
			t.Errorf("accent %s: on-accent text = %s, want %s", tc.accent, pal[cOnAccent], tc.want)
		}
		if pal[cWhite] != tuikit.ColorOnSurface {
			t.Errorf("accent %s: body text changed to %s", tc.accent, pal[cWhite])
		}
	}
}
