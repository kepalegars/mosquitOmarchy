package main

import (
	"errors"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	"mosquitomarchy.local/mosquitomixbay-tui/meters"
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
	tuikit "mosquitomarchy.local/tui-kit"
)

func demoStatus(t *testing.T, id string) drivers.Status {
	t.Helper()
	// Force demo mode even where a real /dev/evo* node exists, so the
	// assertions below always exercise the demo path deterministically.
	t.Setenv("MOSQUITOMIXBAY_EVO_DEVDIR", t.TempDir())
	d, err := drivers.Open(id)
	if err != nil {
		t.Fatalf("open %s: %v", id, err)
	}
	st, err := d.Status()
	if err != nil {
		t.Fatalf("status %s: %v", id, err)
	}
	if st.Online {
		t.Skipf("%s hardware online, demo assertions skipped", id)
	}
	return st
}

func TestControlItemsEVO8(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	st := demoStatus(t, drivers.DevEVO8)
	items := controlItems(st, nil, "")
	// Sections: INPUTS + OUTPUTS + ACTIONS headings, 4 inputs x
	// (gain+mute+48V), 2 pairs x (vol+mute), mixer + save + load + back.
	want := 3 + 4*3 + 2*2 + 4
	if len(items) != want {
		t.Errorf("evo8 control rows = %d, want %d", len(items), want)
	}
	joined := ""
	for _, it := range items {
		joined += it.Display + "\n"
	}
	for _, needle := range []string{"Inputs", "Outputs", "INPUT3", "OUTPUT2", "48V", "Loopback mixer"} {
		if !strings.Contains(joined, needle) {
			t.Errorf("control list missing %q", needle)
		}
	}
}

func TestControlItemsEVO4HasMonitor(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	st := demoStatus(t, drivers.DevEVO4)
	found := false
	for _, it := range controlItems(st, nil, "") {
		if strings.Contains(it.Display, "MONITOR") {
			found = true
		}
	}
	if !found {
		t.Errorf("evo4 controls should include the monitor blend row")
	}
}

func TestControlItemsALSAShowsNoGainRows(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	st := demoStatus(t, drivers.DevUGM192)
	for _, it := range controlItems(st, nil, "") {
		if strings.Contains(it.Display, "gain") || strings.Contains(it.Display, "48V") {
			t.Errorf("ALSA box must not offer %q", it.Display)
		}
		if strings.Contains(it.Display, "Loopback mixer") {
			t.Errorf("ALSA box must not offer a mixer row")
		}
	}
}

// q on a plain picker cancels like esc/h: the kit emits a Canceled result
// that the host must turn into a pop on every list screen.
func TestQPopsPlainPickerScreens(t *testing.T) {
	for _, screenID := range []screen{scrSettings, scrAggregate, scrFoundation, scrFoundationDefault, scrAddInterface, scrLibrary} {
		m := initialModel()
		m.w, m.h = 100, 30
		m.nav = []screen{scrDevices, screenID}
		m.picker = tuikit.NewPicker("", nil).SetSize(100, 20)
		m.syncPicker()
		nm, cmd := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("q")})
		if cmd != nil {
			nm, _ = nm.(model).Update(cmd())
		}
		if got := nm.(model).top(); got != scrDevices {
			t.Errorf("q on screen %d did not pop: top=%d", screenID, got)
		}
	}
}

// h moves between columns on the EVO grid; q closes the card from any page.
func TestEvoHColumnsAndQCloses(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evoKey("l")
	if m.evo.sub != 1 {
		t.Fatalf("l did not move to the next column: sub=%d", m.evo.sub)
	}
	m.evoKey("h")
	if m.evo.sub != 0 {
		t.Fatalf("h did not move back one column: sub=%d", m.evo.sub)
	}

	m.evo.setWindow(evoWinMixer)
	m.evoKey("q")
	if m.top() != scrDevices {
		t.Fatalf("q did not close the card from mixer page: top=%v", m.top())
	}
}

// Levels is the only page without columns: there h is back to Controls.
func TestEvoLevelsHBackToControls(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evo.setWindow(evoWinLevels)
	m.evoKey("h")
	if m.evo.window != evoWinControls {
		t.Fatalf("h in Levels did not return to Controls: window=%d", m.evo.window)
	}
}

// The UCX II has no TUI controls: its menu is the oscmix actions, listed
// flat, with an unindented way back.
func TestControlItemsFirefaceShowsOscmix(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	st := demoStatus(t, drivers.DevFireface)
	uis := []cardUI{{ID: "web", Label: "Web UI"}, {ID: "gtk", Label: "GTK mixer"}, {ID: "qt", Label: "Qt mixer"}}
	items := controlItems(st, uis, "web")
	found := map[string]bool{}
	for _, it := range items {
		found[it.Value] = true
		if it.Heading {
			t.Errorf("action-only card must not show a heading, got %q", it.Display)
		}
		if strings.HasPrefix(it.Display, " ") {
			t.Errorf("action-only card must not indent rows, got %q", it.Display)
		}
	}
	for _, want := range []string{"ui:gtk", "ui:qt", "ui:web", "oscmix:setup", "back"} {
		if !found[want] {
			t.Errorf("UCX II controls missing %q", want)
		}
	}
	// Web UI first, GTK second, Qt third (the Qt preview is the odd one out).
	var order []string
	for _, it := range items {
		if strings.HasPrefix(it.Value, "ui:") {
			order = append(order, it.Value)
		}
	}
	wantOrder := []string{"ui:web", "ui:gtk", "ui:qt"}
	if strings.Join(order, ",") != strings.Join(wantOrder, ",") {
		t.Errorf("action order = %v, want %v", order, wantOrder)
	}
	// The default-UI selector sits right before Back, named from the profile.
	if !found[uiRowValue] {
		t.Errorf("UCX II controls missing the default UI row")
	}
	for i, it := range items {
		if it.Value == "back" && it.Display != "Back" {
			t.Errorf("back row = %q, want %q", it.Display, "Back")
		}
		if it.Value == uiRowValue {
			if !strings.Contains(it.Display, "Web UI") || i+1 >= len(items) || items[i+1].Value != "back" {
				t.Errorf("default UI row = %q, want it named Web UI right before Back", it.Display)
			}
		}
		if strings.HasPrefix(it.Value, "vol:") || strings.HasPrefix(it.Value, "mute:") ||
			strings.HasPrefix(it.Value, "gain:") || it.Value == "monitor" {
			t.Errorf("UCX II must not expose the control row %q", it.Value)
		}
	}
}

