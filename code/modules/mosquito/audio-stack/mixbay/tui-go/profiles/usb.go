package profiles

import "strings"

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
