package main

import (
	"errors"
	"fmt"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"

	tuikit "mosquitomarchy.local/tui-kit"
)

// flatSetup builds the smallest Setup state that exercises the one-page tree:
// two categories, one collapsed, so the tests can assert both the flat
// listing and the fold.
func flatSetup() model {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup}
	m.w, m.h = 100, 34
	m.setupFolders = []FolderRec{
		{Folder: "apps", Label: "Apps"},
		{Folder: "mosquito", Label: "mosquito"},
	}
	m.setupItems = []SetupItemRec{
		{Folder: "apps", Key: "reaper", Label: "reaper"},
		{Folder: "apps", Key: "extracto", Label: "extracto"},
		{Folder: "mosquito", Key: "live-mode", Label: "Live Mode Manager"},
	}
	for _, it := range m.setupItems {
		m.setupByValue[setupValue(it.Folder, it.Key)] = it
	}
	m.folderOpen["apps"] = true
	m.folderOpen["mosquito"] = true
	m.setupPicker = m.rebuildSetup()
	return m
}

// pressKey feeds a key to the picker and resolves the ONE command it returns,
// so tests exercise the same Enter → PickerResultMsg path the terminal does.
// A single resolution matters: looping would let the post-push confirm/blink
// messages overwrite the very fields under test.
func pressKey(m model, k tea.KeyMsg) model {
	var cmd tea.Cmd
	m.setupPicker, cmd = m.setupPicker.Update(k)
	if cmd == nil {
		return m
	}
	m, _ = m.update(cmd())
	return m
}

// TestSetupIsOnePage checks the shape of the reworked Setup: every category
// AND its modules live in the same list, children are indented under their
// parent, and the old "Install selection" row is gone for good.
func TestSetupIsOnePage(t *testing.T) {
	m := flatSetup()
	view := m.setupPicker.View()

	for _, want := range []string{"Apps", "reaper", "extracto", "mosquito", "Live Mode Manager"} {
		if !strings.Contains(view, want) {
			t.Fatalf("flat Setup is missing %q:\n%s", want, view)
		}
	}
	// Children are drawn under their category with the tree connectors, not
	// as a second level reachable by Enter.
	if !strings.Contains(view, "├─") || !strings.Contains(view, "└─") {
		t.Fatalf("expected tree connectors on the flat page:\n%s", view)
	}
	// No second-level entry point left.
	for _, it := range m.setupPicker.items {
		if it.Value == "install-selection" || it.Value == "uninstall-selection" {
			t.Fatalf("obsolete selection row %q is back", it.Value)
		}
	}
}

// TestSetupLeafValueRoundTrip guards the value format the whole tree depends on:
// a leaf row must carry "item:<folder>:<key>" so the host can look the module
// up in setupByValue and split it back. It regressed once already when the
// host pre-prefixed the id that BuildFolderTree prefixes itself, producing
// "item:item:apps:reaper" that matched nothing.
func TestSetupLeafValueRoundTrip(t *testing.T) {
	m := flatSetup()
	var leaf string
	for _, it := range m.setupPicker.items {
		if strings.HasPrefix(it.Value, "item:") {
			leaf = it.Value
		}
	}
	if leaf == "" {
		t.Fatal("no leaf row found on the flat Setup page")
	}
	if strings.HasPrefix(leaf, "item:item:") {
		t.Fatalf("leaf value double-prefixed: %q", leaf)
	}
	if _, ok := m.setupByValue[leaf]; !ok {
		t.Fatalf("leaf %q is not in setupByValue, Enter cannot route it", leaf)
	}
	folder, key := splitSetupValue(leaf)
	if folder != "mosquito" || key != "live-mode" {
		t.Fatalf("splitSetupValue(%q) = %q,%q want mosquito,live-mode", leaf, folder, key)
	}
}

