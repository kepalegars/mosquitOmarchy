package profiles

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// IntegrationScript returns the setup/install script declared by the manifest
// of a fetched integration. Only files listed in the signed index count, so a
// caller deciding what to run under sudo never trusts the downloaded folder
// blindly.
func IntegrationScript(name string) (string, error) {
	if !ValidID(name) {
		return "", fmt.Errorf("invalid integration name %q", name)
	}
	data, err := os.ReadFile(filepath.Join(IntegrationDir(name), ".manifest.json"))
	if err != nil {
		return "", fmt.Errorf("%s: integration not fetched: %w", name, err)
	}
	var integ Integration
	if err := json.Unmarshal(data, &integ); err != nil {
		return "", fmt.Errorf("%s: bad manifest: %w", name, err)
	}
	cands := []string{"setup-" + name + ".sh", "install-" + name + ".sh"}
	var extra []string
	for file := range integ.Files {
		if (strings.HasPrefix(file, "setup-") || strings.HasPrefix(file, "install-")) && strings.HasSuffix(file, ".sh") {
			extra = append(extra, file)
		}
	}
	sort.Strings(extra)
	cands = append(cands, extra...)
	for _, cand := range cands {
		if _, ok := integ.Files[cand]; !ok {
			continue
		}
		path := filepath.Join(IntegrationDir(name), cand)
		if _, err := os.Stat(path); err != nil {
			continue
		}
		return path, nil
	}
	return "", fmt.Errorf("%s: no setup/install script in the integration manifest", name)
}
