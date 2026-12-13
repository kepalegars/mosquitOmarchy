package profiles

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestProposeDraftsACardFromCaptures(t *testing.T) {
	dir := t.TempDir()
	session := filepath.Join(dir, "20261212-101010")
	if err := os.MkdirAll(session, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(session, "meta.json"), []byte(`{"candidate_count":3}`), 0o644); err != nil {
		t.Fatal(err)
	}
	labels := map[string]any{}
	for _, label := range []string{"gain:input1", "mute:input2", "volume:output1"} {
		labels[label] = map[string]any{"session": session}
	}
	raw, err := json.Marshal(map[string]any{
		"device": map[string]any{
			"vid": 0x1df7, "pid": 0x010a,
			"manufacturer": "PreSonus", "product": "Quantum ES 4",
		},
		"labels": labels,
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "map.json"), raw, 0o644); err != nil {
		t.Fatal(err)
	}

	card, issues, err := Propose(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(Errors(issues)) > 0 {
		t.Fatalf("draft has validation errors: %v", issues)
	}
	s := card.Spec
	if s.ID != "quantum-es-4" || s.Vendor != "PreSonus" || s.Display != "Quantum ES 4" {
		t.Fatalf("identity = %+v", s)
	}
	if s.USBVID != "1df7" || s.USBPID != "010a" {
		t.Fatalf("usb = %s:%s", s.USBVID, s.USBPID)
	}
	if s.NumInputs != 2 || s.NumOutPairs != 1 {
		t.Fatalf("channels = %d in / %d out pairs", s.NumInputs, s.NumOutPairs)
	}
	if !s.Caps.Gain || !s.Caps.Mute || !s.Caps.Volume || s.Caps.Phantom {
		t.Fatalf("caps = %+v", s.Caps)
	}
	if !strings.Contains(s.Description, "gain:input1 (3 transfer(s))") {
		t.Fatalf("description = %q", s.Description)
	}
}

func TestProposeNeedsACapture(t *testing.T) {
	if _, _, err := Propose(t.TempDir()); err == nil {
		t.Fatal("an empty directory must be refused")
	}
}