// TestSetupEnterOnCategoryNeedsSelection pins the folder rule: Enter on a
// category applies the Tab-checked rows, never the whole folder and never the
// cursor row. Folding still belongs to the arrows alone.
func TestSetupEnterOnCategoryNeedsSelection(t *testing.T) {
	m := flatSetup()
	idx := -1
	for i, it := range m.setupPicker.items {
		if it.Value == folderValue("apps") {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatal("apps category row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrSetup || m.pendingAction != "" {
		t.Fatalf("Enter on an unticked category acted, top=%d action=%q", m.top(), m.pendingAction)
	}
	if !m.folderOpen["apps"] {
		t.Fatal("Enter must not fold: that is the arrows' job")
	}
	if len(m.selected) != 0 {
		t.Fatalf("folder Enter auto-selected rows: %v", m.selected)
	}

	// The arrows still fold, both ways.
	mm, _ := m.update(tuikit.PickerSortMsg{Dir: -1})
	if mm.folderOpen["apps"] {
		t.Fatal("← should fold the category")
	}
	if mm.setupPicker.SelectedValue() != folderValue("apps") {
		t.Fatalf("cursor jumped on fold: %q", mm.setupPicker.SelectedValue())
	}
	// While collapsed, the children really are gone from the list.
	for _, it := range mm.setupPicker.items {
		if it.Value == setupValue("apps", "reaper") {
			t.Fatal("← left the children listed under a collapsed category")
		}
	}
	mm, _ = mm.update(tuikit.PickerSortMsg{Dir: 1})
	if !mm.folderOpen["apps"] {
		t.Fatal("→ should re-open the category")
	}
	found := false
	for _, it := range mm.setupPicker.items {
		if it.Value == setupValue("apps", "reaper") {
			found = true
		}
	}
	if !found {
		t.Fatal("→ did not bring the children back")
	}
}

// TestSetupEnterOnModuleInstallsOne checks Enter on a module row applies the
// module only after it has been explicitly Tab-checked.
func TestSetupEnterOnModuleInstallsOne(t *testing.T) {
	m := flatSetup()
	idx := -1
	for i, it := range m.setupPicker.items {
		if it.Value == setupValue("apps", "reaper") {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatal("reaper row not found on the flat page")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m.selected[setupValue("apps", "reaper")] = true
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrConfirm {
		t.Fatalf("Enter on a module should ask for confirmation, top=%d", m.top())
	}
	if m.pendingAction != "apply" {
		t.Fatalf("pendingAction = %q want apply", m.pendingAction)
	}
	if len(m.pendingArgs) != 1 || !strings.Contains(m.pendingArgs[0], "reaper") {
		t.Fatalf("pendingArgs = %q, want just the reaper group", m.pendingArgs)
	}
}

// TestSetupEnterOnModuleUninstalls is the uninstall-mode mirror of the test
// above: the same one page also removes an explicitly selected module.
func TestSetupEnterOnModuleUninstalls(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupPicker = m.rebuildSetup()
	idx := -1
	for i, it := range m.setupPicker.items {
		if it.Value == setupValue("mosquito", "live-mode") {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatal("live-mode row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m.selected[setupValue("mosquito", "live-mode")] = true
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	// Enter on a MODULE asks to remove that module. The preinstalls list is NOT
	// in the way: it opens only when its own row is ticked, so an uninstall of
	// one module is one confirmation and not two screens.
	if m.top() != scrConfirm {
		t.Fatalf("Enter on a module should confirm, top=%d", m.top())
	}
	if m.pendingAction != "uninstall" {
		t.Fatalf("pendingAction = %q want uninstall", m.pendingAction)
	}
	if len(m.pendingArgs) != 1 || m.pendingArgs[0] != "live-mode" {
		t.Fatalf("pendingArgs = %q, want [live-mode]", m.pendingArgs)
	}
}

// TestSetupCountSuffixIsPerCategory checks the "n/m" counter: it belongs to the
// category and only counts that category's ticked modules.
func TestSetupCountSuffixIsPerCategory(t *testing.T) {
	m := flatSetup()
	m.selected[setupValue("apps", "reaper")] = true
	m.selected[setupValue("mosquito", "live-mode")] = true
	m.setupPicker = m.rebuildSetup()

	want := map[string]string{
		folderValue("apps"):     "1/2",
		folderValue("mosquito"): "1/1",
	}
	for _, it := range m.setupPicker.items {
		if w, ok := want[it.Value]; ok {
			if !strings.Contains(it.Suffix, w) {
				t.Fatalf("%s suffix = %q, want %q", it.Value, it.Suffix, w)
			}
			if !it.Folder {
				t.Fatalf("%s must be flagged Folder for the fold arrow", it.Value)
			}
		}
	}
}

// TestStatusArrivesFullyExpanded is the regression for "Status opens with every
// folder closed, then opening one flips the lot": the rows were built straight
// from statusTree() when the backend answered, bypassing the rebuild that seeds
// statusOpen, so nothing was expanded and the first fold touched every key.
func TestStatusArrivesFullyExpanded(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrStatus}
	m.w, m.h = 100, 34
	m.setupFolders = []FolderRec{{Folder: "apps", Label: "Apps"}, {Folder: "tuis", Label: "TUIs"}}
	m.statusRecs = []StatusRec{
		{Id: "reaper", Category: "apps", State: "ok"},
		{Id: "extracto", Category: "apps", State: "missing"},
		{Id: "bat", Category: "tuis", State: "ok"},
	}
	// nil is the shape a fresh model can reach, and the reason the function
	// needs a pointer receiver at all.
	m.statusOpen = nil
	m.statusPicker = m.rebuildStatus()

	folded := map[string]bool{}
	for _, it := range m.statusPicker.items {
		if it.Value == "status-cat:apps" || it.Value == "status-cat:tuis" {
			if it.Fold != tuikit.FoldExpanded {
				folded[it.Value] = true
			}
		}
	}
	if len(folded) != 0 {
		t.Fatalf("Status must open fully expanded, these came in folded: %v", folded)
	}
	// The map is now shared with the caller, so folding one category is the
	// only thing the next rebuild may change.
	m.statusOpen["apps"] = false
	m.statusPicker = m.rebuildStatus()
	for _, it := range m.statusPicker.items {
		if it.Value == "status-cat:apps" && it.Fold != tuikit.FoldCollapsed {
			t.Fatalf("apps stayed expanded after ←")
		}
		if it.Value == "status-cat:tuis" && it.Fold != tuikit.FoldExpanded {
			t.Fatalf("folding apps also folded tuis — the map is not per-category")
		}
	}
}

// TestSetupBlinkKeepsTheCursor is the regression for "moving the cursor in
// Setup feels slow and broken". rebuildSetup used to hand back a brand-new
// picker, so the cursor fell back to row 0 — and rebuildSetup runs on the
// accent blink, twice a second, so holding "down" fought it and the cursor
// crawled upward instead of down.
func TestSetupBlinkKeepsTheCursor(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.rebuildSetup()
	last := len(m.setupPicker.items) - 1
	m.setupPicker = m.setupPicker.SelectIndex(last)
	if got := m.setupPicker.Index(); got != last {
		t.Fatalf("could not park the cursor on the last row: %d != %d", got, last)
	}

	// Two blink ticks, exactly what the timer delivers.
	for i := 0; i < 2; i++ {
		m, _ = m.update(blinkMsg{})
		if got := m.setupPicker.Index(); got != last {
			t.Fatalf("blink tick %d moved the cursor from %d to %d", i+1, last, got)
		}
	}
}

// TestSetupBlinkSkipsWorkWhenTheAccentRowIsOffscreen covers the other half: the
// blink only changes the "mosquito" category's accent, so when that row is not
// in the viewport there is nothing to repaint. It must not rebuild regardless —
// the rebuild is what costs, not the flag.
func TestSetupBlinkSkipsWorkWhenTheAccentRowIsOffscreen(t *testing.T) {
	m := flatSetup()
	m.setupFolders = nil
	m.setupItems = nil
	// A long list of flat leaves with no "mosquito" category in it at all.
	m.setupFolders = []FolderRec{{Folder: "apps", Label: "Apps"}}
	for i := 0; i < 40; i++ {
		m.setupItems = append(m.setupItems, SetupItemRec{
			Folder: "apps", Key: fmt.Sprintf("k%02d", i), Label: fmt.Sprintf("Module %02d", i),
		})
		m.setupByValue[setupValue("apps", fmt.Sprintf("k%02d", i))] = SetupItemRec{
			Folder: "apps", Key: fmt.Sprintf("k%02d", i), Label: fmt.Sprintf("Module %02d", i),
		}
	}
	m.folderOpen["apps"] = false
	m.w, m.h = 60, 12
	m.setupPicker = m.rebuildSetup()
	if m.setupPicker.RowVisible(folderValue("mosquito")) {
		t.Fatal("there is no mosquito category in this list, so nothing can be visible")
	}
	before := m.setupPicker
	m, _ = m.update(blinkMsg{})
	if before.Index() != m.setupPicker.Index() {
		t.Fatalf("the blink moved the cursor: %d -> %d", before.Index(), m.setupPicker.Index())
	}
}

// TestSetupLeftArrowFoldsFromInsideTheCategory is the "← closes the folder I am
// in" rule. It used to look only at the selected row's own value, so a leaf
// row resolved to "not a folder" and the arrows did nothing until the cursor
// had been walked back up to the title.
func TestSetupLeftArrowFoldsFromInsideTheCategory(t *testing.T) {
	m := flatSetup()
	m.folderOpen["apps"] = true
	m.folderOpen["mosquito"] = true
	m.setupPicker = m.rebuildSetup()

	// Park the cursor on a MODULE inside "apps".
	leaf := setupValue("apps", "reaper")
	idx := -1
	for i, it := range m.setupPicker.items {
		if it.Value == leaf {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatalf("module %q not on the page", leaf)
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)

	// First ← from a module only walks the cursor up to its category.
	m2, _ := m.update(tuikit.PickerSortMsg{Dir: -1})
	if !m2.folderOpen["apps"] {
		t.Fatal("← from a module closed its category instead of focusing it")
	}
	if got := m2.setupPicker.SelectedValue(); got != folderValue("apps") {
		t.Fatalf("cursor is on %q after ←, want the category name (%q)", got, folderValue("apps"))
	}
	// The other category is untouched.
	if !m2.folderOpen["mosquito"] {
		t.Fatal("← folded an unrelated category")
	}
	// A second ←, now on the category, closes only that one.
	m3, _ := m2.update(tuikit.PickerSortMsg{Dir: -1})
	if m3.folderOpen["apps"] {
		t.Fatal("← from the category title did not close it")
	}
	if !m3.folderOpen["mosquito"] {
		t.Fatal("closing apps also closed another category")
	}
	m4, _ := m3.update(tuikit.PickerSortMsg{Dir: 1})
	if !m4.folderOpen["apps"] {
		t.Fatal("→ from the category title did not re-open it")
	}
}

// The same rule on the Status tree, which uses its own row prefixes.
func TestStatusLeftArrowFoldsFromInsideTheCategory(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrStatus}
	m.w, m.h = 100, 34
	m.statusRecs = []StatusRec{
		{Id: "reaper", Category: "apps", State: "ok"},
		{Id: "bat", Category: "tuis", State: "ok"},
	}
	m.setupFolders = []FolderRec{{Folder: "apps", Label: "Apps"}, {Folder: "tuis", Label: "TUIs"}}
	m.statusOpen = map[string]bool{}
	m.statusPicker = m.rebuildStatus()

	idx := -1
	for i, it := range m.statusPicker.items {
		if it.Value == "status:reaper" {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatal("status module row not found")
	}
	m.statusPicker = m.statusPicker.SelectIndex(idx)

	m2, _ := m.update(tea.KeyMsg{Type: tea.KeyLeft})
	if !m2.statusOpen["apps"] {
		t.Fatal("← from a status module folded instead of focusing its category")
	}
	if got := m2.statusPicker.SelectedValue(); got != "status-cat:apps" {
		t.Fatalf("cursor is on %q after ←, want status-cat:apps", got)
	}
	m3, _ := m2.update(tea.KeyMsg{Type: tea.KeyLeft})
	if m3.statusOpen["apps"] {
		t.Fatal("← from the status category title did not close it")
	}
	if !m3.statusOpen["tuis"] {
		t.Fatal("← folded an unrelated status category too")
	}
}

// rowPads is the left margin of every non-blank rendered line: where each row
// actually starts on screen.
func rowPads(view string) []int {
	var out []int
	for _, l := range strings.Split(view, "\n") {
		p := ansi.Strip(l)
		if strings.TrimSpace(p) == "" {
			continue
		}
		out = append(out, len(p)-len(strings.TrimLeft(p, " ")))
	}
	return out
}

// isSubsequence reports whether want appears in got in order. Folding only ever
// ADDS rows, so the rows that were already there must keep their exact
// position — same values, same order.
func isSubsequence(want, got []int) bool {
	i := 0
	for _, g := range got {
		if i < len(want) && g == want[i] {
			i++
		}
	}
	return i == len(want)
}

// The picker CENTERS its row block, so the block's width IS the left margin. It
// used to measure only the rows currently on screen, so opening a folder with
// long children ("lame language models", "Omarchy preinstalls") made the block
// grow and re-centered the whole page: every other line slid sideways. Folding
// must only add rows, never move one.
func TestSetupFoldingDoesNotReflowThePage(t *testing.T) {
	m := flatSetup()
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "lame", Label: "lame language models"})
	m.setupItems = append(m.setupItems,
		SetupItemRec{Folder: "lame", Key: "remove-ai", Label: "remove omarchy's agentic stuff — agents and AI toasts"},
		SetupItemRec{Folder: "lame", Key: "more", Label: "another long row that widens the block"})
	for _, it := range m.setupItems {
		m.setupByValue[setupValue(it.Folder, it.Key)] = it
	}
	m.folderOpen = map[string]bool{"apps": true, "mosquito": true}

	closed := rowPads(m.rebuildSetup().View())
	m.folderOpen["lame"] = true
	open := rowPads(m.rebuildSetup().View())

	if len(open) <= len(closed) {
		t.Fatalf("opening lame added no rows: %v -> %v", closed, open)
	}
	if !isSubsequence(closed, open) {
		t.Errorf("expanding lame MOVED existing rows.\n collapsed: %v\n expanded:  %v", closed, open)
	}
}

// Same rule on the Uninstall tree, where "preinstalls" is a folder whose child
// row is a very long sentence.
func TestUninstallFoldingDoesNotReflowThePage(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupFolders = []FolderRec{
		{Folder: "apps", Label: "Apps"},
		{Folder: "preinstalls", Label: "Omarchy preinstalls"},
	}
	m.setupItems = []SetupItemRec{
		{Folder: "apps", Key: "reaper", Label: "reaper"},
		{Folder: "preinstalls", Key: "choose", Label: "Choose which stock preinstalls to remove (tab = keep, enter to confirm)"},
	}
	for _, it := range m.setupItems {
		m.setupByValue[setupValue(it.Folder, it.Key)] = it
	}
	m.folderOpen = map[string]bool{"apps": true}

	closed := rowPads(m.rebuildSetup().View())
	m.folderOpen["preinstalls"] = true
	open := rowPads(m.rebuildSetup().View())

	if len(open) <= len(closed) {
		t.Fatalf("opening preinstalls added no rows: %v -> %v", closed, open)
	}
	if !isSubsequence(closed, open) {
		t.Errorf("expanding preinstalls MOVED existing rows.\n collapsed: %v\n expanded:  %v", closed, open)
	}
}

// A category with something ticked inside it wears the accent square at the end
// of its row, exactly like the plugin manager's folder that has an applied fix.
// Setup and Uninstall are mostly a wall of category names with a count on the
// right, and the count alone does not say whether the ticked module is in there
// yet — the two were easy to confuse.
func TestCategoryRowsCarryTheAccentSquareWhenSomethingIsTicked(t *testing.T) {
	m := flatSetup()
	m.folderOpen = map[string]bool{"apps": true, "mosquito": true}
	// A partial tick leaves the square empty: only the whole folder fills it.
	m.selected[setupValue("apps", "reaper")] = true

	view := ansi.Strip(m.rebuildSetup().View())
	rows := map[string]string{}
	for _, l := range strings.Split(view, "\n") {
		if strings.TrimSpace(l) == "" {
			continue
		}
		for _, name := range []string{"Apps", "mosquito", "Menu entries"} {
			if strings.Contains(l, name) {
				rows[name] = l
			}
		}
	}
	if got := rows["Apps"]; strings.Contains(got, tuikit.MarkBadge) {
		t.Errorf("partially ticked category shows the %q: %q", tuikit.MarkBadge, got)
	}
	// The full folder ticks it: the square means "the whole folder goes".
	m.selected[setupValue("apps", "extracto")] = true
	view = ansi.Strip(m.rebuildSetup().View())
	rows = map[string]string{}
	for _, l := range strings.Split(view, "\n") {
		if strings.TrimSpace(l) == "" {
			continue
		}
		for _, name := range []string{"Apps", "mosquito", "Menu entries"} {
			if strings.Contains(l, name) {
				rows[name] = l
			}
		}
	}
	if got := rows["Apps"]; !strings.Contains(got, tuikit.MarkBadge) {
		t.Errorf("fully ticked category has no %q: %q", tuikit.MarkBadge, got)
	}
	// Nothing ticked inside the others, so no square — otherwise it is noise.
	for _, name := range []string{"mosquito", "Menu entries"} {
		if got := rows[name]; strings.Contains(got, tuikit.MarkBadge) {
			t.Errorf("untouched category %q still shows the %q: %q", name, tuikit.MarkBadge, got)
		}
	}
}

// The visible rows are derived by filtering the fully-open tree, so every
// folder row arrives already stamped FoldExpanded. It has to be restamped from
// the real fold state: a closed folder that keeps the expanded marker draws an
// open arrow over a folder showing no children at all.
func TestClosedFolderKeepsTheCollapsedMarker(t *testing.T) {
	m := flatSetup()
	m.folderOpen = map[string]bool{} // everything closed
	m.setupPicker = m.rebuildSetup()
	for _, it := range m.setupPicker.Items() {
		if it.Folder && it.Fold != tuikit.FoldCollapsed {
			t.Errorf("closed folder %q drawn as %v, want collapsed", it.Display, it.Fold)
		}
		// Only tree children matter here; "Update"/"Back" are plain rows.
		if _, _, ok := tuikit.TreeSplit(it.Value); ok && !it.Folder {
			t.Errorf("closed folder leaked the child row %q", it.Display)
		}
	}
	// And the converse: opening it really does show the children.
	m.folderOpen["apps"] = true
	m.setupPicker = m.rebuildSetup()
	kids := 0
	for _, it := range m.setupPicker.Items() {
		if it.Folder {
			if it.Display == "Apps" && it.Fold != tuikit.FoldExpanded {
				t.Errorf("open folder %q drawn as %v, want expanded", it.Display, it.Fold)
			}
			continue
		}
		if _, _, ok := tuikit.TreeSplit(it.Value); ok {
			kids++
		}
	}
	if kids == 0 {
		t.Error("opening the folder showed no children")
	}
}

// Building the Setup rows must NEVER talk to the backend. It used to: the
// "remove-ai" row asked whether omarchy's agentic stuff was still there while
// the rows were being assembled, and that answer costs ~900ms because the
// backend shells out to `omarchy plugin list` and `crash-notify`. Since
// rebuildSetup runs on every blink tick, every tick of a checkbox and every
// fold, the screen forked a shell that took most of a second and froze solid.
// The answer is fetched once, in the background, and read from the model.
func TestSetupRowsNeverForkTheBackend(t *testing.T) {
	calls := 0
	orig := aiRemovedQuery
	aiRemovedQuery = func() (bool, error) { calls++; return false, nil }
	defer func() { aiRemovedQuery = orig }()

	m := flatSetup()
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "apps", Key: "remove-ai", Label: "remove omarchy's agentic stuff",
	})
	m.setupByValue[setupValue("apps", "remove-ai")] = m.setupItems[len(m.setupItems)-1]
	m.setupPicker = m.rebuildSetup()

	if calls != 0 {
		t.Fatalf("rebuildSetup asked the backend %d time(s) while building rows", calls)
	}
	// Neither may the blink, nor a fold, nor a tick of a checkbox.
	for i := 0; i < 5; i++ {
		m.blinkOn = !m.blinkOn
		m.setupPicker = m.rebuildSetup()
	}
	m.folderOpen["apps"] = false
	m.setupPicker = m.rebuildSetup()
	m.selected[setupValue("apps", "remove-ai")] = true
	m.setupPicker = m.rebuildSetup()
	if calls != 0 {
		t.Errorf("the render path forked the backend %d time(s) after rebuilds", calls)
	}
}

// Until the background answer arrives, the "bring back" row stays greyed: there
// is nothing to bring back until a removal has actually happened.
func TestRemoveAIRowIsDisabledUntilTheAnswerArrives(t *testing.T) {
	calls := 0
	orig := aiRemovedQuery
	aiRemovedQuery = func() (bool, error) { calls++; return true, nil }
	defer func() { aiRemovedQuery = orig }()

	m := flatSetup()
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "apps", Key: "remove-ai", Label: "bring back omarchy's agentic stuff",
	})
	m.setupByValue[setupValue("apps", "remove-ai")] = m.setupItems[len(m.setupItems)-1]
	m.folderOpen["apps"] = true
	m.setupPicker = m.rebuildSetup()

	row := func(mod model) tuikit.PickerItem {
		for _, it := range mod.setupPicker.Items() {
			if strings.Contains(it.Display, "agentic stuff") {
				return it
			}
		}
		t.Fatal("the remove-ai row is missing from Setup")
		return tuikit.PickerItem{}
	}
	if !row(m).Disabled {
		t.Error("row is live before the backend has even been asked")
	}
	// The answer says a removal DID happen, so the restore is now selectable.
	mm, _ := m.Update(fetchAIRemovedCmd()())
	got := mm.(model)
	if !got.aiRemovedKnown || !got.aiRemoved {
		t.Fatalf("the async answer was not stored: known=%v removed=%v", got.aiRemovedKnown, got.aiRemoved)
	}
	if calls != 1 {
		t.Errorf("the fetch ran %d time(s), want exactly 1", calls)
	}
	if row(got).Disabled {
		t.Error("row stayed greyed even though a removal was recorded")
	}
}

// moduleLines returns the indices of the rendered lines showing one of the
// given category labels, in order. Matching on the label rather than on the
// category marker glyph keeps the test indifferent to which marker a tab draws,
// and matching labels rather than "any row" keeps it off the indented child
// rows, whose offset under their folder is the tree, not a layout defect.
func moduleLines(view string, labels ...string) []int {
	var out []int
	for i, l := range strings.Split(view, "\n") {
		p := ansi.Strip(l)
		for _, want := range labels {
			if strings.Contains(p, want) {
				out = append(out, i)
				break
			}
		}
	}
	return out
}

// categoryLabels is the list of category row labels a rebuilt picker shows.
func categoryLabels(p navPicker) []string {
	var out []string
	for _, it := range p.Items() {
		if it.Folder && it.Display != "Back" {
			out = append(out, it.Display)
		}
	}
	return out
}

// blankBetween reports whether the rendered view has an empty line strictly
// between two line indices. A delegate that spends two terminal lines per
// option leaves one, which is what put a blank band down the middle of Setup.
func blankBetween(view string, from, to int) bool {
	for _, l := range strings.Split(view, "\n")[from+1 : to] {
		if strings.TrimSpace(ansi.Strip(l)) == "" {
			return true
		}
	}
	return false
}

// The row block is the left margin: once it is wider than the pane it is laid
// out flush left and every row must start on the SAME column. Two bugs showed
// up here at once. The block was pinned to the FULL tree — every folder open —
// and "lame language models" carries a long child ("bring back omarchy's
// agentic stuff"), so on a 100-column pane the block measured 118 columns:
// wider than the pane, lipgloss wrapped the rows instead of centering them and
// each row kept its own start, so the modules stepped down the screen. And the
// delegate was rebuilt when the block was pinned, losing the compact layout —
// one terminal line per option — which put a blank line between every module
// and halved the list.
func TestSetupAndUninstallShareOneLeftColumn(t *testing.T) {
	m := flatSetup()
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "lame", Label: "lame language models"})
	m.setupItems = append(m.setupItems,
		// Long enough that the FULL tree — every folder open — measures wider
		// than the 100-column pane, which is the real situation: the row block
		// then lays out flush left instead of being centered.
		SetupItemRec{Folder: "lame", Key: "remove-ai", Label: "bring back omarchy's agentic stuff " + strings.Repeat("and more ", 12)},
	)
	// Only the install tab grows a "Menu entries" folder, so it is the row
	// that makes the two trees differ in width — exactly the situation that
	// used to leave the two tabs on different columns.
	m.menuEntries = []MenuEntryRec{{Name: "power", Label: "Power"}}

	for _, mode := range []string{"setup", "uninstall"} {
		m.treeMode = mode
		m.setupPicker = m.rebuildSetup()
		view := m.View()
		rows := strings.Split(view, "\n")
		mods := moduleLines(view, categoryLabels(m.setupPicker)...)
		if len(mods) < 2 {
			t.Fatalf("%s: %d lignes de categorie, attendu au moins 2", mode, len(mods))
		}
		// Every category row starts on one and the same column. The cursor row
		// is allowed 2 columns of slack: "▶"/"▼" are East-Asian Ambiguous and
		// render one cell wider than the three spaces that replace them, which
		// has always shifted the cursor row by that much and is not what this
		// test is about. Before the fix the rows scattered over six columns.
		cols := map[int]int{}
		for _, i := range mods {
			p := ansi.Strip(rows[i])
			cols[len(p)-len(strings.TrimLeft(p, " "))]++
		}
		want, best := 0, 0
		for c, n := range cols {
			if n > best {
				want, best = c, n
			}
		}
		if want == 0 {
			t.Fatalf("%s: aucune colonne de reference", mode)
		}
		if cols[want] != len(mods)-1 {
			t.Errorf("%s: %d/%d lignes de categorie a la colonne %d, les autres a %v",
				mode, cols[want], len(mods), want, cols)
		}
		for c := range cols {
			if c != want && c < want-2 {
				t.Errorf("%s: ligne de categorie a la colonne %d, attendu %d", mode, c, want)
			}
		}
		// And the page is contiguous: no empty line anywhere between the first
		// and the last category row, child rows included.
		if blankBetween(view, mods[0], mods[len(mods)-1]) {
			t.Errorf("%s: ligne vide entre les categories", mode)
		}
	}
}

