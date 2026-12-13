package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
	tuikit "mosquitomarchy.local/tui-kit"
)

type scanCard struct {
	Key      string
	Name     string
	Match    string
	USB      string
	VID, PID string
}

func usbCardsFromPactl(raw []byte) ([]scanCard, error) {
	var cards []struct {
		Name       string            `json:"name"`
		Properties map[string]string `json:"properties"`
	}
	if err := json.Unmarshal(raw, &cards); err != nil {
		return nil, err
	}
	var out []scanCard
	for _, c := range cards {
		if !strings.HasPrefix(c.Name, "alsa_card.usb-") {
			continue
		}
		desc := c.Properties["device.description"]
		cardName := c.Properties["alsa.card_name"]
		if desc == "" {
			desc = cardName
		}
		if desc == "" {
			desc = c.Name
		}
		match := cardName
		if match == "" {
			match = desc
		}
		out = append(out, scanCard{
			Key: c.Name, Name: desc, Match: match,
			USB: c.Properties["device.product.name"],
			VID: strings.TrimPrefix(strings.ToLower(c.Properties["device.vendor.id"]), "0x"),
			PID: strings.TrimPrefix(strings.ToLower(c.Properties["device.product.id"]), "0x"),
		})
	}
	return out, nil
}

type scanMsg struct {
	cards []scanCard
	err   error
}

type betaAddMsg struct {
	name    string
	match   string
	usb     string
	vid     string
	pid     string
	inputs  int
	outputs int
	err     error
}

func scanCardsCmd() tea.Cmd {
	return func() tea.Msg {
		_ = exec.Command("mixbay-audio-foundation", "--track").Run()
		out, err := exec.Command("pactl", "-f", "json", "list", "cards").Output()
		if err != nil {
			return scanMsg{err: err}
		}
		all, err := usbCardsFromPactl(out)
		if err != nil {
			return scanMsg{err: err}
		}
		known := append(profiles.NativeCards(), profiles.LocalCards()...)
		var cards []scanCard
		for _, c := range all {
			if isKnownCard(known, c) {
				continue
			}
			cards = append(cards, c)
		}
		return scanMsg{cards: cards}
	}
}

func specCaps(c drivers.Caps) string {
	var out []string
	if c.Gain {
		out = append(out, "gain")
	}
	if c.Volume {
		out = append(out, "volume")
	}
	if c.Mute {
		out = append(out, "mute")
	}
	if c.Phantom {
		out = append(out, "phantom_48v")
	}
	if c.Monitor {
		out = append(out, "monitor_blend")
	}
	if len(out) == 0 {
		return "none"
	}
	return strings.Join(out, ",")
}

// isKnownCard reads the profile store (native cards + installed cards) instead
// of a hard-coded model list: a card is data.
func isKnownCard(known []profiles.Card, c scanCard) bool {
	if len(profiles.USBCards(c.VID, c.PID)) > 0 {
		return true
	}
	_, ok := profiles.PickUSBCard(known, c.Name+" "+c.Match)
	return ok
}

func betaAddCmd(name, match, usb, vid, pid string) tea.Cmd {
	return func() tea.Msg {
		dev, err := drivers.AddBetaDevice(name, match)
		return betaAddMsg{
			name: name, match: match, usb: usb, vid: vid, pid: pid,
			inputs: dev.Inputs, outputs: dev.Outputs * 2, err: err,
		}
	}
}

type hotplugMsg struct {
	ok     bool
	key    string
	offers []profiles.Offer
}

func hotplugCheckCmd() tea.Cmd {
	return func() tea.Msg {
		_ = exec.Command("mixbay-audio-foundation", "--track").Run()
		out, err := exec.Command("pactl", "-f", "json", "list", "cards").Output()
		if err != nil {
			return hotplugMsg{}
		}
		cards, err := usbCardsFromPactl(out)
		if err != nil {
			return hotplugMsg{}
		}
		var keyParts []string
		entries := make([]profiles.ConnEntry, 0, len(cards))
		for _, c := range cards {
			keyParts = append(keyParts, c.Name+"|"+c.Match)
			entries = append(entries, profiles.ConnEntry{Name: c.Name, Match: c.Match})
		}
		sort.Strings(keyParts)
		key := strings.Join(keyParts, "\n")
		if key == "" {
			return hotplugMsg{ok: true}
		}
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		offers, err := profiles.CheckUpdates(ctx, entries)
		if err != nil {
			return hotplugMsg{}
		}
		return hotplugMsg{ok: true, key: key, offers: offers}
	}
}

