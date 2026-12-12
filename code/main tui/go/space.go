package main

import (
	"fmt"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

const diskChecking = "\n\nDisk: checking…"

const notEnough = "NOT enough free space"

const spaceBananas = "a bunch of bananas"

const spaceTinyKB = 1024

func (m *model) withSpace(base, op string, keys []string) (string, tea.Cmd) {
	m.spaceSeq++
	m.spaceOp = op
	m.spaceBase = base
	m.spaceArmed = true
	m.spaceShort = false
	m.spaceBlinkOn = false
	m.spaceLineText = ""
	return base + diskChecking, fetchSpaceCmd(op, keys, m.spaceSeq)
}

func formatKiB(kb int64) string {
	switch {
	case kb >= 1024*1024:
		return fmt.Sprintf("%.1f GiB", float64(kb)/(1024*1024))
	case kb >= 1024:
		return fmt.Sprintf("%.0f MiB", float64(kb)/1024)
	default:
		return fmt.Sprintf("%d KiB", kb)
	}
}

func spaceLine(op string, r DiskRec) string {
	free := "unknown"
	if !r.FreeUnknown {
		free = formatKiB(r.FreeKB)
	}
	if op == "install" {
		need := spaceBananas
		if !r.NeedUnknown {
			need = sizePhrase(r.NeedKB)
		} else if r.NeedKB >= spaceTinyKB {
			need = "~" + formatKiB(r.NeedKB) + " and some bananas"
		}
		return fmt.Sprintf("Disk: %s free · needs %s", free, need)
	}
	freed := spaceBananas
	if !r.FreedUnknown {
		freed = sizePhrase(r.FreedKB)
	} else if r.FreedKB >= spaceTinyKB {
		freed = "~" + formatKiB(r.FreedKB) + " and some bananas"
	}
	return fmt.Sprintf("Disk: frees %s", freed)
}

func sizePhrase(kb int64) string {
	if kb < spaceTinyKB {
		return spaceBananas
	}
	return "~" + formatKiB(kb)
}

func spaceWarning(r DiskRec) bool {
	return !r.FreeUnknown && (r.NeedKB > r.FreeKB || r.TempShort)
}

func warningText(on bool) string {
	s := lipgloss.NewStyle().Foreground(lipgloss.Color("196")).Bold(true)
	if on {
		s = s.Background(lipgloss.Color("196")).Foreground(lipgloss.Color("231"))
	}
	return s.Render(notEnough)
}

func (m *model) refreshSpaceMessage() {
	if m.spaceBase == "" {
		return
	}
	msg := m.spaceBase + "\n\n" + m.spaceLineText
	if m.spaceShort {
		msg += "\n\n" + warningText(m.spaceBlinkOn)
	}
	m.pendingMsg = msg
	m.confirm.Message = msg
}

func (m *model) applySpaceMsg(msg spaceMsg) {
	if len(m.nav) == 0 || m.top() != scrConfirm || msg.seq != m.spaceSeq || m.spaceBase == "" {
		return
	}
	line := "Disk: estimate unavailable"
	if msg.err == nil {
		line = spaceLine(m.spaceOp, msg.rec)
	}
	m.spaceLineText = line
	m.spaceShort = msg.err == nil && m.spaceOp == "install" && spaceWarning(msg.rec)
	m.spaceBlinkOn = m.spaceShort
	m.refreshSpaceMessage()
}