// Switching tab must not move the layout. The install tree is the superset —
// it carries rows the uninstall tree does not — so pinning each tab to its own
// width gave the two tabs two different left margins for the same modules.
func TestSwitchingTabKeepsTheSameColumn(t *testing.T) {
	m := flatSetup()
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "lame", Label: "lame language models"})
	m.setupItems = append(m.setupItems,
		SetupItemRec{Folder: "lame", Key: "remove-ai", Label: "bring back omarchy's agentic stuff " + strings.Repeat("and more ", 12)},
	)

	columnOf := func(mode string) int {
		m.treeMode = mode
		m.setupPicker = m.rebuildSetup()
		view := m.View()
		i := moduleLines(view, categoryLabels(m.setupPicker)...)[0]
		p := ansi.Strip(strings.Split(view, "\n")[i])
		return len(p) - len(strings.TrimLeft(p, " "))
	}
	if a, b := columnOf("setup"), columnOf("uninstall"); a != b {
		t.Errorf("colonne différente selon l'onglet: setup %d, uninstall %d", a, b)
	}
}

// A mixed uninstall (modules + stock preinstall packages) asks the
// preinstall removal first and holds the module uninstall behind it: nothing
// runs before its own confirmation, and the preinstall key never reaches the
// module path.
func TestUninstallSelectionRunsAfterThePreinstallsStep(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m, _ = m.startUninstall([]string{"apps:reaper", "preinstall:obsidian"}, "Uninstall?")
	if m.top() != scrConfirm {
		t.Fatalf("expected the removal confirm, top=%d", m.top())
	}
	if m.pendingAction != "preinstalls-remove" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "obsidian" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want preinstalls-remove [obsidian]", m.pendingAction, m.pendingArgs)
	}
	// The uninstall is held, not run and not confirmed.
	if len(m.uninstallWait) != 1 || m.uninstallWait[0] != "reaper" {
		t.Fatalf("uninstallWait = %q — want the module held behind the removal", m.uninstallWait)
	}
}

