package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func pluginInfoModel() model {
	m := &model{
		nav: []screen{scrMain, scrPluginList}, w: 100, h: 40,
		pluginCache: []PluginItem{
			{Kind: "plugin", Value: "vst:vst2:/x/One.dll", Display: "One",
				Vendor: "FabFilter", Formats: "vst2", Enabled: true},
		},
		pluginChecked: map[string]bool{"vst:vst2:/x/One.dll": true},
		pluginOrig:    map[string]bool{"vst:vst2:/x/One.dll": true},
	}
	m.rebuildPluginPicker()
	m.picker = m.picker.SelectValue("vst:vst2:/x/One.dll")
	return *m
}

func TestPluginListInfoKeyIsI(t *testing.T) {
	help := ""
	for _, b := range pluginListHelpKeys() {
		help += b.Help().Key + ":" + b.Help().Desc + " "
	}
	if want := "i:info"; !strings.Contains(help, want) {
		t.Fatalf("help keys = %q, want %q", help, want)
	}
	if strings.Contains(help, "enter:info") {
		t.Fatalf("enter is still advertised for info: %q", help)
	}

	m := pluginInfoModel()
	next, cmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'i'}})
	m = next.(model)
	if !m.loading || cmd == nil {
		t.Fatalf("i did not request plugin details (loading=%v cmd=%v)", m.loading, cmd != nil)
	}

	m = pluginInfoModel()
	next, cmd = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m = next.(model)
	if cmd == nil {
		t.Fatal("enter produced no picker result")
	}
	next, cmd = m.Update(cmd())
	m = next.(model)
	if m.loading || cmd != nil {
		t.Fatalf("enter still opens plugin details (loading=%v cmd=%v)", m.loading, cmd != nil)
	}
	if m.pluginChecked["vst:vst2:/x/One.dll"] {
		t.Fatal("enter did not toggle plugin visibility")
	}
}
