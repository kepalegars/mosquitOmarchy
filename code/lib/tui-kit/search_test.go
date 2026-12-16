package tuikit

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"
)

func typeSearch(t *testing.T, p Picker, text string) Picker {
	t.Helper()
	for _, r := range text {
		var cmd tea.Cmd
		p, cmd = p.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{r}})
		_ = cmd
	}
	return p
}

func openSearch(t *testing.T, p Picker) Picker {
	t.Helper()
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyCtrlK})
	return p
}

func TestPickerSearchFiltersRowsAndJumpsToFirstMatch(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "General", Heading: true, Section: true},
		{Display: "Compression: fastest", Value: "compression"},
		{Display: "Snapshot before each install: On", Value: "before"},
		{Display: "Filename prefix: wine", Value: "prefix"},
	}).SetSize(80, 20)
	if !strings.Contains(ansi.Strip(p.ShortcutsHint()), "ctrl+k search") {
		t.Fatalf("legend omits ctrl+k search: %q", ansi.Strip(p.ShortcutsHint()))
	}
	p = openSearch(t, p)
	if !p.Searching() {
		t.Fatal("ctrl+k did not open search")
	}
	p = typeSearch(t, p, "snap")
	rows := p.Items()
	if len(rows) != 1 || rows[0].Value != "before" {
		t.Fatalf("filtered rows = %+v, want only snapshot row", rows)
	}
	if got := p.SelectedValue(); got != "before" {
		t.Fatalf("cursor = %q, want first match before", got)
	}
	if !strings.Contains(ansi.Strip(p.ShortcutsHint()), "1/1") {
		t.Fatalf("footer missing n/m: %q", ansi.Strip(p.ShortcutsHint()))
	}
	if p.Searching() && p.searchQuery != "snap" {
		t.Fatalf("query changed by filtering: %q", p.searchQuery)
	}
}

func TestPickerSearchMatchesCurrentValueAndSlashAlias(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "Compression: fastest", Value: "compression"},
		{Display: "Snapshot before each install: On", Value: "before"},
	}).SetSize(80, 20)
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'/'}})
	if !p.Searching() {
		t.Fatal("/ did not open search")
	}
	p = typeSearch(t, p, "fastest")
	if p.SelectedValue() != "compression" {
		t.Fatalf("value match failed: %+v", p.Items())
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyEsc})
	if p.Searching() || p.SearchQuery() != "" {
		t.Fatal("esc did not clear and close search")
	}
	if len(p.Items()) != 2 {
		t.Fatalf("full list not restored: %+v", p.Items())
	}
}

func TestPickerSearchDoesNotFireTypedRowActions(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "Reset", Value: "reset"},
		{Display: "r-initialise", Value: "r"},
	}).SetSize(80, 20)
	p = openSearch(t, p)
	var cmd tea.Cmd
	p, cmd = p.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'r'}})
	if cmd != nil {
		t.Fatalf("typing r in search emitted an action")
	}
	if p.SelectedValue() != "reset" {
		t.Fatalf("cursor did not filter to r match: %+v", p.Items())
	}
	if p.SearchQuery() != "r" {
		t.Fatalf("query = %q", p.SearchQuery())
	}
}

func TestPickerSearchWithCollapsedSearchItems(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "FabFilter", Value: "vendor:FabFilter", Folder: true},
	}).WithSearchItems([]PickerItem{
		{Display: "FabFilter › Pro-Q 4", Value: "vst:proq", Search: "vst3"},
		{Display: "Arturia › Analog Lab V", Value: "vst:analog", Sub: "vst3"},
	}).SetSize(80, 20)
	p = openSearch(t, p)
	p = typeSearch(t, p, "proq")
	if p.SelectedValue() != "vst:proq" {
		t.Fatalf("collapsed child not found: %+v", p.Items())
	}
	p = typeSearch(t, p, "zzz")
	if len(p.Items()) != 0 {
		t.Fatalf("no-match kept rows: %+v", p.Items())
	}
}

func TestPickerSearchEscRestoresSelection(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "alpha", Value: "alpha"},
		{Display: "beta", Value: "beta"},
		{Display: "gamma", Value: "gamma"},
	}).SetSize(80, 20).SelectIndex(2)
	p = openSearch(t, p)
	p = typeSearch(t, p, "alpha")
	if p.SelectedValue() != "alpha" {
		t.Fatalf("cursor = %q, want first match alpha", p.SelectedValue())
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyEsc})
	if p.Searching() || p.SelectedValue() != "gamma" {
		t.Fatalf("esc did not restore prior row: searching=%v selected=%q", p.Searching(), p.SelectedValue())
	}
}