// Qt is only offered when the AppImage exists: the selector cycles through
// UIs that work, never a greyed one.
func TestCardUIsOmitUninstalledQt(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	c, ok := profiles.NativeCard(drivers.DevFireface)
	if !ok {
		t.Fatal("embedded UCX II profile missing")
	}
	for _, ui := range cardUIs(c) {
		if ui.ID == "qt" {
			t.Fatal("Qt must not be offered before its AppImage is installed")
		}
	}
	app := filepath.Join(os.Getenv("HOME"), ".local", "lib", "oscmix", "oscmix-qt.AppImage")
	if err := os.MkdirAll(filepath.Dir(app), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(app, []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	got := ""
	for _, ui := range cardUIs(c) {
		got += ui.ID + ","
	}
	if got != "web,gtk,qt," {
		t.Fatalf("openers = %q, want web,gtk,qt", got)
	}
}

// Enter and the horizontal arrows share one selector, and the choice lands in
// ui.json so "Open UI & Use it" can read it.
func TestDefaultUICyclesAndPersists(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := model{nav: []screen{scrControls}, deviceID: drivers.DevFireface, ui: loadUIPrefs()}
	m.cycleDefaultUI(1)
	if got := m.ui.DefaultUI[drivers.DevFireface]; got != "gtk" {
		t.Fatalf("right did not move to gtk: %q", got)
	}
	if got := loadUIPrefs().DefaultUI[drivers.DevFireface]; got != "gtk" {
		t.Fatalf("default UI not saved: %q", got)
	}
	m.cycleDefaultUI(-1)
	if got := m.ui.DefaultUI[drivers.DevFireface]; got != "web" {
		t.Fatalf("left did not move back to web: %q", got)
	}
}

func TestMixerItemsBusSelectorFirst(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	st := demoStatus(t, drivers.DevEVO8)
	items := mixerItems(st, 1)
	if len(items) == 0 || items[0].Value != "bus" {
		t.Fatalf("first mixer row must be the bus selector, got %+v", items[:1])
	}
	if !strings.Contains(items[0].Display, "MIX 3|4") {
		t.Errorf("bus 1 should display MIX 3|4, got %q", items[0].Display)
	}
	// Bus 1 routes carry the @1 suffix.
	found := false
	for _, it := range items {
		if strings.HasPrefix(it.Value, "mix:") && strings.HasSuffix(it.Value, "@1") {
			found = true
		}
	}
	if !found {
		t.Errorf("bus-1 mixer rows should use @1 keys")
	}
}

func TestMixerSourcesStableOrder(t *testing.T) {
	a := drivers.MixerSources(drivers.EVO8Spec, 0)
	b := drivers.MixerSources(drivers.EVO8Spec, 1)
	if len(a) != len(b) {
		t.Fatalf("bus key count differs: %d vs %d", len(a), len(b))
	}
	for i := range a {
		if a[i] != b[i][:len(b[i])-2] && b[i] != a[i]+"@1" {
			t.Fatalf("bus suffix mismatch at %d: %q vs %q", i, a[i], b[i])
		}
	}
	if !strings.HasPrefix(a[0], "input") {
		t.Errorf("inputs should sort before playback sources, got %q first", a[0])
	}
}

func TestSetMixerSourceParsing(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	d, _ := drivers.Open(drivers.DevEVO8)
	if err := setMixerSource(d, "input2", -10, 20, 0); err != nil {
		t.Errorf("input2: %v", err)
	}
	if err := setMixerSource(d, "output3_4", -3, 0, 0); err != nil {
		t.Errorf("output3_4: %v", err)
	}
	if err := setMixerSource(d, "bogus", 0, 0, 0); err == nil {
		t.Errorf("bogus source should fail")
	}
}

func TestDbFmt(t *testing.T) {
	if dbFmt(-128) != "-inf" {
		t.Errorf("mixer silence should render -inf, got %q", dbFmt(-128))
	}
	if !strings.Contains(dbFmt(-20), "20") {
		t.Errorf("dbFmt(-20) = %q", dbFmt(-20))
	}
}

// A modal prompt (quit, 48V…) must sit dead-center in the window, never
// glued to a corner: measure equal-ish blank margins on all four sides.
// Goes through the full View (not just centerModal): the bug was View
// trimming the modal's bottom padding and re-centering the shorter block,
// which pushed every prompt down.
func TestConfirmModalIsCentered(t *testing.T) {
	m := initialModel()
	m.w, m.h = 100, 30
	m.confirm = tuikit.NewConfirm("Quit mosquito-mixbay?", "No", "Yes")
	m.nav = append(m.nav, scrConfirm)
	v := m.View()
	lines := strings.Split(strings.TrimRight(v, "\n"), "\n")
	if len(lines) > 30 {
		t.Fatalf("modal frame overflows: %d lines", len(lines))
	}
	topBlank := 0
	for _, l := range lines {
		if strings.TrimSpace(stripANSI(l)) == "" {
			topBlank++
		} else {
			break
		}
	}
	botBlank := 0
	for i := len(lines) - 1; i >= 0; i-- {
		if strings.TrimSpace(stripANSI(lines[i])) == "" {
			botBlank++
		} else {
			break
		}
	}
	if abs(topBlank-botBlank) > 1 {
		t.Errorf("modal not vertically centered: %d blank rows above, %d below", topBlank, botBlank)
	}
	// Horizontally: the first content row must start well past column 0.
	for _, l := range lines {
		if s := strings.TrimSpace(stripANSI(l)); s != "" {
			lead := len(l) - len(strings.TrimLeft(l, " "))
			if lead < 5 {
				t.Errorf("modal not horizontally centered: content starts at column %d", lead)
			}
			break
		}
	}
}

// The EVO screens are the evotui port: render both devices on both tabs and
// check the frame appears, fits the window, and carries evotui's own chrome
// (tab bar, boxed cards, the MIX bus labels) instead of the picker.
func TestEvoViewRendersEvotuiFrame(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MOSQUITOMIXBAY_EVO_DEVDIR", t.TempDir())
	for _, id := range []string{drivers.DevEVO8, drivers.DevEVO4} {
		windows := []int{0, 1}
		if id == drivers.DevEVO8 {
			windows = append(windows, evoWinLevels)
		}
		for _, window := range windows {
			m := initialModel()
			m.w, m.h = 110, 40
			m.deviceID = id
			st, err := m.driversStatus(id)
			if err != nil {
				t.Fatal(err)
			}
			m.status = st
			m.evoEnter()
			m.evo.window = window
			if window == 0 {
				m.nav = append(m.nav, scrControls)
			} else {
				m.nav = append(m.nav, scrMixer)
			}
			v := m.View()
			lines := strings.Split(strings.TrimRight(v, "\n"), "\n")
			if len(lines) > m.h {
				t.Errorf("%s window=%d: frame overflows (%d lines)", id, window, len(lines))
			}
			plain := stripANSI(v)
			switch window {
			case 0:
				for _, needle := range []string{"Controls", "Mixer", "IN 1"} {
					if !strings.Contains(plain, needle) {
						t.Errorf("%s controls: missing %q", id, needle)
					}
				}
			case 1:
				bus := "MIX 1|2"
				if id == drivers.DevEVO4 {
					bus = "MIX 3|4"
				}
				for _, needle := range []string{"Controls", "Mixer", bus} {
					if !strings.Contains(plain, needle) {
						t.Errorf("%s mixer: missing %q", id, needle)
					}
				}
			default:
				for _, needle := range []string{"Controls", "Mixer", "Levels", "Capture", "Playback"} {
					if !strings.Contains(plain, needle) {
						t.Errorf("%s levels: missing %q", id, needle)
					}
				}
			}
		}
	}
}

// EVO 4 has a monitor blend knob; its card must render the IN/Mix/OUT fader.
func TestEvo4ControlsShowMonitorBlend(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MOSQUITOMIXBAY_EVO_DEVDIR", t.TempDir())
	m := initialModel()
	m.w, m.h = 90, 40
	m.deviceID = drivers.DevEVO4
	st, err := m.driversStatus(drivers.DevEVO4)
	if err != nil {
		t.Fatal(err)
	}
	m.status = st
	m.evoEnter()
	m.nav = append(m.nav, scrControls)
	plain := stripANSI(m.View())
	if !strings.Contains(plain, "MONITOR") || !strings.Contains(plain, "Mix:") {
		t.Errorf("EVO4 controls should render the monitor blend fader")
	}
}

// evoModel prepares a demo-mode EVO model parked on a screen.
func evoModel(t *testing.T, id string, window int) model {
	t.Helper()
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MOSQUITOMIXBAY_EVO_DEVDIR", t.TempDir())
	m := initialModel()
	m.w, m.h = 120, 40
	m.deviceID = id
	st, err := m.driversStatus(id)
	if err != nil {
		t.Fatal(err)
	}
	m.status = st
	m.evoEnter()
	m.evo.window = window
	if window == 0 {
		m.nav = append(m.nav, scrControls)
	} else {
		m.nav = append(m.nav, scrMixer)
	}
	return m
}

// Crossing controls columns must keep the row index (IN 3 -> OUT 3|4), not
// snap back to the first output.
func TestEvoControlsGridNavigation(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	if m.evo.cursor != 0 {
		t.Fatalf("start cursor = %d", m.evo.cursor)
	}
	m.evoKey("j")
	m.evoKey("j") // IN 3 (index 2)
	if got := m.evo.activeElements()[m.evo.cursor].label; got != "IN 3" {
		t.Fatalf("expected IN 3, got %q", got)
	}
	m.evoKey("l") // into OUTPUTS, same row
	if m.evo.sub != 1 {
		t.Fatalf("expected outputs subsection, got %d", m.evo.sub)
	}
	if got := m.evo.activeElements()[m.evo.cursor].label; got != "OUT 3|4" {
		t.Fatalf("row not preserved: got %q", got)
	}
	// Only two outputs: IN 4 (index 3) clamps to the last output.
	m.evoKey("h") // back to INPUTS (h moves columns; q is the back key)
	m.evoKey("j")
	m.evoKey("l")
	if got := m.evo.activeElements()[m.evo.cursor].label; got != "OUT 3|4" {
		t.Fatalf("clamped row wrong: got %q", got)
	}
}

// Artist Mix off mirrors a mixer edit to every bus.
func TestEvoArtistMixMirrorsBothBuses(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = false
	msg := m.evoMxSetValTo("input1", "volume", -6)()
	if a, ok := msg.(applyMsg); !ok || a.err != nil {
		t.Fatalf("apply failed: %+v", msg)
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	if c := st.Mixer["input1"]; c.VolumeDb != -6 {
		t.Errorf("bus 0 not set: %+v", c)
	}
	if c := st.Mixer["input1@1"]; c.VolumeDb != -6 {
		t.Errorf("bus 1 not mirrored: %+v", c)
	}
}

// The built-in preset is always listed and can never be overwritten.
func TestEvoProtectedDefaultConfig(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	files := m.evoScanFiles()
	if len(files) == 0 || files[0] != drivers.ProtectedConfigName+".json" {
		t.Fatalf("default preset must lead the list, got %v", files)
	}
	m.evo.mode = 1
	m.evo.fileInput = drivers.ProtectedConfigName
	if cmd := m.evoPickerKey("enter"); cmd == nil {
		t.Fatal("expected an error status cmd")
	}
	if m.evo.mode != 1 {
		t.Error("picker should stay open after refusing the default name")
	}
	if m.evo.fileInput != "" {
		t.Errorf("input should be cleared to force a new name, got %q", m.evo.fileInput)
	}
	if !m.evo.statusErr {
		t.Error("expected an error status")
	}
}

// The MIX 1|2 and MIX 3|4 markers must start in the same column: outline and
// filled triangles have different advances in some fonts.
func TestEvoMixArrowsAligned(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = false // both buses are shown and must line up
	var cols []int
	for _, line := range strings.Split(stripANSI(m.View()), "\n") {
		if !strings.Contains(line, "MIX 1|2") && !strings.Contains(line, "MIX 3|4") {
			continue
		}
		for i, r := range []rune(line) {
			if r == '▶' || r == '▷' {
				cols = append(cols, i)
			}
		}
	}
	if len(cols) != 2 || cols[0] != cols[1] {
		t.Fatalf("mix markers misaligned: %v", cols)
	}
}

// Selected and unselected MIX titles must start on the same column. The old
// unselected branch omitted the arrow cell entirely, so its title drifted two
// columns left.
func TestEvoMixTitlesKeepSameColumn(t *testing.T) {
	for _, artist := range []bool{true, false} {
		for _, bus := range []int{0, 1} {
			m := evoModel(t, drivers.DevEVO8, 1)
			m.evo.artistMix = artist
			m.evo.mixBus = bus
			cols := map[string]int{}
			for _, line := range strings.Split(stripANSI(m.View()), "\n") {
				rs := []rune(line)
				for _, title := range []string{"MIX 1|2", "MIX 3|4"} {
					tr := []rune(title)
					for i := 0; i+len(tr) <= len(rs); i++ {
						if string(rs[i:i+len(tr)]) == title {
							cols[title] = i
							break
						}
					}
				}
			}
			if len(cols) != 2 {
				t.Fatalf("artist=%v bus=%d: missing MIX titles: %v", artist, bus, cols)
			}
			if cols["MIX 1|2"] != cols["MIX 3|4"] {
				t.Fatalf("artist=%v bus=%d: titles misaligned: %v", artist, bus, cols)
			}
		}
	}
}

// The bus route keeps evotui's vertical drops: ╦/╧ mark the strip boundaries
// that actually feed the selected bus, while inactive strips stay a plain ═.
func TestEvoBusKeepsVerticalTicks(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = true
	m.evo.mixBus = 1
	// Open one input and one playback send on bus 1: the ticks mark actual
	// sends, so a silent bus must not draw them.
	m.status.Mixer[drivers.MixerKey("input2", 1)] = drivers.MixerCell{VolumeDb: -6}
	m.status.Mixer[drivers.MixerKey("output1_2", 1)] = drivers.MixerCell{VolumeDb: -6, PanL: -100, PanR: 100}
	out := stripANSI(m.View())
	if !strings.Contains(out, "╦") || !strings.Contains(out, "╧") {
		t.Fatalf("bus route lost its vertical ticks:\n%s", out)
	}
}

// "Reset all" must ask before wiping every crosspoint on every bus.
func TestEvoResetAllConfirms(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	if cmd := m.evoMxSetValTo("input1", "volume", -6); cmd != nil {
		cmd()
	}
	read := func() float64 {
		d, _ := drivers.Open(drivers.DevEVO8)
		st, _ := d.Status()
		return st.Mixer["input1"].VolumeDb
	}
	if read() != -6 {
		t.Fatalf("setup route not written: %v", read())
	}
	if cmd := m.evoMixerKey("R"); cmd != nil {
		t.Fatal("R must open a confirmation, not reset immediately")
	}
	if m.top() != scrConfirm {
		t.Fatalf("R should push the confirm screen, top=%v", m.top())
	}
	if read() != -6 {
		t.Errorf("opening the confirmation must not reset the mixer: %v", read())
	}
	act := m.confirmAct
	if act == nil {
		t.Fatal("no pending reset action")
	}
	if cmd := act(); cmd != nil {
		cmd()
	}
	if read() != -128 {
		t.Errorf("confirmed reset did not clear the mixer: %v", read())
	}
}

// q closes the preset picker like every other Mixbay surface, but stays a
// literal letter while a preset name is being typed.
func TestEvoPickerQClosesAndTypesLiterally(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evoKey("s")
	if m.evo.mode != 1 {
		t.Fatalf("save mode not entered: mode=%d", m.evo.mode)
	}
	m.evoKey("q")
	if m.evo.mode != 0 {
		t.Fatalf("q did not close the preset picker: mode=%d", m.evo.mode)
	}

	m.evoKey("s")
	for i := 0; i < len(m.evo.fileList); i++ {
		m.evoKey("down")
	}
	if !m.evo.pickerEditable() {
		t.Fatal("new-preset row must accept typing")
	}
	before := m.evo.fileInput
	m.evoKey("q")
	if m.evo.mode != 1 || m.evo.fileInput != before+"q" {
		t.Fatalf("q while typing = mode %d, input %q; want mode 1 and %q", m.evo.mode, m.evo.fileInput, before+"q")
	}
}

// The save picker's trailing "new preset" row accepts a typed name.
func TestEvoSavePickerNewPreset(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evoKey("s")
	if m.evo.mode != 1 {
		t.Fatalf("save mode not entered: mode=%d", m.evo.mode)
	}
	for i := 0; i < len(m.evo.fileList); i++ {
		m.evoKey("down")
	}
	if !m.evo.pickerEditable() {
		t.Fatal("new-preset row must accept typing")
	}
	for _, ch := range []string{"g", "i", "g"} {
		m.evoKey(ch)
	}
	if m.evo.fileInput != "gig" {
		t.Fatalf("typed input = %q", m.evo.fileInput)
	}
	if cmd := m.evoKey("enter"); cmd != nil {
		cmd()
	}
	if m.evo.mode != 0 {
		t.Error("picker should close after saving")
	}
	if _, err := os.Stat(filepath.Join(m.evoConfigDir(), "gig.json")); err != nil {
		t.Fatalf("new preset not written: %v", err)
	}
}

// Pressing r renames the selected preset on disk, Enter commits, Esc cancels.
func TestEvoSavePickerRename(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	dir := m.evoConfigDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "gig.json"), []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	m.evoKey("s")
	idx := -1
	for i, f := range m.evo.fileList {
		if f == "gig.json" {
			idx = i
		}
	}
	if idx < 0 {
		t.Fatalf("gig.json not listed: %v", m.evo.fileList)
	}
	m.evo.fileCursor = idx
	if cmd := m.evoKey("r"); cmd != nil {
		t.Fatal("r must enter rename mode, not act")
	}
	if !m.evo.renaming {
		t.Fatal("rename mode not entered")
	}
	for n := len(m.evo.fileInput); n > 0; n-- {
		m.evoKey("backspace")
	}
	for _, ch := range []string{"l", "i", "v", "e"} {
		m.evoKey(ch)
	}
	if cmd := m.evoKey("enter"); cmd != nil {
		cmd()
	}
	if _, err := os.Stat(filepath.Join(dir, "live.json")); err != nil {
		t.Fatalf("rename target missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "gig.json")); err == nil {
		t.Error("original still present after rename")
	}
}

// Renaming must work from the LOAD picker too, and keep the picker open.
func TestEvoLoadPickerRename(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	dir := m.evoConfigDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "gig.json"), []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	m.evoKey("o")
	if m.evo.mode != 2 {
		t.Fatalf("load mode not entered: %d", m.evo.mode)
	}
	for i, f := range m.evo.fileList {
		if f == "gig.json" {
			m.evo.fileCursor = i
		}
	}
	if cmd := m.evoKey("r"); cmd != nil {
		t.Fatal("r must only enter rename mode")
	}
	if !m.evo.renaming {
		t.Fatal("rename mode not entered from LOAD")
	}
	for n := len(m.evo.fileInput); n > 0; n-- {
		m.evoKey("backspace")
	}
	for _, ch := range []string{"l", "i", "v", "e"} {
		m.evoKey(ch)
	}
	if cmd := m.evoKey("enter"); cmd != nil {
		cmd()
	}
	if m.evo.mode != 2 {
		t.Errorf("LOAD picker closed after rename: mode=%d", m.evo.mode)
	}
	if _, err := os.Stat(filepath.Join(dir, "live.json")); err != nil {
		t.Fatalf("rename target missing: %v", err)
	}
	if !contains(m.evo.fileList, "live.json") {
		t.Errorf("renamed file not rescanned: %v", m.evo.fileList)
	}
}

// d on the LOAD picker deletes after confirmation and refreshes the list.
func TestEvoLoadPickerDelete(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	dir := m.evoConfigDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "gig.json")
	if err := os.WriteFile(path, []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	m.evoKey("o")
	for i, f := range m.evo.fileList {
		if f == "gig.json" {
			m.evo.fileCursor = i
		}
	}
	if cmd := m.evoKey("d"); cmd != nil {
		t.Fatal("d must open a confirmation, not delete immediately")
	}
	if m.top() != scrConfirm {
		t.Fatalf("d should push the confirm screen, top=%v", m.top())
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatal("file deleted before confirmation")
	}
	next, cmd := m.Update(tuikit.ConfirmResultMsg{Yes: true})
	m = next.(model)
	if cmd == nil {
		t.Fatal("confirm should delete")
	}
	next, _ = m.Update(cmd())
	m = next.(model)
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("preset still present after delete: %v", err)
	}
	if contains(m.evo.fileList, "gig.json") {
		t.Errorf("deleted preset still listed: %v", m.evo.fileList)
	}
	if m.evo.mode != 2 {
		t.Errorf("delete closed the LOAD picker: mode=%d", m.evo.mode)
	}
}

func TestEvoLoadPickerCannotDeleteDefault(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evoKey("o")
	m.evo.fileCursor = 0
	if cmd := m.evoKey("d"); cmd == nil {
		t.Fatal("expected a read-only refusal")
	}
	if m.top() == scrConfirm {
		t.Fatal("default preset must not reach the delete confirmation")
	}
}

func contains(list []string, want string) bool {
	for _, v := range list {
		if v == want {
			return true
		}
	}
	return false
}

func (m model) driversStatus(id string) (drivers.Status, error) {
	d, err := drivers.Open(id)
	if err != nil {
		return drivers.Status{}, err
	}
	return d.Status()
}

func abs(n int) int {
	if n < 0 {
		return -n
	}
	return n
}

func stripANSI(s string) string {
	out := ""
	inEsc := false
	for _, r := range s {
		if r == 0x1b {
			inEsc = true
			continue
		}
		if inEsc {
			if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
				inEsc = false
			}
			continue
		}
		out += string(r)
	}
	return out
}

