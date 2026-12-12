package main

import (
	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

var uiLaunchers = map[string]string{
	"web": "mixbay-oscmix-web",
	"gtk": "mixbay-oscmix-gtk",
	"qt":  "mixbay-oscmix-qt",
}

var defaultUILabels = map[string]string{
	"web": "Web UI",
	"gtk": "GTK mixer",
	"qt":  "Qt mixer",
}

const uiRowValue = "default-ui"

type cardUI struct {
	ID    string
	Label string
}

func uiReady(id string) bool {
	return id != "qt" || oscmixQtInstalled()
}

func cardUIs(c profiles.Card) []cardUI {
	openers := c.Openers()
	if len(openers) == 0 {
		if c.Spec.Setup != profiles.SetupOscmix {
			return nil
		}
		openers = []profiles.Opener{{ID: "web"}, {ID: "gtk"}, {ID: "qt"}}
	}
	var out []cardUI
	seen := map[string]bool{}
	for _, o := range openers {
		if _, known := uiLaunchers[o.ID]; !known || seen[o.ID] || !uiReady(o.ID) {
			continue
		}
		label := o.Label
		if label == "" {
			label = defaultUILabels[o.ID]
		}
		seen[o.ID] = true
		out = append(out, cardUI{ID: o.ID, Label: label})
	}
	return out
}

func (m model) cardUIs() []cardUI {
	c, _, err := profiles.Effective(m.deviceID)
	if err != nil {
		return nil
	}
	return cardUIs(c)
}

func chosenUI(uis []cardUI, saved string) string {
	for _, ui := range uis {
		if ui.ID == saved {
			return saved
		}
	}
	if len(uis) > 0 {
		return uis[0].ID
	}
	return ""
}

func uiLabel(uis []cardUI, id string) string {
	for _, ui := range uis {
		if ui.ID == id {
			return ui.Label
		}
	}
	return id
}

func (m *model) cycleDefaultUI(delta int) tea.Cmd {
	uis := m.cardUIs()
	if len(uis) < 2 {
		return nil
	}
	cur := 0
	saved := m.ui.DefaultUI[m.deviceID]
	for i, ui := range uis {
		if ui.ID == saved {
			cur = i
		}
	}
	next := (cur + delta + len(uis)) % len(uis)
	if m.ui.DefaultUI == nil {
		m.ui.DefaultUI = map[string]string{}
	}
	m.ui.DefaultUI[m.deviceID] = uis[next].ID
	if err := saveUIPrefs(m.ui); err != nil {
		m.toast, _ = m.toast.SetErr("Could not save the default UI: " + err.Error())
		return nil
	}
	m.syncPicker()
	return nil
}
