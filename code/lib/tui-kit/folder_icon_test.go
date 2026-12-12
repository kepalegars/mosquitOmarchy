package tuikit

import (
	"strings"
	"testing"
)

func TestFolderIconNeedsNoNerdFont(t *testing.T) {
	for _, g := range []string{FolderClosed, FolderOpen} {
		if g == "" {
			t.Fatal("folder glyph must not be empty")
		}
		for _, r := range g {
			if r > 0x2FFF {
				t.Fatalf("folder glyph %q is outside BMP Unicode (U+%04X): that is a Private Use Area codepoint, i.e. a Nerd Font icon",
					string(r), r)
			}
		}
	}
	if FolderClosed == FolderOpen {
		t.Fatal("open and closed folders must be different glyphs")
	}
}

func TestFolderIconIgnoresFoldAndCursor(t *testing.T) {
	mk := func(fold string) PickerItem {
		return PickerItem{Display: "Apps", Value: "cat:apps", Folder: true, Fold: fold}
	}
	d := newPickerDelegate(2, 2, 0, true)
	for _, fold := range []string{FoldCollapsed, FoldExpanded} {
		for _, selected := range []bool{false, true} {
			got := d.leadCell(mk(fold), selected)
			if !strings.Contains(got, FolderClosed) {
				t.Errorf("fold=%q selected=%v should draw %q, got %q", fold, selected, FolderClosed, got)
			}
			if strings.Contains(got, FolderOpen) {
				t.Errorf("fold=%q selected=%v must not draw the filled %q, got %q", fold, selected, FolderOpen, got)
			}
		}
	}
	leaf := d.leadCell(PickerItem{Display: "reaper", Value: "item:r", Badge: "○"}, false)
	if strings.Contains(leaf, FolderClosed) || strings.Contains(leaf, FolderOpen) {
		t.Errorf("a non-folder row must keep its badge, got %q", leaf)
	}
}

func TestFolderIconFillsWhenTicked(t *testing.T) {
	d := newPickerDelegate(2, 2, 0, true)
	pi := PickerItem{Display: "Apps", Value: "cat:apps", Folder: true, Fold: FoldExpanded}
	if got := d.leadCell(pi, false); !strings.Contains(got, FolderClosed) {
		t.Fatalf("unticked folder should draw the plain square %q, got %q", FolderClosed, got)
	}
	pi.Filled = true
	if got := d.leadCell(pi, false); !strings.Contains(got, FolderOpen) {
		t.Fatalf("ticked folder should draw the filled square %q, got %q", FolderOpen, got)
	}
}

func TestFlatFolderDrawsNoLeadingGlyph(t *testing.T) {
	d := newPickerDelegate(2, 2, 0, true)
	pi := PickerItem{Display: "    ├─ ▢ audio-stack", Value: "cat:audio-stack", Folder: true, Flat: true}
	got := d.leadCell(pi, false)
	if strings.Contains(got, FolderClosed) || strings.Contains(got, FolderOpen) {
		t.Fatalf("flat folder must keep the mark in Display, got lead %q", got)
	}
	if strings.TrimSpace(got) != "" {
		t.Fatalf("flat folder lead slot should be blank, got %q", got)
	}
}