// The whole frame must fit the window: the picker used to be sized to the
// full height, so the frame ran 4 rows over and the vertical centering
// cropped the head of the device list (only the last rows stayed visible).
func TestFrameFitsTheWindow(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MOSQUITOMIXBAY_EVO_DEVDIR", t.TempDir())
	for _, wh := range [][2]int{{100, 30}, {80, 24}, {120, 40}, {100, 12}} {
		m := initialModel()
		// Offline cards are hidden by the only-connected default; this test
		// is about the frame, so ask for the full list.
		m.ui.Listed = listedAll
		m.w, m.h = wh[0], wh[1]
		mm, _ := m.update(tea.WindowSizeMsg{Width: wh[0], Height: wh[1]})
		m = mm.(model)
		d, _ := drivers.Open(drivers.DevEVO8)
		st, _ := d.Status()
		mm2, _ := m.update(statusMsg{status: st})
		m = mm2.(model)
		v := m.View()
		lines := strings.Split(strings.TrimRight(v, "\n"), "\n")
		if len(lines) > wh[1] {
			t.Errorf("win %dx%d: frame overflows (%d lines)", wh[0], wh[1], len(lines))
		}
		if !strings.Contains(v, "Audient EVO 8") {
			t.Errorf("win %dx%d: first device missing", wh[0], wh[1])
		}
		lines0 := strings.Split(strings.TrimRight(v, "\n"), "\n")
		if !strings.HasPrefix(strings.TrimSpace(stripANSI(lines0[0])), "v"+appVersion) {
			t.Errorf("win %dx%d: version not on row 0: %q", wh[0], wh[1], lines0[0])
		}
	}
}

func TestNumericDialAppliesGain(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.deviceID = drivers.DevEVO8
	m.status = demoStatus(t, drivers.DevEVO8)
	if !m.startNumeric("2", "gain:input1") || !m.startNumeric("5", "gain:input1") {
		t.Fatalf("dial did not start: %q", m.numBuf)
	}
	if m.numBuf != "25" {
		t.Fatalf("dial buffer = %q, want 25", m.numBuf)
	}
}

// The devices page carries Settings then Aggregate devices before Close, and
// the settings page keeps only interface preferences.
func TestDevicesPageHasSettingsRow(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	vals := map[string]bool{}
	for _, it := range m.deviceItems() {
		vals[it.Value] = true
	}
	if !vals["settings"] || !vals["aggregate"] || !vals["quit"] {
		t.Fatalf("devices page missing settings/aggregate/close rows: %v", vals)
	}
	for _, it := range m.settingsItems() {
		if it.Value == "aggregate" {
			t.Fatal("aggregate devices must live on the main menu, not Settings")
		}
	}
}

// The connected-only filter drops every demo interface but keeps the
// navigation rows, and the choice persists across launches.
func TestOnlineOnlyFilter(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.ui.Listed = listedConnected
	var shown []string
	for _, it := range m.deviceItems() {
		if it.Value == "" || it.Value == "settings" || it.Value == "aggregate" || it.Value == "quit" {
			continue
		}
		shown = append(shown, it.Value)
	}
	for _, id := range shown {
		d, _ := drivers.Open(id)
		if !d.Probe() {
			t.Errorf("offline device %q shown with the filter on", id)
		}
	}
	if err := saveUIPrefs(m.ui); err != nil {
		t.Fatal(err)
	}
	if got := loadUIPrefs(); got.Listed != listedConnected {
		t.Errorf("filter choice did not persist")
	}
}

func TestDeviceRowsUseBracketBadgesAndDimOnlyOffline(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.ui.Listed = listedAll // list every supported interface even with no card connected
	found := false
	for _, it := range m.deviceItems() {
		if it.Value == "" || it.Value == "aggregate" || it.Value == "settings" || it.Value == "quit" {
			continue
		}
		found = true
		runes := []rune(it.Display)
		if it.DimPrefix > len(runes) {
			t.Fatalf("badge prefix out of range: %+v", it)
		}
		badge := string(runes[it.DimPrefix:])
		switch badge {
		case "[offline]", "[offline-beta]":
			if !it.Dim {
				t.Fatalf("offline badge must be greyed: %+v", it)
			}
		case "[online]", "[online-beta]":
			if it.Dim {
				t.Fatalf("online badge must not be greyed: %+v", it)
			}
		default:
			t.Fatalf("unexpected bracket badge %q in %q", badge, it.Display)
		}
		if it.Disabled {
			t.Fatalf("offline interface must stay selectable: %+v", it)
		}
	}
	if !found {
		t.Fatal("no interface rows to check")
	}
}

// The nav rows always exist, so an empty interface list must explain itself
// with a grey, non-selectable first row instead of looking broken.
func TestDevicesPageSaysWhenNoInterfaceConnected(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.ui.Listed = listedUsed // empty connection log => no card rows
	items := m.deviceItems()
	if len(items) == 0 {
		t.Fatal("devices page is empty")
	}
	if !items[0].Disabled || items[0].Display != "No interfaces connected" {
		t.Fatalf("first row = %+v, want disabled 'No interfaces connected'", items[0])
	}
	if items[1].Value != "aggregate" {
		t.Fatalf("navigation rows moved: %+v", items[1])
	}
}

// The home page is a picker, not a device screen: the selected driver's demo
// note must not leak into its footer.
func TestHomeStatusHidesDemoNote(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.status = drivers.Status{Note: "DEMO — Audient EVO 8 not found. State is simulated and persistent."}
	if line := m.statusLine(90); strings.Contains(line, "simulated") || strings.Contains(line, "DEMO") {
		t.Fatalf("home footer leaks the demo note: %q", line)
	}
}

// Audio foundation rows pin the integration version to the card name with a
// dash, in both the card list and the default picker.
func TestFoundationCardsUseNameDashVersion(t *testing.T) {
	m := initialModel()
	m.foundation.Devices = []foundationCard{{ID: "evo8", Name: "Audient EVO 8", Version: "v1.0.0"}}
	m.foundation.Connections = []foundationCard{{ID: "evo8", Name: "Audient EVO 8", Version: "v1.0.0"}}
	for _, it := range m.foundationItems() {
		if it.Value == "card:evo8" {
			if !strings.Contains(it.Display, "Audient EVO 8 - v1.0.0") {
				t.Fatalf("foundation row = %q, want name - version", it.Display)
			}
			goto defaults
		}
	}
	t.Fatal("evo8 row missing from audio foundation")
defaults:
	for _, it := range m.foundationDefaultItems() {
		if it.Value == "card:evo8" {
			if !strings.Contains(it.Display, "Audient EVO 8 - v1.0.0") {
				t.Fatalf("default row = %q, want name - version", it.Display)
			}
			return
		}
	}
	t.Fatal("evo8 row missing from default picker")
}