// Confirming the removal resumes the held uninstall; declining it carries
// on to the uninstall too (keeping the apps was a decision about the apps,
// not about the uninstall).
func TestPreinstallsAreRemovedBeforeTheUninstallRuns(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.uninstallWait = []string{"reaper"}
	m.uninstallMsg = "Uninstall reaper?"
	m.nav = []screen{scrMain, scrSetup}
	m, _ = m.update(preinstallsMsg{done: "obsidian removed"})
	if m.top() != scrConfirm {
		t.Fatalf("the uninstall was not confirmed after the removal (top=%d)", m.top())
	}
	if m.pendingAction != "uninstall" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "reaper" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want uninstall [reaper]", m.pendingAction, m.pendingArgs)
	}
}

// A row carrying a description must not change the height of the rows around
// it. "lame language models" holds "bring back omarchy's agentic stuff", and
// opening that folder used to leave a blank line between EVERY module: the
// delegate reported two-line rows for the whole list because of that one row,
// so the page halved and the extra vertical gaps appeared.
func TestOneDescribedRowDoesNotDoubleThePage(t *testing.T) {
	m := flatSetup()
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "lame", Label: "lame language models"})
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "lame", Key: "remove-ai", Label: "bring back omarchy's agentic stuff",
		Info: "re-enables the omarchy.agents bar widget and the AI-diagnosis crash toasts",
	})
	m.folderOpen["lame"] = true
	m.setupPicker = m.rebuildSetup()

	rows := strings.Split(m.View(), "\n")
	mods := moduleLines(m.View(), categoryLabels(m.setupPicker)...)
	if len(mods) < 3 {
		t.Fatalf("only %d category rows", len(mods))
	}
	for k := 1; k < len(mods); k++ {
		if blankBetween(strings.Join(rows, "\n"), mods[k-1], mods[k]) {
			t.Errorf("a blank line appeared between the categories at rows %d and %d", mods[k-1], mods[k])
		}
	}
}

// "bring back omarchy's agentic stuff" carries no description at all, in
// either tree. Even greyed out — where it used to gain an "already there —
// nothing to bring back" sub-line — it stays a single line, so it cannot make
// the page two lines tall.
func TestRemoveAIRowHasNoSubLine(t *testing.T) {
	rec := SetupItemRec{Folder: "lame", Key: "remove-ai", Label: "bring back omarchy's agentic stuff"}
	for _, uninstall := range []bool{false, true} {
		m := initialModel() // aiRemovedKnown=false, so aiRemovalLogged() is false:
		// in Setup the row is greyed out, which is the case that used to gain
		// a sub-line.
		m.setupFolders = []FolderRec{{Folder: "lame", Label: "lame language models"}}
		m.setupItems = []SetupItemRec{rec}
		m.folderOpen = map[string]bool{"lame": true}
		m.setupPicker = m.rebuildSetup()
		m.w, m.h = 92, 34

		found := false
		for _, it := range m.setupPicker.items {
			if it.Value != setupValue("lame", "remove-ai") {
				continue
			}
			found = true
			if it.Sub != "" {
				t.Errorf("uninstall=%v: remove-ai has the sub-line %q", uninstall, it.Sub)
			}
		}
		if !found {
			t.Fatalf("uninstall=%v: remove-ai row missing", uninstall)
		}
	}
}

// withMenuEntries seeds the Menu entries blocks so the tree has children under
// that folder, the way a loaded backend result would.
func (m model) withMenuEntries() model {
	m.menuEntries = []MenuEntryRec{
		{Name: "mega-caffeine", Label: "Mega caffeine", Present: true},
		{Name: "live-mode", Label: "Live mode", Present: true},
	}
	m.menuEntryChecked = map[string]bool{"mega-caffeine": true, "live-mode": false}
	m.menuEntryOrig = map[string]bool{"mega-caffeine": true, "live-mode": false}
	m.menuEntriesLoaded = true
	return m
}

func indexOfValue(p navPicker, v string) int {
	for i, it := range p.items {
		if it.Value == v {
			return i
		}
	}
	return -1
}

// The Menu entries children used to be built with the bare entry name, so the
// row came out as "item:mega-caffeine" while every other child is
// "item:<folder>:<key>". visibleSetupRows works out a leaf's owning folder from
// its value, found a folder called "mega-caffeine" that is never open, and
// dropped the row. The fold state was being set correctly the whole time, so
// pressing → on "Menu entries" looked like it did nothing at all.
func TestRightArrowExpandsMenuEntries(t *testing.T) {
	m := flatSetup().withMenuEntries()
	m.setupPicker = m.rebuildSetup()

	row := tuikit.TreeValue(tuikit.TreeFolderPrefix, menuEntriesFolder)
	idx := indexOfValue(m.setupPicker, row)
	if idx < 0 {
		t.Fatal("the Menu entries folder row is missing from Setup")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)

	// Folded by default: a corner of Setup rather than the page's subject.
	if m.setupPicker.Items()[idx].Fold == tuikit.FoldExpanded {
		t.Fatal("Menu entries should start folded")
	}

	m = pressKey(m, tea.KeyMsg{Type: tea.KeyRight})

	if !m.folderOpen[menuEntriesFolder] {
		t.Fatal("→ did not record the folder as open")
	}
	// The real assertion: the children have to REACH THE SCREEN, not just the
	// fold map. This is what the broken shape failed at.
	for _, name := range []string{"mega-caffeine", "live-mode"} {
		want := tuikit.TreeValue(tuikit.TreeItemPrefix, menuEntriesFolder+":"+name)
		if indexOfValue(m.setupPicker, want) < 0 {
			t.Errorf("child %q missing after expanding: the leaf value is not folder-qualified", want)
		}
	}

	// And → then ← puts it back.
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyLeft})
	if m.folderOpen[menuEntriesFolder] {
		t.Error("← did not fold Menu entries back")
	}
	if indexOfValue(m.setupPicker, tuikit.TreeValue(tuikit.TreeItemPrefix, menuEntriesFolder+":live-mode")) >= 0 {
		t.Error("children still on screen after folding")
	}
}

// Enter on the Menu entries row has to open the entries screen. The check
// compared against a bare "menu-entries", but the row is a tree folder and
// carries "cat:menu-entries", so the value could never match — and the generic
// "Enter on a folder does nothing" guard above it swallowed the row first. The
// row took focus and did nothing: the menu blocks could not be deployed from
// Setup at all.
func TestEnterOnMenuEntriesOpensTheScreen(t *testing.T) {
	m := flatSetup().withMenuEntries()
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, tuikit.TreeValue(tuikit.TreeFolderPrefix, menuEntriesFolder))
	if idx < 0 {
		t.Fatal("the Menu entries folder row is missing from Setup")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})
	if m.top() != scrMenuEntries {
		t.Fatalf("Enter on Menu entries went to screen %d, want scrMenuEntries(%d)", m.top(), scrMenuEntries)
	}
}

// "i" is INFO, and Enter is the action.
//
// It used to be the other way round: `i` re-dispatched Enter, so `i` installed
// the selection and the description lived on `?`. The reason recorded at the
// time was that `i` had no branch for a plain module row, so it did nothing at
// all on the thing you install — but the gap was a missing branch, not a wrong
// key, and a module row is an "item:" row the info handler already answers.
func TestInfoKeyDescribesAModuleRow(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, setupValue("apps", "reaper"))
	if idx < 0 {
		t.Fatal("reaper row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("i")})

	if m.top() != scrInfo {
		t.Fatalf("i on a module row went to screen %d, want the info popup (%d)", m.top(), scrInfo)
	}
	// And it must not have queued an install behind it.
	if m.pendingAction != "" {
		t.Errorf("i queued the action %q; describing a module must not install it", m.pendingAction)
	}
}

// The category row keeps its own description, which is a different shape from a
// module's: what the group is for, not what the one entry is.
func TestInfoKeyDescribesACategoryRow(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, tuikit.TreeValue(tuikit.TreeFolderPrefix, "apps"))
	if idx < 0 {
		t.Skip("this fixture has no category row")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("i")})
	if m.top() != scrInfo {
		t.Fatalf("i on a category row went to screen %d, want the info popup (%d)", m.top(), scrInfo)
	}
}

