package profiles

import (
	"bytes"
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"mosquitomarchy.local/mosquitomixbay-tui/config"
)

//go:embed cards/*.json
var nativeFS embed.FS

var ErrNotFound = errors.New("profile not found")

type Meta struct {
	ID          string    `json:"id"`
	Display     string    `json:"display"`
	Vendor      string    `json:"vendor"`
	Version     string    `json:"version"`
	Native      bool      `json:"native"`
	Source      string    `json:"source"`
	Revision    string    `json:"revision,omitempty"`
	SHA256      string    `json:"sha256,omitempty"`
	InstalledAt time.Time `json:"installed_at,omitzero"`
}

func ConfigDir() string { return config.Dir() }

func CardsDir() string { return filepath.Join(ConfigDir(), "cards") }

func cardDir(id string) string { return filepath.Join(CardsDir(), id) }

func upstreamFile(id string) string {
	return filepath.Join(cardDir(id), "upstream", "card.json")
}

func userLayoutFile(id string) string {
	return filepath.Join(cardDir(id), "user", "layout.json")
}

func metaFile(id string) string { return filepath.Join(cardDir(id), "_meta.json") }

func removedFile(id string) string { return filepath.Join(cardDir(id), ".removed") }

func NativeCards() []Card {
	entries, _ := fs.ReadDir(nativeFS, "cards")
	var out []Card
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		data, err := nativeFS.ReadFile("cards/" + e.Name())
		if err != nil {
			continue
		}
		var c Card
		if json.Unmarshal(data, &c) == nil {
			out = append(out, c)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Spec.ID < out[j].Spec.ID })
	return out
}

func NativeCard(id string) (Card, bool) {
	for _, c := range NativeCards() {
		if c.Spec.ID == id {
			return c, true
		}
	}
	return Card{}, false
}

func IsNative(id string) bool {
	_, ok := NativeCard(id)
	return ok
}

func EnsureSeeded() {
	entries, _ := fs.ReadDir(nativeFS, "cards")
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		id := strings.TrimSuffix(e.Name(), ".json")
		if !ValidID(id) {
			continue
		}
		if id == "move" {
			continue
		}
		if _, err := os.Stat(upstreamFile(id)); err == nil {
			continue
		}
		if _, err := os.Stat(removedFile(id)); err == nil {
			continue
		}
		data, err := nativeFS.ReadFile("cards/" + e.Name())
		if err != nil {
			continue
		}
		var c Card
		if json.Unmarshal(data, &c) != nil {
			continue
		}
		if err := os.MkdirAll(filepath.Dir(upstreamFile(id)), 0o755); err != nil {
			continue
		}
		if WriteFileAtomic(upstreamFile(id), data) != nil {
			continue
		}
		_ = writeMeta(id, Meta{
			ID: id, Display: c.Spec.Display, Vendor: c.Spec.Vendor,
			Version: c.Spec.Version, Source: "preinstalled",
		})
	}
}

func InstallNative(id string) (Card, bool, error) {
	c, ok := NativeCard(id)
	if !ok {
		return Card{}, false, fmt.Errorf("no built-in profile %q", id)
	}
	was := false
	if _, err := os.Stat(upstreamFile(id)); err == nil {
		was = true
	}
	if err := os.MkdirAll(filepath.Dir(upstreamFile(id)), 0o755); err != nil {
		return Card{}, was, err
	}
	if err := WriteFileAtomic(upstreamFile(id), Encode(c)); err != nil {
		return Card{}, was, err
	}
	best := readMeta(id)
	if best.InstalledAt.IsZero() {
		best.InstalledAt = time.Now().UTC()
	}
	best.ID, best.Display, best.Vendor = id, c.Spec.Display, c.Spec.Vendor
	best.Version, best.Native, best.Source = c.Spec.Version, true, "preinstalled"
	if err := writeMeta(id, best); err != nil {
		return Card{}, was, err
	}
	_ = os.Remove(removedFile(id))
	return c, was, nil
}

func LocalCards() []Card {
	_ = MigrateLegacyBeta()
	EnsureSeeded()
	entries, err := os.ReadDir(CardsDir())
	if err != nil {
		return nil
	}
	var out []Card
	for _, e := range entries {
		id := e.Name()
		if !e.IsDir() || !ValidID(id) {
			continue
		}
		data, err := os.ReadFile(upstreamFile(id))
		if err != nil {
			continue
		}
		var c Card
		if json.Unmarshal(data, &c) == nil {
			out = append(out, c)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Spec.ID < out[j].Spec.ID })
	return out
}

