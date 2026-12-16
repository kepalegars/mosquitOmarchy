package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func searchModel() model {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrPluginList}
	m.pluginCache = []PluginItem{
		{Display: "Arturia", Value: "vendor:Arturia", Kind: "folder"},
		{Display: "Analog Lab V", Value: "vst:analog", Kind: "plugin", Parent: "vendor:Arturia", Formats: "vst3", Enabled: true},
		{Display: "Serum 2", Value: "vst:serum", Kind: "plugin", Formats: "vst2", Enabled: true},
	}
	m.pluginChecked = map[string]bool{"vst:analog": true, "vst:serum": true}
	m.pluginOrig = map[string]bool{"vst:analog": true, "vst:serum": true}
	m.folderExpanded = map[string]bool{}
	m.rebuildPluginPicker()
	return m
}

func typeKeys(t *testing.T, m model, keys ...tea.KeyMsg) model {
	t.Helper()
	for _, k := range keys {
		m = updateModel(t, m, k)
	}
	return m
}

func runeKeys(s string) []tea.KeyMsg {
	out := make([]tea.KeyMsg, 0, len(s))
	for _, r := range s {
		out = append(out, tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}})
	}
	return out
}

func TestSearchKeyFlow(t *testing.T) {
	m := searchModel()
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyCtrlK})
	if !m.picker.Searching() {
		t.Fatal("ctrl+k did not open search")
	}
	m = typeKeys(t, m, runeKeys("analog")...)
	if m.picker.SearchQuery() != "analog" {
		t.Fatalf("query = %q, want analog", m.picker.SearchQuery())
	}
	if rows := m.picker.Items(); len(rows) != 1 || rows[0].Value != "vst:analog" {
		t.Fatalf("filtered rows = %+v, want the collapsed Analog Lab V child", rows)
	}
	if !m.pluginChecked["vst:analog"] || !m.pluginChecked["vst:serum"] {
		t.Fatalf("searching mutated checked values: %+v", m.pluginChecked)
	}
	if !strings.Contains(stripANSI(m.picker.ShortcutsHint()), "1/1") {
		t.Fatalf("footer omits n/m: %q", m.picker.ShortcutsHint())
	}
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyEsc})
	if m.picker.Searching() || m.picker.SearchQuery() != "" {
		t.Fatalf("esc should close and clear search: open=%v query=%q", m.picker.Searching(), m.picker.SearchQuery())
	}
	if rows := m.picker.Items(); len(rows) < 2 {
		t.Fatalf("closing search left %d rows, want the full list", len(rows))
	}

	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'/'}})
	if !m.picker.Searching() {
		t.Fatal("/ did not open search")
	}
	m = typeKeys(t, m, runeKeys("vst2")...)
	if rows := m.picker.Items(); len(rows) != 1 || rows[0].Value != "vst:serum" {
		t.Fatalf("format search = %+v, want Serum only", rows)
	}
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyEsc})
}

func TestSearchFrameKeepsListInPlace(t *testing.T) {
	m := searchModel()
	m.folderExpanded["vendor:Arturia"] = true
	m.rebuildPluginPicker()
	lineOf := func(text string) int {
		for i, line := range strings.Split(m.View(), "\n") {
			if strings.Contains(line, text) {
				return i
			}
		}
		return -1
	}
	closed := lineOf("Analog Lab V")
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyCtrlK})
	open := lineOf("Analog Lab V")
	if closed < 0 || open != closed {
		t.Fatalf("search frame shifted the list: closed line %d, open line %d", closed, open)
	}
	m = typeKeys(t, m, runeKeys("analog")...)
	if lineOf("Analog Lab V") < 0 {
		t.Fatal("filtered row disappeared from the view")
	}
}

func TestSearchPreservesAcrossRebuild(t *testing.T) {
	m := searchModel()
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyCtrlK})
	m = typeKeys(t, m, runeKeys("analog")...)
	m.rebuildPluginPicker()
	if !m.picker.Searching() || m.picker.SearchQuery() != "analog" {
		t.Fatalf("rebuild lost search: open=%v query=%q", m.picker.Searching(), m.picker.SearchQuery())
	}
	if rows := m.picker.Items(); len(rows) != 1 || rows[0].Value != "vst:analog" {
		t.Fatalf("rebuild lost filtering: %+v", rows)
	}
}

func TestSearchSkipsTextInputAndMatchesSettingsValue(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrPrefixBackupLabel}
	m.input = tuikit.NewTextInput("label", "abc")
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyCtrlK})
	if m.picker.Searching() {
		t.Fatal("ctrl+k opened search on a text input screen")
	}

	m = initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrSettings}
	m.status.PluginWinHandler = "classic"
	m.rebuildSettingsPicker()
	m = updateModel(t, m, tea.KeyMsg{Type: tea.KeyCtrlK})
	m = typeKeys(t, m, runeKeys("classic")...)
	if !m.picker.Searching() {
		t.Fatal("ctrl+k did not open search on Settings")
	}
	rows := m.picker.Items()
	if len(rows) == 0 || !strings.Contains(rows[0].Display, "Classic") {
		t.Fatalf("search did not match the current setting value: %+v", rows)
	}
}

func updateModel(t *testing.T, m model, msg tea.Msg) model {
	t.Helper()
	next, _ := m.Update(msg)
	out, ok := next.(model)
	if !ok {
		t.Fatalf("Update returned %T, want model", next)
	}
	return out
}

func stripANSI(s string) string {
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		if s[i] == '\x1b' {
			for i < len(s) && s[i] != 'm' {
				i++
			}
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}
