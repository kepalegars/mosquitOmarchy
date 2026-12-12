package tuikit

import (
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func treeRows(open map[string]bool) []PickerItem {
	items := []PickerItem{
		{Display: "Other", Value: "cat:Other", Folder: true},
		{Display: "FabFilter", Value: "cat:FabFilter", Folder: true},
	}
	if open["cat:FabFilter"] {
		items = append(items,
			PickerItem{Display: "    └─ FabFilter One", Value: "item:One"},
			PickerItem{Display: "    ├─ FabFilter Two", Value: "item:Two"},
		)
	}
	return items
}

func treePicker(open map[string]bool, on string) Picker {
	return NewPicker("", treeRows(open)).WithTree(open).SelectValue(on)
}

func fold(t *testing.T, p Picker, keyStr string) (TreeFoldMsg, bool) {
	t.Helper()
	_, cmd := p.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune(keyStr)})
	if keyStr == "left" {
		_, cmd = p.Update(tea.KeyMsg{Type: tea.KeyLeft})
	}
	if cmd == nil {
		return TreeFoldMsg{}, false
	}
	msg, ok := cmd().(TreeFoldMsg)
	return msg, ok
}

func TestLeftOnAChildFocusesItsFolderWithoutFolding(t *testing.T) {
	open := map[string]bool{"cat:FabFilter": true}
	p := treePicker(open, "item:Two")

	msg, ok := fold(t, p, "left")
	if !ok {
		t.Fatal("← on a child did not produce a fold message")
	}
	if msg.Folder != "cat:FabFilter" {
		t.Errorf("← on a child of FabFilter targeted %q", msg.Folder)
	}
	if !msg.Open || !open["cat:FabFilter"] {
		t.Error("← on a child must not close its folder")
	}
	if msg.Cursor != "cat:FabFilter" {
		t.Errorf("cursor should land on the folder, got %q", msg.Cursor)
	}
}

func TestLeftOnAFolderClosesOnlyThatFolder(t *testing.T) {
	open := map[string]bool{"cat:FabFilter": true, "cat:Serum": true}
	p := NewPicker("", []PickerItem{
		{Value: "cat:FabFilter", Display: "FabFilter", Folder: true, Fold: FoldExpanded},
		{Value: "item:Two", Display: "Two"},
		{Value: "cat:Serum", Display: "Serum", Folder: true, Fold: FoldExpanded},
		{Value: "item:One", Display: "One"},
	}).WithTree(open)
	p = p.SelectValue("item:One")

	msg, ok := fold(t, p.SelectValue("cat:Serum"), "left")
	if !ok {
		t.Fatal("← on a folder did not produce a fold")
	}
	if msg.Open || open["cat:Serum"] {
		t.Error("← on a folder must close it")
	}
	if !open["cat:FabFilter"] {
		t.Error("closing a folder must not close its siblings")
	}
	if msg.Cursor != "cat:Serum" {
		t.Errorf("cursor should stay on the folder, got %q", msg.Cursor)
	}
}

func TestLeftOnLeafUsesItsEncodedOwner(t *testing.T) {
	open := map[string]bool{"cat:apps": true, "cat:ableton": true}
	p := NewPicker("", []PickerItem{
		{Value: "cat:apps", Display: "Apps", Folder: true, Fold: FoldExpanded},
		{Value: "cat:ableton", Display: "ableton", Folder: true, Fold: FoldExpanded, Flat: true},
		{Value: "item:apps:bitwig", Display: "bitwig"},
		{Value: "item:ableton:wires", Display: "wires"},
	}).WithTree(open).SelectValue("item:apps:bitwig")

	msg, ok := fold(t, p, "left")
	if !ok {
		t.Fatal("← on a leaf produced no fold message")
	}
	if msg.Folder != "cat:apps" {
		t.Errorf("← targeted %q, want the leaf's own category cat:apps", msg.Folder)
	}
	if !msg.Open || msg.Cursor != "cat:apps" {
		t.Errorf("← should only focus the owner: open=%v cursor=%q", msg.Open, msg.Cursor)
	}
}

