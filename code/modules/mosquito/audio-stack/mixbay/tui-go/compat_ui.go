package main

import (
	"errors"
	"os/exec"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	tuikit "mosquitomarchy.local/tui-kit"
)

// compatName maps a driver ID to the onboarding helper's device IDs.
func compatName(dev string) string {
	switch dev {
	case drivers.DevEVO8:
		return "EVO 8"
	case drivers.DevEVO4:
		return "EVO 4"
	case drivers.DevSSL12:
		return "SSL 12"
	case drivers.DevFireface:
		return "Fireface UCX II"
	}
	return ""
}

type compatNeedsMsg struct {
	dev   string
	items []string
}

// compatNeedsCmd asks the onboarding helper what the interface is missing.
// --needs exits 0 when the interface is ready and 1 with the missing steps on
// stdout, so only exit code 1 produces a prompt.
func compatNeedsCmd(dev string) tea.Cmd {
	return func() tea.Msg {
		bin, err := exec.LookPath("mosquito-mixbay-compat")
		if err != nil {
			return compatNeedsMsg{dev: dev}
		}
		out, err := exec.Command(bin, "--needs", dev).Output()
		if err != nil {
			var ee *exec.ExitError
			if !errors.As(err, &ee) || ee.ExitCode() != 1 {
				return compatNeedsMsg{dev: dev}
			}
		}
		var items []string
		for _, line := range strings.Split(string(out), "\n") {
			if line = strings.TrimSpace(line); line != "" {
				items = append(items, line)
			}
		}
		return compatNeedsMsg{dev: dev, items: items}
	}
}

// compatPrompt asks once per session what a compatible interface still needs.
func (m *model) compatPrompt(dev string) tea.Cmd {
	if compatName(dev) == "" {
		return nil
	}
	if m.compatAsked == nil {
		m.compatAsked = map[string]bool{}
	}
	if m.compatAsked[dev] {
		return nil
	}
	m.compatAsked[dev] = true
	return compatNeedsCmd(dev)
}

func (m model) compatNeeds(msg compatNeedsMsg) (model, tea.Cmd) {
	if len(msg.items) == 0 || msg.dev != m.deviceID || m.top() != scrControls {
		return m, nil
	}
	name := compatName(msg.dev)
	m.confirm = tuikit.NewConfirm(name+" is connected and needs a one-time setup:\n\n    - "+
		strings.Join(msg.items, "\n    - ")+"\n\nSet it up now?", "Later", "Set up")
	m.confirmAct = func() tea.Cmd {
		return setupCmd(name+" setup", fetchStatus(msg.dev), "mosquito-mixbay-compat", "--apply", msg.dev)
	}
	m.push(scrConfirm)
	return m, nil
}
