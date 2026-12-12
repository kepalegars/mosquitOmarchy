package main

import (
	"testing"

	tuikit "mosquitomarchy.local/tui-kit"
)

func handlerTestModel(t *testing.T) model {
	t.Helper()
	m := initialModel()
	m.w, m.h = 120, 40
	m.status = Status{FilePicker: "default", PluginWinHandler: "hyprland", SortMode: "vendor"}
	m.push(scrSettings)
	_ = m.enterCmd()
	m.picker = m.picker.SelectValue("toggle_plugin_handler")
	if got := m.picker.SelectedValue(); got != "toggle_plugin_handler" {
		t.Fatalf("selected value = %q, want toggle_plugin_handler", got)
	}
	return m
}

func TestPluginHandlerArrowConfirm(t *testing.T) {
	m := handlerTestModel(t)

	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("handler arrow Update returned %T, want model", next)
	}
	if got, want := mm.top(), scrPluginHandlerConfirm; got != want {
		t.Fatalf("top after handler arrow = %v, want scrPluginHandlerConfirm", got)
	}
	if got, want := mm.pendingHandlerMode, "classic"; got != want {
		t.Fatalf("pendingHandlerMode = %q, want %q", got, want)
	}
	_ = mm.View()
}

func TestPluginHandlerDwellConfirm(t *testing.T) {
	m := handlerTestModel(t)
	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm := next.(model)
	seq := mm.settingsDwellSeq

	next2, _ := mm.Update(settingsDwellMsg{row: "toggle_plugin_handler", seq: seq})
	m2, ok := next2.(model)
	if !ok {
		t.Fatalf("handler dwell Update returned %T, want model", next2)
	}
	if got, want := m2.top(), scrPluginHandlerConfirm; got != want {
		t.Fatalf("top after handler dwell = %v, want scrPluginHandlerConfirm", got)
	}
	_ = m2.View()
}

func TestPluginHandlerConfirmResult(t *testing.T) {
	t.Run("yes applies", func(t *testing.T) {
		m := handlerTestModel(t)
		next, _ := m.Update(tuikit.PickerResultMsg{Value: "toggle_plugin_handler"})
		mm, ok := next.(model)
		if !ok {
			t.Fatalf("enter Update returned %T, want model", next)
		}
		if got, want := mm.top(), scrPluginHandlerConfirm; got != want {
			t.Fatalf("top after enter = %v, want scrPluginHandlerConfirm", got)
		}
		_ = mm.View()

		next2, cmd := mm.Update(tuikit.ConfirmResultMsg{Yes: true})
		m2, ok := next2.(model)
		if !ok {
			t.Fatalf("confirm Update returned %T, want model", next2)
		}
		if got, want := m2.top(), scrSettings; got != want {
			t.Fatalf("top after confirm yes = %v, want scrSettings", got)
		}
		if !m2.loading {
			t.Fatalf("loading = false after confirm yes, want true")
		}
		_ = cmd // would run set-plugin-handler; intentionally not executed
		_ = m2.View()
	})

	t.Run("no keeps current", func(t *testing.T) {
		m := handlerTestModel(t)
		next, _ := m.Update(tuikit.PickerResultMsg{Value: "toggle_plugin_handler"})
		mm := next.(model)
		next2, cmd := mm.Update(tuikit.ConfirmResultMsg{Yes: false})
		m2, ok := next2.(model)
		if !ok {
			t.Fatalf("confirm Update returned %T, want model", next2)
		}
		if got, want := m2.top(), scrSettings; got != want {
			t.Fatalf("top after confirm no = %v, want scrSettings", got)
		}
		if m2.pendingHandlerMode != "" {
			t.Fatalf("pendingHandlerMode = %q after cancel, want empty", m2.pendingHandlerMode)
		}
		_ = cmd
	})

	t.Run("esc cancels", func(t *testing.T) {
		m := handlerTestModel(t)
		next, _ := m.Update(tuikit.PickerResultMsg{Value: "toggle_plugin_handler"})
		mm := next.(model)
		next2, _ := mm.Update(tuikit.ConfirmResultMsg{Canceled: true})
		m2, ok := next2.(model)
		if !ok {
			t.Fatalf("confirm Update returned %T, want model", next2)
		}
		if got, want := m2.top(), scrSettings; got != want {
			t.Fatalf("top after confirm esc = %v, want scrSettings", got)
		}
	})
}

func TestPluginHandlerXFromPluginList(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40
	m.status = Status{PluginWinHandler: "classic", SortMode: "vendor"}
	m.push(scrPluginList)

	next, _ := m.Update(tuikit.PickerActionMsg{Key: "x"})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("x Update returned %T, want model", next)
	}
	if got, want := mm.top(), scrPluginHandlerConfirm; got != want {
		t.Fatalf("top after x = %v, want scrPluginHandlerConfirm", got)
	}
	if got, want := mm.pendingHandlerMode, "hyprland"; got != want {
		t.Fatalf("pendingHandlerMode after x = %q, want hyprland", got)
	}
	_ = mm.View()

	next2, cmd := mm.Update(tuikit.ConfirmResultMsg{Yes: true})
	m2, ok := next2.(model)
	if !ok {
		t.Fatalf("confirm Update returned %T, want model", next2)
	}
	if got, want := m2.top(), scrPluginList; got != want {
		t.Fatalf("top after confirm = %v, want scrPluginList", got)
	}
	_ = cmd // set-plugin-handler intentionally not executed
}

func TestHandlerResultMessagesAreSafe(t *testing.T) {
	m := initialModel()
	m.w, m.h = 120, 40

	next, _ := m.Update(pluginHandlerOKMsg{handler: "classic"})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("ok result Update returned %T, want model", next)
	}
	_ = mm.View()

	next2, _ := mm.Update(handlerErrMsg{err: errAction{msg: "boom"}})
	m2, ok := next2.(model)
	if !ok {
		t.Fatalf("err result Update returned %T, want model", next2)
	}
	_ = m2.View()
}
