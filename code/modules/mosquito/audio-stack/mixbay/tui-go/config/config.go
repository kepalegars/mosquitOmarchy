package config

import (
	"os"
	"path/filepath"
)

func Dir() string {
	if v := os.Getenv("MIXBAY_CONFIG_DIR"); v != "" {
		return v
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".config", "mosquitomixbay")
}
