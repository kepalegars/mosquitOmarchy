package aggregate

import (
	"encoding/json"
	"os"
	"path/filepath"
)

// labelsPath is per-card block naming. Keys are "<node>" for a whole block or
// "<node>|<channel>" for one channel, so a name follows the card across every
// recipe instead of being retyped. Values are the short label shown in the
// picker; an empty value is deleted by the caller.
func labelsPath() string { return filepath.Join(Dir(), "labels.json") }

func LoadLabels() map[string]string {
	out := map[string]string{}
	data, err := os.ReadFile(labelsPath())
	if err != nil {
		return out
	}
	if json.Unmarshal(data, &out) != nil {
		return map[string]string{}
	}
	return out
}

func SaveLabels(labels map[string]string) error {
	data, err := json.MarshalIndent(labels, "", "  ")
	if err != nil {
		return err
	}
	return writeAtomic(labelsPath(), data)
}
