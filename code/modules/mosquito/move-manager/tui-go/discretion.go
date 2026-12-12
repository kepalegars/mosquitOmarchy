package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"golang.org/x/sys/unix"
)

type bitwigClosedMsg struct{ err error }

func managerInstanceBase() string {
	if h := os.Getenv("HOME"); h != "" {
		return h
	}
	return "/tmp"
}

func managerStateDir() string {
	return filepath.Join(managerInstanceBase(), ".local", "state", "mosquito-move-manager", "instances")
}

func managerPidFilePath() string {
	return filepath.Join(managerInstanceBase(), ".local", "state", "mosquito-move-manager", "manager.pid")
}

func discretionMarkerPath(pid int) string {
	return filepath.Join(managerStateDir(), fmt.Sprintf("mosquito-move-manager-%d.state", pid))
}

func writeStateMarker(pid int, mode string) {
	dir := managerStateDir()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return
	}
	path := discretionMarkerPath(pid)
	tmp := fmt.Sprintf("%s.tmp.%d", path, os.Getpid())
	if err := os.WriteFile(tmp, []byte(fmt.Sprintf("pid=%d\nmode=%s\n", pid, mode)), 0o600); err != nil {
		_ = os.Remove(tmp)
		return
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
	}
}

func writeDiscretionMarker(pid int) { writeStateMarker(pid, "discretion") }

func writeBusyMarker(pid int) { writeStateMarker(pid, "busy") }

func removeDiscretionMarker(pid int) {
	_ = os.Remove(discretionMarkerPath(pid))
}

func removeManagerPidFile() {
	_ = os.Remove(managerPidFilePath())
}

func waitBitwigClosedCmd(pid int) tea.Cmd {
	return func() tea.Msg {
		return waitBitwigClosed(pid)
	}
}

func waitBitwigClosed(pid int) bitwigClosedMsg {
	if pid <= 0 {
		return bitwigClosedMsg{}
	}
	if fd, err := unix.PidfdOpen(pid, 0); err == nil {
		defer unix.Close(fd)
		fds := []unix.PollFd{{Fd: int32(fd), Events: unix.POLLIN}}
		for {
			_, perr := unix.Poll(fds, -1)
			if perr == nil {
				return bitwigClosedMsg{}
			}
			if errors.Is(perr, unix.EINTR) {
				continue
			}
			return bitwigClosedMsg{err: perr}
		}
	}
	for {
		if err := unix.Kill(pid, 0); err != nil {
			return bitwigClosedMsg{}
		}
		time.Sleep(20 * time.Second)
	}
}

func (m model) enterDiscretion(pid int) (tea.Model, tea.Cmd) {
	m.discretion = true
	writeDiscretionMarker(os.Getpid())
	removeManagerPidFile()
	if pid <= 0 {
		removeDiscretionMarker(os.Getpid())
		m.quit = true
		return m, tea.Quit
	}
	return m, waitBitwigClosedCmd(pid)
}
