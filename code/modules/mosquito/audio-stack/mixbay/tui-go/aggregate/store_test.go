package aggregate

import (
	"os"
	"path/filepath"
	"testing"

	"mosquitomarchy.local/mosquitomixbay-tui/config"
)

func useStore(t *testing.T) {
	t.Helper()
	t.Setenv("MIXBAY_CONFIG_DIR", t.TempDir())
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	t.Setenv("XDG_RUNTIME_DIR", t.TempDir())
}

func TestSaveListLoadDelete(t *testing.T) {
	useStore(t)
	p := Preset{Name: "Studio pair", DisplayName: "Studio", Outputs: []Member{{Node: "card_a", Drift: true}}}
	if err := Save(p, false); err != nil {
		t.Fatal(err)
	}
	if err := Save(p, false); err == nil {
		t.Fatal("overwrite must be refused")
	}
	list, err := List()
	if err != nil || len(list) != 1 || list[0].Name != p.Name {
		t.Fatalf("list = %+v, %v", list, err)
	}
	got, err := Load(p.Name)
	if err != nil || got.DisplayName != "Studio" {
		t.Fatalf("load = %+v, %v", got, err)
	}
	if err := SetActive(p.Name); err != nil {
		t.Fatal(err)
	}
	if active, err := ActiveName(); err != nil || active != p.Name {
		t.Fatalf("active = %q, %v", active, err)
	}
	if list, err := List(); err != nil || len(list) != 1 {
		t.Fatalf("list with active.json = %+v, %v", list, err)
	}
	if err := Delete(p.Name); err == nil {
		t.Fatal("active preset must not be deleted")
	}
	if err := ClearActive(); err != nil {
		t.Fatal(err)
	}
	if err := Delete(p.Name); err != nil {
		t.Fatal(err)
	}
	if _, err := List(); err != ErrNoPresets {
		t.Fatalf("list after delete = %v", err)
	}
}

func TestLiveLockAndSessionUnlock(t *testing.T) {
	useStore(t)
	if Locked() || Unlocked() {
		t.Fatal("fresh store must be writable")
	}
	if err := SetLock(true); err != nil {
		t.Fatal(err)
	}
	if !Locked() || Unlocked() {
		t.Fatalf("lock = %v, unlock = %v", Locked(), Unlocked())
	}
	if err := EnsureWritable(); err == nil {
		t.Fatal("mutating action must be refused while locked")
	}
	if err := SetUnlocked(true); err != nil {
		t.Fatal(err)
	}
	if Locked() || !Unlocked() {
		t.Fatalf("after unlock: lock = %v, unlock = %v", Locked(), Unlocked())
	}
	if err := EnsureWritable(); err != nil {
		t.Fatal(err)
	}
	if err := SetLock(false); err != nil {
		t.Fatal(err)
	}
	if Locked() || Unlocked() {
		t.Fatal("deactivation must clear both files")
	}
}

func TestStoreUsesConfigRoot(t *testing.T) {
	useStore(t)
	if Dir() != config.Dir()+"/aggregate" {
		t.Fatalf("Dir = %q", Dir())
	}
}

func TestSetLockFailureKeepsUnlockMarker(t *testing.T) {
	useStore(t)
	if err := SetLock(true); err != nil {
		t.Fatal(err)
	}
	if err := SetUnlocked(true); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(lockPath()); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(lockPath(), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(lockPath(), "block"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := SetLock(true); err == nil {
		t.Fatal("SetLock succeeded though the lock file could not be written")
	}
	if _, err := os.Stat(unlockPath()); err != nil {
		t.Fatalf("unlock marker was dropped before the lock write failed: %v", err)
	}
}
