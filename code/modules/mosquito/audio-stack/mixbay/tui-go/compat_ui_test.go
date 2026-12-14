package main

import "testing"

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