// Enter still does the installing. The two keys must not have been swapped into
// each other's jobs: describing a module is not installing it, and installing a
// module must not need a second key.
func TestEnterStillActsOnAModuleRow(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, setupValue("apps", "reaper"))
	if idx < 0 {
		t.Fatal("reaper row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m.selected[setupValue("apps", "reaper")] = true
	// pressKey, not a bare update: Enter is turned into a PickerResultMsg by
	// the PICKER, and a command's message lands on the next update. The old
	// test could call update once because `i` re-dispatched the result
	// synchronously, re-entering update from inside update.
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrConfirm {
		t.Fatalf("Enter on a module row did not ask for confirmation (top=%d)", m.top())
	}
	if m.pendingAction != "apply" {
		t.Fatalf("pendingAction = %q, want apply", m.pendingAction)
	}
	if len(m.pendingArgs) != 1 || m.pendingArgs[0] != "apps\treaper" {
		t.Fatalf("pendingArgs = %q, want [apps\\treaper]", m.pendingArgs)
	}
}

// ...and in the Uninstall tree Enter removes that module, through the
// preinstalls step, like it always did.
func TestEnterRemovesAModuleRowInTheUninstallTree(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, setupValue("mosquito", "live-mode"))
	if idx < 0 {
		t.Fatal("live-mode row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m.selected[setupValue("mosquito", "live-mode")] = true
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrConfirm {
		t.Fatalf("Enter on a module row went to screen %d, want the confirmation(%d)", m.top(), scrConfirm)
	}
	if m.pendingAction != "uninstall" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "live-mode" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want uninstall [live-mode]", m.pendingAction, m.pendingArgs)
	}
}

// Enter on a module row acts on the WHOLE ticked set, not just the row under
// the cursor: ticking several with Tab and pressing Enter used to uninstall
// one and silently drop the rest.
func TestEnterUninstallsEveryTickedModule(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.selected[setupValue("apps", "reaper")] = true
	m.selected[setupValue("mosquito", "live-mode")] = true
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, setupValue("apps", "reaper"))
	if idx < 0 {
		t.Fatal("reaper row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrConfirm {
		t.Fatalf("Enter on a ticked module did not confirm, top=%d", m.top())
	}
	if m.pendingAction != "uninstall" {
		t.Fatalf("pendingAction = %q want uninstall", m.pendingAction)
	}
	got := map[string]bool{}
	for _, k := range m.pendingArgs {
		got[k] = true
	}
	if len(m.pendingArgs) != 2 || !got["reaper"] || !got["live-mode"] {
		t.Fatalf("pendingArgs = %q, want reaper AND live-mode", m.pendingArgs)
	}
}

// Same rule on the install side: the whole ticked set is installed, grouped
// by folder, in one confirmation.
func TestEnterInstallsEveryTickedModule(t *testing.T) {
	m := flatSetup()
	m.selected[setupValue("apps", "reaper")] = true
	m.selected[setupValue("mosquito", "live-mode")] = true
	m.setupPicker = m.rebuildSetup()
	idx := indexOfValue(m.setupPicker, setupValue("apps", "reaper"))
	if idx < 0 {
		t.Fatal("reaper row not found")
	}
	m.setupPicker = m.setupPicker.SelectIndex(idx)
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyEnter})

	if m.top() != scrConfirm {
		t.Fatalf("Enter on a ticked module did not confirm, top=%d", m.top())
	}
	if m.pendingAction != "apply" {
		t.Fatalf("pendingAction = %q want apply", m.pendingAction)
	}
	joined := strings.Join(m.pendingArgs, "|")
	if !strings.Contains(joined, "reaper") || !strings.Contains(joined, "live-mode") {
		t.Fatalf("pendingArgs = %q, want both reaper and live-mode", m.pendingArgs)
	}
}

// The shortcut has to be advertised: "i" was in no legend anywhere, which is
// the other half of "I can't seem to deploy menu entries".
func TestSetupLegendAdvertisesTheInstallKey(t *testing.T) {
	m := flatSetup()
	out := m.View()
	for _, want := range []string{"install selection", "info"} {
		if !strings.Contains(out, want) {
			t.Errorf("Setup legend does not mention %q:\n%s", want, out)
		}
	}
}

// The Extras setting follows the kit's rule: the row shows the state it is
// moving to the instant it is chosen, and the write goes on to run afterwards.
// It used to write FIRST, synchronously, and rebuild the label from a fresh
// read afterwards — so the row could not change until the subprocess finished
// and the whole TUI was frozen for the duration.
func TestExtrasSettingFlipsBeforeItIsApplied(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSettings}
	m.w, m.h = 100, 34
	m.crashNotify = false
	m.crashNotifyLoaded = true
	m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize())

	if !strings.Contains(m.View(), crashNotifyLabel(false)) {
		t.Fatalf("row does not show the off state:\n%s", m.View())
	}

	// Enter on the row: the kit asks for the OTHER state.
	idx := indexOfValue(m.pickPicker, crashNotifyValue)
	if idx < 0 {
		t.Fatal("the crash-notify row is missing from Extras")
	}
	m.pickPicker = m.pickPicker.SelectIndex(idx)
	_, cmd := m.pickPicker.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd == nil {
		t.Fatal("Enter produced no command")
	}

	// The row is repainted with the new state, and the write is a command
	// returned alongside — the display does not wait for it.
	m, apply := m.update(cmd())
	if !m.crashNotify {
		t.Fatal("the cached state did not move to the new value before the write")
	}
	if !strings.Contains(m.View(), crashNotifyLabel(true)) {
		t.Fatalf("the row still shows the old state after the flip:\n%s", m.View())
	}
	if apply == nil {
		t.Fatal("no command to apply the setting: the flip would never reach disk")
	}
	// The cursor must survive the rebuild the flip causes.
	if got := m.pickPicker.SelectedValue(); got != crashNotifyValue {
		t.Fatalf("the flip moved the cursor to %q", got)
	}
}

// A write that fails puts the row back: the menu must never end up claiming a
// change that did not happen.
func TestExtrasSettingPutsTheRowBackWhenTheWriteFails(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSettings}
	m.w, m.h = 100, 34
	m.crashNotify = false
	m.crashNotifyLoaded = true
	m.pickPicker = newNavPicker("Extras:", m.settingsItems2()).SetSize(m.contentSize())

	m, _ = m.update(tuikit.PickerToggleOptionMsg{Value: crashNotifyValue, Next: true, Previous: false})
	if !m.crashNotify {
		t.Fatal("precondition: the flip did not happen")
	}
	// The backend refused, and the setting really is still off.
	m, _ = m.update(tuikit.ToggleOptionResultMsg{Value: crashNotifyValue, On: false, Failed: true, Err: errors.New("refused")})
	if m.crashNotify {
		t.Fatal("a failed write left the row claiming the change happened")
	}
	if !strings.Contains(m.View(), crashNotifyLabel(false)) {
		t.Fatalf("the row was not put back:\n%s", m.View())
	}
}

// idxPreinstalls finds the first inline preinstall row in the tree.
func idxPreinstalls(m model) int {
	for i, it := range m.setupPicker.Items() {
		if _, key := splitSetupValue(it.Value); strings.HasPrefix(key, "preinstall:") {
			return i
		}
	}
	return -1
}

// With a preinstall package ticked, the apply asks its removal first and
// the module uninstall waits behind it.
func TestTickingPreinstallsRoutesTheApplyThroughItsList(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "preinstalls", Key: "preinstall:obsidian", Label: "Obsidian",
	})
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "preinstalls", Label: "Preinstalls"})
	m.folderOpen["preinstalls"] = true
	m.setupPicker = m.rebuildSetup()

	idx := idxPreinstalls(m)
	if idx < 0 {
		t.Fatal("no inline preinstall row in the Uninstall tree")
	}
	m, _ = m.update(tuikit.PickerToggleMsg{Value: setupValue("preinstalls", "preinstall:obsidian")})

	m, _ = m.startUninstall([]string{"reaper", "preinstall:obsidian"}, "Uninstall reaper?")
	if m.top() != scrConfirm {
		t.Fatalf("expected the removal confirm, top=%d", m.top())
	}
	if m.pendingAction != "preinstalls-remove" {
		t.Fatalf("pendingAction = %q, want preinstalls-remove", m.pendingAction)
	}
	if len(m.uninstallWait) != 1 || m.uninstallWait[0] != "reaper" {
		t.Fatalf("uninstallWait = %q — the module must wait behind the removal", m.uninstallWait)
	}
}

// Unticked, the preinstalls list is not in the way at all: one confirmation and
// the module goes. The step is opt-in, which is what keeping the row buys.
func TestUntickedPreinstallsDoesNotAddAStep(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupPicker = m.rebuildSetup()
	m, _ = m.startUninstall([]string{"reaper"}, "Uninstall reaper?")
	if m.top() != scrConfirm {
		t.Fatalf("an unticked preinstalls row still added a step (top=%d)", m.top())
	}
}

// Enter on an inline preinstall row asks its removal straight away —
// no list screen in between.
func TestEnterOnPreinstallsRowOpensTheList(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	m.setupItems = append(m.setupItems, SetupItemRec{
		Folder: "preinstalls", Key: "preinstall:obsidian", Label: "Obsidian",
	})
	m.setupFolders = append(m.setupFolders, FolderRec{Folder: "preinstalls", Label: "Preinstalls"})
	m.folderOpen["preinstalls"] = true
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectIndex(idxPreinstalls(m))
	m, _ = m.update(tuikit.PickerResultMsg{Value: setupValue("preinstalls", "preinstall:obsidian")})
	if m.top() != scrConfirm {
		t.Fatalf("Enter on the preinstall row went to screen %d, want the removal confirm", m.top())
	}
	if m.pendingAction != "preinstalls-remove" || len(m.pendingArgs) != 1 || m.pendingArgs[0] != "obsidian" {
		t.Fatalf("pendingAction=%q pendingArgs=%q, want preinstalls-remove [obsidian]", m.pendingAction, m.pendingArgs)
	}
	if len(m.uninstallWait) != 0 {
		t.Fatalf("a standalone removal left an uninstall waiting: %q", m.uninstallWait)
	}
}