type cardsChangedMsg struct{ retry bool }

func cardEventCmd() tea.Cmd {
	return func() tea.Msg {
		cmd := exec.Command("pactl", "subscribe")
		stdout, err := cmd.StdoutPipe()
		if err != nil {
			return cardsChangedMsg{retry: true}
		}
		if err := cmd.Start(); err != nil {
			return cardsChangedMsg{retry: true}
		}
		defer func() {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
		}()
		sc := bufio.NewScanner(stdout)
		for sc.Scan() {
			if strings.Contains(sc.Text(), "on card") {
				return cardsChangedMsg{}
			}
		}
		return cardsChangedMsg{retry: true}
	}
}

func pendingInstallFile() string {
	return filepath.Join(profiles.ConfigDir(), "pending-install.json")
}

func pendingOpenFile() string {
	return filepath.Join(profiles.ConfigDir(), "pending-open.json")
}

func takePending(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	_ = os.Remove(path)
	var req struct {
		ID string `json:"id"`
	}
	if json.Unmarshal(data, &req) != nil {
		return ""
	}
	return req.ID
}

func takePendingInstall() string { return takePending(pendingInstallFile()) }

func takePendingOpen() string { return takePending(pendingOpenFile()) }

type installRequestMsg struct{ id string }

type cardOpenMsg struct{ id string }

var cardSignal = make(chan os.Signal, 1)

func init() { signal.Notify(cardSignal, syscall.SIGUSR1) }

type cardRequestedMsg struct{}

func cardSignalCmd() tea.Cmd {
	return func() tea.Msg {
		<-cardSignal
		return cardRequestedMsg{}
	}
}

type reverseHarnessMsg struct{ err error }

type harnessArgs struct {
	Name, Match, USB string
	VID, PID         string
	Caps             string
	Inputs, Outputs  int
	Guided           bool
}

func reverseHarnessCmd(a harnessArgs) tea.Cmd {
	path, err := exec.LookPath("mixbay-reverse")
	if err != nil {
		return func() tea.Msg {
			return reverseHarnessMsg{err: fmt.Errorf("mixbay-reverse not installed — re-run setup-mosquitomixbay.sh")}
		}
	}
	args := []string{"capture"}
	if a.Guided {
		args = append(args, "--guided")
	}
	if a.Name != "" {
		args = append(args, "--name", a.Name)
	}
	if a.Match != "" {
		args = append(args, "--match", a.Match)
	}
	if a.USB != "" {
		args = append(args, "--usb", a.USB)
	}
	if a.VID != "" && a.PID != "" {
		args = append(args, "--vid", "0x"+a.VID, "--pid", "0x"+a.PID)
	}
	if a.Caps != "" {
		args = append(args, "--caps", a.Caps)
	}
	if a.Inputs > 0 {
		args = append(args, "--inputs", strconv.Itoa(a.Inputs))
	}
	if a.Outputs > 0 {
		args = append(args, "--outputs", strconv.Itoa(a.Outputs))
	}
	c := exec.Command(path, args...)
	return tea.ExecProcess(c, func(err error) tea.Msg { return reverseHarnessMsg{err: err} })
}

func (m model) addInterfaceItems() []tuikit.PickerItem {
	items := []tuikit.PickerItem{{Display: "Connected, not native", Heading: true, Section: true}}
	for i, c := range m.scanCards {
		items = append(items, tuikit.PickerItem{
			Display: "  " + c.Name,
			Value:   fmt.Sprintf("scan:%d", i),
		})
	}
	if m.scanLoading && len(m.scanCards) == 0 {
		items = append(items, tuikit.PickerItem{Display: "  scanning…", Disabled: true})
	}
	if !m.scanLoading && len(m.scanCards) == 0 {
		items = append(items, tuikit.PickerItem{Display: "  no unsupported USB interface found", Disabled: true})
	}
	items = append(items,
		tuikit.PickerItem{Display: "Refresh", Value: "refresh"},
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
	return items
}
