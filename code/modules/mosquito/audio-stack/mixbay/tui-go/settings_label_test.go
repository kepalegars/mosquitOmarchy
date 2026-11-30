package main

import (
	"strings"
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func settingRow(t *testing.T, value string) tuikit.PickerItem {
	t.Helper()
	m := initialModel()
	for _, it := range m.settingsItems() {
		if it.Value == value {
			return it
		}
	}
	t.Fatalf("%s row missing from Settings", value)
	return tuikit.PickerItem{}
}

// The connection notice row took a few names while chasing the watcher
// switches; keep the one the user settled on.
func TestConnectionNoticeSettingName(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if got := settingRow(t, "notify_cards").Display; got != "Notify when an interface is connected: on" {
		t.Fatalf("connection notice row reads %q", got)
	}
}

// Detection owns every watcher notice setting. With detection off, keeping
// notices on screen is meaningless and must be greyed like the other two rows.
func TestStickyNoticeGreyedWithDetection(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	m := initialModel()
	sticky := func() tuikit.PickerItem {
		for _, it := range m.settingsItems() {
			if it.Value == "notify_sticky" {
				return it
			}
		}
		t.Fatal("notify_sticky row missing")
		return tuikit.PickerItem{}
	}
	m.ui.DetectCards = false
	if it := sticky(); !it.Disabled {
		t.Fatalf("%q must be greyed when detection is off", it.Display)
	}
	m.ui.DetectCards = true
	m.ui.WatcherMode = watcherOff
	if it := sticky(); !it.Disabled {
		t.Fatalf("%q must be greyed when the watcher is off", it.Display)
	}
	m.ui.WatcherMode = watcherAlways
	if it := sticky(); it.Disabled {
		t.Fatalf("%q must be selectable when detection and watcher are on", it.Display)
	}
}

func TestAggregateSettingsSection(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
	old := levelsGuardEnabled
	levelsGuardEnabled = func() bool { return true }
	t.Cleanup(func() { levelsGuardEnabled = old })
	m := initialModel()
	items := m.settingsItems()
	watcher, aggregateSection := -1, -1
	for i, it := range items {
		if it.Heading && it.Display == "Interface watcher" {
			watcher = i
		}
		if it.Heading && it.Display == "Aggregate devices" {
			aggregateSection = i
		}
	}
	if watcher < 0 || aggregateSection <= watcher {
		t.Fatalf("Aggregate devices section must follow Interface watcher: %d, %d", watcher, aggregateSection)
	}
	section := items[aggregateSection+1:]
	if len(section) != 2 || section[0].Value != "allow_aggregate_volume" || section[1].Value != "back" {
		t.Fatalf("aggregate section must hold only the Levels Guard row: %+v", section)
	}
	if got := section[0].Display; got != "Aggregate output volume controls: free" {
		t.Fatalf("aggregate volume row reads %q", got)
	}

	levelsGuardEnabled = func() bool { return false }
	without := settingRow(t, "allow_aggregate_volume")
	if !without.Disabled || !strings.Contains(without.Suffix, "always free without Levels Guard") ||
		!strings.Contains(without.Display, "free") {
		t.Fatalf("row must mirror the interface one without the guard: %+v", without)
	}
}

func TestDetectSettingName(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if got := settingRow(t, "detect_cards").Display; !strings.Contains(got, "interface") {
		t.Fatalf("detection row reads %q, want 'interface' in the name", got)
	}
}
