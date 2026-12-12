package profiles

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestIntegrationScript(t *testing.T) {
	t.Setenv("XDG_DATA_HOME", t.TempDir())
	name := "oscmix"
	dir := IntegrationDir(name)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	integ := Integration{Version: "1", Path: "integrations/" + name, Files: map[string]string{
		"setup-oscmix.sh": "sum",
		"helper.sh":       "sum",
	}}
	data, _ := json.Marshal(integ)
	if err := os.WriteFile(filepath.Join(dir, ".manifest.json"), data, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "setup-oscmix.sh"), []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	got, err := IntegrationScript(name)
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(got) != "setup-oscmix.sh" {
		t.Fatalf("picked %q", got)
	}
}

func TestIntegrationScriptRefusesUnlistedFiles(t *testing.T) {
	t.Setenv("XDG_DATA_HOME", t.TempDir())
	name := "oscmix"
	dir := IntegrationDir(name)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	integ := Integration{Version: "1", Path: "integrations/" + name, Files: map[string]string{"helper.sh": "sum"}}
	data, _ := json.Marshal(integ)
	if err := os.WriteFile(filepath.Join(dir, ".manifest.json"), data, 0o644); err != nil {
		t.Fatal(err)
	}
	// On disk but not in the signed manifest: must not be selected.
	if err := os.WriteFile(filepath.Join(dir, "setup-oscmix.sh"), []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	if _, err := IntegrationScript(name); err == nil {
		t.Fatal("selected a script absent from the manifest")
	}
	if _, err := IntegrationScript("../oscmix"); err == nil {
		t.Fatal("accepted an invalid name")
	}
}
