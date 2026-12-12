package release

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// ParseSums reads a sha256sum(1) list. Only plain file names are accepted:
// releases are flat, and a path here would let a signed list overwrite
// arbitrary locations.
func ParseSums(body []byte) (map[string]string, error) {
	out := map[string]string{}
	for n, line := range strings.Split(string(body), "\n") {
		line = strings.TrimSuffix(line, "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) != 2 {
			return nil, fmt.Errorf("%s:%d: expected '<sha256> <file>'", SumsFile, n+1)
		}
		sum := strings.ToLower(fields[0])
		name := strings.TrimPrefix(fields[1], "*")
		if len(sum) != 64 || strings.Trim(sum, "0123456789abcdef") != "" {
			return nil, fmt.Errorf("%s:%d: invalid sha256", SumsFile, n+1)
		}
		if name == "" || name != filepath.Base(name) || strings.Contains(name, "..") {
			return nil, fmt.Errorf("%s:%d: unsafe file name %q", SumsFile, n+1, name)
		}
		if _, dup := out[name]; dup {
			return nil, fmt.Errorf("%s:%d: duplicate entry for %s", SumsFile, n+1, name)
		}
		out[name] = sum
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("%s: no entries", SumsFile)
	}
	return out, nil
}

// VerifyFile checks one file against a sha256 from a verified list.
func VerifyFile(path, want string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return err
	}
	if got := hex.EncodeToString(h.Sum(nil)); got != strings.ToLower(want) {
		return fmt.Errorf("%s: sha256 mismatch (list %s, file %s)", filepath.Base(path), want, got)
	}
	return nil
}
