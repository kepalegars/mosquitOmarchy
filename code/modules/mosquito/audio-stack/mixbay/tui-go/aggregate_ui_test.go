package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/aggregate"
	"mosquitomarchy.local/mosquitomixbay-tui/patchbay"
	tuikit "mosquitomarchy.local/tui-kit"
)

func deviceRow(t *testing.T, value string) tuikit.PickerItem {
	t.Helper()
	m := initialModel()
	for _, it := range m.deviceItems() {
		if it.Value == value {
			return it
		}
	}
	t.Fatalf("devices page has no %q row", value)
	return tuikit.PickerItem{}
}

func TestAggregateRowIsProminent(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	row := deviceRow(t, "aggregate")
	if row.Display != "Aggregate devices" {
		t.Fatalf("row reads %q", row.Display)
	}
	if strings.Contains(row.Display, "patchbay") {
		t.Fatalf("old label leaked into %q", row.Display)
	}
}

func TestAggregateItemsGreyWhenLocked(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	t.Setenv("XDG_RUNTIME_DIR", t.TempDir())
	if err := aggregate.SetLock(true); err != nil {
		t.Fatal(err)
	}
	m := initialModel()
	m.aggregate.info.Locked = true
	m.aggregate.info.Available = true
	m.aggregate.presets = []aggregate.Preset{{Name: "Studio pair"}}
	var presetRow tuikit.PickerItem
	for _, it := range m.aggregateItems() {
		if it.Value == "aggregate:Studio pair" {
			presetRow = it
		}
	}
	if !presetRow.Disabled || !strings.Contains(presetRow.Suffix, "locked by Live Mode") {
		t.Fatalf("preset row must be greyed while locked: %+v", presetRow)
	}
	if err := aggregate.SetLock(false); err != nil {
		t.Fatal(err)
	}
	if aggregate.Locked() {
		t.Fatal("release must clear the fence")
	}
}

func TestAggregatePickerUsesPanelLabelsAndHidesSuperwhisper(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "alsa_output.pci-0000_00_1f.3.analog-stereo", Class: "Audio/Sink", Description: "alc257 analog"},
		{Name: "alsa_input.usb-Superwhisper-00.microphone", Class: "Audio/Source", Description: "Superwhisper microphone"},
		{Name: "agg_studio_pair", Class: "Audio/Sink", Description: "Studio pair"},
	}}
	items := m.aggregatePickItems()
	var labels string
	for _, it := range items {
		labels += it.Display + " " + it.Suffix + "\n"
		if strings.Contains(strings.ToLower(it.Display+it.Value), "superwhisper") {
			t.Fatalf("Superwhisper leaked into the picker: %+v", it)
		}
	}
	if !strings.Contains(labels, "alc257 analog") {
		t.Fatalf("picker must use the audio panel label, got:\n%s", labels)
	}
	if strings.Contains(labels, "alsa_output.pci-0000_00_1f.3.analog-stereo") {
		t.Fatalf("raw node name leaked into the picker:\n%s", labels)
	}
	if strings.Contains(labels, "agg_studio_pair") {
		t.Fatalf("an aggregate leaked into its own picker:\n%s", labels)
	}
}

