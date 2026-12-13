package main

import (
	"testing"

	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

func TestIsKnownCardReadsTheStore(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	known := profiles.NativeCards()
	native := []scanCard{
		{Name: "Audient EVO8", Match: "EVO8", VID: "2708", PID: "0007"},
		{Name: "Audient EVO 4", Match: "EVO4", VID: "2708", PID: "0006"},
		{Name: "Solid State Logic SSL 12", Match: "SSL 12", VID: "31e9", PID: "0005"},
		{Name: "RME Fireface UCX II", Match: "Fireface UCX II", VID: "2a39", PID: "3fff"},
		{Name: "ESI UGM192", Match: "UGM192", VID: "2573", PID: "001c"},
	}
	for _, c := range native {
		if !isKnownCard(known, c) {
			t.Errorf("%q should be known", c.Name)
		}
	}
	unknown := scanCard{Name: "PreSonus Quantum ES 4", Match: "Quantum ES 4", VID: "194f", PID: "0110"}
	if isKnownCard(known, unknown) {
		t.Error("Quantum ES 4 must stay available for the beta/reverse-engineering path")
	}
}

func TestAddInterfaceShowsNameOnly(t *testing.T) {
	m := initialModel()
	m.scanCards = []scanCard{{Name: "PreSonus Quantum ES 4", Match: "Quantum ES 4"}}
	items := m.addInterfaceItems()
	if len(items) < 2 {
		t.Fatalf("add-interface items = %+v", items)
	}
	if got := items[1].Display; got != "  PreSonus Quantum ES 4" {
		t.Fatalf("row = %q, want name only", got)
	}
}
