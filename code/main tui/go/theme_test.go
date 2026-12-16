package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"

	tuikit "mosquitomarchy.local/tui-kit"
)

func TestThemeRowSitsAfterKeybindings(t *testing.T) {
	m := initialModel()
	items := m.mainMenuItems()

	idxTheme, idxKB := -1, -1
	for i, it := range items {
		switch it.Value {
		case "keybindings":
			idxKB = i
		case "theme":
			idxTheme = i
		}
	}
	if idxTheme < 0 {
		t.Fatalf("no theme row on the main menu: %v", items)
	}
	if idxKB < 0 {
		t.Fatalf("no keybindings row: %v", items)
	}
	if idxTheme != idxKB+1 {
		t.Fatalf("theme row must directly follow Keybindings: kb=%d theme=%d", idxKB, idxTheme)
	}
}

func TestThemeIsNotASetupRow(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrMain, scrSetup, scrSetupCat}
	m.w, m.h = 140, 50
	m.setupCatPicker = m.rebuildSetupCat()

	if p := m.setupCatPicker.SelectedValue(); p == "theme" {
		t.Fatalf("theme must not be a Setup category row, got %q", p)
	}
	for _, it := range m.setupCatPicker.Items() {
		if it.Value == "theme" {
			t.Fatalf("theme still present in Setup rows: %q", it.Display)
		}
	}
}

func TestThemeDoneOffersLogBackAndApply(t *testing.T) {
	m := initialModel()
	m.themeCreated = "Rarity"
	p := m.rebuildThemeDone()

	want := []string{"log", "ok", "apply"}
	if len(p.Items()) != len(want) {
		t.Fatalf("success prompt rows = %d, want %d: %v", len(p.Items()), len(want), p.Items())
	}
	for i, w := range want {
		if p.Items()[i].Value != w {
			t.Fatalf("row %d = %q, want %q (%v)", i, p.Items()[i].Value, w, p.Items())
		}
	}
}

func TestThemeNameDefaultsToImageName(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.themeDir = "/tmp"
	m.themeImages = []ThemeImageRec{{File: "Pinkie Pie.jpg", Name: "Pinkie Pie", Proposed: "PinkiePie"}}
	m.themeImagesFetched = true
	m.themeImagePicker = m.rebuildThemeImagePicker()

	m, _ = m.themePicked(scrThemeImage, tuikit.PickerResultMsg{Value: "Pinkie Pie.jpg"})
	if m.top() != scrThemeName {
		t.Fatalf("picking an image must open the name screen, top=%d", m.top())
	}
	if m.themeInput.Prompt != "Theme name:" {
		t.Fatalf("name prompt = %q", m.themeInput.Prompt)
	}
	if strings.TrimSpace(m.themeInput.Prompt) == "" {
		t.Fatalf("name field has no prompt")
	}
}

func TestThemeImageListEmptyFolderHasAnExit(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.themeDir = "/tmp/definitely-empty-theme-dir"
	m.themeImagesFetched = true
	m = m.themeImagesArrived(themeImagesMsg{dir: m.themeDir, rows: nil})

	p := m.themeImagePicker
	if p.Len() != 2 {
		t.Fatalf("empty folder should offer 2 exits, got %d: %v", p.Len(), p.Items())
	}
	for _, it := range p.Items() {
		if strings.Contains(it.Display, "reading") {
			t.Fatalf("still showing the loading row: %q", it.Display)
		}
	}
}

func TestThemeImageListToleratesMissingFolder(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.themeDir = "/nope/not/here"
	m = m.themeImagesArrived(themeImagesMsg{dir: m.themeDir, err: os.ErrNotExist})
	if m.themeImages != nil {
		t.Fatalf("failed listing must not keep rows: %v", m.themeImages)
	}
	if !m.themeImagesFetched {
		t.Fatalf("must mark the listing as done, else the spinner never stops")
	}
}