func TestLeftOnOpaqueLeafUsesStampedParent(t *testing.T) {
	open := map[string]bool{"vendor:X": true, "group:Y": true}
	p := NewPicker("", []PickerItem{
		{Value: "vendor:X", Display: "X", Folder: true, Fold: FoldExpanded},
		{Value: "group:Y", Display: "Y", Folder: true, Fold: FoldExpanded},
		{Value: "vst:/x/Loose", Display: "Loose", Parent: "vendor:X"},
	}).WithTree(open).SelectValue("vst:/x/Loose")

	msg, ok := fold(t, p, "left")
	if !ok {
		t.Fatal("← on an opaque leaf produced no fold message")
	}
	if msg.Folder != "vendor:X" {
		t.Errorf("← targeted %q, want the stamped parent vendor:X", msg.Folder)
	}
	if !msg.Open || msg.Cursor != "vendor:X" {
		t.Errorf("← should only focus the parent: open=%v cursor=%q", msg.Open, msg.Cursor)
	}
}

func TestLeftOnClosedFolderGoesToParent(t *testing.T) {
	open := map[string]bool{"cat:apps": true}
	p := NewPicker("", []PickerItem{
		{Value: "cat:apps", Display: "apps", Folder: true, Fold: FoldExpanded},
		{Value: "cat:ableton", Display: "ableton", Folder: true, Fold: FoldCollapsed},
	}).WithTree(open).SelectValue("cat:ableton")

	p, cmd := p.Update(tea.KeyMsg{Type: tea.KeyLeft})
	if cmd != nil {
		t.Fatal("a closed folder must not emit a fold message")
	}
	if got := p.SelectedValue(); got != "cat:apps" {
		t.Errorf("cursor is on %q, want the parent category cat:apps", got)
	}
}

func TestRightOnAFolderOpensIt(t *testing.T) {
	open := map[string]bool{}
	p := treePicker(open, "cat:FabFilter")

	msg, ok := fold(t, p, "right")
	if !ok {
		t.Fatal("→ on a folder did not produce a fold")
	}
	if !msg.Open || msg.Folder != "cat:FabFilter" {
		t.Errorf("→ gave folder=%q open=%v", msg.Folder, msg.Open)
	}
	if msg.Cursor != "cat:FabFilter" {
		t.Errorf("the cursor should stay on the folder, not %q", msg.Cursor)
	}
}

func TestArrowOnALooseRowStillSorts(t *testing.T) {
	open := map[string]bool{"cat:FabFilter": true}
	p := NewPicker("", []PickerItem{
		{Display: "Readme", Value: "readme"},
		{Display: "FabFilter", Value: "cat:FabFilter", Folder: true},
	}).WithTree(open).SelectValue("readme")

	_, cmd := p.Update(tea.KeyMsg{Type: tea.KeyLeft})
	if cmd == nil {
		t.Fatal("← on a loose row did nothing at all")
	}
	if _, isSort := cmd().(PickerSortMsg); !isSort {
		t.Error("← on a row that is in no folder should still mean sort")
	}
}

func TestAPlainPickerStillSorts(t *testing.T) {
	p := NewPicker("", []PickerItem{{Display: "Auto", Value: "auto"}}).SelectValue("auto")
	_, cmd := p.Update(tea.KeyMsg{Type: tea.KeyLeft})
	if cmd == nil {
		t.Fatal("← did nothing")
	}
	sm, ok := cmd().(PickerSortMsg)
	if !ok {
		t.Fatal("a picker with no tree is not a tree")
	}
	if sm.Dir != -1 {
		t.Errorf("← gave dir=%d", sm.Dir)
	}
}

func TestSelectValueSurvivesARebuild(t *testing.T) {
	before := treePicker(map[string]bool{"cat:FabFilter": true}, "cat:FabFilter")
	after := NewPicker("", treeRows(map[string]bool{})).WithTree(map[string]bool{}).SelectValue("cat:FabFilter")
	if len(before.Items()) <= len(after.Items()) {
		t.Fatal("the test needs the rebuild to shorten the list")
	}
	if got := after.SelectedValue(); got != "cat:FabFilter" {
		t.Errorf("after the rebuild the cursor is on %q", got)
	}
	orphan := NewPicker("", treeRows(map[string]bool{})).WithTree(map[string]bool{}).SelectValue("cat:Nope")
	if got := orphan.SelectedValue(); got == "cat:Nope" {
		t.Error("SelectValue invented a row that does not exist")
	}
}
