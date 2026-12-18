package aggregate

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"mosquitomarchy.local/mosquitomixbay-tui/patchbay"
)

func testPreset(t *testing.T) Preset {
	t.Helper()
	g := patchbay.Graph{Nodes: []patchbay.Node{
		{Name: "out_a", Class: "Audio/Sink"},
		{Name: "out_b", Class: "Audio/Sink"},
		{Name: "in_a", Class: "Audio/Source"},
	}}
	p, err := MakePreset("Studio pair", "Studio",
		g, []string{"out_a", "out_b"}, []string{"in_a"})
	if err != nil {
		t.Fatal(err)
	}
	p.Rate = 48000
	return p
}

func TestDropinRendersBothDirections(t *testing.T) {
	p := testPreset(t)
	got := string(dropinContent(p, 48000))
	for _, want := range []string{
		"context.modules = [",
		"libpipewire-module-combine-stream",
		`node.name = "agg_studio_pair"`,
		`node.name = "agg_studio_pair_in"`,
		"combine.mode = sink",
		"combine.mode = source",
		"resample.quality = 4",
	} {
		if !strings.Contains(got, want) {
			t.Fatalf("drop-in is missing %q:\n%s", want, got)
		}
	}
	if strings.Count(got, "libpipewire-module-combine-stream") != 2 {
		t.Fatalf("want one module per direction:\n%s", got)
	}
}

func useEngine(t *testing.T) {
	t.Helper()
	useStore(t)
	old := toggleGuard
	toggleGuard = func(bool) {}
	t.Cleanup(func() { toggleGuard = old })
}

func TestActivateWritesDropinAndState(t *testing.T) {
	useEngine(t)
	p := testPreset(t)
	restart := restartPipeWire
	wait := waitForNodes
	defer func() { restartPipeWire, waitForNodes = restart, wait }()
	restartPipeWire = func() error { return nil }
	waitForNodes = func([]string, bool) error { return nil }

	if err := Activate(p, true); err != nil {
		t.Fatal(err)
	}
	data, ok := readDropin()
	if !ok || !strings.Contains(string(data), p.SinkName()) {
		t.Fatalf("drop-in not written: %q", data)
	}
	if name, _ := ActiveName(); name != p.Name {
		t.Fatalf("active = %q, want %q", name, p.Name)
	}
	if rt, _ := readRuntime(); rt.Name != p.Name {
		t.Fatalf("runtime = %+v", rt)
	}
	if err := Deactivate(true); err != nil {
		t.Fatal(err)
	}
	if dropinExists() {
		t.Fatal("deactivate must remove the drop-in")
	}
	if name, _ := ActiveName(); name != "" {
		t.Fatalf("active after deactivate = %q", name)
	}
}

func TestActivateRollsBackWhenTheGraphDoesNotComeBack(t *testing.T) {
	useEngine(t)
	p := testPreset(t)
	restart := restartPipeWire
	wait := waitForNodes
	defer func() { restartPipeWire, waitForNodes = restart, wait }()
	calls := 0
	restartPipeWire = func() error {
		calls++
		if calls == 1 {
			return errString("pipewire restart: boom")
		}
		return nil
	}
	waitForNodes = func([]string, bool) error { return nil }

	if err := Activate(p, true); err == nil {
		t.Fatal("activation must fail when the restart fails")
	}
	if dropinExists() {
		t.Fatal("rollback must remove the generated drop-in")
	}
	if name, _ := ActiveName(); name != "" {
		t.Fatalf("rollback must clear active, got %q", name)
	}
}

func TestActivateRollsBackWhenTheNodeNeverAppears(t *testing.T) {
	useEngine(t)
	p := testPreset(t)
	restart := restartPipeWire
	wait := waitForNodes
	defer func() { restartPipeWire, waitForNodes = restart, wait }()
	restartPipeWire = func() error { return nil }
	waitForNodes = func([]string, bool) error { return errString("virtual node did not appear") }

	if err := Activate(p, true); err == nil {
		t.Fatal("activation must fail when the virtual node is missing")
	}
	if dropinExists() {
		t.Fatal("rollback must remove the generated drop-in")
	}
}

func TestRestoreRemovesStaleDropinWithoutActiveRecipe(t *testing.T) {
	useEngine(t)
	restart := restartPipeWire
	defer func() { restartPipeWire = restart }()
	restartPipeWire = func() error { return nil }
	if err := writeAtomic(dropinPath(), []byte("context.modules = [ ]\n")); err != nil {
		t.Fatal(err)
	}
	if err := Restore(); err != nil {
		t.Fatal(err)
	}
	if dropinExists() {
		t.Fatal("a drop-in with no active recipe is a phantom and must be removed")
	}
}

type errString string

func (e errString) Error() string { return string(e) }

func TestActivateRollsBackWhenRuntimeWriteFails(t *testing.T) {
	useEngine(t)
	p := testPreset(t)
	restart := restartPipeWire
	wait := waitForNodes
	defer func() { restartPipeWire, waitForNodes = restart, wait }()
	restartPipeWire = func() error { return nil }
	waitForNodes = func([]string, bool) error { return nil }
	if err := os.MkdirAll(runtimePath(), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(runtimePath(), "block"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Activate(p, true); err == nil {
		t.Fatal("activation succeeded though runtime state could not be written")
	}
	if dropinExists() {
		t.Fatal("rollback must remove the generated drop-in")
	}
	if name, _ := ActiveName(); name != "" {
		t.Fatalf("rollback must clear active, got %q", name)
	}
}