// Switching EVO 4 -> EVO 8 used to leave the renderer bound to the EVO 4 spec
// while the header/layout used the EVO 8 status: the mixer then indexed a
// 4-section list at index 4 and panicked. The fresh status must rebind the
// spec, and a stale reply for a device already left must be ignored.
func TestEvoDeviceSwitchRebindsSpec(t *testing.T) {
	m := evoModel(t, drivers.DevEVO4, 1)
	st8, err := m.driversStatus(drivers.DevEVO8)
	if err != nil {
		t.Fatal(err)
	}
	m.deviceID = drivers.DevEVO8
	mm, _ := m.Update(statusMsg{dev: drivers.DevEVO8, status: st8})
	m = mm.(model)
	if m.evo.spec.ID != drivers.DevEVO8 {
		t.Fatalf("evo spec not rebound: %q", m.evo.spec.ID)
	}
	m.evo.window = 1
	_ = m.View()
}

// Changing device must not keep the previous interface's status on screen.
// Reported: EVO 8 -> Quantum ES 4 still showed the EVO OUT levels until the
// whole Mixbay process was restarted.
func TestDeviceSelectionClearsPreviousStatus(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.nav = []screen{scrDevices}
	m.picker = tuikit.NewPicker("interfaces", []tuikit.PickerItem{
		{Display: "PreSonus Quantum ES 4", Value: "quantum-es4"},
	}).SetSize(m.contentSize())
	next, _ := m.update(tea.KeyMsg{Type: tea.KeyEnter})
	mm := next.(model)
	if mm.deviceID != "quantum-es4" {
		t.Fatalf("deviceID = %q, want quantum-es4", mm.deviceID)
	}
	if mm.status.Spec.ID != "" {
		t.Fatalf("previous device status survived the switch: %q", mm.status.Spec.ID)
	}
	if mm.top() != scrControls || !mm.loading {
		t.Fatalf("after switch top=%v loading=%v", mm.top(), mm.loading)
	}
}

func TestEvoStaleStatusIgnored(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	st4, err := m.driversStatus(drivers.DevEVO4)
	if err != nil {
		t.Fatal(err)
	}
	mm, _ := m.Update(statusMsg{dev: drivers.DevEVO4, status: st4})
	m = mm.(model)
	if m.status.Spec.ID != drivers.DevEVO8 || m.evo.spec.ID != drivers.DevEVO8 {
		t.Fatalf("stale EVO 4 status was applied: status=%q spec=%q",
			m.status.Spec.ID, m.evo.spec.ID)
	}
}

// Esc out of the mixer must land on CONTROLS with the renderer in controls
// mode, not leave the mixer visible on the controls screen.
func TestEvoEscFromMixerLandsOnControls(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evo.window = 1
	m.nav = append(m.nav, scrMixer)
	mm, _ := m.Update(tea.KeyMsg{Type: tea.KeyEsc})
	m = mm.(model)
	if m.top() != scrControls || m.evo.window != 0 {
		t.Fatalf("esc left top=%v window=%d", m.top(), m.evo.window)
	}
}

func TestEvoBackspaceNavigatesButStillEditsPresetName(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evo.mode = 1
	m.evo.fileInput = "Preset"
	m.evo.caretPos = len(m.evo.fileInput)
	mm, _ := m.Update(tea.KeyMsg{Type: tea.KeyBackspace})
	m = mm.(model)
	if m.evo.fileInput != "Prese" || m.top() != scrControls {
		t.Fatalf("backspace edited preset name incorrectly: name=%q top=%v", m.evo.fileInput, m.top())
	}
	m.evo.mode = 0
	m.evo.window = evoWinMixer
	m.nav = append(m.nav, scrMixer)
	mm, _ = m.Update(tea.KeyMsg{Type: tea.KeyBackspace})
	m = mm.(model)
	if m.top() != scrControls || m.evo.window != evoWinControls {
		t.Fatalf("backspace left mixer at top=%v window=%d", m.top(), m.evo.window)
	}
}

// Pressing Enter on the device list clears evo.spec while status still holds
// the previous interface. With a real terminal size, View() used to draw the
// old spec's groups against an empty activeElements() list and panic with
// "index out of range [0] with length 0" before the new status arrived.
func TestEvoViewWhileSwitchingDeviceDoesNotPanic(t *testing.T) {
	for _, id := range []string{drivers.DevEVO8, drivers.DevEVO4} {
		m := evoModel(t, id, 0)
		m.w, m.h = 120, 40
		m.loading = true
		m.evo.spec = drivers.Spec{}
		_ = m.View()
		m.evo.window = 1
		m.nav = append(m.nav, scrMixer)
		_ = m.View()
	}
}

// Artist Mix shows only the selected bus. MIX 1|2 is one straight horizontal
// run; MIX 3|4 ends ON the fork (╗), with the label below and no right stub.
func TestEvoBusRouteArtistMixTrajectory(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = true

	m.evo.mixBus = 0
	out := stripANSI(m.View())
	if !strings.Contains(out, "MIX 3|4") {
		t.Fatal("MIX 3|4 title must stay visible as the unselected legend")
	}
	if strings.Contains(out, "▶ MIX 3|4") {
		t.Fatal("unselected MIX 3|4 must not draw a second arrow")
	}
	if strings.Contains(out, "╗") {
		t.Fatal("MIX 1|2 must not draw a fork")
	}
	var arrowRow string
	for _, line := range strings.Split(out, "\n") {
		if strings.Contains(line, "▶ MIX 1|2") {
			arrowRow = line
		}
	}
	if arrowRow == "" {
		t.Fatal("MIX 1|2 label missing")
	}
	rs := []rune(arrowRow)
	for i, r := range rs {
		if r == '▶' {
			if i == 0 || rs[i-1] == ' ' {
				t.Fatalf("horizontal run does not reach the MIX 1|2 arrow: %q", arrowRow)
			}
			break
		}
	}

	m.evo.mixBus = 1
	out = stripANSI(m.View())
	if !strings.Contains(out, "MIX 1|2") {
		t.Fatal("MIX 1|2 title must stay visible as the unselected legend")
	}
	if strings.Contains(out, "▶ MIX 1|2") {
		t.Fatal("unselected MIX 1|2 must not draw a second arrow")
	}
	if !strings.Contains(out, "╚▶ MIX 3|4") {
		t.Fatal("MIX 3|4 label missing below the fork")
	}
	stopped := false
	for _, line := range strings.Split(out, "\n") {
		if i := strings.IndexRune(line, '╗'); i >= 0 {
			stopped = true
			rest := line[i+len("╗"):]
			if rest != "" && !strings.HasPrefix(rest, " ") {
				t.Fatalf("horizontal run must stop ON the ╗ fork, got %q", line)
			}
		}
	}
	if !stopped {
		t.Fatal("╗ fork missing for MIX 3|4")
	}
}

// The help legend always states the current Artist Mix mode.
func TestEvoArtistMixLegendState(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = true
	if out := stripANSI(m.View()); !strings.Contains(out, "artist mix: on") {
		t.Fatal("legend must say artist mix: on")
	}
	m.evo.artistMix = false
	if out := stripANSI(m.View()); !strings.Contains(out, "artist mix: off") {
		t.Fatal("legend must say artist mix: off")
	}
}

// The accent separator under the tabs must be immediately followed by the
// cards: no blank row between them.
func TestEvoCardsTouchTopSeparator(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	lines := strings.Split(stripANSI(m.View()), "\n")
	for i, line := range lines {
		if !strings.Contains(line, "Controls") || !strings.Contains(line, "Audient EVO 8") {
			continue
		}
		if i+2 >= len(lines) {
			break
		}
		if !strings.Contains(lines[i+1], "─") {
			t.Fatalf("expected accent separator after tabs, got %q", lines[i+1])
		}
		if !strings.HasPrefix(strings.TrimSpace(lines[i+2]), "╭") {
			t.Fatalf("card must touch the separator, got %q", lines[i+2])
		}
		return
	}
	t.Fatal("controls header not found")
}

// The top separator stays glued to the cards, but the bottom one keeps one
// clear row: status notifications (Artist Mix, save errors, …) land there and
// must not overwrite the card borders.
func TestEvoBottomSpacerForNotifications(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	lines := strings.Split(stripANSI(m.View()), "\n")
	for i, line := range lines {
		if i < 2 || !strings.Contains(line, "s save") || !strings.Contains(line, "─") {
			continue
		}
		j := i - 1
		for j >= 0 && strings.TrimSpace(lines[j]) == "" {
			j--
		}
		if j == i-1 {
			t.Fatalf("cards must not touch the bottom separator: %q", line)
		}
		if !strings.Contains(lines[j], "╯") {
			t.Fatalf("expected the card bottom above the notification spacer, got %q", lines[j])
		}
		return
	}
	t.Fatal("bottom separator not found")
}

// The modifier table is the single source of the value-editing rules.
func TestEvoAdjustKeyTable(t *testing.T) {
	cases := []struct {
		key    string
		dir    int
		coarse bool
		ok     bool
	}{
		{"ctrl+left", -1, true, true},
		{"ctrl+right", 1, true, true},
		{"ctrl+h", -1, true, true},
		{"ctrl+l", 1, true, true},
		{"ctrl+shift+left", -1, false, true},
		{"ctrl+shift+right", 1, false, true},
		{"left", 0, false, false},
		{"h", 0, false, false},
		{"ctrl+up", 0, false, false},
	}
	for _, c := range cases {
		dir, coarse, ok := evoAdjustKey(c.key)
		if dir != c.dir || coarse != c.coarse || ok != c.ok {
			t.Errorf("%q: got (%d,%v,%v), want (%d,%v,%v)", c.key, dir, coarse, ok, c.dir, c.coarse, c.ok)
		}
	}
	for _, c := range []struct {
		param  string
		coarse bool
		want   float64
	}{
		{"volume", true, evoCoarseDb},
		{"volume", false, evoFineDb},
		{"input1", true, evoCoarseDb},
		{"pan", true, evoCoarsePan},
		{"pan", false, evoFinePan},
		{"pan_l", true, evoCoarsePan},
		{"pan_r", false, evoFinePan},
	} {
		if got := evoAdjustStep(c.param, c.coarse); got != c.want {
			t.Errorf("step(%q, coarse=%v) = %v, want %v", c.param, c.coarse, got, c.want)
		}
	}
}

// Ctrl edits the selected value; Ctrl+Shift takes the fine step. Plain arrows
// keep navigating and must not change a value.
func TestEvoCtrlAdjustsSelectedValue(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	e := m.evo.activeElements()[m.evo.cursor]
	if e.key != "input1" {
		t.Fatalf("expected IN 1 selected, got %q", e.key)
	}
	apply := func(k string) drivers.Status {
		t.Helper()
		cmd := m.evoKey(k)
		if cmd == nil {
			t.Fatalf("%q returned no command", k)
		}
		if msg, ok := cmd().(applyMsg); !ok || msg.err != nil {
			t.Fatalf("%q apply failed: %+v", k, msg)
		}
		d, _ := drivers.Open(drivers.DevEVO8)
		st, err := d.Status()
		if err != nil {
			t.Fatal(err)
		}
		m.status = st
		return st
	}
	if st := apply("ctrl+right"); st.Inputs[0].GainDb != 5 {
		t.Errorf("Ctrl+Right gain = %v, want 5", st.Inputs[0].GainDb)
	}
	if st := apply("ctrl+shift+right"); st.Inputs[0].GainDb != 6 {
		t.Errorf("Ctrl+Shift+Right gain = %v, want 6", st.Inputs[0].GainDb)
	}
	if st := apply("ctrl+left"); st.Inputs[0].GainDb != 1 {
		t.Errorf("Ctrl+Left gain = %v, want 1", st.Inputs[0].GainDb)
	}
	// A plain arrow only moves the cursor.
	before := m.status.Inputs[0].GainDb
	m.evoKey("right")
	if m.status.Inputs[0].GainDb != before {
		t.Errorf("plain arrow changed the value: %v -> %v", before, m.status.Inputs[0].GainDb)
	}
}

