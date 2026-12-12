package main

import (
	"strings"
	"testing"
)

func TestBothFixSwitchesAreOffered(t *testing.T) {
	for _, tc := range []struct{ auto, prompt bool }{
		{true, true}, {true, false}, {false, true}, {false, false},
	} {
		m := initialModel()
		m.status.AutoFixOn, m.status.FixPromptOn = tc.auto, tc.prompt
		var auto, prompt *string
		for _, it := range settingsItems(m.status) {
			switch it.Value {
			case "toggle_auto_fix":
				d := it.Display
				auto = &d
			case "toggle_fix_prompt":
				d := it.Display
				prompt = &d
			}
		}
		if auto == nil || prompt == nil {
			t.Fatalf("a switch is missing from Settings (%+v)", tc)
		}
		wantAuto, wantPrompt := "Off", "Off"
		if tc.auto {
			wantAuto = "On"
		}
		if tc.prompt {
			wantPrompt = "On"
		}
		if !strings.HasSuffix(*auto, wantAuto) {
			t.Errorf("auto_fix row = %q, want it to end %q", *auto, wantAuto)
		}
		if !strings.HasSuffix(*prompt, wantPrompt) {
			t.Errorf("fix_prompt row = %q, want it to end %q", *prompt, wantPrompt)
		}
	}
}

func TestFixPromptOffEndsOnTheSuccessDialog(t *testing.T) {
	m := initialModel()
	m.status.AutoFixOn = true
	m.status.FixPromptOn = false
	m.nav = []screen{scrMain, scrInstalling}
	m.installFixPlugin = "vst:vst3:/x/FabFilter/One.vst3"
	m.installFixVendor = "FabFilter"

	mm, _ := m.update(installFixesCheckMsg{
		plugin:    "vst:vst3:/x/FabFilter/One.vst3",
		vendor:    "FabFilter",
		fixPrompt: false,
		autoFix:   true,
		items:     []FixItem{{ID: "wine_gui_input", Scope: "plugin", Applied: false}},
	})
	m = mm.(model)
	if m.top() != scrRunnerSuccessConfirm {
		t.Fatalf("with the prompt off, landed on screen %d, want the success dialog(%d)", m.top(), scrRunnerSuccessConfirm)
	}
	if strings.Contains(m.confirm.View(), "Apply fixes") {
		t.Errorf("the fix question was shown even though FIX_PROMPT is off: %q", m.confirm.View())
	}
}

func TestFixPromptOnAsksAboutTheVendor(t *testing.T) {
	m := initialModel()
	m.status.AutoFixOn = true
	m.status.FixPromptOn = true
	m.nav = []screen{scrMain, scrInstalling}
	mm, _ := m.update(installFixesCheckMsg{
		plugin:     "vst:vst3:/x/FabFilter/One.vst3",
		vendor:     "FabFilter",
		fixPrompt:  true,
		autoFix:    true,
		known:      true,
		pluginName: "fabfilter one",
		items: []FixItem{
			{ID: "wine_gui_input", Scope: "plugin", Applied: false},
			{ID: "wine_tooltip", Scope: "plugin", Applied: false},
		},
	})
	m = mm.(model)
	if m.top() != scrInstallFixesConfirm {
		t.Fatalf("landed on screen %d, want the fix question(%d)", m.top(), scrInstallFixesConfirm)
	}
	mm2, _ := m.update(installFixesCheckMsg{
		plugin: "vst:vst3:/x/FabFilter/One.vst3", vendor: "FabFilter",
		fixPrompt: true, autoFix: true, known: true, pluginName: "fabfilter one",
		items: []FixItem{
			{ID: "wine_gui_input", Scope: "plugin", Applied: false, Title: "Editor input"},
			{ID: "wine_tooltip", Scope: "plugin", Applied: false, Title: "Tooltips"},
		},
	})
	view := mm2.(model).confirm.View()
	if !strings.Contains(view, "fabfilter one is part of the apm's plugin knowledge database") {
		t.Errorf("the question does not name the plugin as known: %q", view)
	}
	if !strings.Contains(view, "Back") || !strings.Contains(view, "Yes") {
		t.Errorf("the buttons are not Back / Yes: %q", view)
	}

	mm3, _ := m.update(installFixesCheckMsg{
		plugin: "vst:vst3:/x/Odd/Thing.vst3", fixPrompt: true, autoFix: true,
		known: false, pluginName: "odd thing",
		items: []FixItem{{ID: "wine_gui_input", Scope: "plugin", Applied: false, Title: "Editor input"}},
	})
	if m3 := mm3.(model); strings.Contains(m3.confirm.View(), "knowledge database") {
		t.Errorf("an unknown plugin was offered the fixes page: %q", m3.confirm.View())
	}
}

func TestAutoFixOffDoesNotWriteTheAlreadyAppliedFix(t *testing.T) {
	m := initialModel()
	m.status.AutoFixOn = false
	m.status.FixPromptOn = true
	m.status.AutoGuiInput = false
	m.nav = []screen{scrMain, scrInstalling}
	mm, cmd := m.update(installFixesCheckMsg{
		plugin:     "vst:vst3:/x/FabFilter/One.vst3",
		vendor:     "FabFilter",
		fixPrompt:  true,
		autoFix:    false,
		known:      true,
		pluginName: "fabfilter one",
		items: []FixItem{
			{ID: "wine_gui_input", Scope: "plugin", Applied: true}, // already on
			{ID: "wine_tooltip", Scope: "plugin", Applied: false},  // new
		},
	})
	m = mm.(model)
	_ = cmd
	m2, _ := m.update(afterInstallFixesMsg{carry: installFixesCheckMsg{
		plugin: "vst:vst3:/x/FabFilter/One.vst3", vendor: "FabFilter",
		fixPrompt: true, autoFix: false, known: true, pluginName: "fabfilter one",
		items: []FixItem{
			{ID: "wine_gui_input", Scope: "plugin", Applied: true},
			{ID: "wine_tooltip", Scope: "plugin", Applied: false},
		},
	}})
	if q := m2.(model); q.top() != scrInstallFixesConfirm {
		t.Errorf("the unapplied fix was not offered: screen %d", q.top())
	}
}
