package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"

	tuikit "mosquitomarchy.local/tui-kit"
)

func addonTestModel() model {
	m := model{
		nav:          []screen{scrMain, scrSettings, scrAddons},
		w:            100,
		h:            40,
		addonsLoaded: true,
		addonsSel:    map[string]bool{"emoticon": true},
		addonsOpen:   map[string]bool{"Themes": true, "System": true},
		addons: []addonRec{
			{Name: "emoticon", Category: "Themes", Installed: true},
			{Name: "backup-helper", Category: "System", Installed: false},
		},
	}
	return m
}

func TestAddonsAreGroupedAndEmptyCategoriesHidden(t *testing.T) {
	p := addonTestModel().rebuildAddons()
	var folders, themes, system int
	for _, it := range p.Items() {
		if it.Folder {
			folders++
			switch it.Display {
			case "Themes":
				themes++
			case "System":
				system++
			case "Other":
				t.Fatal("empty Other category was rendered")
			}
		}
	}
	if folders != 2 || themes != 1 || system != 1 {
		t.Fatalf("folders=%d themes=%d system=%d", folders, themes, system)
	}
	for _, it := range p.Items() {
		if it.Value == "apply" {
			t.Fatal("an Apply changes row is still rendered")
		}
	}
}

func TestAddonChangesTrackInstalledState(t *testing.T) {
	m := addonTestModel()
	m.addonsSel["backup-helper"] = true
	m.addonsSel["emoticon"] = false
	added, removed := m.addonChanges()
	if len(added) != 1 || added[0] != "backup-helper" {
		t.Fatalf("added=%v", added)
	}
	if len(removed) != 1 || removed[0] != "emoticon" {
		t.Fatalf("removed=%v", removed)
	}
	text := addonChangesText(added, removed)
	if !strings.Contains(text, "+ backup-helper") || !strings.Contains(text, "- emoticon") {
		t.Fatalf("confirmation does not list both changes:\n%s", text)
	}
}

func TestExtrasOffersBlinkingAddonsRow(t *testing.T) {
	for _, it := range addonTestModel().settingsItems2() {
		if it.Value == "addons" {
			if !it.Engage {
				t.Fatal("Addons row is not an engagement row")
			}
			return
		}
	}
	t.Fatal("Extras has no Addons row")
}

func TestSearchMatchesHyphenAsSpace(t *testing.T) {
	p := newNavPicker("", []tuikit.PickerItem{{Display: "hyprland-autofocus", Value: "a"}}).
		WithSearchState(true, "hyprland autofocus")
	if p.Len() != 1 {
		t.Fatal("search does not find a hyphenated row from two words")
	}
	p = newNavPicker("", []tuikit.PickerItem{{Display: "Focus options", Value: "b"}}).
		WithSearchState(true, "focus")
	if p.Len() != 1 {
		t.Fatal("plain search no longer works")
	}
}

func TestAddonsSearchShortcutAndFilter(t *testing.T) {
	m := addonTestModel()
	m.addonsPicker = m.rebuildAddons()
	next, _ := m.update(tea.KeyMsg{Type: tea.KeyCtrlK})
	m = next
	if !m.addonsPicker.Searching() {
		t.Fatal("ctrl+k did not open the addon search")
	}
	if !strings.Contains(m.addonsPicker.View(), "search") {
		t.Fatal("search input zone is not visible")
	}
	folders := 0
	for _, it := range m.addonsPicker.Items() {
		if it.Folder {
			folders++
		}
	}
	if folders == 0 {
		t.Fatal("ctrl+k flattened the tree before any text was typed")
	}
	next, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune{'e'}})
	m = next
	if m.addonsPicker.SearchQuery() != "e" {
		t.Fatalf("search query = %q", m.addonsPicker.SearchQuery())
	}
	if len(m.addonsPicker.Items()) == 0 {
		t.Fatal("searched addon list is empty")
	}
}

func TestAddonsFoldWithLeftArrow(t *testing.T) {
	m := addonTestModel()
	m.addonsPicker = m.rebuildAddons()
	m.addonsPicker = m.addonsPicker.SelectValue(tuikit.TreeValue(tuikit.TreeFolderPrefix, "Themes"))
	next, _ := m.update(tuikit.PickerSortMsg{Dir: -1})
	m = next
	if m.addonsOpen["Themes"] {
		t.Fatal("left arrow did not collapse the Themes folder")
	}
}

func TestSetupSearchFindsQuickFixes(t *testing.T) {
	m := model{
		nav:          []screen{scrMain, scrSetup},
		w:            100,
		h:            40,
		selected:     map[string]bool{},
		setupFolders: []FolderRec{{Folder: "fixes", Label: "fixes"}},
		setupItems: []SetupItemRec{{
			Folder: "fixes", Key: "hyprland-autofocus", Label: "hyprland-autofocus",
		}},
	}
	m.setupPicker = newNavPicker("", nil).WithSearchState(true, "hyprland autofocus")
	p := m.rebuildSetup()
	if len(p.Items()) != 1 || p.Items()[0].Value != setupValue("fixes", "hyprland-autofocus") {
		t.Fatalf("quick fix missing from search: %#v", p.Items())
	}
}

func TestAddonShortcutsFit(t *testing.T) {
	m := addonTestModel()
	m.w, m.h = 100, 40
	hint := m.rebuildAddons().ShortcutsHint()
	for _, want := range []string{"tab", "search", "fold/unfold", "apply"} {
		if !strings.Contains(hint, want) {
			t.Fatalf("shortcut %q missing from %q", want, hint)
		}
	}
}

func TestAddonsStartFolded(t *testing.T) {
	m := addonTestModel()
	m.addonsOpen = map[string]bool{}
	for _, it := range m.rebuildAddons().Items() {
		if strings.HasPrefix(it.Value, tuikit.TreeItemPrefix) {
			t.Fatalf("child %q is visible while folders are folded", it.Value)
		}
	}
}

func TestAddonFilterDoesNotGrowTheScreen(t *testing.T) {
	m := addonTestModel()
	m.w, m.h = 100, 40
	m.addonsPicker = m.rebuildAddons()
	closed := strings.Count(m.View(), "\n")
	m.addonsPicker, _ = m.addonsPicker.Update(tea.KeyMsg{Type: tea.KeyCtrlK})
	m.addonsPicker = m.rebuildAddons()
	if !m.addonsPicker.Searching() {
		t.Fatal("search state was lost across rebuild")
	}
	opened := strings.Count(m.View(), "\n")
	if opened != closed {
		t.Fatalf("filter changed the screen height: closed=%d open=%d", closed, opened)
	}
}

func TestSearchFrameKeepsNotificationsBelowIt(t *testing.T) {
	m := addonTestModel()
	m.w, m.h = 100, 40
	m.addonsPicker = m.rebuildAddons()
	m.addonsPicker, _ = m.addonsPicker.Update(tea.KeyMsg{Type: tea.KeyCtrlK})
	m.toast, _ = m.toast.SetOK("Addon installed")
	view := m.View()
	searchAt := strings.Index(view, "search")
	toastAt := strings.Index(view, "Addon installed")
	hintAt := strings.Index(view, "ctrl+k close")
	if searchAt < 0 || toastAt < 0 || hintAt < 0 || !(searchAt < toastAt && toastAt < hintAt) {
		t.Fatalf("search frame, notification and shortcuts are not in order:\n%s", view)
	}
}
