package aggregate

import (
	"testing"
)

func TestDraftRoundTripAndClear(t *testing.T) {
	useStore(t)
	d := Draft{
		Picked: map[string]bool{"evo8_main_output#FL": true},
		Open:   map[string]bool{"evo8": true},
		Linked: map[string]bool{"evo8:1": true},
	}
	if err := SaveDraft(d); err != nil {
		t.Fatal(err)
	}
	got := LoadDraft()
	if !got.Picked["evo8_main_output#FL"] || !got.Open["evo8"] || !got.Linked["evo8:1"] {
		t.Fatalf("draft lost state: %+v", got)
	}
	// draft.json is state, not a recipe: List must not parse it.
	if _, err := List(); err != ErrNoPresets {
		t.Fatalf("draft leaked into the recipe list: %v", err)
	}
	if err := ClearDraft(); err != nil {
		t.Fatal(err)
	}
	if got := LoadDraft(); len(got.Picked)+len(got.Open)+len(got.Linked) != 0 {
		t.Fatalf("clear must empty the draft: %+v", got)
	}
}

func TestLabelsRoundTrip(t *testing.T) {
	useStore(t)
	labels := map[string]string{"evo8_main_output#FL": "Main L"}
	if err := SaveLabels(labels); err != nil {
		t.Fatal(err)
	}
	if got := LoadLabels(); got["evo8_main_output#FL"] != "Main L" {
		t.Fatalf("labels = %+v", got)
	}
	if _, err := List(); err != ErrNoPresets {
		t.Fatalf("labels.json leaked into the recipe list: %v", err)
	}
}