func TestEvoPanUsesWiderSteps(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.mxSection, m.evo.mxParam = 0, 0 // input1, pan
	apply := func(k string) {
		t.Helper()
		cmd := m.evoKey(k)
		if cmd == nil {
			t.Fatalf("%q returned no command", k)
		}
		if msg, ok := cmd().(applyMsg); !ok || msg.err != nil {
			t.Fatalf("%q apply failed: %+v", k, msg)
		}
		d, _ := drivers.Open(drivers.DevEVO8)
		st, _ := d.Status()
		m.status = st
	}
	apply("ctrl+right")
	if got := m.status.Mixer["input1"].Pan; got != 25 {
		t.Errorf("Ctrl+Right pan = %v, want 25", got)
	}
	apply("ctrl+shift+right")
	if got := m.status.Mixer["input1"].Pan; got != 30 {
		t.Errorf("Ctrl+Shift+Right pan = %v, want 30", got)
	}
}

func TestEvoPollGating(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	if !m.shouldPoll() {
		t.Fatal("focused EVO controls should poll")
	}
	m.focused = false
	if m.shouldPoll() {
		t.Fatal("blurred app must not read hardware")
	}
	m.focused = true
	m.nav = []screen{scrDevices}
	if m.shouldPoll() {
		t.Fatal("devices screen must not poll")
	}
	m.nav = []screen{scrDevices, scrControls}
	m.evo.mode = 1
	if m.shouldPoll() {
		t.Fatal("open picker must not poll")
	}
}

func TestEvoPollDropsStaleStatus(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.session.dataGen = 2
	stale := m.status
	stale.Note = "stale"
	mm, _ := m.update(statusMsg{dev: m.deviceID, status: stale, quiet: true, gen: 1})
	if got := mm.(model).status.Note; got == "stale" {
		t.Fatal("a poll requested before the last write must be dropped")
	}
	fresh := m.status
	fresh.Note = "fresh"
	mm, _ = m.update(statusMsg{dev: m.deviceID, status: fresh, quiet: true, gen: 2})
	if got := mm.(model).status.Note; got != "fresh" {
		t.Fatalf("current poll should apply, got note %q", got)
	}
}

// establishLive pushes a real hardware status into the session.
func establishLive(t *testing.T, m model) model {
	t.Helper()
	live := m.status
	live.Online = true
	live.Backend = drivers.BackendEvoRaw
	mm, _ := m.update(statusMsg{dev: m.deviceID, status: live, quiet: true, gen: m.session.beginRead()})
	return mm.(model)
}

// Losing the interface mid-session freezes the last known values instead of
// replacing the panel with DEMO state. A later demo refresh must not demote
// the live session either.
func TestEvoOfflineFreezesValues(t *testing.T) {
	m := establishLive(t, evoModel(t, drivers.DevEVO8, 0))
	before := m.status.Inputs[0].GainDb
	mm, _ := m.update(statusMsg{dev: m.deviceID, err: drivers.ErrOffline, quiet: true, gen: m.session.beginRead()})
	got := mm.(model)
	if got.status.Online {
		t.Fatal("status should be marked offline")
	}
	if got.status.Inputs[0].GainDb != before {
		t.Errorf("values should freeze at %v, got %v", before, got.status.Inputs[0].GainDb)
	}
	if !strings.Contains(got.status.Note, "offline") {
		t.Errorf("offline note missing: %q", got.status.Note)
	}
	demo := got.status
	demo.Backend = drivers.BackendDemo
	demo.Online = false
	demo.Note = "DEMO — should be ignored"
	demo.Inputs = append([]drivers.InputState(nil), got.status.Inputs...)
	demo.Inputs[0].GainDb = before + 10
	mm, _ = got.update(statusMsg{dev: got.deviceID, status: demo, quiet: true, gen: got.session.beginRead(), demo: true})
	got = mm.(model)
	if got.status.Note != "interface offline — last known values; retrying" {
		t.Fatalf("a demo refresh demoted the live session: %q", got.status.Note)
	}
	if got.status.Inputs[0].GainDb != before {
		t.Errorf("demo refresh changed frozen values: %v", got.status.Inputs[0].GainDb)
	}
}

func TestEvoOfflineRefusesWrites(t *testing.T) {
	m := establishLive(t, evoModel(t, drivers.DevEVO8, 0))
	mm, _ := m.update(statusMsg{dev: m.deviceID, err: drivers.ErrOffline, quiet: true, gen: m.session.beginRead()})
	m = mm.(model)
	if cmd := m.evoKey("ctrl+right"); cmd == nil {
		t.Fatal("offline adjustment should still return a status tick")
	}
	if !strings.Contains(m.evo.statusMsg, "offline") {
		t.Errorf("expected an offline refusal, got %q", m.evo.statusMsg)
	}
}

// The footer must spell out both modifier steps, on both devices and for the
// mixer's wider pan steps; a clipped line would hide the explanation.
func TestEvoLegendExplainsModifierSteps(t *testing.T) {
	for _, id := range []string{drivers.DevEVO8, drivers.DevEVO4} {
		m := evoModel(t, id, 0)
		out := stripANSI(m.View())
		want := []string{"Ctrl+←→ ±5", "Ctrl+Shift+←→ ±1", "0-9 dial", "↑↓/jk row"}
		if id == drivers.DevEVO8 {
			want = append(want, "P 48V")
		}
		for _, needle := range want {
			if !strings.Contains(out, needle) {
				t.Errorf("%s controls legend missing %q", id, needle)
			}
		}
		m = evoModel(t, id, 1)
		out = stripANSI(m.View())
		want = []string{"Ctrl+←→ ±5", "Ctrl+Shift+←→ ±1", "Space pan/vol", "0-9 dial"}
		if id == drivers.DevEVO8 {
			want = append(want, "R all")
		}
		for _, needle := range want {
			if !strings.Contains(out, needle) {
				t.Errorf("%s mixer legend missing %q", id, needle)
			}
		}
	}
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.mxSection, m.evo.mxParam = 0, 0 // pan
	m.evo.artistMix = true
	out := stripANSI(m.View())
	for _, needle := range []string{"Ctrl+←→ ±25", "Ctrl+Shift+←→ ±5", "artist mix: on"} {
		if !strings.Contains(out, needle) {
			t.Errorf("EVO8 pan legend missing %q", needle)
		}
	}
}

// The TUI routes writes through the session: once hardware answered, the
// write uses OpenLive and fails instead of updating DEMO after an unplug.
func TestLiveApplyRefusesOffline(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.session.live = true
	msg, ok := m.applyCmd(m.deviceID, func(d drivers.Driver) error {
		return d.SetVolume(0, -12)
	}, "")().(applyMsg)
	if !ok {
		t.Fatal("applyCmd did not return applyMsg")
	}
	if !errors.Is(msg.err, drivers.ErrOffline) {
		t.Fatalf("err = %v, want ErrOffline", msg.err)
	}
}

// The Levels tab is the explicit USB meter view. It must name both capture
// streams and never pretend the analog OUT controls are being measured.
func TestEvoLevelsTabRendersUSBStreams(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, evoWinLevels)
	m.meterSnap = meters.Snapshot{
		Input:    []float64{0.1, 0.2, 0.3, 0.4, 0.5, 0.6},
		Playback: []float64{0.2, 0.2, 0.4, 0.4, 0.6, 0.6},
		Peaks: map[string][]float64{
			meters.KeyInput:    {0.2, 0.3, 0.4, 0.5, 0.6, 0.7},
			meters.KeyPlayback: {0.3, 0.3, 0.5, 0.5, 0.7, 0.7},
		},
	}
	copy(m.meterPeakIn[:], m.meterSnap.Peaks[meters.KeyInput])
	copy(m.meterPeakOut[:], m.meterSnap.Peaks[meters.KeyPlayback])
	plain := stripANSI(m.View())
	for _, needle := range []string{"Capture", "Playback (USB)", "IN1", "PC1", "LP5"} {
		if !strings.Contains(plain, needle) {
			t.Errorf("levels view missing %q", needle)
		}
	}
	if strings.Contains(plain, "USB DIGITAL METERS") {
		t.Error("removed USB DIGITAL METERS title is still rendered")
	}
	if strings.Contains(plain, "analog OUT not metered") {
		t.Error("removed analog OUT note is still rendered")
	}
	if strings.Contains(plain, "▬") {
		t.Error("peak marker must be a thin line, not a block")
	}
	if strings.Contains(plain, "[M]") {
		t.Error("mute legend must be lowercase [m]")
	}
}

func TestVerticalBarPeakIsThinFullWidth(t *testing.T) {
	c := newEvoCanvas(8, 20)
	r := &evoRender{c: c}
	r.drawVerticalBar(1, 0, 19, 4, 0.8, 0.8, -60, false)
	peakRow := 19 - int(math.Round(20*meterFraction(0.8, -60))) + 1
	for col := 0; col < 4; col++ {
		cell := c.cells[peakRow*c.w+1+col]
		if cell.r != '─' {
			t.Fatalf("peak cell %d = %q, want thin line", col, cell.r)
		}
		if cell.st.bg == 0 {
			t.Fatalf("peak cell %d lost the green fill background", col)
		}
	}
}

func TestMiniBarHasNoPeakMarkerAtZero(t *testing.T) {
	c := newEvoCanvas(10, 1)
	r := &evoRender{c: c}
	r.drawMiniBar(0, 0, 10, 0, 0, cGreen, false)
	for i := 0; i < 10; i++ {
		if c.cells[i].r == '│' {
			t.Fatalf("mini bar cell %d has a peak marker at zero", i)
		}
	}
}

func TestClipPaintsLastSliderCellRed(t *testing.T) {
	c := newEvoCanvas(12, 1)
	r := &evoRender{c: c}
	r.hslider(0, 0, 0.5, false, true, false, cGreen, 10)
	last := c.cells[9]
	if last.st.col != cRed || !last.st.bold {
		t.Fatalf("last slider cell = %+v, want bold red clip indicator", last)
	}
	if c.cells[0].st.col == cRed {
		t.Fatal("clip must only paint the last cell")
	}
}

func TestClipPaintsTopOfLevelBarAndMiniBar(t *testing.T) {
	c := newEvoCanvas(8, 20)
	r := &evoRender{c: c}
	r.drawVerticalBar(1, 0, 19, 4, 0.8, 0.8, -60, true)
	for col := 0; col < 4; col++ {
		if got := c.cells[col+1].st.col; got != cRed {
			t.Fatalf("level clip top cell %d colour = %d, want cRed", col, got)
		}
	}
	m := newEvoCanvas(10, 1)
	mr := &evoRender{c: m}
	mr.drawMiniBar(0, 0, 10, 0.5, 0.5, cGreen, true)
	if got := m.cells[9].st.col; got != cRed {
		t.Fatalf("mini bar clip colour = %d, want cRed", got)
	}
}

func TestMetersContinueWhenBlurred(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, evoWinLevels)
	m.session.live = true
	m.status.Online = true
	m.focused = false
	if !m.wantsMeters() {
		t.Fatal("meters must keep running while the terminal is unfocused")
	}
}

func TestMeterDBShortAndColor(t *testing.T) {
	for _, tc := range []struct {
		level float64
		want  string
	}{
		{1, "  0"},
		{0, " -∞"},
		{0.1, "-20"},
	} {
		if got := meterDBShort(tc.level, -60); got != tc.want {
			t.Errorf("meterDBShort(%v) = %q, want %q", tc.level, got, tc.want)
		}
	}
	if meterColor(-3) != cRed || meterColor(-12) != cYellow || meterColor(-13) != cGreen {
		t.Error("meter color thresholds drifted")
	}
}

