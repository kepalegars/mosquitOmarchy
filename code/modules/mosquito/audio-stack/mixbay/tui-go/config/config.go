package config

import (
	"os"
	"path/filepath"
)

func Dir() string {
	if v := os.Getenv("MIXBAY_CONFIG_DIR"); v != "" {
		return v
	}
	base := os.Getenv("XDG_CONFIG_HOME")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, ".config")
	}
	return filepath.Join(base, "mosquitomixbay")
}
