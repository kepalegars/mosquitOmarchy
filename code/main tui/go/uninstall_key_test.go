package main

import "testing"

func TestUninstallKeyKeepsCatalogLines(t *testing.T) {
	cases := []struct{ in, want string }{
		{"reaper", "reaper"},
		{"apps:reaper", "reaper"},
		{"item:apps:reaper", "reaper"},
		{"WEB WhatsApp|https://web.whatsapp.com/|whatsapp", "WEB WhatsApp|https://web.whatsapp.com/|whatsapp"},
		{"item:webapps:WEB WhatsApp|https://web.whatsapp.com/|whatsapp", "WEB WhatsApp|https://web.whatsapp.com/|whatsapp"},
		{"webapps:WEB Schwung Manager|http://move.local:7700|schwung-manager", "WEB Schwung Manager|http://move.local:7700|schwung-manager"},
		{"item:tuis:TUI tdf-git|tdf — PDF viewer", "TUI tdf-git|tdf — PDF viewer"},
		{"item:apps:APP GIMP|gimp", "APP GIMP|gimp"},
		{"mosquitomarchy", "mosquitomarchy"},
		{"plugins:mosquitomarchy", "mosquitomarchy"},
		{"theme:rarity", "theme:rarity"},
		{"stocktheme:nord", "stocktheme:nord"},
		{"patch:reaper", "patch:reaper"},
		{"fix:hyprland-crash", "fix:hyprland-crash"},
		{"tweak:nautilus-audio", "tweak:nautilus-audio"},
		{"menu:entry", "menu:entry"},
		{"user:theme:rarity", "theme:rarity"},
		{"themes:achraf67", "achraf67"},
	}
	for _, c := range cases {
		if got := uninstallKey(c.in); got != c.want {
			t.Errorf("uninstallKey(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}
