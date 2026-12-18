package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestCompatNameCoversOnboardingDevices(t *testing.T) {
	for _, dev := range []string{"evo8", "evo4", "ssl12", "fireface-ucx2"} {
		if compatName(dev) == "" {
			t.Errorf("%s should have an onboarding name", dev)
		}
	}
	for _, dev := range []string{"ugm192", "beta", ""} {
		if compatName(dev) != "" {
			t.Errorf("%s must not trigger onboarding", dev)
		}
	}
}

func TestCompatPromptAsksOncePerSession(t *testing.T) {
	m := initialModel()
	if cmd := m.compatPrompt("evo8"); cmd == nil {
		t.Fatal("first open should ask")
	}
	if cmd := m.compatPrompt("evo8"); cmd != nil {
		t.Fatal("second open in the same session must not ask again")
	}
}

func TestCompatNeedsPushesConfirm(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrDevices, scrControls}
	m.deviceID = "evo8"
	next, _ := m.Update(compatNeedsMsg{dev: "evo8", items: []string{"udev rule"}})
	if got := next.(model).top(); got != scrConfirm {
		t.Fatalf("screen = %v, want scrConfirm", got)
	}
}

func TestCompatNeedsIgnoresEmptyOrOtherDevice(t *testing.T) {
	m := initialModel()
	m.nav = []screen{scrDevices, scrControls}
	m.deviceID = "evo8"
	next, _ := m.Update(compatNeedsMsg{dev: "evo4", items: []string{"udev rule"}})
	if got := next.(model).top(); got != scrControls {
		t.Fatalf("other device: screen = %v, want scrControls", got)
	}
	next, _ = m.Update(compatNeedsMsg{dev: "evo8"})
	if got := next.(model).top(); got != scrControls {
		t.Fatalf("nothing missing: screen = %v, want scrControls", got)
	}
}

func TestCompatNeedsCmdFollowsExitCodeContract(t *testing.T) {
	dir := t.TempDir()
	bin := filepath.Join(dir, "mosquito-mixbay-compat")
	script := "#!/usr/bin/env bash\ncase \"$1:$2\" in\n" +
		"  --needs:ready) exit 0 ;;\n" +
		"  --needs:evo8) echo udev; echo levels; exit 1 ;;\n" +
		"  *) exit 2 ;;\nesac\n"
	if err := os.WriteFile(bin, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+":"+os.Getenv("PATH"))
	msg, ok := compatNeedsCmd("ready")().(compatNeedsMsg)
	if !ok || len(msg.items) != 0 {
		t.Fatalf("ready device produced %+v", msg)
	}
	msg, ok = compatNeedsCmd("evo8")().(compatNeedsMsg)
	if !ok || len(msg.items) != 2 || msg.items[0] != "udev" {
		t.Fatalf("needs output = %+v", msg)
	}
	msg, ok = compatNeedsCmd("other")().(compatNeedsMsg)
	if !ok || len(msg.items) != 0 {
		t.Fatalf("unexpected helper failure must not prompt: %+v", msg)
	}
}
