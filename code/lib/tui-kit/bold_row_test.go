package tuikit

import (
	"regexp"
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"
	"github.com/muesli/termenv"
)

var boldSGR = regexp.MustCompile(`\x1b\[(?:[0-9]+;)*1(?:;[0-9]+)*m`)

func TestBoldRowIsBold(t *testing.T) {
	old := lipgloss.ColorProfile()
	lipgloss.SetColorProfile(termenv.ANSI256)
	defer lipgloss.SetColorProfile(old)

	items := []PickerItem{
		{Display: "Selected", Value: "a"},
		{Display: "Readme", Value: "b", Bold: true},
		{Display: "Plain", Value: "c"},
	}
	out := NewPicker("", items).SetSize(80, 8).View()

	check := func(name string, wantBold bool) {
		for _, line := range strings.Split(out, "\n") {
			if !strings.Contains(line, name) {
				continue
			}
			before, _, _ := strings.Cut(line, name)
			if gotBold := boldSGR.MatchString(before); gotBold != wantBold {
				t.Fatalf("%q bold=%v, want %v; line=%q", name, gotBold, wantBold, line)
			}
			return
		}
		t.Fatalf("%q row not rendered", name)
	}
	check("Readme", true)
	check("Plain", false)
}