func TestPickerSearchBlocksRowActionsWhileTyping(t *testing.T) {
	keys := []tea.KeyMsg{
		{Type: tea.KeyTab},
		{Type: tea.KeyRunes, Runes: []rune{'x'}},
		{Type: tea.KeyLeft},
		{Type: tea.KeyRight},
		{Type: tea.KeyEnter},
		{Type: tea.KeyCtrlX},
	}
	for _, k := range keys {
		p := NewPicker("", []PickerItem{
			{Display: "folder", Value: "cat:folder", Folder: true, Fold: FoldExpanded},
			{Display: "row", Value: "row", Toggle: &ToggleSpec{On: "on", Off: "off"}},
		}).SetSize(80, 20).WithFoldState()
		p = openSearch(t, p)
		var cmd tea.Cmd
		p, cmd = p.Update(k)
		if cmd != nil {
			t.Fatalf("key %q in search emitted %T", k.String(), cmd())
		}
		if !p.Searching() {
			t.Fatalf("key %q closed search unexpectedly", k.String())
		}
	}
}

func TestPickerSearchStatusCountsSelectableMatches(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "heading", Value: "", Disabled: true},
		{Display: "first row", Value: "first"},
		{Display: "second row", Value: "second"},
	}).SetSize(80, 20)
	p = openSearch(t, p)
	p = typeSearch(t, p, "row")
	if got := p.SearchStatus(); got != "1/2" {
		t.Fatalf("status = %q, want 1/2", got)
	}
	p, _ = p.Update(tea.KeyMsg{Type: tea.KeyDown})
	if got := p.SearchStatus(); got != "2/2" {
		t.Fatalf("status after down = %q, want 2/2", got)
	}
	if p.SelectedValue() != "second" {
		t.Fatalf("down selected %q, want second", p.SelectedValue())
	}
}

func TestPickerSearchLegendAlwaysShownEvenShort(t *testing.T) {
	p := NewPicker("", []PickerItem{{Display: "only", Value: "only"}}).SetSize(80, 20)
	if plain := ansi.Strip(p.ShortcutsHint()); !strings.Contains(plain, "ctrl+k search") {
		t.Fatalf("single-row legend omits ctrl+k search: %q", plain)
	}
	p = p.SetSize(32, 20)
	plain := ansi.Strip(p.ShortcutsHint())
	if !strings.Contains(plain, "ctrl+k search") {
		t.Fatalf("narrow legend dropped ctrl+k search: %q", plain)
	}
}

func TestPickerSearchWithSearchStateRestoredAndFiltered(t *testing.T) {
	p := NewPicker("", []PickerItem{
		{Display: "alpha", Value: "alpha"},
		{Display: "beta", Value: "beta"},
	}).SetSize(80, 20).
		WithSearchState(true, "bet").
		SelectValue("beta")
	if !p.Searching() || p.SearchQuery() != "bet" {
		t.Fatalf("search state lost: open=%v query=%q", p.Searching(), p.SearchQuery())
	}
	if len(p.Items()) != 1 || p.SelectedValue() != "beta" {
		t.Fatalf("filtered rows = %+v selected = %q", p.Items(), p.SelectedValue())
	}
}

func TestSearchMatchIgnoresCaseAndPunctuation(t *testing.T) {
	for _, tc := range []struct {
		text, query string
		want        bool
	}{
		{"FabFilter Pro-Q 4", "pro q", true},
		{"FabFilter Pro-Q 4", "PROQ4", true},
		{"Sublab XL", "beta", false},
		{"anything", "", true},
	} {
		if got := SearchMatch(tc.text, tc.query); got != tc.want {
			t.Errorf("SearchMatch(%q, %q) = %v, want %v", tc.text, tc.query, got, tc.want)
		}
	}
}

func TestEmptyPickerCentersNoItemsIncludingWhileSearching(t *testing.T) {
	for _, searching := range []bool{false, true} {
		items := []PickerItem(nil)
		if searching {
			items = []PickerItem{{Display: "alpha", Value: "alpha"}}
		}
		p := NewPicker("", items).SetSize(80, 12)
		if searching {
			p = p.WithSearchState(true, "zzz")
		}
		var line string
		for _, l := range strings.Split(ansi.Strip(p.View()), "\n") {
			if strings.Contains(l, "No items.") {
				line = l
				break
			}
		}
		if line == "" {
			t.Fatalf("searching=%v: empty picker has no No items. line:\n%s", searching, ansi.Strip(p.View()))
		}
		left := len(line) - len(strings.TrimLeft(line, " "))
		right := len(line) - len(strings.TrimRight(line, " "))
		if left < 20 || right < 20 || left-right > 4 || right-left > 4 {
			t.Fatalf("searching=%v: No items. is not centered (left=%d right=%d):\n%q",
				searching, left, right, line)
		}
	}
}

func TestBottomBarCentersTheLegend(t *testing.T) {
	for _, hint := range []string{"short", StyleHelp.Render("ctrl+k search · esc/h/q back · ? help")} {
		bar := BottomBar("", hint, 60)
		lines := strings.Split(ansi.Strip(bar), "\n")
		if len(lines) != 2 {
			t.Fatalf("bottom bar rows = %d, want 2: %q", len(lines), bar)
		}
		line := lines[1]
		left := len(line) - len(strings.TrimLeft(line, " "))
		right := len(line) - len(strings.TrimRight(line, " "))
		if left < 10 || left-right > 2 || right-left > 2 {
			t.Fatalf("legend is not centered (left=%d right=%d): %q", left, right, line)
		}
	}
}
