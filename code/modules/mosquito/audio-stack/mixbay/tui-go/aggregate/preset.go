package aggregate

import (
	"errors"
	"fmt"
	"sort"
	"strings"

	"mosquitomarchy.local/mosquitomixbay-tui/patchbay"
)

var ErrNoPresets = errors.New("no aggregate presets")

type Member struct {
	Node     string   `json:"node"`
	Class    string   `json:"class,omitempty"`
	Profile  string   `json:"profile,omitempty"`
	Card     string   `json:"card,omitempty"`
	Device   string   `json:"device,omitempty"`
	Channels []string `json:"channels,omitempty"`
	Label    string   `json:"label,omitempty"`
	Drift    bool     `json:"drift"`
	Quality  int      `json:"quality,omitempty"`
	Latency  int      `json:"latency,omitempty"`
}

type Preset struct {
	SchemaVersion int      `json:"schema_version"`
	Name          string   `json:"name"`
	DisplayName   string   `json:"display_name,omitempty"`
	Rate          int      `json:"rate,omitempty"`
	Master        string   `json:"master,omitempty"`
	Outputs       []Member `json:"outputs,omitempty"`
	Inputs        []Member `json:"inputs,omitempty"`
	Fingerprint   []string `json:"fingerprint,omitempty"`
}

func (p Preset) SinkName() string   { return "agg_" + slug(p.Name) }
func (p Preset) SourceName() string { return "agg_" + slug(p.Name) + "_in" }

func slug(name string) string {
	var b strings.Builder
	prevDash := false
	for _, r := range strings.ToLower(name) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
			prevDash = false
		default:
			if !prevDash && b.Len() > 0 {
				b.WriteByte('_')
				prevDash = true
			}
		}
	}
	s := strings.Trim(b.String(), "_")
	if s == "" {
		return "device"
	}
	return s
}

func validName(name string) error {
	if name == "" || name == "." || name == ".." || strings.ContainsAny(name, `/\`) {
		return fmt.Errorf("invalid aggregate name")
	}
	if strings.HasPrefix(strings.ToLower(name), "agg_") {
		return fmt.Errorf("aggregate name must not start with agg_")
	}
	return nil
}

type Selection struct {
	Node     string
	Channels []string
}

func (p Preset) Validate() error {
	if err := validName(p.Name); err != nil {
		return err
	}
	if len(p.Outputs) == 0 && len(p.Inputs) == 0 {
		return fmt.Errorf("no members")
	}
	seen := map[string]bool{}
	whole := map[string]bool{}
	chans := map[string]bool{}
	for _, group := range [][]Member{p.Outputs, p.Inputs} {
		for _, m := range group {
			if m.Node == "" {
				return fmt.Errorf("member without a node name")
			}
			if strings.HasPrefix(m.Node, "agg_") || strings.Contains(m.Node, ":monitor") {
				return fmt.Errorf("an aggregate cannot contain its own monitor or another aggregate: %s", m.Node)
			}
			if isSuperwhisper(m.Node) {
				return fmt.Errorf("superwhisper endpoints cannot be aggregate members")
			}
			node := strings.ToLower(m.Node)
			key := node + "|" + strings.Join(m.Channels, ",")
			if seen[key] {
				return fmt.Errorf("member listed twice: %s", m.Node)
			}
			seen[key] = true
			if len(m.Channels) == 0 {
				if whole[node] || len(chans) > 0 && anyChannel(chans, node) {
					return fmt.Errorf("node selected twice: %s", m.Node)
				}
				whole[node] = true
				continue
			}
			if whole[node] {
				return fmt.Errorf("node selected twice: %s", m.Node)
			}
			for _, c := range m.Channels {
				ck := node + "|" + strings.ToLower(c)
				if chans[ck] {
					return fmt.Errorf("channel listed twice: %s %s", m.Node, c)
				}
				chans[ck] = true
			}
		}
	}
	return nil
}

func anyChannel(set map[string]bool, node string) bool {
	prefix := node + "|"
	for k := range set {
		if strings.HasPrefix(k, prefix) {
			return true
		}
	}
	return false
}

func MakePreset(name, display string, g patchbay.Graph, outputNodes, inputNodes []string) (Preset, error) {
	outs := make([]Selection, 0, len(outputNodes))
	for _, n := range outputNodes {
		outs = append(outs, Selection{Node: n})
	}
	ins := make([]Selection, 0, len(inputNodes))
	for _, n := range inputNodes {
		ins = append(ins, Selection{Node: n})
	}
	return MakePresetBlocks(name, display, g, outs, ins)
}

func MakePresetBlocks(name, display string, g patchbay.Graph, outputs, inputs []Selection) (Preset, error) {
	p := Preset{SchemaVersion: 1, Name: name, DisplayName: display}
	if p.DisplayName == "" {
		p.DisplayName = name
	}
	if err := validName(name); err != nil {
		return p, err
	}
	for _, s := range outputs {
		m, ok := memberFor(g, s, "Audio/Sink")
		if !ok {
			return p, fmt.Errorf("output %q is not in the PipeWire graph", s.Node)
		}
		p.Outputs = append(p.Outputs, m)
	}
	for _, s := range inputs {
		m, ok := memberFor(g, s, "Audio/Source")
		if !ok {
			return p, fmt.Errorf("input %q is not in the PipeWire graph", s.Node)
		}
		p.Inputs = append(p.Inputs, m)
	}
	if err := p.Validate(); err != nil {
		return p, err
	}
	p.Fingerprint = fingerprint(p.Outputs, p.Inputs)
	return p, nil
}

func isSuperwhisper(s string) bool {
	return strings.Contains(strings.ToLower(s), "superwhisper")
}

func memberFor(g patchbay.Graph, sel Selection, wantClass string) (Member, bool) {
	for _, n := range g.Nodes {
		if n.Name != sel.Node {
			continue
		}
		if isSuperwhisper(n.Name) || isSuperwhisper(n.Description) || isSuperwhisper(n.Nick) {
			return Member{}, false
		}
		if wantClass != "" && n.Class != wantClass {
			return Member{}, false
		}
		ch := append([]string(nil), sel.Channels...)
		if len(ch) == 0 {
			for i := 0; i < n.Channels && i < 2; i++ {
				ch = append(ch, channelName(i, n.Channels))
			}
		}
		return Member{
			Node:     n.Name,
			Class:    n.Class,
			Profile:  n.Profile,
			Card:     n.Card,
			Device:   n.Device,
			Channels: ch,
			Drift:    true,
			Quality:  4,
		}, true
	}
	return Member{}, false
}

func channelName(i, _ int) string { return []string{"FL", "FR"}[i%2] }

func fingerprint(outputs, inputs []Member) []string {
	var out []string
	for _, group := range [][]Member{outputs, inputs} {
		for _, m := range group {
			out = append(out, strings.Join([]string{m.Node, m.Class, fmt.Sprint(len(m.Channels))}, "|"))
		}
	}
	sort.Strings(out)
	return out
}

func (p Preset) Applies() bool {
	return sameList(p.Fingerprint, fingerprint(p.Outputs, p.Inputs))
}

func sameList(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
