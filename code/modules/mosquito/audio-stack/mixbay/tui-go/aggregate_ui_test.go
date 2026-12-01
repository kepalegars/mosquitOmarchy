package main

import (
	"fmt"
	"sort"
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

func TestAggregateSaveReturnsToDeviceList(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrDevices, scrAggregate, scrAggregatePick}
	next, _ := m.update(aggregateActionMsg{what: "save"})
	got := next.(model)
	if got.top() != scrAggregate {
		t.Fatalf("after save top = %v, want %v", got.top(), scrAggregate)
	}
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

func TestAggregateRowsShowOnlineStateWithoutCircle(t *testing.T) {
	m := initialModel()
	m.aggregate.info.Available = true
	m.aggregate.info.Active = "Both"
	m.aggregate.presets = []aggregate.Preset{
		{Name: "Both", Outputs: []aggregate.Member{{Node: "out_a"}}, Inputs: []aggregate.Member{{Node: "in_a"}}},
		{Name: "Gone", Outputs: []aggregate.Member{{Node: "out_missing"}}},
	}
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a"}, {Name: "in_a"},
	}}
	var both string
	for _, it := range m.aggregateItems() {
		if it.Value == "aggregate:Both" {
			both = it.Display
		}
		if strings.Contains(it.Display, "○") || strings.Contains(it.Display, "saved") {
			t.Fatalf("aggregate rows still carry the old marker: %q", it.Display)
		}
	}
	if !strings.Contains(both, "[■ online]   1 out / 1 in") {
		t.Fatalf("active and fully connected must read online with a square: %q", both)
	}
	m.aggregate.info.Active = "Gone"
	for _, it := range m.aggregateItems() {
		if it.Value == "aggregate:Gone" && !strings.Contains(it.Display, "[offline]    1 out / 0 in") {
			t.Fatalf("active with a missing member must read offline: %q", it.Display)
		}
	}
	m.aggregate.info.Active = ""
	for _, it := range m.aggregateItems() {
		if it.Value == "aggregate:Both" && !strings.Contains(it.Display, "[deactivated]") {
			t.Fatalf("inactive recipe must read deactivated: %q", it.Display)
		}
	}
}

func TestAggregateEnterOpensDetailPage(t *testing.T) {
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
	m := initialModel()
	m.nav = []screen{scrDevices, scrAggregate}
	m.aggregate.presets = []aggregate.Preset{{Name: "Studio pair", Outputs: []aggregate.Member{{Node: "out_a"}}}}
	m.picker = tuikit.NewPicker("aggregate", []tuikit.PickerItem{{Display: "Studio pair", Value: "aggregate:Studio pair"}})
	next, _ := m.aggregateKey(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("enter")})
	if next.(model).top() != scrAggregateDetail {
		t.Fatalf("enter on a recipe must open the detail page, got %v", next.(model).top())
	}
}

func TestAggregateDetailPageShowsOnlyItsBlocks(t *testing.T) {
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
	m := initialModel()
	m.nav = []screen{scrDevices, scrAggregate}
	m.aggregate.info.Available = true
	m.aggregate.presets = []aggregate.Preset{{
		Name: "Studio pair",
		Outputs: []aggregate.Member{
			{Node: "out_a", Class: "Audio/Sink"},
			{Node: "out_missing", Class: "Audio/Sink"},
		},
	}}
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog"},
		{Name: "other", Class: "Audio/Sink", Description: "Not in the recipe"},
	}}
	m.openAggregateDetail("Studio pair")
	if m.top() != scrAggregateDetail {
		t.Fatalf("top = %v, want the detail page", m.top())
	}
	if m.aggregate.detail == nil || !m.aggregate.detail.offline["out_missing"] {
		t.Fatalf("missing member must be marked offline: %+v", m.aggregate.detail)
	}
	view := stripANSI(m.aggregatePickView(120, 30))
	if !strings.Contains(view, "A analog") || !strings.Contains(view, "out_missing") {
		t.Fatalf("detail page must show both blocks, greyed one included:\n%s", view)
	}
	if strings.Contains(view, "Not in the recipe") {
		t.Fatalf("detail page leaked a node from outside the recipe:\n%s", view)
	}
	// The page is read-only: Enter on a block does nothing, but the cursor
	// can sit on Back and Enter leaves from there.
	next, _ := m.aggregateDetailKey(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("enter")})
	if next.(model).top() != scrAggregateDetail {
		t.Fatalf("enter on a block must stay on the page, got %v", next.(model).top())
	}
	for i := 0; i < m.aggregateRows()+1; i++ {
		next, _ = next.(model).aggregateDetailKey(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("j")})
	}
	if !next.(model).onBack() {
		t.Fatal("the cursor must be able to reach Back")
	}
	next, _ = next.(model).aggregateDetailKey(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("enter")})
	if next.(model).top() != scrAggregate {
		t.Fatalf("enter on Back must leave the page, got %v", next.(model).top())
	}
}