// A row carrying a description must not change the height of the rows around
// it. "lame language models" holds "bring back omarchy's agentic stuff", and
// opening that folder used to leave a blank line between EVERY module: the
// delegate reported two-line rows for the whole list because of that one row,
// so the page halved and the extra vertical gaps appeared.

// "bring back omarchy's agentic stuff" carries no description at all, in
// either tree. Even greyed out — where it used to gain an "already there —
// nothing to bring back" sub-line — it stays a single line, so it cannot make
// the page two lines tall.

// withMenuEntries seeds the Menu entries blocks so the tree has children under
// that folder, the way a loaded backend result would.

// The Menu entries children used to be built with the bare entry name, so the
// row came out as "item:mega-caffeine" while every other child is
// "item:<folder>:<key>". visibleSetupRows works out a leaf's owning folder from
// its value, found a folder called "mega-caffeine" that is never open, and
// dropped the row. The fold state was being set correctly the whole time, so
// pressing → on "Menu entries" looked like it did nothing at all.

// Enter on the Menu entries row has to open the entries screen. The check
// compared against a bare "menu-entries", but the row is a tree folder and
// carries "cat:menu-entries", so the value could never match — and the generic
// "Enter on a folder does nothing" guard above it swallowed the row first. The
// row took focus and did nothing: the menu blocks could not be deployed from
// Setup at all.

// "i" is INFO, and Enter is the action.
//
// It used to be the other way round: `i` re-dispatched Enter, so `i` installed
// the selection and the description lived on `?`. The reason recorded at the
// time was that `i` had no branch for a plain module row, so it did nothing at
// all on the thing you install — but the gap was a missing branch, not a wrong
// key, and a module row is an "item:" row the info handler already answers.

// The category row keeps its own description, which is a different shape from a
// module's: what the group is for, not what the one entry is.

// Enter still does the installing. The two keys must not have been swapped into
// each other's jobs: describing a module is not installing it, and installing a
// module must not need a second key.

// ...and in the Uninstall tree Enter removes that module, through the
// preinstalls step, like it always did.

// The shortcut has to be advertised: "i" was in no legend anywhere, which is
// the other half of "I can't seem to deploy menu entries".

// The Extras setting follows the kit's rule: the row shows the state it is
// moving to the instant it is chosen, and the write goes on to run afterwards.
// It used to write FIRST, synchronously, and rebuild the label from a fresh
// read afterwards — so the row could not change until the subprocess finished
// and the whole TUI was frozen for the duration.

// A write that fails puts the row back: the menu must never end up claiming a
// change that did not happen.

// idxPreinstalls finds the first inline preinstall row in the tree.

// With a preinstall package ticked, the apply asks its removal first and
// the module uninstall waits behind it.

// Unticked, the preinstalls list is not in the way at all: one confirmation and
// the module goes. The step is opt-in, which is what keeping the row buys.

// Enter on the Preinstalls row opens the list on its own, with no uninstall
// waiting behind it.

// The "mosquito" folder repeats its own name on every row it contains. The
// prefix is display-only and must disappear there, and ONLY there.
func TestTrimOwnPrefix(t *testing.T) {
	cases := []struct {
		folder, label, want string
	}{
		// In the folder that is itself called mosquito: the prefix is noise.
		{"mosquito", "mosquito-audio-plugin-manager - v1.0.0", "audio-plugin-manager - v1.0.0"},
		{"mosquito", "mosquito-jamjamjam - v1.0.0", "jamjamjam - v1.0.0"},
		{"mosquito", "mosquito-live-mode - v1.0.0", "live-mode - v1.0.0"},
		// A label that is nothing but the prefix must not vanish to "".
		{"mosquito", "mosquito", "mosquito"},
		// A name that merely STARTS with those letters is not prefixed.
		{"mosquito", "mosquitomarchy - v1.0.0", "mosquitomarchy - v1.0.0"},
		// Rows without the prefix are untouched.
		{"mosquito", "mosquito-move-manager - v1.0.0", "move-manager - v1.0.0"},
		// Other folders keep it: there the prefix carries real information.
		{"plugins", "mosquitomarchy - v1.0.0", "mosquitomarchy - v1.0.0"},
		{"apps", "mosquito-extractor - v1.0.0", "mosquito-extractor - v1.0.0"},
		// Mid-string "mosquito" is never stripped.
		{"mosquito", "the-mosquito-plugin - v1.0.0", "the-mosquito-plugin - v1.0.0"},
	}
	for _, c := range cases {
		if got := trimOwnPrefix(c.folder, c.label); got != c.want {
			t.Errorf("trimOwnPrefix(%q, %q) = %q, want %q", c.folder, c.label, got, c.want)
		}
	}
}

// End to end on the rendered rows: the backend still says
// "mosquito-audio-plugin-manager", and the row must come out without the prefix
// while its value keeps the key, since that is what Enter routes on.
func TestSetupRowLabelHidesTheFolderPrefix(t *testing.T) {
	m := flatSetup()
	m.setupFolders = []FolderRec{{Folder: "mosquito", Label: "mosquito", Accent: true}}
	m.setupItems = []SetupItemRec{
		{Folder: "mosquito", Key: "live-mode", Label: "mosquito-live-mode - v1.0.0"},
	}
	rows, _ := m.setupRows(false)

	var found bool
	for _, r := range rows {
		if strings.Contains(r.Display, "live-mode") && !r.Folder {
			found = true
			// Display carries the tree glyphs and the tick box ahead of the
			// label, so assert on the text rather than the whole string.
			if strings.Contains(r.Display, "mosquito") {
				t.Errorf("row label still says mosquito: %q", r.Display)
			}
			if !strings.Contains(r.Display, "live-mode - v1.0.0") {
				t.Errorf("row label = %q, want the rest of the name kept", r.Display)
			}
			if !strings.Contains(r.Value, "live-mode") {
				t.Errorf("row value = %q, must keep the routing key", r.Value)
			}
		}
	}
	if !found {
		t.Fatal("the live-mode row vanished from the Setup tree")
	}
}

func TestAudioStackFolderLooksFlatAndStaysNested(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup}
	m.w, m.h = 100, 34
	keys := []string{"audio-plugin-manager", "mixbay", "levels-guard", "live-mode", "pipewire-settings"}
	m.setupFolders = []FolderRec{
		{Folder: "mosquito", Label: "mosquito"},
		{Folder: "audio-stack", Label: "audio-stack", Parent: "mosquito", Bundle: true},
	}
	for _, k := range keys {
		m.setupItems = append(m.setupItems, SetupItemRec{Folder: "audio-stack", Key: k, Label: k, Group: "mosquito"})
	}
	m.setupItems = append(m.setupItems, SetupItemRec{Folder: "mosquito", Key: "jamjamjam", Label: "jamjamjam"})
	for _, it := range m.setupItems {
		m.setupByValue[setupValue(it.Folder, it.Key)] = it
	}
	m.folderOpen["mosquito"] = true
	m.folderOpen["audio-stack"] = true
	m.setupPicker = m.rebuildSetup()

	var folderRow, childRow, parentRow bool
	for _, it := range m.setupPicker.items {
		if it.Value == folderValue("audio-stack") {
			folderRow = it.Parent == "mosquito" && strings.Contains(it.Display, "    ├─ □ audio-stack")
		}
		if it.Value == setupValue("audio-stack", "mixbay") {
			childRow = it.Parent == "mosquito" && strings.Contains(it.Display, "        ├─ ○ mixbay")
		}
		if it.Value == setupValue("mosquito", "jamjamjam") {
			parentRow = strings.Contains(it.Display, "    └─ ○ jamjamjam")
		}
	}
	if !folderRow {
		t.Fatal("audio-stack row is not a flat-looking folder row under mosquito")
	}
	if !childRow {
		t.Fatal("audio-stack children are not nested one level below it")
	}
	if !parentRow {
		t.Fatal("the last ordinary mosquito row must stay open-ended before the nested folder")
	}

	got, _ := m.screenPicked(tuikit.PickerResultMsg{Value: folderValue("audio-stack")})
	if got.top() != scrSetup || len(got.pendingArgs) != 0 {
		t.Fatalf("unticked audio-stack Enter acted: top=%d args=%#v", got.top(), got.pendingArgs)
	}

	toggled, _ := m.update(tuikit.PickerToggleMsg{Value: folderValue("audio-stack")})
	for _, k := range keys {
		if !toggled.selected[setupValue("audio-stack", k)] {
			t.Fatalf("Tab on audio-stack did not select %s", k)
		}
	}
	toggled, _ = toggled.screenPicked(tuikit.PickerResultMsg{Value: folderValue("audio-stack")})
	if toggled.top() != scrConfirm {
		t.Fatalf("ticked audio-stack Enter did not confirm: top=%d", toggled.top())
	}
	plan := strings.Join(toggled.pendingArgs, "|")
	for _, k := range keys {
		if !strings.Contains(plan, k) {
			t.Fatalf("bundle install plan = %q, missing %s", plan, k)
		}
	}
	info := m.categoryInfo("audio-stack")
	if !strings.Contains(info, "Installing the bundle") || strings.Contains(info, "audio-plugin-manager") {
		t.Fatalf("audio-stack info should describe the bundle, not list its children:\n%s", info)
	}
}

func TestAudioBundleDedupesChildren(t *testing.T) {
	got := dedupeAudioBundle([]string{"mixbay", "audio", "levels-guard", "reaper"})
	if strings.Join(got, ",") != "audio,reaper" {
		t.Fatalf("dedupe = %v, want audio,reaper", got)
	}
	got = dedupeAudioBundle([]string{"mixbay", "levels-guard"})
	if strings.Join(got, ",") != "mixbay,levels-guard" {
		t.Fatalf("standalone children changed: %v", got)
	}
}

