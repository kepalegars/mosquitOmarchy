package main

import (
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestFixPickerSplitsPluginSpecificBelow(t *testing.T) {
	items := []FixItem{
		{ID: "cursor_no_warp", Title: "Cursor", Scope: "global", Category: "Cursor"},
		{ID: "wine_gui_input", Title: "Wine GUI input", Scope: "plugin", Category: "Plugin windows"},
		{ID: "wine_tooltip", Title: "Ableton/Wine tooltips", Scope: "plugin", Category: "CrispyTuner specific", Plugin: "CrispyTuner"},
		{ID: "serum_fix", Title: "DirectComposition", Scope: "plugin", Category: "Serum 2 specific", Plugin: "Serum 2"},
	}
	checked := map[string]bool{}
	expanded := map[string]bool{
		"Cursor": true, "Plugin windows": true, "CrispyTuner": true, "Serum 2": true,
	}

	rows := fixItemsToPicker(items, checked, checked, nil, expanded, nil)
	var displays []string
	for _, r := range rows {
		displays = append(displays, r.Display)
	}

	find := func(sub string) int {
		for i, d := range displays {
			if d == sub {
				return i
			}
		}
		return -1
	}

	sep := find(fixSeparator(items))
	title := find("Plugin specific fixes")
	if sep == -1 {
		t.Fatalf("separator row missing; got %v", displays)
	}
	if title == -1 {
		t.Fatalf("'Plugin specific fixes' title row missing; got %v", displays)
	}
	if title != sep+1 {
		t.Errorf("title must directly follow the separator; sep=%d title=%d", sep, title)
	}
	if !rows[sep].Disabled {
		t.Errorf("separator must be a Disabled row")
	}
	if !rows[title].Accent {
		t.Errorf("title must use the theme accent (PickerItem.Accent)")
	}

	findHeader := func(label string) int {
		for i, r := range rows {
			if r.Display == label {
				return i
			}
		}
		return -1
	}
	headerOf := func(label string) tuikit.PickerItem {
		for _, r := range rows {
			if r.Display == label {
				return r
			}
		}
		return tuikit.PickerItem{}
	}
	for _, cat := range []string{"Cursor", "Plugin windows"} {
		i := findHeader(cat)
		if i == -1 || i > sep {
			t.Errorf("generic category %q should be above the separator (i=%d sep=%d)", cat, i, sep)
		}
		h := headerOf(cat)
		if !h.Folder {
			t.Errorf("category %q must be flagged Folder so it gets the folder glyph", cat)
		}
		if h.Fold != tuikit.FoldExpanded {
			t.Errorf("expanded category %q should carry Fold=tuikit.FoldExpanded, got %q", cat, h.Fold)
		}
	}
	crispy := findHeader("CrispyTuner")
	serum := findHeader("Serum 2")
	if crispy == -1 || crispy < title {
		t.Errorf("CrispyTuner group should be under the specific title (i=%d title=%d)", crispy, title)
	}
	if serum == -1 || serum < title {
		t.Errorf("Serum 2 group should be under the specific title (i=%d title=%d)", serum, title)
	}
	for _, ti := range []int{title, find(fixGenericTitle())} {
		if ti == -1 {
			continue
		}
		if !rows[ti].Heading {
			t.Errorf("section title %q must be Heading so the cursor skips it", rows[ti].Display)
		}
	}
	for _, d := range displays {
		if strings.HasSuffix(d, "  CrispyTuner specific") || strings.HasSuffix(d, "  Serum 2 specific") {
			t.Errorf("must not render the catalog category label %q; the plugin name is the label", d)
		}
	}
}

func TestFixPickerNoSpecificNoSection(t *testing.T) {
	items := []FixItem{
		{ID: "cursor_no_warp", Title: "Cursor", Scope: "global", Category: "Cursor"},
		{ID: "wine_gui_input", Title: "Wine GUI input", Scope: "plugin", Category: "Plugin windows"},
	}
	rows := fixItemsToPicker(items, map[string]bool{}, map[string]bool{}, nil, map[string]bool{"Cursor": true, "Plugin windows": true}, nil)
	for _, r := range rows {
		if r.Value == fixSeparatorValue || r.Value == fixSpecificTitleValue {
			t.Errorf("no specific fixes → no separator/title, got %q", r.Display)
		}
	}
}