func TestAggregateLegendNamesTheNextLockAction(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrDevices, scrAggregate}

	m.aggregate.info.Locked = false
	if hint := stripANSI(m.legendLine(140)); strings.Contains(hint, "A lock") || strings.Contains(hint, "L unlock") || strings.Contains(hint, "L re-lock") || strings.Contains(hint, "A unlock") || strings.Contains(hint, "A re-lock") {
		t.Fatalf("lock hint shown when aggregates are not fenced: %q", hint)
	}
	if hint := stripANSI(m.legendLine(140)); !strings.Contains(hint, "n new aggregate") {
		t.Fatalf("new-aggregate shortcut legend missing: %q", hint)
	}

	m.aggregate.info.Locked = true
	m.aggregate.info.Unlocked = false
	if hint := stripANSI(m.legendLine(140)); !strings.Contains(hint, "L unlock") {
		t.Fatalf("locked aggregate must offer L unlock: %q", hint)
	}
	m.aggregate.info.Unlocked = true
	if hint := stripANSI(m.legendLine(140)); !strings.Contains(hint, "L re-lock") {
		t.Fatalf("session-unlocked aggregate must offer L re-lock: %q", hint)
	}
}

func TestAggregateItemsGreyWhenLocked(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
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
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog", CardName: "Test Card"},
		{Name: "out_b", Class: "Audio/Sink", Description: "B analog", CardName: "Test Card"},
		{Name: "in_a", Class: "Audio/Source", Description: "A microphone", CardName: "Test Card"},
	}}
	m.aggregate.split = true
	m.syncAggregatePick()

	key := func(s string) {
		t.Helper()
		nm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune(s)})
		m = nm.(model)
	}
	active := func() string {
		t.Helper()
		entry, ok := m.aggregateActiveEntry()
		if !ok {
			t.Fatal("no active interface")
		}
		return entry.key
	}
	if got := active(); got != "in_a" {
		t.Fatalf("initial active = %q (inputs are the left column)", got)
	}
	key("h")
	if m.aggregate.column != 1 || active() != "out_a" {
		t.Fatalf("h must switch columns, got column=%d active=%s", m.aggregate.column, active())
	}
	key("left")
	if m.aggregate.column != 0 || active() != "in_a" {
		t.Fatalf("left arrow must switch columns too, got column=%d active=%s", m.aggregate.column, active())
	}
	// Move back to the outputs column before walking to its second row.
	key("h")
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
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog", CardName: "Test Card"},
		{Name: "in_a", Class: "Audio/Source", Description: "A microphone", CardName: "Test Card"},
	}}
	m.aggregate.split = true
	m.syncAggregatePick()
	view := m.aggregatePickView(100, 30)
	if strings.Count(view, "◀") != 1 || !strings.Contains(view, "A microphone ○◀") {
		t.Fatalf("one cursor on the active input cell, got:\n%s", view)
	}
	if !strings.Contains(view, "○ A analog") {
		t.Fatalf("the output cell must still be listed:\n%s", view)
	}
	m.aggregate.column = 1
	view = m.aggregatePickView(100, 30)
	if strings.Count(view, "▶") != 1 || !strings.Contains(view, "▶○ A analog") {
		t.Fatalf("the one cursor must move to the output cell:\n%s", view)
	}
	if !strings.Contains(view, "A microphone ○ ") {
		t.Fatalf("the input cell must still be listed:\n%s", view)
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

func TestAggregatePickQCloses(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 30
	m.nav = append(m.nav, scrAggregate, scrAggregatePick)
	nm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("q")})
	if got := nm.(model).top(); got != scrAggregate {
		t.Fatalf("q did not close the aggregate picker: top=%v", got)
	}
}