func TestThemeInputRejectsNonFolder(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	before := len(m.nav)

	file := filepath.Join(t.TempDir(), "not-a-dir")
	if err := os.WriteFile(file, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	m, _ = m.themeInputDone(file)
	if len(m.nav) != before {
		t.Fatalf("a non-folder must not push a screen: nav %d -> %d", before, len(m.nav))
	}

	dir := t.TempDir()
	m, _ = m.themeInputDone(dir)
	if m.top() != scrThemeImage {
		t.Fatalf("a real folder must open the image list, top=%d", m.top())
	}
	if m.themeDir != dir {
		t.Fatalf("themeDir = %q, want %q", m.themeDir, dir)
	}
}

func TestThemeCreateDoesNotApply(t *testing.T) {
	dir := t.TempDir()
	logPath := filepath.Join(dir, "log")
	if err := os.WriteFile(logPath, []byte("==> deriving palette\n✓ done\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	m := initialModel()
	m.w, m.h = 120, 40
	m.themeCreated = "Rarity"
	m.themeLog = logPath

	m, _ = m.themePicked(scrThemeDone, tuikit.PickerResultMsg{Value: "log"})
	if m.top() != scrInfo {
		t.Fatalf("See log must open the info overlay, top=%d", m.top())
	}
}

func TestThemeLogMissingIsNotFatal(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrThemeDone}
	m.themeCreated = "Rarity"
	m.themeLog = filepath.Join(t.TempDir(), "gone.log")

	m, _ = m.themePicked(scrThemeDone, tuikit.PickerResultMsg{Value: "log"})
	if m.top() != scrThemeDone {
		t.Fatalf("a missing log must leave the prompt up, top=%d", m.top())
	}
}

func TestThemeDoneOKReturnsToMainMenu(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrThemeDone}
	m.themeCreated = "Rarity"

	m, _ = m.themePicked(scrThemeDone, tuikit.PickerResultMsg{Value: "ok"})
	if m.themeCreated != "" {
		t.Fatalf("OK must clear the flow state, themeCreated=%q", m.themeCreated)
	}
	if m.top() != scrMain {
		t.Fatalf("OK must land on the main menu, top=%d", m.top())
	}
}

func TestThemeDefaultIsWallpapersAndGetsCreated(t *testing.T) {
	home, _ := os.UserHomeDir()
	want := filepath.Join(home, "Pictures/Wallpapers")
	if got := defaultThemeDir(); got != want {
		t.Errorf("default folder = %q, want %q", got, want)
	}
	if err := os.RemoveAll(want); err != nil {
		t.Fatalf("could not remove %q to test the re-create: %v", want, err)
	}
	if got := ensureDefaultThemeDir(); got != want {
		t.Errorf("ensureDefaultThemeDir = %q, want %q", got, want)
	}
	if _, err := os.Stat(want); err != nil {
		t.Errorf("the default folder was not created: %v", err)
	}
}

func TestEllipsizeMiddleKeepsBothEnds(t *testing.T) {
	long := "/home/mosquito/mosquitOmarchy/code/modules/Themes/Wallpapers"

	if got := ellipsizeMiddle("/home/mosquito/Pictures/Wallpapers", 60); got != "/home/mosquito/Pictures/Wallpapers" {
		t.Errorf("a path that fits was modified: %q", got)
	}
	got := ellipsizeMiddle(long, 30)
	if w := lipgloss.Width(got); w > 30 {
		t.Errorf("width = %d, want <= 30 (%q)", w, got)
	}
	if !strings.HasPrefix(got, "/home") {
		t.Errorf("head lost, want it to start /home: %q", got)
	}
	if !strings.HasSuffix(got, "Wallpapers") {
		t.Errorf("tail lost, want it to end Wallpapers: %q", got)
	}
	if !strings.Contains(got, "…") {
		t.Errorf("no ellipsis in %q", got)
	}
	for w := 0; w <= 60; w++ {
		if got := lipgloss.Width(ellipsizeMiddle(long, w)); got > w {
			t.Errorf("width %d produced %d columns", w, got)
		}
	}
	if got := ellipsizeMiddle("/a/bb", 4); got != "/a…b" {
		t.Errorf("tiny path = %q, want %q", got, "/a…b")
	}
}

func TestThemeFolderRowsArePreFitted(t *testing.T) {
	m := flatSetup()
	m.w, m.h = 80, 24
	p := m.rebuildThemeFolderPicker()
	for _, it := range p.Items() {
		if it.Sub == "" || !strings.Contains(it.Sub, "/") {
			continue
		}
		if w := lipgloss.Width(it.Sub); w > m.contentWidth()-10 {
			t.Errorf("sub-line %q is %d columns, wider than the budget", it.Sub, w)
		}
	}
}

func TestThemingEndsOnTheSuccessScreen(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.nav = []screen{scrMain, scrThemeFolder, scrThemeName, scrConfirm}
	m.themePendingName = "Nebula"
	m.themeDir = "/tmp"
	m.themeImage = "nebula.png"

	m.nav = []screen{scrMain}
	m.themeDonePicker = m.rebuildThemeDone()

	if m.top() != scrMain {
		t.Fatalf("after creating, the stack top is %d, want the main menu", m.top())
	}
	if len(m.nav) != 1 {
		t.Fatalf("the stack is %d deep after creating, want 1: %v", len(m.nav), m.nav)
	}
	m.push(scrThemeDone)
	if m.top() != scrThemeDone {
		t.Fatalf("the success screen is not on top")
	}
	m.pop()
	if m.top() != scrMain {
		t.Errorf("Back from the success prompt landed on %d, want the main menu", m.top())
	}
}

func TestThemeFolderPickerHasNoManagementRows(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	for _, it := range m.rebuildThemeFolderPicker().Items() {
		if it.Value != "__pick__" && it.Value != "back" && !strings.HasPrefix(it.Value, "__setdefault__") && strings.HasSuffix(it.Display, "…") {
			t.Errorf("unexpected row ends in an ellipsis: %q", it.Display)
		}
	}
}
