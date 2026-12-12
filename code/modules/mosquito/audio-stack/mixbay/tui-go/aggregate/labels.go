package aggregate

import (
	"encoding/json"
	"os"
	"path/filepath"
)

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
