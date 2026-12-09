package main

import (
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

// The Extras → Web app browser list must start on the browser already in use
// and mark it, so the screen never claims a different one is current.
func TestWebappBrowserPickerMarksCurrent(t *testing.T) {
	m := model{nav: []screen{scrMain}}
	m.webappBrowsers = []WebappBrowserRec{
		{ID: "chromium.desktop", Label: "Chromium"},
		{ID: "google-chrome.desktop", Label: "Google Chrome", Current: true},
	}
	p := m.rebuildWebappBrowsers()
	if got := p.SelectedValue(); got != "google-chrome.desktop" {
		t.Fatalf("cursor starts on %q, want the current browser", got)
	}
	i := p.IndexOf("google-chrome.desktop")
	if i < 0 || p.items[i].Badge != "●" {
		t.Fatalf("current browser is not marked: %#v", p.items)
	}
}

// Enter on a browser queues the switch; Back closes the screen without acting.
func TestWebappBrowserEnterAndBack(t *testing.T) {
	m := model{nav: []screen{scrMain, scrSettings, scrWebappBrowser}}
	m.webappBrowsers = []WebappBrowserRec{{ID: "chromium.desktop", Label: "Chromium"}}

	_, cmd := m.screenPicked(tuikit.PickerResultMsg{Value: "chromium.desktop"})
	if cmd == nil {
		t.Fatal("choosing a browser did not queue the switch")
	}

	back, _ := m.screenPicked(tuikit.PickerResultMsg{Value: "back"})
	if back.top() != scrSettings {
		t.Fatalf("Back left the screen on %v", back.top())
	}
}