func TestAggregatePickGridNavigationAndBack(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 30
	m.nav = append(m.nav, scrAggregatePick)
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog"},
		{Name: "out_b", Class: "Audio/Sink", Description: "B analog"},
		{Name: "in_a", Class: "Audio/Source", Description: "A microphone"},
	}}
	m.syncAggregatePick()

	key := func(s string) {
		t.Helper()
		nm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune(s)})
		m = nm.(model)
	}
	active := func() string {
		t.Helper()
		name, ok := m.aggregateActiveNode()
		if !ok {
			t.Fatal("no active interface")
		}
		return name
	}
	if got := active(); got != "out_a" {
		t.Fatalf("initial active = %q", got)
	}
	key("h")
	if m.aggregate.column != 1 || active() != "in_a" {
		t.Fatalf("h must switch columns, got column=%d active=%s", m.aggregate.column, active())
	}
	key("left")
	if m.aggregate.column != 0 || active() != "out_a" {
		t.Fatalf("left arrow must switch columns too, got column=%d active=%s", m.aggregate.column, active())
	}
	key("j")
	if m.aggregate.row != 1 || active() != "out_b" {
		t.Fatalf("j must move down a row, got row=%d active=%s", m.aggregate.row, active())
	}
	key("h")
	if m.aggregate.row != 0 || active() != "in_a" {
		t.Fatalf("switching to the shorter column must clamp the row, got row=%d active=%s", m.aggregate.row, active())
	}
	key("tab")
	if !m.aggregate.picked["in_a"] {
		t.Fatal("tab must toggle the active interface")
	}
	key("n")
	if got := m.top(); got != scrAggregatePick {
		t.Fatalf("n must no longer open the name prompt, top=%v", got)
	}

	m.aggregate.row = m.aggregateRows()
	key("enter")
	if got := m.top(); got != scrDevices {
		t.Fatalf("enter on Back must leave the picker, got top=%v", got)
	}
}

func TestAggregatePickHasOneMovingCursor(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 30
	m.nav = append(m.nav, scrAggregatePick)
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog"},
		{Name: "in_a", Class: "Audio/Source", Description: "A microphone"},
	}}
	m.syncAggregatePick()
	view := m.aggregatePickView(100, 30)
	if strings.Count(view, "▶") != 1 || !strings.Contains(view, "▶ [ ]A analog") {
		t.Fatalf("one cursor on the active left cell, got:\n%s", view)
	}
	if !strings.Contains(view, "  [ ]A microphone") {
		t.Fatalf("the other cell must still be listed:\n%s", view)
	}
	m.aggregate.column = 1
	view = m.aggregatePickView(100, 30)
	if strings.Count(view, "▶") != 1 || !strings.Contains(view, "▶ [ ]A microphone") {
		t.Fatalf("the one cursor must move to the right cell:\n%s", view)
	}
	if !strings.Contains(view, "  [ ]A analog") {
		t.Fatalf("the left cell must still be listed:\n%s", view)
	}
	for i := 0; i <= m.aggregateRows(); i++ {
		m.aggregate.row = i
		m.syncAggregatePick()
	}
	m.aggregate.row = m.aggregateRows()
	if !m.onBack() {
		t.Fatal("the cursor must be able to reach Back")
	}
}

func TestAggregateItemsHideShortcutOnlyRows(t *testing.T) {
	m := initialModel()
	m.aggregate.info.Available = true
	m.aggregate.presets = []aggregate.Preset{{Name: "Studio pair"}}
	m.patchbay.states = []patchbay.State{{Preset: patchbay.Preset{Name: "studio-links"}, Applies: true}}
	items := m.aggregateItems()
	for _, it := range items {
		switch it.Value {
		case "save", "refresh":
			t.Fatalf("shortcut-only row %q must not be listed: %+v", it.Value, it)
		}
		if it.Display == "PipeWire links" && !it.Heading {
			t.Fatalf("section title must be a heading: %+v", it)
		}
		if it.Value == "apply:studio-links" && !strings.Contains(it.Display, "studio-links") {
			t.Fatalf("link preset row lost its name: %+v", it)
		}
	}
	if len(items) < 2 {
		t.Fatal("menu is missing its navigation rows")
	}
	newRow, backRow := items[len(items)-2], items[len(items)-1]
	if newRow.Value != "new" || !strings.Contains(newRow.Display, "New aggregate (n)") {
		t.Fatalf("New aggregate row must sit just before Back: %+v", newRow)
	}
	if backRow.Value != "back" || backRow.Display != "Back" {
		t.Fatalf("Back must be the last row, with no Close: %+v", backRow)
	}
	for _, it := range items {
		if it.Value == "quit" || it.Display == "Close" {
			t.Fatalf("Close must not be listed: %+v", it)
		}
	}
}
