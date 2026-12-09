package profiles

import "strings"

// USB identity is the stable half of a card's identity: the kernel, Pactl and
// a profile disagree on display names ("Fireface UCX II (24060185)" versus
// "RME Fireface UCX II"), but the vendor/product pair does not change. A card
// may declare an 'x' wildcard in its product id ("3xxx") because a vendor's
// Class Compliant family shares one product range: the wildcard says "an RME
// CC card", and the name still has to pick the model.

// usbIDMatch compares a card's id pattern with the real one Pactl reports.
func usbIDMatch(pattern, id string) bool {
	pattern, id = normalizeUSBID(pattern), normalizeUSBID(id)
	if pattern == "" || id == "" || len(pattern) != len(id) {
		return false
	}
	for i := range pattern {
		if pattern[i] != 'x' && pattern[i] != id[i] {
			return false
		}
	}
	return true
}

func normalizeUSBID(s string) string {
	return strings.TrimPrefix(strings.ToLower(strings.TrimSpace(s)), "0x")
}

func usbIDExact(id string) bool { return !strings.Contains(normalizeUSBID(id), "x") }

// USBCards returns the installed and embedded cards whose USB identity
// matches. Both sources are needed: an installed card may be missing from a
// stale index, and an embedded card may not be installed yet.
func USBCards(vid, pid string) []Card {
	var out []Card
	seen := map[string]bool{}
	for _, c := range append(LocalCards(), NativeCards()...) {
		if seen[c.Spec.ID] || !usbIDMatch(c.Spec.USBVID, vid) || !usbIDMatch(c.Spec.USBPID, pid) {
			continue
		}
		seen[c.Spec.ID] = true
		out = append(out, c)
	}
	return out
}

// PickUSBCard narrows the cards sharing a USB identity by the connected name.
// An exact product id names one model, so it is enough on its own. A wildcard
// family must match the name: the longest display (vendor prefix ignored) or
// card_match contained in it wins, and ambiguity reports no match rather than
// offering another model's mixer.
func PickUSBCard(cards []Card, name string) (Card, bool) {
	if len(cards) == 1 && usbIDExact(cards[0].Spec.USBVID) && usbIDExact(cards[0].Spec.USBPID) {
		return cards[0], true
	}
	n := sameName(name)
	best, bestLen := Card{}, 0
	ambiguous := false
	for _, c := range cards {
		display := c.Spec.Display
		if v := c.Spec.Vendor; v != "" && len(display) > len(v) {
			display = strings.TrimPrefix(display, v+" ")
		}
		l := 0
		if d := sameName(display); d != "" && strings.Contains(n, d) {
			l = len(d)
		}
		for _, m := range c.Spec.CardMatch {
			// "Fireface UCX II at" is the kernel's long name; the connected
			// string may stop before the " at usb-…" tail.
			if mm := sameName(strings.TrimSuffix(m, " at")); mm != "" && strings.Contains(n, mm) && len(mm) > l {
				l = len(mm)
			}
		}
		switch {
		case l == 0:
		case l > bestLen:
			best, bestLen, ambiguous = c, l, false
		case l == bestLen:
			ambiguous = true
		}
	}
	if bestLen == 0 || ambiguous {
		return Card{}, false
	}
	return best, true
}
