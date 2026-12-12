package profiles

import "testing"

func TestMatchEntryRME(t *testing.T) {
	ix := Index{SchemaVersion: SchemaVersion}
	for _, d := range []string{
		"RME Fireface 802", "RME Fireface UCX", "RME Fireface UCX II",
		"RME Fireface UFX", "RME Fireface UFX II", "RME Fireface UFX III",
		"RME Fireface UFX+",
	} {
		ix.Cards = append(ix.Cards, IndexCard{ID: "id-" + d, Display: d})
	}
	cases := []struct{ name, match, want string }{
		{"RME Fireface UFX III", "Fireface UFX III", "RME Fireface UFX III"},
		{"RME Fireface UFX II", "Fireface UFX II", "RME Fireface UFX II"},
		{"RME Fireface UFX", "Fireface UFX", "RME Fireface UFX"},
		{"RME Fireface UFX+", "Fireface UFX+", "RME Fireface UFX+"},
		{"RME Fireface UCX II", "Fireface UCX II", "RME Fireface UCX II"},
		{"RME Fireface UCX", "Fireface UCX", "RME Fireface UCX"},
		{"RME Fireface 802", "Fireface 802", "RME Fireface 802"},
	}
	for _, c := range cases {
		ic, ok := matchEntry(ix, ConnEntry{Name: c.name, Match: c.match})
		if !ok || ic.Display != c.want {
			t.Errorf("%s matched %q (ok=%v), want %q", c.name, ic.Display, ok, c.want)
		}
	}
}

func TestMatchEntryCompactNames(t *testing.T) {
	ix := Index{SchemaVersion: SchemaVersion}
	for _, d := range []string{
		"Audient EVO 8", "Audient EVO 4", "ESI UGM192",
		"Solid State Logic SSL 12", "RME Fireface UCX II",
	} {
		ix.Cards = append(ix.Cards, IndexCard{ID: "id-" + d, Display: d})
	}
	cases := []struct{ name, match, want string }{
		{"EVO8", "EVO8", "Audient EVO 8"},
		{"EVO4", "EVO4", "Audient EVO 4"},
		{"UGM192", "UGM192", "ESI UGM192"},
		{"SSL12", "SSL12", "Solid State Logic SSL 12"},
		{"RME Fireface UCX II", "Fireface UCX II (1) at usb-1", "RME Fireface UCX II"},
	}
	for _, c := range cases {
		ic, ok := matchEntry(ix, ConnEntry{Name: c.name, Match: c.match})
		if !ok || ic.Display != c.want {
			t.Errorf("%s matched %q (ok=%v), want %q", c.name, ic.Display, ok, c.want)
		}
	}
}
