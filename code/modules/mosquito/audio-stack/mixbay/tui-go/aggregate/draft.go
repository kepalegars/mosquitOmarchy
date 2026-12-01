package aggregate

import (
	"encoding/json"
	"os"
	"path/filepath"
)

// Draft is the in-progress "new aggregate" view: what is ticked, which card
// folders are open, and which channel pairs are stereo-linked. It is user
// state, not a recipe, and survives a Mixbay restart until a creation is
// finished or `c` clears it.
type Draft struct {
	Picked map[string]bool `json:"picked,omitempty"`
	Open   map[string]bool `json:"open,omitempty"`
	Linked map[string]bool `json:"linked,omitempty"`
}

func draftPath() string { return filepath.Join(Dir(), "draft.json") }

// LoadDraft returns the last view. A missing or corrupt file is an empty
// draft: it must never stop the picker from opening.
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