func TestEvoTabCyclesControlsMixerLevels(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, evoWinControls)
	m.evoKey("tab")
	if m.evo.window != evoWinMixer || m.top() != scrMixer {
		t.Fatalf("first tab: window=%d top=%v", m.evo.window, m.top())
	}
	m.evoKey("tab")
	if m.evo.window != evoWinLevels || m.top() != scrMixer {
		t.Fatalf("second tab: window=%d top=%v", m.evo.window, m.top())
	}
	m.evoKey("tab")
	if m.evo.window != evoWinControls || m.top() != scrControls {
		t.Fatalf("third tab: window=%d top=%v", m.evo.window, m.top())
	}
	m.evoKey("tab")
	m.evoKey("tab")
	m.evoKey("esc")
	if m.evo.window != evoWinControls || m.top() != scrControls {
		t.Fatalf("esc from levels: window=%d top=%v", m.evo.window, m.top())
	}
}

// Quiet hardware polls ramp the displayed value; a local write (non-quiet
// refresh) must not animate.
func TestEvoHardwareValuesRamp(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	old := m.status
	cur, err := m.driversStatus(drivers.DevEVO8)
	if err != nil {
		t.Fatal(err)
	}
	cur.Inputs[0].GainDb = old.Inputs[0].GainDb + 20
	cur.Online = true
	m.status = cur
	if !m.startEvoRamps(old, cur) {
		t.Fatal("changed gain must start a ramp")
	}
	e := evoElement{key: "input1"}
	if got := m.evoDisplayElem(e); got != old.Inputs[0].GainDb {
		t.Fatalf("ramp starts at %v, want %v", got, old.Inputs[0].GainDb)
	}
	if m.evo.tickAnims(time.Now().Add(evoAnimDur + time.Millisecond)) {
		t.Fatal("ramp must finish")
	}
	if got := m.evoDisplayElem(e); got != cur.Inputs[0].GainDb {
		t.Fatalf("ramp ends at %v, want %v", got, cur.Inputs[0].GainDb)
	}
	m.status = old
	if m.startEvoRamps(old, old) {
		t.Fatal("unchanged status must not animate")
	}
}

func TestEvoRenameCaretMovesAndEdits(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evo.mode = 1
	m.evo.fileInput = "ac"
	m.evo.fileCursor = len(m.evo.fileList)
	m.evo.caretPos = 1
	m.evoKey("b")
	if m.evo.fileInput != "abc" || m.evo.caretPos != 2 {
		t.Fatalf("insert = %q pos %d", m.evo.fileInput, m.evo.caretPos)
	}
	m.evoKey("left")
	m.evoKey("backspace")
	if m.evo.fileInput != "bc" || m.evo.caretPos != 0 {
		t.Fatalf("left/backspace = %q pos %d", m.evo.fileInput, m.evo.caretPos)
	}
	m.evoKey("end")
	m.evoKey("delete")
	if m.evo.fileInput != "bc" || m.evo.caretPos != 2 {
		t.Fatalf("end/delete = %q pos %d", m.evo.fileInput, m.evo.caretPos)
	}
}

// allowNativeRow finds the volume-controls setting by its stable value.
func allowNativeRow(t *testing.T, m model) tuikit.PickerItem {
	t.Helper()
	for _, it := range m.settingsItems() {
		if it.Value == "allow_native" {
			return it
		}
	}
	t.Fatal("allow_native row missing")
	return tuikit.PickerItem{}
}

func TestAllowNativeVolumeSettingPersists(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	old := levelsGuardEnabled
	levelsGuardEnabled = func() bool { return true }
	t.Cleanup(func() { levelsGuardEnabled = old })
	m := initialModel()
	m.ui.Listed = listedConnected
	m.push(scrSettings)
	m.syncPicker()
	if row := allowNativeRow(t, m); !strings.HasSuffix(row.Display, ": free") {
		t.Fatalf("fresh row must read free: %q", row.Display)
	}
	m.picker = m.picker.SelectValue("allow_native")
	nm, _ := m.updateKey(tea.KeyMsg{Type: tea.KeyEnter})
	m = nm.(model)
	got := loadUIPrefs()
	if got.AllowNativeVolume {
		t.Fatal("toggling must persist the exclusive choice (allow_native_volume false)")
	}
	if row := allowNativeRow(t, m); !strings.HasSuffix(row.Display, "hardware & UI exclusive") {
		t.Fatalf("exclusive row after toggle: %q", row.Display)
	}
	if got.Listed != listedConnected {
		t.Fatal("toggling native volume must not reset the listed-interfaces mode")
	}
}

func TestEvoMuteLegendIsLowercase(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.status.Inputs[0].Muted = true
	plain := stripANSI(m.View())
	if strings.Contains(plain, "[M]") {
		t.Fatal("mute legend must not use uppercase [M]")
	}
	if !strings.Contains(plain, "[m]") {
		t.Fatal("mute legend [m] missing")
	}
}

func TestAllowNativeVolumeNeedsLevelsGuard(t *testing.T) {
	old := levelsGuardEnabled
	levelsGuardEnabled = func() bool { return false }
	t.Cleanup(func() { levelsGuardEnabled = old })
	m := initialModel()
	m.push(scrSettings)
	m.syncPicker()
	for _, it := range m.picker.Items() {
		if it.Value == "allow_native" {
			if !it.Disabled {
				t.Fatal("allow_native must be disabled without mosquito.levels-guard")
			}
			if !strings.Contains(it.Display, "Audio interface output volume controls: free") {
				t.Fatalf("row must be frozen free without the guard: %q", it.Display)
			}
			return
		}
	}
	t.Fatal("allow_native row missing")
}

