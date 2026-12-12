package aggregate

import (
	"encoding/json"
	"os"
	"path/filepath"
)

type Draft struct {
	Picked map[string]bool `json:"picked,omitempty"`
	Open   map[string]bool `json:"open,omitempty"`
	Linked map[string]bool `json:"linked,omitempty"`
}

func draftPath() string { return filepath.Join(Dir(), "draft.json") }

func LoadDraft() Draft {
	var d Draft
	data, err := os.ReadFile(draftPath())
	if err != nil {
		return Draft{}
	}
	if json.Unmarshal(data, &d) != nil {
		return Draft{}
	}
	return d
}

func SaveDraft(d Draft) error {
	data, err := json.Marshal(d)
	if err != nil {
		return err
	}
	return writeAtomic(draftPath(), data)
}

func ClearDraft() error {
	err := os.Remove(draftPath())
	if os.IsNotExist(err) {
		return nil
	}
	return err
}