func Installed() []Meta {
	var out []Meta
	for _, c := range LocalCards() {
		m := readMeta(c.Spec.ID)
		m.ID, m.Display, m.Vendor, m.Version = c.Spec.ID, c.Spec.Display, c.Spec.Vendor, c.Spec.Version
		if m.Source == "" {
			m.Source = "local"
		}
		out = append(out, m)
	}
	return out
}

func Effective(id string) (Card, Meta, error) {
	if !ValidID(id) {
		return Card{}, Meta{}, fmt.Errorf("invalid profile id %q", id)
	}
	EnsureSeeded()
	card, meta, err := baseCard(id)
	if err != nil {
		return Card{}, Meta{}, err
	}
	if data, err := os.ReadFile(userLayoutFile(id)); err == nil {
		var over map[string]any
		if json.Unmarshal(data, &over) == nil {
			merged, _ := mergeMaps(map[string]any(card.UI), over).(map[string]any)
			card.UI = merged
		}
	}
	return card, meta, nil
}

func baseCard(id string) (Card, Meta, error) {
	data, err := os.ReadFile(upstreamFile(id))
	if err != nil {
		return Card{}, Meta{}, fmt.Errorf("%w: %s", ErrNotFound, id)
	}
	var c Card
	if err := json.Unmarshal(data, &c); err != nil {
		return Card{}, Meta{}, fmt.Errorf("%s: %w", upstreamFile(id), err)
	}
	m := readMeta(id)
	m.Native, m.ID = false, id
	if m.Source == "" {
		m.Source = "repo"
	}
	return c, m, nil
}

func readMeta(id string) Meta {
	data, err := os.ReadFile(metaFile(id))
	if err != nil {
		return Meta{}
	}
	var m Meta
	_ = json.Unmarshal(data, &m)
	return m
}

func writeMeta(id string, m Meta) error {
	if err := os.MkdirAll(cardDir(id), 0o755); err != nil {
		return err
	}
	data, _ := json.MarshalIndent(m, "", "  ")
	return WriteFileAtomic(metaFile(id), append(data, '\n'))
}

func SaveUserLayout(id string, data []byte) error {
	if !ValidID(id) {
		return fmt.Errorf("invalid profile id %q", id)
	}
	if !json.Valid(data) {
		return errors.New("layout override is not valid JSON")
	}
	var obj map[string]any
	if err := json.Unmarshal(data, &obj); err != nil || obj == nil {
		return errors.New("layout override must be a JSON object")
	}
	if err := os.MkdirAll(filepath.Dir(userLayoutFile(id)), 0o755); err != nil {
		return err
	}
	return WriteFileAtomic(userLayoutFile(id), data)
}

func HasUserUI(id string) bool {
	if !ValidID(id) {
		return false
	}
	_, err := os.Stat(userLayoutFile(id))
	return err == nil
}

func UserUIBackupDir() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "share", "mosquitomixbay", "backups")
}

func BackupUserUI(id string) (string, error) {
	if !ValidID(id) {
		return "", fmt.Errorf("invalid profile id %q", id)
	}
	src := userLayoutFile(id)
	data, err := os.ReadFile(src)
	if err != nil {
		return "", err
	}
	dir := UserUIBackupDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	dest := filepath.Join(dir, id+"-"+time.Now().UTC().Format("20060102-150405.000")+".json")
	if err := WriteFileAtomic(dest, data); err != nil {
		return "", err
	}
	if err := os.Remove(src); err != nil {
		return "", err
	}
	return dest, nil
}

func Remove(id string) error {
	if !ValidID(id) {
		return fmt.Errorf("invalid profile id %q", id)
	}
	if err := os.RemoveAll(cardDir(id)); err != nil {
		return err
	}
	pruneConnectionEntry(id)
	if id == "move" {
		removeMoveHelper()
	}
	if IsNative(id) {
		if err := os.MkdirAll(cardDir(id), 0o755); err != nil {
			return err
		}
		return WriteFileAtomic(removedFile(id), []byte("removed\n"))
	}
	return nil
}