func TestAggregatePickerAlignsCardSidesAndDrawsTrees(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "q_out_1", Class: "Audio/Sink", Nick: "Quantum out 1", CardName: "Quantum ES 4", Card: "3"},
		{Name: "q_out_2", Class: "Audio/Sink", Nick: "Quantum out 2", CardName: "Quantum ES 4", Card: "3"},
		{Name: "q_in_1", Class: "Audio/Source", Nick: "Quantum in 1", CardName: "Quantum ES 4", Card: "3"},
		{Name: "alc_out", Class: "Audio/Sink", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
		{Name: "alc_in", Class: "Audio/Source", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
	}}
	m.aggregate.split = true
	rows := m.aggregatePickRows()
	if len(rows) != 3 {
		t.Fatalf("expected 1 ALC row + 2 Quantum rows, got %d", len(rows))
	}
	if rows[1].cardRows != 2 || rows[2].cardRows != 2 {
		t.Fatalf("the two Quantum rows must be one aligned block: %+v", rows)
	}
	if rows[1].right == nil || rows[2].right == nil || rows[1].left == nil || rows[2].left != nil {
		t.Fatalf("asymmetric Quantum block is wrong: %+v", rows[1:])
	}
	// Nothing is selected: no tree at all.
	if view := m.aggregatePickView(100, 20); strings.Contains(view, "────") || strings.Contains(view, "│") {
		t.Fatalf("no link has been validated yet:\n%s", view)
	}
	// One input validated, cursor hovering an output: tentative tree.
	m.aggregate.picked = map[string]bool{"q_in_1": true}
	m.aggregate.column, m.aggregate.row = 1, 1
	if view := m.aggregatePickView(100, 20); !strings.Contains(view, "────") {
		t.Fatalf("hovering the other side must propose a tree:\n%s", view)
	}
	// Both validated: the tree stays even after the cursor moves away.
	m.aggregate.picked["q_out_1"] = true
	m.aggregate.column, m.aggregate.row = 0, 0
	if view := m.aggregatePickView(100, 20); !strings.Contains(view, "────") {
		t.Fatalf("a validated link must keep its tree:\n%s", view)
	}
}

func TestAggregateSplitRoundTripKeepsWholeBlocksAndMemory(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "evo8_main_output", Class: "Audio/Sink", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
		{Name: "evo8_output_3_4", Class: "Audio/Sink", Nick: "EVO 8 3+4", CardName: "EVO8", Card: "4"},
		{Name: "evo8_mic_1_2", Class: "Audio/Source", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
	}}
	m.aggregate.split = true
	m.aggregate.picked = map[string]bool{
		"evo8_main_output": true,
		"evo8_output_3_4":  true,
		"evo8_mic_1_2":     true,
	}
	m.toggleSplit() // grouped: whole blocks only
	if !m.aggregate.picked["card:evo8:out"] || !m.aggregate.picked["card:evo8:in"] {
		t.Fatalf("grouped mode must hold whole blocks: %+v", m.aggregate.picked)
	}
	m.toggleSplit() // split: full selection restored
	if !m.aggregate.picked["evo8_main_output"] || !m.aggregate.picked["evo8_output_3_4"] {
		t.Fatalf("split mode lost the full selection: %+v", m.aggregate.picked)
	}
	delete(m.aggregate.picked, "evo8_output_3_4")
	m.toggleSplit() // grouped again: still a whole output block
	if !m.aggregate.picked["card:evo8:out"] {
		t.Fatalf("grouped mode must stay whole after a split deselection: %+v", m.aggregate.picked)
	}
	m.toggleSplit() // split: remembers the earlier partial subset
	if !m.aggregate.picked["evo8_main_output"] || m.aggregate.picked["evo8_output_3_4"] {
		t.Fatalf("partial subset was not remembered: %+v", m.aggregate.picked)
	}
}

