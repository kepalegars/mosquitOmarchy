package drivers

import (
	"encoding/json"
	"os"
	"path/filepath"

	"mosquitomarchy.local/mosquitomixbay-tui/config"
)

type ConnectionEntry struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Version  string `json:"version"`
	Match    string `json:"match"`
	Native   bool   `json:"native"`
	LastSeen string `json:"last_seen"`
}

func connectionFile() string {
	return filepath.Join(config.Dir(), "connected-interfaces.json")
}

func ConnectionLog() []ConnectionEntry {
	data, err := os.ReadFile(connectionFile())
	if err != nil {
		return nil
	}
	var out []ConnectionEntry
	if json.Unmarshal(data, &out) != nil {
		return nil
	}
	return out
}

func UsedIDs() map[string]bool {
	out := map[string]bool{}
	for _, e := range ConnectionLog() {
		if e.ID != "" {
			out[e.ID] = true
		}
	}
	return out
}
