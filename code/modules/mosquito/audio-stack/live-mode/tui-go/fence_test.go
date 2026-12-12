package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

func isolateSettings(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	return filepath.Join(dir, ".config", "live-mode", "settings")
}

func TestThePackageFenceIsOffByDefault(t *testing.T) {
	isolateSettings(t)
	if defaultSettings().FencePackages {
		t.Error("the fence defaults to ON")
	}
	if err := saveSettings(defaultSettings()); err != nil {
		t.Fatal(err)
	}
	if loadSettings().FencePackages {
		t.Error("a freshly written file turned the fence on")
	}
}

func TestAnUnknownFenceValueLeavesItOff(t *testing.T) {
	path := isolateSettings(t)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, v := range []string{"maybe", "", "1", "true", "no", "NO"} {
		if err := os.WriteFile(path, []byte("FENCE_PACKAGES=\""+v+"\"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		if loadSettings().FencePackages {
			t.Errorf("FENCE_PACKAGES=%q turned the fence ON", v)
		}
	}
	if err := os.WriteFile(path, []byte("FENCE_PACKAGES=\"yes\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if !loadSettings().FencePackages {
		t.Error(`FENCE_PACKAGES="yes" did not turn the fence on`)
	}
}

func TestTheFenceHasARowOnTheMainPage(t *testing.T) {
	m := initialModel()
	for _, it := range m.mainItems() {
		if it.Value == "fence" {
			if !strings.Contains(it.Display, "Block package installation") {
				t.Errorf("the row does not say what it does: %q", it.Display)
			}
			return
		}
	}
	t.Fatal("no fence row on the main page")
}

func TestTheFenceSurvivesAWriteAndARead(t *testing.T) {
	isolateSettings(t)
	s := defaultSettings()
	s.FencePackages = true
	if err := saveSettings(s); err != nil {
		t.Fatal(err)
	}
	if !loadSettings().FencePackages {
		t.Error("the fence did not survive a write and a read")
	}
	s.FencePackages = false
	if err := saveSettings(s); err != nil {
		t.Fatal(err)
	}
	if loadSettings().FencePackages {
		t.Error("turning the fence back off did not persist")
	}
}

func TestThermalArrowsMatchTheirDirection(t *testing.T) {
	step := func(dir int) string {
		m := initialModel()
		m.w, m.h = 120, 40
		m.settings.ThermalLimitC = 85
		m.pending = map[string]string{}
		mm, _ := m.cycleSetting(dir)
		return mm.(model).pending["thermal"]
	}
	if got := step(1); got != "90" {
		t.Errorf("right arrow gave %q, want 90 (a hotter limit)", got)
	}
	if got := step(-1); got != "80" {
		t.Errorf("left arrow gave %q, want 80 (a cooler limit)", got)
	}
}

func TestThermalStepsAreAscending(t *testing.T) {
	for i := 1; i < len(thermalSteps); i++ {
		if thermalSteps[i] <= thermalSteps[i-1] {
			t.Fatalf("thermalSteps is not ascending at %d: %v", i, thermalSteps)
		}
	}
}

func TestEverySettingRowCyclesWithTheArrows(t *testing.T) {
	settings := []string{
		"thermal", "close_apps", "routing", "theme",
		"profile_prompt", "gaps", "notifs", "fence", "guard_audio",
	}
	for _, row := range settings {
		t.Run(row, func(t *testing.T) {
			m := initialModel()
			res, _ := m.update(tea.WindowSizeMsg{Width: 120, Height: 40})
			m = res.(model)
			m.pending = map[string]string{}
			m.picker = m.picker.SelectValue(row)
			if got := m.picker.SelectedValue(); got != row {
				t.Fatalf("row %q is not on the menu (selected %q)", row, got)
			}
			out, _ := m.cycleSetting(1)
			if pending := out.(model).pending[row]; pending == "" {
				t.Errorf("right arrow on %q produced no pending value", row)
			}
			m2 := m
			m2.pending = map[string]string{}
			m2.picker = m2.picker.SelectValue(row)
			out2, _ := m2.cycleSetting(-1)
			if pending := out2.(model).pending[row]; pending == "" {
				t.Errorf("left arrow on %q produced no pending value", row)
			}
		})
	}
}