func TestAggregatePickerColumnsDoNotMoveOnSplitToggle(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 26
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "evo8_main_output", Class: "Audio/Sink", Nick: "EVO 8 very long output label", CardName: "EVO8", Card: "4"},
		{Name: "evo8_mic_1_2", Class: "Audio/Source", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
	}}
	columns := func() string { return strings.Split(m.aggregatePickView(100, 26), "\n")[0] }
	grouped := columns()
	m.aggregate.split = true
	if got := columns(); got != grouped {
		t.Fatalf("split toggle must not move the columns:\ngrouped: %q\nsplit:   %q", grouped, got)
	}
}

func TestAggregateTreeDashesTouchTheirEndpoints(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 26
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "in", Class: "Audio/Source", Nick: "In", CardName: "Card", Card: "1"},
		{Name: "out", Class: "Audio/Sink", Nick: "Out", CardName: "Card", Card: "1"},
	}}
	m.aggregate.split = true
	m.aggregate.picked = map[string]bool{"in": true, "out": true}
	view := m.aggregatePickView(100, 26)
	if strings.Contains(view, " ───") {
		t.Fatalf("a dash must not start with a gap next to a circle/hook:\n%s", view)
	}
	if !strings.Contains(view, "──────") {
		t.Fatalf("expected a continuous lead:\n%s", view)
	}
}

// A dash that stops on a spine needs a glyph with an arm on that side. A
// corner without the arm leaves a half-cell hole, so a bar row that is also a
// branch must be a tee or a cross.
func TestAggregateTreeJoinsEveryArm(t *testing.T) {
	cases := []struct {
		name     string
		in, out  []int
		connects []string
	}{
		{"all four", []int{0, 1, 2, 3}, []int{0, 1, 2, 3}, []string{"──────┼───┼──────", "──────┘   └──────"}},
		{"four in, one out", []int{0, 1, 2, 3}, []int{0}, []string{"──────┬──────────"}},
		{"one in, four out", []int{0}, []int{0, 1, 2, 3}, []string{"──────────┬──────"}},
		{"two in over one out", []int{1, 2}, []int{0}, []string{"      ┌──────────"}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var nodes []patchbay.Node
			picked := map[string]bool{}
			for i := 0; i < 4; i++ {
				nodes = append(nodes, patchbay.Node{Name: fmt.Sprintf("in%d", i), Class: "Audio/Source", Nick: fmt.Sprintf("In %d", i), CardName: "Card", Card: "1"})
				nodes = append(nodes, patchbay.Node{Name: fmt.Sprintf("out%d", i), Class: "Audio/Sink", Nick: fmt.Sprintf("Out %d", i), CardName: "Card", Card: "1"})
			}
			for _, i := range tc.in {
				picked[fmt.Sprintf("in%d", i)] = true
			}
			for _, i := range tc.out {
				picked[fmt.Sprintf("out%d", i)] = true
			}
			m := initialModel()
			m.w, m.h = 100, 26
			m.aggregate.graph = patchbay.Graph{Nodes: nodes}
			m.aggregate.split = true
			m.aggregate.picked = picked
			m.aggregate.column, m.aggregate.row = 1, 99 // cursor on Back: no suggestion
			view := stripANSI(m.aggregatePickView(100, 26))
			for _, want := range tc.connects {
				if !strings.Contains(view, want) {
					t.Fatalf("missing %q in:\n%s", want, view)
				}
			}
		})
	}
}