// A live session with Live Mode's output lock greys Mixbay's own row on the
// exclusive value, whatever ui.json says.
func TestLiveModeLocksVolumeRow(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	old := levelsGuardEnabled
	levelsGuardEnabled = func() bool { return true }
	t.Cleanup(func() { levelsGuardEnabled = old })
	write := func(rel, body string) {
		p := filepath.Join(home, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write(".local/state/live-mode/active", "on\n")
	write(".config/live-mode/settings", "LOCK_OUTPUT_VOLUME=\"yes\"\n")
	m := initialModel()
	m.ui.AllowNativeVolume = true
	m.push(scrSettings)
	m.syncPicker()
	row := allowNativeRow(t, m)
	if !row.Disabled || !strings.HasSuffix(row.Display, "hardware & UI exclusive") ||
		!strings.Contains(row.Suffix, "locked by Live Mode") {
		t.Fatalf("locked row = %+v", row)
	}
	write(".config/live-mode/settings", "LOCK_OUTPUT_VOLUME=\"no\"\n")
	if row := allowNativeRow(t, m); row.Disabled || !strings.HasSuffix(row.Display, ": free") {
		t.Fatalf("unlocked row = %+v", row)
	}
	// No session flag: the stored choice is irrelevant again.
	write(".config/live-mode/settings", "LOCK_OUTPUT_VOLUME=\"yes\"\n")
	if err := os.Remove(filepath.Join(home, ".local/state/live-mode/active")); err != nil {
		t.Fatal(err)
	}
	if row := allowNativeRow(t, m); row.Disabled {
		t.Fatalf("inactive session must not lock: %+v", row)
	}
}

// Changing a setting rebuilds the picker; the cursor must stay on the row the
// user was on instead of snapping back to the first line.
func TestSyncPickerKeepsCursor(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.w, m.h = 100, 30
	m.push(scrSettings)
	m.syncPicker()
	m.picker = m.picker.SelectValue("launch_scratchpad")
	nm, _ := m.updateKey(tea.KeyMsg{Type: tea.KeyEnter})
	m = nm.(model)
	if got := m.picker.SelectedValue(); got != "launch_scratchpad" {
		t.Fatalf("selection after a settings change = %q, want launch_scratchpad", got)
	}
}

// A copy from the log screen is confirmed on the only row Info leaves free —
// the shortcut hint. Without this the user presses `c` and sees nothing.
func TestInfoCopyToastReplacesHint(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.w, m.h = 100, 30
	m.info = tuikit.NewInfo("setup log\n").SetSize(m.contentSize())
	m.push(scrInfo)
	m.toast, _ = m.toast.SetOK("log copied to the clipboard (11 bytes)")
	if !strings.Contains(stripANSI(m.View()), "log copied to the clipboard") {
		t.Fatal("the Info screen must show the copy confirmation")
	}
}

// External-window handling is on by default and persists when toggled off.
func TestExternalWindowSettingDefaultsOnAndPersists(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if !loadUIPrefs().HandleExternalWindows {
		t.Fatal("handle_external_windows must default to on")
	}
	m := initialModel()
	m.push(scrSettings)
	m.syncPicker()
	m.picker = m.picker.SelectValue("external_windows")
	nm, _ := m.updateKey(tea.KeyMsg{Type: tea.KeyEnter})
	m = nm.(model)
	if m.ui.HandleExternalWindows {
		t.Fatal("enter must toggle external-window handling off")
	}
	if loadUIPrefs().HandleExternalWindows {
		t.Fatal("the toggle did not persist")
	}
}

// "Keep notifications on screen" is off by default (a notice closes itself
// after six seconds) and persists when toggled on. The watcher row is named
// like the rest of Mixbay: interfaces, not cards.
func TestNotifyStickyDefaultsOffAndPersists(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if loadUIPrefs().NotifySticky {
		t.Fatal("notify_sticky must default to off")
	}
	m := initialModel()
	m.push(scrSettings)
	m.syncPicker()
	rows := map[string]string{}
	for _, it := range m.settingsItems() {
		rows[it.Value] = it.Display
	}
	if !strings.HasSuffix(rows["notify_sticky"], ": off") {
		t.Fatalf("row reads %q, want off", rows["notify_sticky"])
	}
	if strings.Contains(rows["watcher_mode"], "Card") {
		t.Fatalf("watcher row still says card: %q", rows["watcher_mode"])
	}
	m.picker = m.picker.SelectValue("notify_sticky")
	nm, _ := m.updateKey(tea.KeyMsg{Type: tea.KeyEnter})
	m = nm.(model)
	if !m.ui.NotifySticky || !loadUIPrefs().NotifySticky {
		t.Fatal("the toggle did not persist")
	}
	for _, it := range m.settingsItems() {
		if it.Value == "notify_sticky" {
			if !strings.HasSuffix(it.Display, ": on") {
				t.Fatalf("row after toggling reads %q, want on", it.Display)
			}
		}
	}
}

// The supported-card watcher is on out of the box, in its "always" mode.
func TestCardWatcherDefaultsOn(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	p := loadUIPrefs()
	if !p.detects() || !p.notifies() {
		t.Fatalf("watcher defaults: detect=%v notify=%v, want both on", p.detects(), p.notifies())
	}
	if p.WatcherMode != watcherAlways {
		t.Fatalf("watcher mode = %q, want %q", p.WatcherMode, watcherAlways)
	}
}

// Turning the watcher off greys its two rows and reads them as off, but the
// stored choices are kept: turning it back on restores them.
func TestWatcherOffGreysRowsAndRestoresChoices(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	p := uiPrefs{DetectCards: true, NotifyCards: true, NotifyDisconnected: true, WatcherMode: watcherOff}
	if err := saveUIPrefs(p); err != nil {
		t.Fatal(err)
	}
	m := initialModel()
	if m.ui.detects() || m.ui.notifies() {
		t.Fatal("watcher off must force both effective values off")
	}
	if !m.ui.DetectCards || !m.ui.NotifyCards {
		t.Fatal("watcher off must not overwrite the stored choices")
	}
	rows := map[string]tuikit.PickerItem{}
	for _, it := range m.settingsItems() {
		rows[it.Value] = it
	}
	for _, key := range []string{"detect_cards", "notify_cards", "notify_disconnected"} {
		if !rows[key].Disabled {
			t.Fatalf("%s must be greyed out while the watcher is off", key)
		}
		if !strings.HasSuffix(rows[key].Display, ": off") {
			t.Fatalf("%s reads %q, want off", key, rows[key].Display)
		}
	}
	// Off → Always on brings the previous choices back.
	m.ui.WatcherMode = nextWatcher(watcherOff)
	if !m.ui.detects() || !m.ui.notifies() || !m.ui.notifiesDisconnected() {
		t.Fatal("re-enabling the watcher must restore detect/notify")
	}
}

func TestWatcherModeCycles(t *testing.T) {
	if got := nextWatcher(watcherAlways); got != watcherOpen {
		t.Fatalf("always → %q, want %q", got, watcherOpen)
	}
	if got := nextWatcher(watcherOpen); got != watcherOff {
		t.Fatalf("only-open → %q, want %q", got, watcherOff)
	}
	if got := nextWatcher(watcherOff); got != watcherAlways {
		t.Fatalf("off → %q, want %q", got, watcherAlways)
	}
}

// A notification click writes one request; the TUI consumes it exactly once,
// so a later launch does not reinstall the same profile.
func TestPendingInstallConsumedOnce(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if err := os.MkdirAll(filepath.Dir(pendingInstallFile()), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(pendingInstallFile(), []byte(`{"id":"fireface-ucx2"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if got := takePendingInstall(); got != "fireface-ucx2" {
		t.Fatalf("pending install = %q", got)
	}
	if got := takePendingInstall(); got != "" {
		t.Fatalf("second read = %q, want empty", got)
	}
}

// The installed-card click uses its own request file: nothing is imported,
// the TUI only lands on the card's page.
func TestPendingOpenConsumedOnce(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if err := os.MkdirAll(filepath.Dir(pendingOpenFile()), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(pendingOpenFile(), []byte(`{"id":"evo8"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if got := takePendingOpen(); got != "evo8" {
		t.Fatalf("pending open = %q", got)
	}
	if got := takePendingOpen(); got != "" {
		t.Fatalf("second read = %q, want empty", got)
	}
}

// An install request that lands while a dialog is open waits for it instead of
// replacing what the user is reading.
func TestInstallRequestWaitsForModal(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.push(scrInfo)
	nm, _ := m.update(installRequestMsg{id: "fireface-ucx2"})
	m = nm.(model)
	if m.pendingInstallID != "fireface-ucx2" {
		t.Fatalf("request not deferred: %q", m.pendingInstallID)
	}
	if m.libraryLoading {
		t.Fatal("install started behind the dialog")
	}
	m.pop()
	nm, _ = m.Update(tea.WindowSizeMsg{Width: 80, Height: 24})
	m = nm.(model)
	if m.pendingInstallID != "" || !m.libraryLoading {
		t.Fatalf("deferred install did not start: pending=%q loading=%v", m.pendingInstallID, m.libraryLoading)
	}
}

// The open-card click waits for a dialog too, then replaces the navigation
// stack with the card page instead of stacking on top of whatever was open.
func TestCardOpenWaitsForModalAndRevealsCard(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.push(scrInfo)
	nm, _ := m.update(cardOpenMsg{id: "evo8"})
	m = nm.(model)
	if m.pendingCardID != "evo8" {
		t.Fatalf("request not deferred: %q", m.pendingCardID)
	}
	m.pop()
	nm, _ = m.Update(tea.WindowSizeMsg{Width: 80, Height: 24})
	m = nm.(model)
	if m.pendingCardID != "" || m.top() != scrControls || m.deviceID != "evo8" {
		t.Fatalf("card not revealed: pending=%q top=%v device=%q", m.pendingCardID, m.top(), m.deviceID)
	}
}

// A fresh install starts on "Only connected"; the whole list is a click away.
func TestFreshInstallListsOnlyConnected(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if got := initialModel().ui.Listed; got != listedConnected {
		t.Fatalf("default listed = %q, want %q", got, listedConnected)
	}
}

// A supported card plugged in while Mixbay is open must raise one prompt,
// naming the card, and only when the profile is missing (not for updates).
func TestHotplugPromptsForMissingProfile(t *testing.T) {
	m := initialModel()
	if m.top() != scrDevices {
		t.Fatalf("test starts on screen %v", m.top())
	}
	install := hotplugMsg{ok: true, key: "rme", offers: []profiles.Offer{{
		ID: "fireface-ucx2", Display: "RME Fireface UCX II", Version: "v1.0.0", Kind: "install",
	}}}
	nm, _ := m.update(install)
	m = nm.(model)
	if m.top() != scrConfirm {
		t.Fatalf("missing profile did not prompt: top=%v", m.top())
	}
	if !strings.Contains(m.confirm.Message, "RME Fireface UCX II") {
		t.Fatalf("prompt does not name the card: %q", m.confirm.Message)
	}

	// An update offer is not an install prompt.
	m2 := initialModel()
	nm, _ = m2.update(hotplugMsg{ok: true, key: "evo", offers: []profiles.Offer{{
		ID: "evo8", Display: "Audient EVO 8", Version: "v1.0.0", Kind: "update",
	}}})
	if nm.(model).top() != scrDevices {
		t.Fatal("an update offer must not raise the install prompt")
	}
}

// The Add-interface scan and the hotplug watcher share the pactl extraction:
// only USB audio cards count.
func TestUSBEntriesFromPactlSkipsNonUSB(t *testing.T) {
	raw := []byte(`[
		{"name":"alsa_card.usb-RME_Fireface-00","properties":{"device.description":"RME Fireface UCX II","alsa.card_name":"RME Fireface UCX II (1) at usb-1"}},
		{"name":"alsa_card.pci-0000_00_1f","properties":{"device.description":"Built-in Audio","alsa.card_name":"HDA Intel"}},
		{"name":"alsa_card.usb-Generic-01","properties":{"device.description":"USB Audio"}}
	]`)
	cards, err := usbCardsFromPactl(raw)
	if err != nil {
		t.Fatal(err)
	}
	if len(cards) != 2 {
		t.Fatalf("USB cards = %d, want 2", len(cards))
	}
	if cards[0].Name != "RME Fireface UCX II" || !strings.Contains(cards[0].Match, "Fireface") {
		t.Fatalf("first card = %+v", cards[0])
	}
	if cards[1].Match != "USB Audio" {
		t.Fatalf("match must fall back to the description: %+v", cards[1])
	}
}

// R on Controls zeroes every control, puts the outputs back in stereo and
// never touches the mixer.
func TestEvoControlsResetLeavesMixer(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	if cmd := m.evoMxSetValTo("input1", "volume", -6); cmd != nil {
		cmd()
	}
	m.evo.sub = 1
	if cmd := m.evoSetVal(-40); cmd != nil {
		cmd()
	}
	m.evo.outMono[0] = true
	if cmd := m.evoControlsKey("R"); cmd != nil {
		t.Fatal("R must open a confirmation first")
	}
	if m.top() != scrConfirm || m.confirmAct == nil {
		t.Fatalf("R should push the confirm screen, top=%v", m.top())
	}
	if cmd := m.confirmAct(); cmd != nil {
		cmd()
	}
	if m.evo.outMono != [2]bool{} {
		t.Errorf("controls reset left outputs split: %v", m.evo.outMono)
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	if c := st.Mixer["input1"]; c.VolumeDb != -6 {
		t.Errorf("controls reset cleared the mixer: %+v", c)
	}
	for i, o := range st.Outputs {
		if o.VolumeDb != st.Spec.VolMin {
			t.Errorf("controls reset left output %d at %v dB, want %v", i+1, o.VolumeDb, st.Spec.VolMin)
		}
	}
	for i, in := range st.Inputs {
		if in.GainDb != 0 {
			t.Errorf("controls reset left input %d at %v dB, want 0", i+1, in.GainDb)
		}
	}
}

// The Controls footer must advertise both resets, like the Mixer footer does.
func TestEvoControlsHelpShowsResets(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	plain := stripANSI(m.View())
	for _, want := range []string{"r reset", "R all"} {
		if !strings.Contains(plain, want) {
			t.Fatalf("controls legend missing %q", want)
		}
	}
}

// r resets only the value under the cursor, leaving the other channel alone.
func TestEvoControlsLowercaseResetsOneValue(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evo.sub = 1
	m.evo.cursor = 1
	if cmd := m.evoSetVal(-20); cmd != nil {
		cmd()
	}
	m.evo.cursor = 0
	if cmd := m.evoSetVal(-40); cmd != nil {
		cmd()
	}
	if cmd := m.evoControlsKey("r"); cmd != nil {
		cmd()
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	if st.Outputs[0].VolumeDb != st.Spec.VolMin {
		t.Errorf("r left the selected output at %v dB, want %v", st.Outputs[0].VolumeDb, st.Spec.VolMin)
	}
	if st.Outputs[1].VolumeDb != -20 {
		t.Errorf("r touched the other output: %v dB", st.Outputs[1].VolumeDb)
	}
}

// R on Mixer resumes only the Artist Mix bus when it is on, and both linked
// buses when it is off.
func TestEvoMixerResetScopeFollowsArtistMix(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	if cmd := m.evoMxSetValTo("input1", "volume", -6); cmd != nil {
		cmd()
	}
	m.evo.mixBus = 1
	if cmd := m.evoMxSetValTo("input1", "volume", -9); cmd != nil {
		cmd()
	}
	m.evo.artistMix = true
	if cmd := m.evoResetMixer(); cmd != nil {
		cmd()
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	if c := st.Mixer["input1@1"]; c.VolumeDb != -128 {
		t.Errorf("active bus not reset: %+v", c)
	}
	if c := st.Mixer["input1"]; c.VolumeDb != -6 {
		t.Errorf("inactive bus was reset: %+v", c)
	}
	if c := st.Mixer["output1_2@1"]; c.VolumeDb != -128 {
		t.Errorf("active bus default route = %+v, want silence", c)
	}

	m.evo.artistMix = false
	if cmd := m.evoResetMixer(); cmd != nil {
		cmd()
	}
	d, _ = drivers.Open(drivers.DevEVO8)
	st, _ = d.Status()
	if c := st.Mixer["input1"]; c.VolumeDb != -128 {
		t.Errorf("linked reset left bus 0 alone: %+v", c)
	}
}

// O links inputs 1|2 (only that pair) into one block and splits OUT 1|2 into
// two independent channel blocks.
func TestEvoToggleMonoStereo(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	if got := m.evo.activeElements()[0].label; got != "IN 1" {
		t.Fatalf("start label = %q", got)
	}
	if cmd := m.evoControlsKey("O"); cmd != nil {
		_ = cmd // status toast tick
	}
	if !m.evo.inStereo[0] {
		t.Fatal("IN 1|2 not linked")
	}
	if got := m.evo.activeElements()[0].label; got != "IN 1|2" {
		t.Fatalf("linked label = %q", got)
	}
	if cmd := m.evoSetVal(6); cmd != nil {
		cmd()
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	if st.Inputs[0].GainDb != 6 || st.Inputs[1].GainDb != 6 {
		t.Errorf("linked inputs = %v/%v, want both 6", st.Inputs[0].GainDb, st.Inputs[1].GainDb)
	}
	if st.Inputs[2].GainDb != 0 {
		t.Errorf("O touched the other pair: %v", st.Inputs[2].GainDb)
	}

	m.evoControlsKey("l")
	if got := m.evo.activeElements()[0].label; got != "OUT 1|2" {
		t.Fatalf("output label = %q", got)
	}
	m.evoControlsKey("O")
	if !m.evo.outMono[0] {
		t.Fatal("OUT 1|2 not split")
	}
	els := m.evo.activeElements()
	if els[0].label != "OUT 1" || els[1].label != "OUT 2" || !els[0].chanOut {
		t.Fatalf("split outputs = %q, %q", els[0].label, els[1].label)
	}
	if cmd := m.evoSetVal(-10); cmd != nil {
		cmd()
	}
	d, _ = drivers.Open(drivers.DevEVO8)
	st, _ = d.Status()
	if st.OutputChannels[0].VolumeDb != -10 {
		t.Errorf("OUT 1 = %v, want -10", st.OutputChannels[0].VolumeDb)
	}
	if st.OutputChannels[1].VolumeDb != 0 {
		t.Errorf("OUT 2 moved with OUT 1: %v", st.OutputChannels[1].VolumeDb)
	}
}

// Each layout keeps its own values: linking a pair must not destroy the mono
// gains, and splitting must not destroy the stereo volume.
func TestEvoMonoStereoSettingsAreIndependent(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	read := func() drivers.Status {
		d, _ := drivers.Open(drivers.DevEVO8)
		st, _ := d.Status()
		return st
	}
	run := func(cmd tea.Cmd) {
		if cmd != nil {
			cmd()
		}
		m.status = read()
	}
	set := func(sub, cursor int, val float64) {
		m.evo.sub, m.evo.cursor = sub, cursor
		run(m.evoSetVal(val))
	}
	set(0, 0, 10)  // IN 1
	set(0, 1, 20)  // IN 2
	set(1, 0, -12) // OUT 1|2 stereo

	m.evo.sub, m.evo.cursor = 0, 0
	run(m.evoControlsKey("O")) // link IN 1|2, shared gain = IN 1
	run(m.evoSetVal(15))
	if st := read(); st.Inputs[0].GainDb != 15 || st.Inputs[1].GainDb != 15 {
		t.Fatalf("stereo inputs = %v/%v, want 15/15", st.Inputs[0].GainDb, st.Inputs[1].GainDb)
	}
	run(m.evoControlsKey("O")) // back to mono: restore per-channel gains
	if st := read(); st.Inputs[0].GainDb != 10 || st.Inputs[1].GainDb != 20 {
		t.Errorf("mono inputs restored = %v/%v, want 10/20", st.Inputs[0].GainDb, st.Inputs[1].GainDb)
	}

	m.evo.sub, m.evo.cursor = 1, 0
	run(m.evoControlsKey("O")) // split OUT 1|2
	run(m.evoSetVal(-6))
	m.evo.cursor = 1
	run(m.evoSetVal(-3))
	run(m.evoControlsKey("O")) // back to stereo: restore the pair volume
	if st := read(); st.Outputs[0].VolumeDb != -12 {
		t.Errorf("stereo volume restored = %v, want -12", st.Outputs[0].VolumeDb)
	}
	run(m.evoControlsKey("O")) // split again: per-channel values are back
	st := read()
	if st.OutputChannels[0].VolumeDb != -6 || st.OutputChannels[1].VolumeDb != -3 {
		t.Errorf("mono channels restored = %v/%v, want -6/-3", st.OutputChannels[0].VolumeDb, st.OutputChannels[1].VolumeDb)
	}
}

// A linked input block draws both capture channels, like a stereo output pair.
func TestEvoLinkedInputShowsTwoMeters(t *testing.T) {
	src, chans := evoMeterChannels(drivers.EVO8Spec, "input1_2")
	if src != meters.KeyInput || len(chans) != 2 || chans[0] != 0 || chans[1] != 1 {
		t.Fatalf("linked input meters = %q %v", src, chans)
	}
	e := evoElement{key: "input1", link: "input2"}
	if got := e.meterKey(); got != "input1_2" {
		t.Errorf("meterKey = %q", got)
	}
}

// The audio-foundation list shows the per-interface split state after the Hz,
// and the split shortcut is offered only while a split-capable card is
// highlighted. Both come from the same status payload.
func TestFoundationSplitStateAndHint(t *testing.T) {
	rate := 48000
	m := initialModel()
	m.foundation.Devices = []foundationCard{{ID: "evo8", Name: "Audient EVO 8", Version: "v1.0.0", Rate: &rate, Split: "off"}}
	m.foundation.Connections = m.foundation.Devices
	m.push(scrFoundation)
	m.syncPicker()
	m.picker = m.picker.SelectValue("card:evo8")

	c, ok := m.selectedSplitCard()
	if !ok || c.Split != "off" {
		t.Fatalf("selectedSplitCard = %+v, %v; want evo8 split off", c, ok)
	}
	if hint := m.legendLine(140); !strings.Contains(hint, "s split on/off") {
		t.Fatalf("split hint missing for split-capable card: %q", hint)
	}
	rowFound := false
	for _, it := range m.foundationItems() {
		if it.Value == "card:evo8" {
			rowFound = true
			if !strings.Contains(it.Display, "48000 Hz split off") {
				t.Fatalf("foundation row = %q, want Hz followed by split state", it.Display)
			}
		}
	}
	if !rowFound {
		t.Fatal("evo8 row missing")
	}

	// A card with no split concept must not advertise the shortcut.
	m.foundation.Devices = []foundationCard{{ID: "ugm192", Name: "ESI UGM192", Version: "v0.0.1", Rate: &rate}}
	m.foundation.Connections = m.foundation.Devices
	m.syncPicker()
	m.picker = m.picker.SelectValue("card:ugm192")
	if hint := m.legendLine(140); strings.Contains(hint, "split on/off") {
		t.Fatalf("split hint shown for card without a split: %q", hint)
	}
}

// A toast owns the reserved notification row above the shortcuts: it never
// appends a third row after the legend and never moves the body.
func TestToastSitsAboveLegend(t *testing.T) {
	m := initialModel()
	m.toast, _ = m.toast.SetOK("settings saved")
	bar := m.footer(100, "note")
	lines := strings.Split(bar, "\n")
	if len(lines) != tuikit.BarRows {
		t.Fatalf("footer rows = %d, want %d: %q", len(lines), tuikit.BarRows, bar)
	}
	if !strings.Contains(lines[0], "settings saved") {
		t.Fatalf("toast not on the notification row: %q", lines[0])
	}
	if !strings.Contains(lines[1], "enter") {
		t.Fatalf("legend not below the toast: %q", lines[1])
	}
}

// The log screen is not a "press any key to dismiss" notice: `c` must reach
// Info (copy), and the shortcut legend must be on screen.
func TestInfoLogKeepsCopyAndShowsShortcuts(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.w, m.h = 90, 26
	m.info = tuikit.NewInfo("line one\nline two").SetSize(m.contentSize())
	m.push(scrInfo)

	mm, _ := m.Update(tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune("c")})
	m = mm.(model)
	if m.top() != scrInfo {
		t.Fatalf("`c` must reach Info for the clipboard, top=%v", m.top())
	}
	if !strings.Contains(m.View(), "c copy") {
		t.Errorf("the log screen must show its shortcut line")
	}
	mm, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})
	if mm.(model).top() != scrDevices {
		t.Errorf("esc must leave the log, top=%v", mm.(model).top())
	}
}

// An action-only card has no adjust keys: the legend must not advertise them.
func TestActionOnlyCardLegendHasNoControlKeys(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	m.status = demoStatus(t, drivers.DevFireface)
	m.nav = append(m.nav, scrControls)
	line := m.legendLine(120)
	for _, bad := range []string{"Tab", "adjust", "big", "save/load", "digits"} {
		if strings.Contains(line, bad) {
			t.Errorf("action-only legend advertises %q: %q", bad, line)
		}
	}
	if !strings.Contains(line, "enter/l open") {
		t.Errorf("legend = %q, want the action hint", line)
	}
}

// m on a mixer input is a RETURN mute: the send is silenced while the
// Controls page's input mute (the record path) stays untouched. It also mutes
// both linked buses when Artist Mix is off.
func TestEvoMixMuteInputIsReturnOnly(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = false // linked buses: the mute reaches both
	if cmd := m.evoMxSetValTo("input1", "volume", -6); cmd != nil {
		_ = cmd()
	}
	m.evoSelectMx(0)
	if strings.Contains(m.evoView(), "[m]") {
		t.Fatal("mute indicator shown before muting")
	}
	if cmd := m.evoKey("m"); cmd != nil {
		_ = cmd()
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	for _, key := range []string{"input1", "input1@1"} {
		if c := st.Mixer[key]; !c.Muted || c.VolumeDb != -6 {
			t.Errorf("%s = %+v, want muted at the kept -6 dB", key, c)
		}
	}
	if st.Inputs[0].Muted {
		t.Error("mixer m touched the Controls input mute")
	}
	m.status = st
	if !strings.Contains(m.evoView(), "[m]") {
		t.Fatal("muted mixer channel does not show [m]")
	}
}

// m on a PC row mutes the PC source's send, not the hardware output master:
// muting the mixer must not silence live inputs or change what Controls shows.
func TestEvoMixMutePCIsReturnOnly(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evoSelectMx(m.evo.spec.NumInputs) // PC 1|2
	if cmd := m.evoKey("m"); cmd != nil {
		_ = cmd()
	}
	d, _ := drivers.Open(drivers.DevEVO8)
	st, _ := d.Status()
	m.status = st
	if c := st.Mixer["output1_2"]; !c.Muted {
		t.Fatalf("PC 1|2 = %+v, want the return mute", c)
	}
	if st.Outputs[0].Muted {
		t.Error("mixer m muted OUT 1|2 instead of the PC send")
	}
	if !strings.Contains(m.evoView(), "[m]") {
		t.Fatal("muted PC row does not show [m]")
	}
	if cmd := m.evoKey("m"); cmd != nil {
		_ = cmd()
	}
	d, _ = drivers.Open(drivers.DevEVO8)
	st, _ = d.Status()
	if c := st.Mixer["output1_2"]; c.Muted {
		t.Error("second m did not unmute PC 1|2")
	}

	// LOOP 5|6 behaves the same way.
	m.evoSelectMx(m.evo.spec.NumInputs + m.evo.spec.NumOutPairs)
	if cmd := m.evoKey("m"); cmd != nil {
		_ = cmd()
	}
	d, _ = drivers.Open(drivers.DevEVO8)
	st, _ = d.Status()
	if c := st.Mixer["output5_6"]; !c.Muted {
		t.Errorf("LOOP row = %+v, want the return mute", c)
	}
}

// M owns the bus switch now; m must never move the mix bus.
func TestEvoMixBusSwitchMovedToShiftM(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 1)
	m.evo.artistMix = true
	m.evoSelectMx(0)
	if cmd := m.evoKey("m"); cmd != nil {
		_ = cmd()
	}
	if m.evo.mixBus != 0 {
		t.Fatalf("m switched the bus to %d", m.evo.mixBus)
	}
	m.evoKey("M")
	if m.evo.mixBus != 1 {
		t.Fatalf("M did not switch the bus: %d", m.evo.mixBus)
	}
}

// L is no longer a launch shortcut: pressing it in the load picker must not
// write a per-card opt-in or load anything.
func TestEvoLoadPickerHasNoLaunchKey(t *testing.T) {
	m := evoModel(t, drivers.DevEVO8, 0)
	m.evoKey("o")
	if cmd := m.evoKey("L"); cmd != nil {
		t.Fatal("L must not trigger a preset load")
	}
	if _, err := os.Stat(filepath.Join(m.evoConfigDir(), ".launch-preset")); !os.IsNotExist(err) {
		t.Fatalf("L wrote a launch opt-in: %v", err)
	}
}