func TestAudioChildrenInstallThroughMosquitoGroup(t *testing.T) {
	m := initialModel()
	m.setupFolders = []FolderRec{{Folder: "audio-stack", Label: "audio-stack", Parent: "mosquito", Bundle: true}}
	m.setupItems = []SetupItemRec{
		{Folder: "audio-stack", Key: "mixbay", Label: "mixbay", Group: "mosquito"},
		{Folder: "audio-stack", Key: "levels-guard", Label: "levels-guard", Group: "mosquito"},
	}
	for _, it := range m.setupItems {
		m.selected[setupValue(it.Folder, it.Key)] = true
	}
	got := strings.Join(m.applyPlan(), "|")
	if got != "mosquito\tmixbay\tlevels-guard" && got != "mosquito\tlevels-guard\tmixbay" {
		t.Fatalf("audio children plan = %q", got)
	}
}

// TestUninstallThemesAreNestedAndFolded pins the Themes > user/defaults
// structure: the parent is one row, the two children stay folded until the
// parent is opened, and the child bundle rows carry their □/■ square.
func TestUninstallThemesAreNestedAndFolded(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup}
	m.treeMode = "uninstall"
	m.w, m.h = 120, 40
	m.setupFolders = []FolderRec{
		{Folder: "themes", Label: "Themes"},
		{Folder: "user", Label: "user", Parent: "themes"},
		{Folder: "defaults", Label: "defaults", Parent: "themes"},
	}
	m.setupItems = []SetupItemRec{
		{Folder: "user", Key: "achraf67", Label: "achraf67"},
		{Folder: "defaults", Key: "stocktheme:nord", Label: "nord"},
	}
	m.folderOpen = map[string]bool{}
	m.selected = map[string]bool{}

	visible, _ := m.setupRows(true)
	if len(visible) != 2 || visible[0].Display != "Themes" || visible[1].Value != "back" {
		t.Fatalf("collapsed tree should only show Themes + Back, got %+v", visible)
	}

	m.folderOpen["themes"] = true
	visible, _ = m.setupRows(true)
	var userRow, defaultsRow *tuikit.PickerItem
	for i := range visible {
		switch {
		case strings.Contains(visible[i].Value, "user"):
			userRow = &visible[i]
		case strings.Contains(visible[i].Value, "defaults"):
			defaultsRow = &visible[i]
		}
	}
	if userRow == nil || defaultsRow == nil {
		t.Fatalf("user/defaults should appear under Themes: %+v", visible)
	}
	if !strings.Contains(userRow.Display, "□") || !strings.Contains(defaultsRow.Display, "□") {
		t.Fatalf("nested bundle rows need their square: user=%q defaults=%q", userRow.Display, defaultsRow.Display)
	}

	m.folderOpen["user"] = true
	m.selected[setupValue("user", "achraf67")] = true
	visible, _ = m.setupRows(true)
	for _, r := range visible {
		if strings.Contains(r.Value, "user:") && !strings.Contains(r.Value, "achraf67") && !strings.Contains(r.Display, "■") {
			t.Fatalf("checked user bundle should show a filled square: %q", r.Display)
		}
		if strings.Contains(r.Value, "achraf67") && (!strings.Contains(r.Display, "●") || strings.Index(r.Display, "●") > strings.Index(r.Display, "achraf67")) {
			t.Fatalf("leaf selection mark should come before its text like Setup, got %q", r.Display)
		}
	}
}

// TestBackupThemesNestedBranches pins the backup tree's Themes branches: user
// is the non-last child (├─), defaults is last (└─), and defaults' children
// stop at the corner instead of drawing a continuing vertical line.
func TestBackupThemesNestedBranches(t *testing.T) {
	m := initialModel()
	m.backupFolders = []FolderRec{
		{Folder: "themes", Label: "Themes"},
		{Folder: "user", Label: "user", Parent: "themes"},
		{Folder: "defaults", Label: "defaults", Parent: "themes"},
	}
	m.backupItems = []SetupItemRec{
		{Folder: "user", Key: "theme:achraf67", Label: "achraf67"},
		{Folder: "defaults", Key: "stocktheme:nord", Label: "nord"},
	}
	m.backupChecked = map[string]bool{}
	m.backupOpen = map[string]bool{"themes": true, "user": true, "defaults": true}
	var userRow, defaultsRow, defaultsChild string
	for _, r := range m.backupTreeItems() {
		switch {
		case strings.Contains(r.Display, "user"):
			userRow = r.Display
		case strings.Contains(r.Display, "defaults"):
			defaultsRow = r.Display
		case strings.Contains(r.Display, "nord"):
			defaultsChild = r.Display
		}
	}
	if !strings.Contains(defaultsRow, "├─ □ defaults") {
		t.Fatalf("defaults should come first alphabetically: %q", defaultsRow)
	}
	if !strings.Contains(userRow, "└─ □ user") {
		t.Fatalf("user should be the last child: %q", userRow)
	}
	if strings.Contains(defaultsChild, "│") {
		t.Fatalf("defaults children must stop at the corner: %q", defaultsChild)
	}
}

func TestBackupFolderSquareAndParentToggleIncludeChildren(t *testing.T) {
	folders := []FolderRec{
		{Folder: "mosquito", Label: "mosquito"},
		{Folder: "audio-stack", Label: "audio-stack", Parent: "mosquito"},
	}
	items := []SetupItemRec{
		{Folder: "mosquito", Key: "manager", Label: "manager"},
		{Folder: "audio-stack", Key: "mixbay", Label: "mixbay"},
	}
	checked := map[string]bool{
		setupValue("mosquito", "manager"):   true,
		setupValue("audio-stack", "mixbay"): true,
	}
	m := initialModel()
	m.backupFolders, m.backupItems, m.backupChecked = folders, items, checked
	m.backupOpen["mosquito"] = true

	var parentFilled, childFilled bool
	for _, row := range m.backupTreeItems() {
		switch row.Value {
		case folderValue("mosquito"):
			parentFilled = row.Filled
		case folderValue("audio-stack"):
			childFilled = strings.Contains(row.Display, "■ audio-stack")
		}
	}
	if !parentFilled || !childFilled {
		t.Fatalf("fully selected folders should show filled squares: parent=%v child=%v", parentFilled, childFilled)
	}

	toggleTreeFolder(items, checked, folders, "mosquito")
	if checked[setupValue("mosquito", "manager")] || checked[setupValue("audio-stack", "mixbay")] {
		t.Fatalf("deselecting mosquito left a child selected: %v", checked)
	}
}

// TestPOnDavinciOpensAltDrivers: the 780M profile is a deliberate per-row
// action. Pressing P with the cursor on davinci must open the confirm; on any
// other row it must do nothing.
func TestPOnDavinciOpensAltDrivers(t *testing.T) {
	m := flatSetup()
	it := SetupItemRec{Folder: "apps", Key: "davinci-resolve", Label: "DaVinci Resolve"}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "davinci-resolve")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "davinci-resolve"))

	// The key must be advertised where it is usable: the old hint was appended
	// after the whole shortcut bar, so BottomBar truncated it away at normal
	// widths and D was invisible.
	if view := ansi.Strip(m.View()); !strings.Contains(view, "P 780M drivers") {
		t.Fatalf("Setup legend does not advertise the P key on the davinci row:\n%s", view)
	}

	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrConfirm || m.pendingAction != "davinci-alt-drivers" {
		t.Fatalf("P on davinci did not open the alt-drivers confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	if !strings.Contains(m.pendingMsg, "Radeon 780M") || !strings.Contains(m.pendingMsg, "SCOPE") {
		t.Fatalf("alt-drivers prompt does not state what/scope: %q", m.pendingMsg)
	}

	m = flatSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "extracto"))
	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrSetup || m.pendingAction == "davinci-alt-drivers" {
		t.Fatalf("P on another row must be inert: top=%v action=%q", m.top(), m.pendingAction)
	}
}

// TestPDavinciInUninstallRestoresDrivers: P in Uninstall must offer the way
// back to the initial drivers, like P restores REAPER's config.
func TestPDavinciInUninstallRestoresDrivers(t *testing.T) {
	m := flatSetup()
	m.treeMode = "uninstall"
	it := SetupItemRec{Folder: "apps", Key: "davinci-resolve", Label: "DaVinci Resolve"}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "davinci-resolve")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "davinci-resolve"))

	view := ansi.Strip(m.View())
	if !strings.Contains(view, "P restore drivers") || strings.Contains(view, "P 780M drivers") {
		t.Fatalf("Uninstall legend does not advertise the restore key:\n%s", view)
	}

	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrConfirm || m.pendingAction != "davinci-alt-drivers-revert" {
		t.Fatalf("P on davinci in Uninstall did not open the restore confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	for _, want := range []string{"Restore the initial DaVinci drivers", "amdocl64.icd", "compute watchdog"} {
		if !strings.Contains(m.pendingMsg, want) {
			t.Fatalf("restore prompt is missing %q: %q", want, m.pendingMsg)
		}
	}
}

// TestNativePatchPromptExplainsTheFlow: the hidden p on the native Ableton
// row must explain the HWID/tool/.auz steps instead of offering a silent patch.
func TestNativePatchPromptExplainsTheFlow(t *testing.T) {
	m := initialModel()
	m2, _ := m.update(patchSecretMsg{items: []PatchRec{{Key: "ableton-native", Label: "ableton-native"}}})
	if m2.top() != scrConfirm || m2.pendingAction != "apply-patches" {
		t.Fatalf("native patch did not open the confirm: top=%v action=%q", m2.top(), m2.pendingAction)
	}
	for _, want := range []string{"Ableton Live 12.4.7 (Native)", "HWID", ".auz"} {
		if !strings.Contains(m2.pendingMsg, want) {
			t.Fatalf("prompt missing %q: %q", want, m2.pendingMsg)
		}
	}
}

// TestPatchHintOnlyWhenScriptExists: the hidden "p" hint follows the app's
// Patch flag, and p with nothing to patch does nothing at all (no toast).
func TestPatchHintOnlyWhenScriptExists(t *testing.T) {
	m := flatSetup()
	it := SetupItemRec{Folder: "apps", Key: "ableton-wires-wl", Label: "Ableton Live — v1", Patch: true}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "ableton-wires-wl")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "ableton-wires-wl"))

	if view := ansi.Strip(m.View()); !strings.Contains(view, "p patch") {
		t.Fatalf("Setup legend does not advertise the p key on a patchable row:\n%s", view)
	}

	m, cmd := m.update(patchSecretMsg{})
	if cmd != nil || m.top() != scrSetup || m.pendingAction != "" || m.toast.View() != "" {
		t.Fatalf("p with no patch must be silent: top=%v action=%q cmd=%v toast=%q",
			m.top(), m.pendingAction, cmd, m.toast.View())
	}
}

