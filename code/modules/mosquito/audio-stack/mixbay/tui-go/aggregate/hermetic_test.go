package aggregate

import (
	"os"
	"testing"
)

func TestMain(m *testing.M) {
	for _, k := range []string{"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "MIXBAY_CONFIG_DIR", "MIXBAY_PROFILES_URL"} {
		_ = os.Unsetenv(k)
	}
	os.Exit(m.Run())
}
