package main

import (
	"regexp"
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"
	tuikit "mosquitomarchy.local/tui-kit"
)

var ansiSGR = regexp.MustCompile(`\x1b\[[0-9;]*[a-zA-Z]`)

// line count catches it.
func TestViewNeverOverflows(t *testing.T) {
	screens := []struct {
		name string
		nav  []screen
	}{
		{"main", []screen{scrMain}},
		{"status", []screen{scrMain, scrStatus}},
		{"setup", []screen{scrMain, scrSetup}},
		{"update", []screen{scrMain, scrUpdate}},
		{"backup", []screen{scrMain, scrBackup}},
		{"settings", []screen{scrMain, scrSettings}},
		{"keybindings", []screen{scrMain, scrKB}},
		{"health", []screen{scrMain, scrHealth}},
		{"confirm", []screen{scrMain, scrConfirm}},
		{"theme-folder", []screen{scrMain, scrThemeFolder}},
		{"theme-image", []screen{scrMain, scrThemeImage}},
		{"theme-done", []screen{scrMain, scrThemeDone}},
	}
	sizes := [][2]int{
		{74, 18}, {80, 20}, {90, 22}, {100, 24}, {110, 26},
		{120, 30}, {140, 36}, {160, 50},
		{60, 40}, {48, 60}, {200, 14}, {30, 12}, {20, 8},
	}

	for _, sc := range screens {
		for _, sz := range sizes {
			w, h := sz[0], sz[1]
			m := initialModel()
			m.w, m.h = w, h
			m.nav = sc.nav

			out := m.View()
			if out == "" {
				continue
			}
			plain := ansiSGR.ReplaceAllString(out, "")
			gotH := lipgloss.Height(plain)
			if gotH > h {
				t.Errorf("%s at %dx%d: rendered %d lines, window is %d — "+
					"the terminal scrolls and the title is lost", sc.name, w, h, gotH, h)
			}
			gotW := lipgloss.Width(plain)
			if gotW > w {
				t.Errorf("%s at %dx%d: widest line is %d columns, window is %d",
					sc.name, w, h, gotW, w)
			}
		}
	}
}

func TestHomeTitleNeverWraps(t *testing.T) {
	for w := 30; w <= 200; w++ {
		for _, h := range []int{10, 18, 24, 40, 60} {
			m := initialModel()
			m.w, m.h = w, h
			title := ansiSGR.ReplaceAllString(m.homeTitle(), "")
			if title == "" {
				t.Fatalf("empty home title at %dx%d", w, h)
			}
			for i, line := range strings.Split(title, "\n") {
				if lw := lipgloss.Width(line); lw > w {
					t.Fatalf("%dx%d: title line %d is %d columns wide — it was wrapped, not shrunk",
						w, h, i, lw)
				}
			}
		}
	}
}

func TestHomeTitleMatchesItsReserve(t *testing.T) {
	for w := 40; w <= 200; w += 7 {
		for h := 10; h <= 60; h += 5 {
			m := initialModel()
			m.w, m.h = w, h
			reserved := m.homeBannerReserve()
			drawn := lipgloss.Height(ansiSGR.ReplaceAllString(m.homeTitle(), ""))
			if reserved != drawn {
				t.Errorf("%dx%d: reserve says %d rows, title draws %d",
					w, h, reserved, drawn)
			}
		}
	}
}

func TestContentSizeFitsTheGap(t *testing.T) {
	for w := 40; w <= 200; w += 3 {
		for h := 10; h <= 60; h += 2 {
			m := initialModel()
			m.w, m.h = w, h
			_, body := m.contentSize()
			titleRows := m.homeBannerReserve()
			if m.top() != scrMain {
				titleRows = subScreenTitleRows
			}
			gap := h - titleRows - tuikit.BarRows
			if body > gap {
				t.Errorf("%dx%d: panel is %d rows but only %d are free "+
					"(title %d + bar %d)", w, h, body, gap, titleRows, tuikit.BarRows)
			}
		}
	}
}

func TestHomeTitleUsesTheWindowNotThePanelCap(t *testing.T) {
	m := initialModel()
	m.w, m.h = 200, 44
	if got := m.contentWidth(); got != 92 {
		t.Fatalf("precondition: panel width = %d, want the 92 cap", got)
	}
	if title := ansiSGR.ReplaceAllString(m.homeTitle(), ""); !strings.Contains(title, "███") {
		t.Errorf("on a 200-column terminal the title is not the boxed wordmark: %q", title)
	}

	m.w = 80
	if title := ansiSGR.ReplaceAllString(m.homeTitle(), ""); strings.Contains(title, "███") || !strings.Contains(title, "┌") {
		t.Errorf("on an 80-column terminal the title should be the one-line box: %q", title)
	}
}

func TestHomeTitleUsesOneColumnOfMargin(t *testing.T) {
	for _, tc := range []struct {
		w    int
		want bool
	}{{123, true}, {122, false}} {
		m := initialModel()
		m.w, m.h = tc.w, 40
		title := ansiSGR.ReplaceAllString(m.homeTitle(), "")
		if got := strings.Contains(title, "███"); got != tc.want {
			t.Errorf("%d columns: boxed wordmark = %v, want %v", tc.w, got, tc.want)
		}
	}
}

func TestHomeTitleIsASCIIAtTheDefaultWindow(t *testing.T) {
	m := initialModel()
	m.w, m.h = 130, 36
	title := ansiSGR.ReplaceAllString(m.homeTitle(), "")
	if strings.Contains(title, "┌") {
		t.Fatalf("130x36 fell back to the plain-text box instead of ASCII: %q", title)
	}
	if !strings.Contains(title, "███") {
		t.Fatalf("130x36 does not show the ANSI Shadow wordmark: %q", title)
	}
	if got := lipgloss.Height(title); got < 4 {
		t.Fatalf("130x36 title is %d rows, want the multi-row ASCII wordmark", got)
	}
}

func TestHomeTitleNeverOverflows(t *testing.T) {
	for w := 20; w <= 240; w += 7 {
		m := initialModel()
		m.w, m.h = w, 40
		layout := m.homeLayout()
		lines := strings.Split(strings.TrimRight(m.homeTitle(), "\n"), "\n")
		if len(lines) > layout.TitleRows {
			t.Fatalf("w=%d: title drew %d lines but budgeted %d", w, len(lines), layout.TitleRows)
		}
		for _, l := range lines {
			if lw := lipgloss.Width(l); lw > w {
				t.Fatalf("w=%d: a title line is %d columns: %q", w, lw, l)
			}
		}
	}
}