// A hover suggestion puts the bar on its own row, so the grey lead always
// ends on the horizontal bar instead of somewhere along a spine.
func TestAggregateSuggestionPutsBarOnItsRow(t *testing.T) {
	var nodes []patchbay.Node
	picked := map[string]bool{"in0": true, "out0": true}
	for i := 0; i < 4; i++ {
		nodes = append(nodes,
			patchbay.Node{Name: fmt.Sprintf("in%d", i), Class: "Audio/Source", Nick: fmt.Sprintf("In %d", i), CardName: "Card", Card: "1"},
			patchbay.Node{Name: fmt.Sprintf("out%d", i), Class: "Audio/Sink", Nick: fmt.Sprintf("Out %d", i), CardName: "Card", Card: "1"})
	}
	m := initialModel()
	m.w, m.h = 100, 26
	m.aggregate.graph = patchbay.Graph{Nodes: nodes}
	m.aggregate.split = true
	m.aggregate.picked = picked
	m.aggregate.column, m.aggregate.row = 0, 2 // hover the unchecked In 2
	view := stripANSI(m.aggregatePickView(100, 26))
	if !strings.Contains(view, "──────┴───┘") {
		t.Fatalf("the bar must sit on the hovered row:\n%s", view)
	}
	if !strings.Contains(view, "──────┐   ┌──────") {
		t.Fatalf("the checked row must have no bar:\n%s", view)
	}
}

// When the two sides do not share a row, the spine must still reach the bar:
// corners close the gap instead of a vertical stopping in mid-air.
func TestAggregateTreeBridgesDisjointBlocks(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 26
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "in1", Class: "Audio/Source", Nick: "In one", CardName: "Card", Card: "1"},
		{Name: "in2", Class: "Audio/Source", Nick: "In two", CardName: "Card", Card: "1"},
		{Name: "out1", Class: "Audio/Sink", Nick: "Out one", CardName: "Card", Card: "1"},
	}}
	m.aggregate.split = true
	m.aggregate.picked = map[string]bool{"in2": true, "out1": true}
	m.aggregate.column, m.aggregate.row = 1, 99 // cursor on Back: no suggestion
	view := stripANSI(m.aggregatePickView(100, 26))
	lines := strings.Split(view, "\n")
	bar, branch := -1, -1
	for i, l := range lines {
		if strings.Contains(l, "Out one") {
			bar = i
		}
		if strings.Contains(l, "In two") {
			branch = i
		}
	}
	if bar < 0 || branch < 0 {
		t.Fatalf("rows not rendered:\n%s", view)
	}
	if !strings.Contains(lines[bar], "┌") || !strings.Contains(lines[branch], "┘") {
		t.Fatalf("spine must turn into the bar instead of stopping in mid-air:\n%s", view)
	}
}

// Every output label starts on the same column as the "Outputs" title, even
// on a row whose input side is empty.
func TestAggregatePickerOutputLabelsAlignWithTitle(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 26
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "in", Class: "Audio/Source", Nick: "In", CardName: "Card", Card: "1"},
		{Name: "out", Class: "Audio/Sink", Nick: "Out one", CardName: "Card", Card: "1"},
		{Name: "solo", Class: "Audio/Sink", Nick: "Solo out", CardName: "Solo", Card: "2"},
	}}
	m.aggregate.split = true
	lines := strings.Split(stripANSI(m.aggregatePickView(100, 26)), "\n")
	title := runeCol(lines[0], "Outputs")
	for _, l := range lines[1:] {
		for _, label := range []string{"Out one", "Solo out"} {
			if col := runeCol(l, label); col >= 0 && col != title {
				t.Fatalf("%q starts at %d, title at %d:\n%s", label, col, title, strings.Join(lines, "\n"))
			}
		}
	}
}

func runeCol(line, needle string) int {
	i := strings.Index(line, needle)
	if i < 0 {
		return -1
	}
	return len([]rune(line[:i]))
}

