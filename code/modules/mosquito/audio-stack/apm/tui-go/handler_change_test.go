package main

import (
	"strings"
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

func handlerDwell(t *testing.T, m model) model {
	t.Helper()
	next, _ := m.Update(settingsDwellMsg{row: "toggle_plugin_handler", seq: m.settingsDwellSeq})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("dwell Update returned %T, want model", next)
	}
	return mm
}

func TestPluginHandlerArrowShowsThenConfirms(t *testing.T) {
	m := handlerTestModel(t)

	next, _ := m.Update(tuikit.PickerSortMsg{Dir: 1})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("handler arrow Update returned %T, want model", next)
	}
	if got, want := mm.top(), scrSettings; got != want {
		t.Fatalf("top after handler arrow = %v, want to stay on settings until the dwell", got)
	}
	if got, want := mm.settingsPending["toggle_plugin_handler"], "classic"; got != want {
		t.Fatalf("pending handler = %q, want %q", got, want)
	}
	if got := mm.settingsItemsWithPending(); len(got) == 0 {
		t.Fatal("settings rows missing")
	}
	for _, it := range mm.settingsItemsWithPending() {
		if it.Value == "toggle_plugin_handler" && !strings.Contains(it.Display, "Classic") {
			t.Fatalf("the row did not show the pending change: %q", it.Display)
		}
	}

	m2 := handlerDwell(t, mm)
	if got, want := m2.top(), scrPluginHandlerConfirm; got != want {
		t.Fatalf("top after dwell = %v, want scrPluginHandlerConfirm", got)
	}
	if got, want := m2.pendingHandlerMode, "classic"; got != want {
		t.Fatalf("pendingHandlerMode = %q, want %q", got, want)
	}
	_ = m2.View()
}

func TestPluginHandlerEnterShowsThenConfirms(t *testing.T) {
	m := handlerTestModel(t)
	next, _ := m.Update(tuikit.PickerResultMsg{Value: "toggle_plugin_handler"})
	mm, ok := next.(model)
	if !ok {
		t.Fatalf("enter Update returned %T, want model", next)
	}
	if got, want := mm.top(), scrSettings; got != want {
		t.Fatalf("top after enter = %v, want settings until the dwell", got)
	}
	m2 := handlerDwell(t, mm)
	if got, want := m2.top(), scrPluginHandlerConfirm; got != want {
		t.Fatalf("top after dwell = %v, want scrPluginHandlerConfirm", got)
	}
}

func handlerConfirmModel(t *testing.T) model {
	t.Helper()
	next, _ := handlerTestModel(t).Update(tuikit.PickerResultMsg{Value: "toggle_plugin_handler"})
	return handlerDwell(t, next.(model))
}

func TestPluginHandlerConfirmResult(t *testing.T) {
	t.Run("yes applies", func(t *testing.T) {
		m := handlerConfirmModel(t)

		next2, cmd := m.Update(tuikit.ConfirmResultMsg{Yes: true})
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
		m := handlerConfirmModel(t)
		next2, cmd := m.Update(tuikit.ConfirmResultMsg{Yes: false})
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
		m := handlerConfirmModel(t)
		next2, _ := m.Update(tuikit.ConfirmResultMsg{Canceled: true})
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
