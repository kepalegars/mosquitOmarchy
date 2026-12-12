package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
	tuikit "mosquitomarchy.local/tui-kit"
)

type setupDoneMsg struct {
	what  string
	log   string
	err   error
	after tea.Cmd
}

func setupCmd(what string, after tea.Cmd, args ...string) tea.Cmd {
	dir := filepath.Join(profiles.ConfigDir(), "logs")
	_ = os.MkdirAll(dir, 0o755)
	log := filepath.Join(dir, setupSlug(what)+"-"+time.Now().Format("20060102-150405")+".log")
	quoted := make([]string, len(args))
	for i, a := range args {
		quoted[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
	}
	c := exec.Command("script", "-qef", "-c", strings.Join(quoted, " "), log)
	return tea.ExecProcess(c, func(err error) tea.Msg {
		return setupDoneMsg{what: what, log: log, err: err, after: after}
	})
}

func setupSlug(s string) string {
	s = strings.ToLower(s)
	s = strings.Map(func(r rune) rune {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			return r
		}
		return '-'
	}, s)
	return strings.Trim(s, "-")
}

var ansiSEQ = regexp.MustCompile(`\x1b\[[0-9;?]*[a-zA-Z]|\x1b\][^\x07]*\x07|\r`)

func readSetupLog(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return "No log captured: " + err.Error()
	}
	text := strings.TrimSpace(ansiSEQ.ReplaceAllString(string(data), ""))
	if text == "" {
		return "No log captured."
	}
	return text
}

func oscmixQtInstalled() bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return false
	}
	st, err := os.Stat(filepath.Join(home, ".local", "lib", "oscmix", "oscmix-qt.AppImage"))
	return err == nil && !st.IsDir()
}

func (m model) setupResult(msg setupDoneMsg) (model, tea.Cmd) {
	status := "Success! " + msg.what + " completed without errors."
	if msg.err != nil {
		status = msg.what + " failed (" + msg.err.Error() + ")."
	} else if msg.what == "oscmix setup" && !oscmixQtInstalled() {
		status += "\nQt UI: upstream has not published its AppImage for this release yet — use the GTK mixer, or re-run this setup once it exists."
	}
	m.confirmLog = msg.log
	m.confirm = tuikit.NewConfirm(status+"\n\nSee the full log, or close?", "Close", "See log")
	m.push(scrConfirm)
	return m, msg.after
}