func TestAggregateCardsWithBothSidesComeFirst(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "alc_in", Class: "Audio/Source", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
		{Name: "alc_out", Class: "Audio/Sink", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
		{Name: "evo_in", Class: "Audio/Source", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
		{Name: "evo_out", Class: "Audio/Sink", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
		{Name: "hdmi_out", Class: "Audio/Sink", Nick: "HDMI 0", CardName: "HD-Audio Generic", Card: "0"},
		{Name: "q_in", Class: "Audio/Source", Nick: "Quantum ES 4", CardName: "Quantum ES 4", Card: "3"},
		{Name: "q_out", Class: "Audio/Sink", Nick: "Quantum ES 4", CardName: "Quantum ES 4", Card: "3"},
	}}
	var labels []string
	for _, c := range m.pickCards() {
		labels = append(labels, c.label)
	}
	want := []string{"ALC257 Analog", "EVO 8", "Quantum ES 4", "HDMI 0"}
	if strings.Join(labels, "|") != strings.Join(want, "|") {
		t.Fatalf("card order = %v, want %v", labels, want)
	}
}

func TestAggregateGroupingSeparatesHdmiFromAnalog(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "alsa_output.pci-0000_64_00.1.pro-output-3", Class: "Audio/Sink", Nick: "HDMI 0", CardName: "HD-Audio Generic", Card: "0"},
		{Name: "alsa_output.pci-0000_64_00.1.pro-output-7", Class: "Audio/Sink", Nick: "HDMI 1", CardName: "HD-Audio Generic", Card: "0"},
		{Name: "alsa_output.pci-0000_64_00.6.pro-output-0", Class: "Audio/Sink", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
		{Name: "alsa_input.pci-0000_64_00.6.pro-input-0", Class: "Audio/Source", Nick: "ALC257 Analog", CardName: "HD-Audio Generic", Card: "1"},
	}}
	groups := m.aggregateGroups()
	if len(groups) != 2 {
		t.Fatalf("HDMI and ALC257 must be two cards, got %+v", groups)
	}
	labels := map[string]bool{}
	for _, g := range groups {
		labels[g.label] = true
	}
	if !labels["HDMI"] || !labels["ALC257 Analog"] {
		t.Fatalf("unexpected group labels: %v", labels)
	}
}

func TestAggregateSplitToggleRemembersSelection(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "alsa_output.usb-Audient_EVO8-00.pro-output-0", Class: "Audio/Sink", Nick: "EVO8", CardName: "EVO8"},
		{Name: "evo8_main_output", Class: "Audio/Sink", Nick: "EVO 8"},
		{Name: "evo8_output_3_4", Class: "Audio/Sink", Nick: "EVO 8 3+4"},
		{Name: "evo8_mic_1_2", Class: "Audio/Source", Nick: "EVO 8"},
	}}
	groups := m.aggregateGroups()
	if len(groups) != 1 || groups[0].key != "evo8" || groups[0].label != "EVO 8" {
		t.Fatalf("EVO raw and split nodes must be one card named EVO 8, got %+v", groups)
	}
	m.aggregate.picked = map[string]bool{"card:evo8:out": true}
	m.toggleSplit()
	if !m.aggregate.split || m.aggregate.picked["card:evo8:out"] {
		t.Fatalf("split on must expand the grouped selection: %+v", m.aggregate.picked)
	}
	if !m.aggregate.picked["evo8_main_output"] || !m.aggregate.picked["evo8_output_3_4"] {
		t.Fatalf("both outputs must be selected after expanding: %+v", m.aggregate.picked)
	}
	// A partial split selection must survive a round trip through grouped mode.
	delete(m.aggregate.picked, "evo8_output_3_4")
	delete(m.aggregate.picked, "alsa_output.usb-Audient_EVO8-00.pro-output-0")
	m.toggleSplit()
	if m.aggregate.split || !m.aggregate.picked["card:evo8:out"] {
		t.Fatalf("split off must collapse the selection: %+v", m.aggregate.picked)
	}
	m.toggleSplit()
	if !m.aggregate.split || !m.aggregate.picked["evo8_main_output"] || m.aggregate.picked["evo8_output_3_4"] {
		t.Fatalf("partial selection was not remembered: %+v", m.aggregate.picked)
	}
	outputs, inputs := m.aggregateSelection()
	if len(outputs) != 1 || outputs[0] != "evo8_main_output" || len(inputs) != 0 {
		t.Fatalf("remembered selection = %v / %v", outputs, inputs)
	}
}

