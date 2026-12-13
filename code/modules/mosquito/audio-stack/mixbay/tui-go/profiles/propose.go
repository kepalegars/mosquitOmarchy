package profiles

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// reverseSession is the shape mixbay-reverse writes in a card's map.json.
type reverseSession struct {
	Device struct {
		VID          int    `json:"vid"`
		PID          int    `json:"pid"`
		Manufacturer string `json:"manufacturer"`
		Product      string `json:"product"`
	} `json:"device"`
	Labels map[string]struct {
		Session string `json:"session"`
	} `json:"labels"`
}

// Propose turns one mixbay-reverse card capture directory into a draft card.
// Roles and caps come from the captured labels, channel counts from the highest
// index seen. The result goes through the normal schema validation.
func Propose(dir string) (Card, []Issue, error) {
	data, err := os.ReadFile(filepath.Join(dir, "map.json"))
	if err != nil {
		return Card{}, nil, err
	}
	var m reverseSession
	if err := json.Unmarshal(data, &m); err != nil {
		return Card{}, nil, err
	}
	if len(m.Labels) == 0 {
		return Card{}, nil, fmt.Errorf("%s: no captured label", dir)
	}

	product := strings.TrimSpace(m.Device.Product)
	if product == "" {
		product = strings.TrimSpace(m.Device.Manufacturer)
	}
	if product == "" {
		return Card{}, nil, fmt.Errorf("%s: capture has no device name", dir)
	}
	vendor := strings.TrimSpace(m.Device.Manufacturer)
	if vendor == "" {
		vendor = "unknown"
	}

	ins, outs := 0, 0
	var caps Caps
	roles := make([]string, 0, len(m.Labels))
	for label, entry := range m.Labels {
		role, index := splitRole(label)
		if role == "" {
			continue
		}
		roles = append(roles, fmt.Sprintf("%s (%d transfer(s))", label, candidateCount(entry.Session)))
		switch role {
		case "gain":
			caps.Gain = true
		case "volume":
			caps.Volume = true
		case "mute":
			caps.Mute = true
		case "phantom":
			caps.Phantom = true
		case "mixer":
			caps.Mixer = true
		}
		switch {
		case strings.HasPrefix(index, "input") && role != "volume":
			if n := trailingInt(index); n > ins {
				ins = n
			}
		case strings.HasPrefix(index, "output"):
			if n := trailingInt(index); n > outs {
				outs = n
			}
		}
	}
	if ins == 0 {
		ins = 2
	}
	if outs == 0 {
		outs = 1
	}
	sort.Strings(roles)

	card := Card{
		SchemaVersion: SchemaVersion,
		Spec: Spec{
			ID:          slugify(product),
			Display:     product,
			Vendor:      vendor,
			USBVID:      fmt.Sprintf("%04x", m.Device.VID),
			USBPID:      fmt.Sprintf("%04x", m.Device.PID),
			NumInputs:   ins,
			NumOutPairs: outs,
			GainMin:     0,
			GainMax:     60,
			VolMin:      -96,
			VolMax:      0,
			Backend:     BackendALSA,
			Version:     "draft",
			Beta:        true,
			CardMatch:   []string{product},
			Caps:        caps,
			Description: "Draft from mixbay-reverse: " + strings.Join(roles, ", ") +
				". Review the roles and add the USB bindings before proposing.",
		},
		UI: map[string]any{"preset": "single-pair", "blocks": []any{"controlsSingle", "statusBar", "help"}},
	}
	return card, Validate(card), nil
}

func splitRole(label string) (role, index string) {
	parts := strings.SplitN(strings.TrimSpace(label), ":", 2)
	if len(parts) != 2 {
		return "", ""
	}
	return strings.ToLower(parts[0]), strings.ToLower(parts[1])
}

func trailingInt(s string) int {
	end := len(s)
	for end > 0 && (s[end-1] < '0' || s[end-1] > '9') {
		end--
	}
	n, _ := strconv.Atoi(s[end:])
	return n
}

func candidateCount(session string) int {
	data, err := os.ReadFile(filepath.Join(session, "meta.json"))
	if err != nil {
		return 0
	}
	var meta struct {
		Candidates int `json:"candidate_count"`
	}
	if json.Unmarshal(data, &meta) != nil {
		return 0
	}
	return meta.Candidates
}

func slugify(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		case r == ' ' || r == '-' || r == '_' || r == '/':
			b.WriteByte('-')
		}
	}
	out := strings.Trim(b.String(), "-")
	for strings.Contains(out, "--") {
		out = strings.ReplaceAll(out, "--", "-")
	}
	if out == "" {
		out = "beta-card"
	}
	return out
}
