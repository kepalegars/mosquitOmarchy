package profiles

import "testing"

func usbCard(id, display, vendor, vid, pid string, matches ...string) Card {
	return Card{Spec: Spec{
		ID: id, Display: display, Vendor: vendor,
		USBVID: vid, USBPID: pid, CardMatch: matches,
	}}
}

func TestUSBIDMatch(t *testing.T) {
	for _, c := range []struct {
		pattern, id string
		want        bool
	}{
		{"2a39", "0x2a39", true}, // Pactl prefixes the value
		{"3xxx", "3fd9", true},   // the RME CC family wildcard
		{"3xxx", "2fd9", false},
		{"0007", "0007", true},
		{"", "0007", false},
		{"3xxx", "", false},
	} {
		if got := usbIDMatch(c.pattern, c.id); got != c.want {
			t.Errorf("usbIDMatch(%q, %q) = %v, want %v", c.pattern, c.id, got, c.want)
		}
	}
}

func TestPickUSBCard(t *testing.T) {
	ucx2 := usbCard("fireface-ucx2", "RME Fireface UCX II", "RME", "2a39", "3xxx", "Fireface UCX II at")
	ufx2 := usbCard("fireface-ufx2", "RME Fireface UFX II", "RME", "2a39", "3xxx", "Fireface UFX II at")
	evo8 := usbCard("evo8", "Audient EVO 8", "Audient", "2708", "0007")

	// Pactl's model name lacks the vendor prefix and the kernel's " at usb-…".
	if c, ok := PickUSBCard([]Card{ucx2, ufx2}, "Fireface UCX II (24060185) Fireface UCX II (24060185)"); !ok || c.Spec.ID != "fireface-ucx2" {
		t.Fatalf("nested RME family = %+v %v, want fireface-ucx2", c.Spec, ok)
	}
	// A family without a name match must not guess a model.
	if c, ok := PickUSBCard([]Card{ucx2, ufx2}, "RME Class Compliant Device"); ok {
		t.Fatalf("ambiguous family guessed %+v", c.Spec)
	}
	// An exact product id identifies the card on its own.
	if c, ok := PickUSBCard([]Card{evo8}, "EVO8"); !ok || c.Spec.ID != "evo8" {
		t.Fatalf("exact id = %+v %v, want evo8", c.Spec, ok)
	}
}

func TestUSBCardsFindsEmbeddedModel(t *testing.T) {
	testHome(t)
	cards := USBCards("2a39", "3fd9")
	if len(cards) != 1 || cards[0].Spec.ID != "fireface-ucx2" {
		t.Fatalf("USBCards(2a39, 3fd9) = %+v", cards)
	}
}