// Ableton's Move wine step is uppercase P on the Ableton row, separate from
// the hidden p that still applies the R2R patch.
func TestMoveWineUsesUppercaseP(t *testing.T) {
	m := flatSetup()
	it := SetupItemRec{Folder: "apps", Key: "ableton-wires-wl", Label: "Ableton Live — v1", Patch: true, MovePatch: true}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "ableton-wires-wl")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "ableton-wires-wl"))

	view := ansi.Strip(m.View())
	if !strings.Contains(view, "p patch") || !strings.Contains(view, "P Move patch") {
		t.Fatalf("Setup legend does not advertise both keys on the Ableton row:\n%s", view)
	}

	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrConfirm || m.pendingAction != "ableton-move-patch" {
		t.Fatalf("P on ableton did not open the Move confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	for _, want := range []string{"udev", "libusb-1.0", "~/.wine-ableton"} {
		if !strings.Contains(m.pendingMsg, want) {
			t.Fatalf("Move prompt is missing %q: %q", want, m.pendingMsg)
		}
	}

	u := flatSetup()
	u.treeMode = "uninstall"
	u.setupItems = append(u.setupItems, it)
	u.setupByValue[setupValue("apps", "ableton-wires-wl")] = it
	u.setupPicker = u.rebuildSetup()
	u.setupPicker = u.setupPicker.SelectValue(setupValue("apps", "ableton-wires-wl"))
	if view := ansi.Strip(u.View()); !strings.Contains(view, "P restore Move") {
		t.Fatalf("Uninstall legend does not advertise the Move restore:\n%s", view)
	}
	u, _ = u.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if u.top() != scrConfirm || u.pendingAction != "ableton-move-revert" {
		t.Fatalf("P on ableton in Uninstall did not open the restore confirm: top=%v action=%q", u.top(), u.pendingAction)
	}
}

func TestMoveNativeUsesUppercaseP(t *testing.T) {
	m := flatSetup()
	it := SetupItemRec{Folder: "apps", Key: "ableton-native", Label: "Ableton Live — v1", Patch: true, MovePatch: true}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "ableton-native")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "ableton-native"))

	view := ansi.Strip(m.View())
	if !strings.Contains(view, "P Move (native)") {
		t.Fatalf("Setup legend missing the native Move hint:\n%s", view)
	}
	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrConfirm || m.pendingAction != "ableton-native-move-patch" {
		t.Fatalf("P on native Ableton did not open the Move confirm: top=%v action=%q", m.top(), m.pendingAction)
	}
	for _, want := range []string{"udev", "no Wine prefix", "P in Uninstall"} {
		if !strings.Contains(m.pendingMsg, want) {
			t.Fatalf("Move prompt is missing %q: %q", want, m.pendingMsg)
		}
	}
}

// `l` is the one-key fold gesture on a tree: it must close the category the
// cursor is in and never act on a row (Enter is the only validation here).
func TestVimLFoldsATreeWithoutActing(t *testing.T) {
	m := flatSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "reaper"))

	m = pressKey(m, tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("l")})
	if !m.folderOpen["apps"] {
		t.Fatal("l on a module collapsed instead of focusing its folder")
	}
	if len(m.selected) != 0 || m.pendingAction != "" {
		t.Fatalf("l acted on a tree row: selected=%v action=%q", m.selected, m.pendingAction)
	}
	if m.setupPicker.SelectedValue() != folderValue("apps") {
		t.Fatalf("cursor did not land on the folder: %q", m.setupPicker.SelectedValue())
	}

	m = pressKey(m, tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("l")})
	if m.folderOpen["apps"] {
		t.Fatal("l on the folder did not collapse it")
	}
	m = pressKey(m, tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("l")})
	if !m.folderOpen["apps"] {
		t.Fatal("a third l did not re-open the folder")
	}
}

// Without the Move script the P hint and the key stay silent; p (the R2R
// patch) is still advertised.
func TestPOnAbletonWithoutMoveScriptIsInert(t *testing.T) {
	m := flatSetup()
	it := SetupItemRec{Folder: "apps", Key: "ableton-wires-wl", Label: "Ableton Live — v1", Patch: true}
	m.setupItems = append(m.setupItems, it)
	m.setupByValue[setupValue("apps", "ableton-wires-wl")] = it
	m.setupPicker = m.rebuildSetup()
	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "ableton-wires-wl"))

	view := ansi.Strip(m.View())
	if strings.Contains(view, "P Move patch") || !strings.Contains(view, "p patch") {
		t.Fatalf("wrong hints without the Move script:\n%s", view)
	}
	m, _ = m.update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("P")})
	if m.top() != scrSetup || m.pendingAction != "" {
		t.Fatalf("P without the Move script must be inert: top=%v action=%q", m.top(), m.pendingAction)
	}
}

// ← obeys ONE rule in nested trees too: a folder folds itself, a row inside a
// folder only moves the cursor to that folder. It never closes the outer
// category from a nested row, and closing a subfolder leaves its parent open.
func TestSetupFoldFromNestedRowUsesTheSharedRule(t *testing.T) {
	for _, tc := range []struct{ top, inner, leaf string }{
		{"themes", "user", "achraf67"},
		{"mosquito", "audio-stack", "apm"},
	} {
		t.Run(tc.top+"/"+tc.inner, func(t *testing.T) {
			m := initialModel()
			m.nav = []screen{scrMain, scrSetup}
			m.w, m.h = 100, 34
			m.setupFolders = []FolderRec{
				{Folder: tc.top, Label: tc.top},
				{Folder: tc.inner, Label: tc.inner, Parent: tc.top},
			}
			m.setupItems = []SetupItemRec{{Folder: tc.inner, Key: tc.leaf, Label: tc.leaf}}
			for _, it := range m.setupItems {
				m.setupByValue[setupValue(it.Folder, it.Key)] = it
			}
			m.folderOpen[tc.top] = true
			m.folderOpen[tc.inner] = true
			m.setupPicker = m.rebuildSetup()

			selectRow := func(value string) {
				t.Helper()
				visible := false
				for _, it := range m.setupPicker.items {
					if it.Value == value {
						visible = true
						break
					}
				}
				if !visible {
					t.Fatalf("row %q not visible", value)
				}
				m.setupPicker = m.setupPicker.SelectValue(value)
			}

			// From a row inside the subfolder: focus its folder, fold nothing.
			selectRow(setupValue(tc.inner, tc.leaf))
			m, _ = m.update(tuikit.PickerSortMsg{Dir: -1})
			if !m.folderOpen[tc.top] || !m.folderOpen[tc.inner] {
				t.Fatal("← from a nested row closed a folder")
			}
			if got := m.setupPicker.SelectedValue(); got != folderValue(tc.inner) {
				t.Fatalf("cursor after ← = %q, want %q", got, folderValue(tc.inner))
			}

			// On the subfolder's own header: close only that subfolder.
			selectRow(folderValue(tc.inner))
			m, _ = m.update(tuikit.PickerSortMsg{Dir: -1})
			if m.folderOpen[tc.inner] {
				t.Fatalf("← from %q did not close it", tc.inner)
			}
			if !m.folderOpen[tc.top] {
				t.Fatalf("closing %q also closed its parent %q", tc.inner, tc.top)
			}
			if got := m.setupPicker.SelectedValue(); got != folderValue(tc.inner) {
				t.Fatalf("cursor after fold = %q, want %q", got, folderValue(tc.inner))
			}

			// And on the outer category: close it without touching children.
			m.folderOpen[tc.inner] = true
			m.setupPicker = m.rebuildSetup()
			selectRow(folderValue(tc.top))
			m, _ = m.update(tuikit.PickerSortMsg{Dir: -1})
			if m.folderOpen[tc.top] {
				t.Fatalf("← from %q did not close it", tc.top)
			}
			if !m.folderOpen[tc.inner] {
				t.Fatalf("closing %q also closed its subfolder %q", tc.top, tc.inner)
			}
		})
	}
}

// A module directly in a category goes to that CATEGORY, not to a sibling
// subfolder that happens to sit just above it in alphabetical order.
func TestSetupLeftFromDirectLeafSkipsSiblingSubfolder(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup}
	m.w, m.h = 100, 34
	m.setupFolders = []FolderRec{
		{Folder: "apps", Label: "apps"},
		{Folder: "ableton", Label: "ableton", Parent: "apps"},
	}
	m.setupItems = []SetupItemRec{
		{Folder: "apps", Key: "bitwig", Label: "bitwig"},
		{Folder: "apps", Key: "flea", Label: "flea"},
		{Folder: "ableton", Key: "wires", Label: "wires"},
	}
	for _, it := range m.setupItems {
		m.setupByValue[setupValue(it.Folder, it.Key)] = it
	}
	m.folderOpen["apps"] = true
	m.folderOpen["ableton"] = true
	m.setupPicker = m.rebuildSetup()

	m.setupPicker = m.setupPicker.SelectValue(setupValue("apps", "bitwig"))
	m, _ = m.update(tuikit.PickerSortMsg{Dir: -1})
	if !m.folderOpen["apps"] || !m.folderOpen["ableton"] {
		t.Fatal("← from a direct leaf changed fold state")
	}
	if got := m.setupPicker.SelectedValue(); got != folderValue("apps") {
		t.Fatalf("cursor is on %q, want the category %q", got, folderValue("apps"))
	}

	m, _ = m.update(tuikit.PickerSortMsg{Dir: -1})
	if m.folderOpen["apps"] {
		t.Fatal("← from the category did not close it")
	}
	if !m.folderOpen["ableton"] {
		t.Fatal("closing the category also closed its subfolder")
	}
}

// A greyed row with no backend info stays silent: no "nothing left to do"
// filler was added for it.
func TestDisabledRowHasNoFillerInfo(t *testing.T) {
	m := flatSetup()
	m.setupItems[0].Disabled = true
	if got := m.setupIndex(false)["apps"].rows[0].Info; got != "" {
		t.Fatalf("greyed row gained filler info: %q", got)
	}
}
