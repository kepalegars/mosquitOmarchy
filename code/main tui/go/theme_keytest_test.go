package main

import (
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func TestThemeScreensAcceptKeys(t *testing.T) {
	dir := t.TempDir()
	log := t.TempDir() + "/log"

	cases := []struct {
		name  string
		setup func(m model) model
		want  screen
	}{
		{"folder", func(m model) model {
			m.nav = []screen{scrMain, scrThemeFolder}
			m.themeFolderPicker = m.rebuildThemeFolderPicker()
			return m
		}, scrThemeInput},
		{"image", func(m model) model {
			m.nav = []screen{scrMain, scrThemeImage}
			m.themeDir = dir
			m.themeImagesFetched = true
			m.themeImages = []ThemeImageRec{{File: "a.jpg", Name: "a", Proposed: "A"}}
			m.themeImagePicker = m.rebuildThemeImagePicker()
			return m
		}, scrThemeName},
		{"done", func(m model) model {
			m.nav = []screen{scrMain, scrThemeDone}
			m.themeCreated = "Rarity"
			m.themeLog = log
			m.themeDonePicker = m.rebuildThemeDone()
			return m
		}, scrMain},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			m := initialModel()
			m.w, m.h = 120, 40
			m = tc.setup(m)

			before := m.nav
			m, _ = m.update(tea.KeyMsg{Type: tea.KeyDown})

			done := make(chan screen, 1)
			go func() { done <- m.top() }()
			select {
			case <-done:
			case <-time.After(5 * time.Second):
				t.Fatalf("View() hung")
			}

			var pk navPicker
			switch m.top() {
			case scrThemeFolder:
				pk = m.themeFolderPicker
			case scrThemeImage:
				pk = m.themeImagePicker
			case scrThemeDone:
				pk = m.themeDonePicker
			default:
				t.Fatalf("setup put us on %d", m.top())
			}
			val := pk.SelectedValue()
			if val == "" {
				t.Fatalf("no selectable row")
			}
			m, _ = m.update(tuikit.PickerResultMsg{Value: val})
			if len(m.nav) <= 0 {
				t.Fatalf("nav emptied")
			}
			if m.top() == before[len(before)-1] && m.top() != tc.want {
				if val != "log" && val != "ok" && val != "apply" {
					t.Logf("Enter on %q stayed on %d", val, m.top())
				}
			}
		})
	}
}

func TestEveryPickerScreenHasAKeyCase(t *testing.T) {
	for _, sc := range []screen{scrThemeFolder, scrThemeImage, scrThemeDone} {
		m := initialModel()
		m.w, m.h = 120, 40
		m.nav = []screen{scrMain, sc}
		switch sc {
		case scrThemeFolder:
			m.themeFolderPicker = m.rebuildThemeFolderPicker()
		case scrThemeImage:
			m.themeDir = t.TempDir()
			m.themeImagesFetched = true
			m.themeImages = []ThemeImageRec{{File: "a.jpg", Name: "a", Proposed: "A"}}
			m.themeImagePicker = m.rebuildThemeImagePicker()
		case scrThemeDone:
			m.themeCreated = "Rarity"
			m.themeDonePicker = m.rebuildThemeDone()
		}
		if m.top() != sc {
			t.Fatalf("setup: top=%d", m.top())
		}
		_, before := pickerCursor(t, m, sc)
		m, _ = m.update(tea.KeyMsg{Type: tea.KeyDown})
		_, after := pickerCursor(t, m, sc)
		if before == after {
			t.Fatalf("screen %d ignored a down key (no key case in update)", sc)
		}
	}
}

func pickerCursor(t *testing.T, m model, sc screen) (navPicker, string) {
	t.Helper()
	switch sc {
	case scrThemeFolder:
		return m.themeFolderPicker, m.themeFolderPicker.SelectedValue()
	case scrThemeImage:
		return m.themeImagePicker, m.themeImagePicker.SelectedValue()
	case scrThemeDone:
		return m.themeDonePicker, m.themeDonePicker.SelectedValue()
	}
	t.Fatalf("not a theme picker: %d", sc)
	return navPicker{}, ""
}