// pruneConnectionEntry keeps the detection log owned by profiles instead of
// leaving uninstall to a jq shell script. Best effort: the log is a cache the
// foundation rewrites on the next detection.
func pruneConnectionEntry(id string) {
	path := filepath.Join(ConfigDir(), "connected-interfaces.json")
	data, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var entries []json.RawMessage
	if json.Unmarshal(data, &entries) != nil {
		return
	}
	kept := entries[:0]
	for _, raw := range entries {
		var e struct {
			ID string `json:"id"`
		}
		if json.Unmarshal(raw, &e) == nil && e.ID == id {
			continue
		}
		kept = append(kept, raw)
	}
	if len(kept) == len(entries) {
		return
	}
	out, err := json.MarshalIndent(kept, "", "  ")
	if err != nil {
		return
	}
	_ = WriteFileAtomic(path, append(out, '\n'))
}

func InstallLocalCard(id, name, match string) (Card, error) {
	if !ValidID(id) {
		return Card{}, fmt.Errorf("invalid profile id %q", id)
	}
	card := Card{
		SchemaVersion: SchemaVersion,
		Spec: Spec{
			ID: id, Display: name, Vendor: "beta",
			NumInputs: 2, NumOutPairs: 1,
			GainMin: 0, GainMax: 60, VolMin: -96, VolMax: 0,
			MixerInputs: 2, MixerOutputs: 2,
			Backend: BackendALSA, Version: "beta", Beta: true,
			CardMatch: []string{match},
			Caps:      Caps{Volume: true, Mute: true},
			Description: "Beta: ALSA level 1 (volume/mute only). " +
				"Native controls and routing are not mapped yet.",
		},
		UI: map[string]any{"preset": "single-pair", "blocks": []any{"controlsSingle", "statusBar", "help"}},
	}
	data, _ := json.MarshalIndent(card, "", "  ")
	if err := os.MkdirAll(filepath.Dir(upstreamFile(id)), 0o755); err != nil {
		return Card{}, err
	}
	if err := WriteFileAtomic(upstreamFile(id), append(data, '\n')); err != nil {
		return Card{}, err
	}
	_ = os.Remove(removedFile(id))
	err := writeMeta(id, Meta{
		ID: id, Display: name, Vendor: "beta", Version: "beta",
		Source: "local", InstalledAt: time.Now().UTC(),
	})
	return card, err
}

func legacyBetaPath() string { return filepath.Join(ConfigDir(), "beta-devices.json") }

type legacyBeta struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Match string `json:"match"`
}

func MigrateLegacyBeta() error {
	data, err := os.ReadFile(legacyBetaPath())
	if err != nil {
		return nil
	}
	var list []legacyBeta
	if json.Unmarshal(data, &list) != nil {
		return nil
	}
	for _, b := range list {
		if b.ID == "" || b.Name == "" {
			continue
		}
		if _, err := os.Stat(upstreamFile(b.ID)); err == nil {
			continue
		}
		match := b.Match
		if match == "" {
			match = b.Name
		}
		if _, err := InstallLocalCard(b.ID, b.Name, match); err != nil {
			return err
		}
	}
	_ = os.Rename(legacyBetaPath(), legacyBetaPath()+".migrated")
	return nil
}

func WriteFileAtomic(path string, data []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".tmp-")
	if err != nil {
		return err
	}
	name := tmp.Name()
	defer os.Remove(name)
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Chmod(name, 0o644); err != nil {
		return err
	}
	return os.Rename(name, path)
}

func mergeMaps(base, over any) any {
	bm, bok := base.(map[string]any)
	om, ook := over.(map[string]any)
	if !bok || !ook {
		if over == nil {
			return base
		}
		return over
	}
	out := make(map[string]any, len(bm)+len(om))
	for k, v := range bm {
		out[k] = v
	}
	for k, v := range om {
		out[k] = mergeMaps(out[k], v)
	}
	return out
}

func Encode(c Card) []byte {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetIndent("", "  ")
	enc.SetEscapeHTML(false)
	_ = enc.Encode(c)
	return buf.Bytes()
}

func removeMoveHelper() {
	home, err := os.UserHomeDir()
	if err != nil {
		return
	}
	helper := filepath.Join(home, ".local", "bin", "move-audio")
	if _, err := os.Stat(helper); err == nil {
		_ = exec.Command(helper, "--release").Run()
	}
	_ = os.Remove(helper)
	state := os.Getenv("XDG_STATE_HOME")
	if state == "" {
		state = filepath.Join(home, ".local", "state")
	}
	_ = os.Remove(filepath.Join(state, "mosquitomarchy", "move-audio-state"))
}