func TestAggregatePickFooterStaysAtBottom(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 26
	m.nav = []screen{scrDevices, scrAggregatePick}
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a", Class: "Audio/Sink", Description: "A analog"},
	}}
	m.syncAggregatePick()
	lines := strings.Split(stripANSI(m.View()), "\n")
	if len(lines) == 0 || !strings.Contains(lines[len(lines)-1], "enter/l") {
		t.Fatalf("legend must be the last row:\n%s", strings.Join(lines[len(lines)-3:], "\n"))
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
	backRow := items[len(items)-1]
	for _, it := range items {
		if it.Value == "new" {
			t.Fatalf("New aggregate must live in Settings, not the list: %+v", it)
		}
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

// The PipeWire-links status rows are children of that section: they sit one
// indent to the right, exactly like "no aggregate yet" under the first one.
func TestAggregateLinksEmptyStateIsIndented(t *testing.T) {
	m := model{}
	m.patchbay.states = nil
	for _, it := range m.aggregateItems() {
		if strings.Contains(it.Display, "presets yet") {
			if it.Display != "  no presets yet" {
				t.Fatalf("link empty state = %q, want '  no presets yet'", it.Display)
			}
			return
		}
	}
	t.Fatal("no link empty-state row")
}

func blockLabelsOf(t *testing.T, m model, side int) []string {
	t.Helper()
	var got []string
	for _, c := range m.pickCards() {
		entries := c.inputs
		if side == 1 {
			entries = c.outputs
		}
		for _, e := range entries {
			got = append(got, e.label)
		}
	}
	sort.Strings(got)
	return got
}

func TestAggregateBlocksGetShortNames(t *testing.T) {
	m := initialModel()
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "alsa_output.usb-Audient_EVO8-00.pro-output-0", Class: "Audio/Sink", Nick: "EVO8", CardName: "EVO8", Card: "4"},
		{Name: "alsa_input.usb-Audient_EVO8-00.pro-input-0", Class: "Audio/Source", Nick: "EVO8", CardName: "EVO8", Card: "4"},
		{Name: "evo8_main_output", Class: "Audio/Sink", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
		{Name: "evo8_output_3_4", Class: "Audio/Sink", Nick: "EVO 8 3+4", CardName: "EVO8", Card: "4"},
		{Name: "evo8_loopback_output", Class: "Audio/Sink", Nick: "EVO 8 Loopback", CardName: "EVO8", Card: "4"},
		{Name: "evo8_mic_1_2", Class: "Audio/Source", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
		{Name: "evo8_mic_3_4", Class: "Audio/Source", Nick: "EVO 8 Mic 3+4", CardName: "EVO8", Card: "4"},
		{Name: "evo8_loopback_capture", Class: "Audio/Source", Nick: "EVO 8 Loopback In", CardName: "EVO8", Card: "4"},
	}}
	m.aggregate.split = true
	if got := blockLabelsOf(t, m, 0); strings.Join(got, "|") != "1/2|3/4|Loopback" {
		t.Fatalf("input blocks = %q", got)
	}
	if got := blockLabelsOf(t, m, 1); strings.Join(got, "|") != "1/2|3/4|Loopback" {
		t.Fatalf("output blocks = %q", got)
	}
	// The raw Pro node duplicates the split's 1/2 path: it must not be
	// offered while the split exists.
	view := m.aggregatePickView(120, 30)
	if strings.Contains(view, "Pro 1/2") || strings.Contains(view, "EVO8") {
		t.Fatalf("raw Pro node still offered next to the split:\n%s", view)
	}
}

func TestAggregateDetailUsesSavedBlockLabels(t *testing.T) {
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
	m := initialModel()
	m.nav = []screen{scrDevices, scrAggregate}
	m.aggregate.presets = []aggregate.Preset{{
		Name: "Studio pair",
		Outputs: []aggregate.Member{
			{Node: "evo8_main_output", Class: "Audio/Sink", Label: "1/2"},
			{Node: "evo8_gone", Class: "Audio/Sink", Label: "3/4"},
		},
	}}
	m.aggregate.graph = patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "evo8_main_output", Class: "Audio/Sink", Nick: "EVO 8", CardName: "EVO8", Card: "4"},
	}}
	m.openAggregateDetail("Studio pair")
	view := stripANSI(m.aggregatePickView(120, 30))
	if !strings.Contains(view, "1/2") || !strings.Contains(view, "3/4") {
		t.Fatalf("saved labels missing from the detail page:\n%s", view)
	}
	if strings.Contains(view, "evo8_gone") {
		t.Fatalf("offline member fell back to its raw node name:\n%s", view)
	}
}
