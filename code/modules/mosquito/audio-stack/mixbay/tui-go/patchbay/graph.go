package patchbay

import (
	"encoding/json"
	"fmt"
	"os/exec"
	"sort"
	"strconv"
	"strings"
)

type Node struct {
	ID                 int
	Name               string
	Description        string
	Class              string
	Channels           int
	Position           []string
	Hardware           bool
	ClockName          string
	Profile            string
	Card               string
	Device             string
	CardName           string
	Nick               string
	ProfileDescription string
}

type Port struct {
	Node      string
	Name      string
	Direction string
}

type Link struct {
	OutNode string `json:"out_node"`
	OutPort string `json:"out_port"`
	InNode  string `json:"in_node"`
	InPort  string `json:"in_port"`
}

func (l Link) key() string {
	return l.OutNode + "\x00" + l.OutPort + "\x00" + l.InNode + "\x00" + l.InPort
}

type Graph struct {
	Nodes []Node
	Ports []Port
	Links []Link
}

func (g Graph) Hardware() []Node {
	var out []Node
	for _, n := range g.Nodes {
		if n.Hardware {
			out = append(out, n)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

func (g Graph) fingerprintFor(links []Link) []string {
	used := map[string]bool{}
	for _, l := range links {
		if isAggregateEndpoint(l.OutNode) || isAggregateEndpoint(l.InNode) {
			continue
		}
		if g.hardwareNode(l.OutNode) {
			used[l.OutNode] = true
		}
		if g.hardwareNode(l.InNode) {
			used[l.InNode] = true
		}
	}
	var out []string
	for _, n := range g.Hardware() {
		if used[n.Name] {
			out = append(out, fmt.Sprintf("%s|%s|%d", n.Name, n.Class, n.Channels))
		}
	}
	sort.Strings(out)
	return out
}

func (g Graph) Fingerprint() []string {
	var out []string
	for _, n := range g.Hardware() {
		out = append(out, fmt.Sprintf("%s|%s|%d", n.Name, n.Class, n.Channels))
	}
	return out
}

func (g Graph) hardwareNode(name string) bool {
	for _, n := range g.Nodes {
		if n.Name == name {
			return n.Hardware
		}
	}
	return false
}

var runCommand = func(name string, args ...string) ([]byte, error) {
	return exec.Command(name, args...).Output()
}

func Available() bool {
	_, dump := exec.LookPath("pw-dump")
	_, link := exec.LookPath("pw-link")
	return dump == nil && link == nil
}

func Snapshot() (Graph, error) {
	data, err := runCommand("pw-dump")
	if err != nil {
		return Graph{}, fmt.Errorf("pw-dump: %w", err)
	}
	return Parse(data)
}

type rawObject struct {
	ID   int    `json:"id"`
	Type string `json:"type"`
	Info struct {
		Props        map[string]any `json:"props"`
		OutputNodeID int            `json:"output-node-id"`
		OutputPortID int            `json:"output-port-id"`
		InputNodeID  int            `json:"input-node-id"`
		InputPortID  int            `json:"input-port-id"`
	} `json:"info"`
}

func rawString(m map[string]any, key string) string {
	v, ok := m[key]
	if !ok {
		return ""
	}
	switch x := v.(type) {
	case string:
		return x
	case float64:
		return strconv.Itoa(int(x))
	case bool:
		return strconv.FormatBool(x)
	}
	return ""
}

func rawInt(m map[string]any, key string) int {
	v, ok := m[key]
	if !ok {
		return 0
	}
	switch x := v.(type) {
	case float64:
		return int(x)
	case string:
		n, _ := strconv.Atoi(x)
		return n
	}
	return 0
}

func rawStrings(m map[string]any, key string) []string {
	v, ok := m[key]
	if !ok {
		return nil
	}
	switch x := v.(type) {
	case []any:
		out := make([]string, 0, len(x))
		for _, e := range x {
			if s, ok := e.(string); ok && s != "" {
				out = append(out, s)
			}
		}
		return out
	case []string:
		return append([]string(nil), x...)
	case string:
		s := strings.TrimSpace(x)
		if strings.HasPrefix(s, "[") {
			var arr []string
			if json.Unmarshal([]byte(s), &arr) == nil {
				return arr
			}
		}
		return strings.Fields(s)
	}
	return nil
}

func Parse(data []byte) (Graph, error) {
	var objs []rawObject
	if err := json.Unmarshal(data, &objs); err != nil {
		return Graph{}, fmt.Errorf("pw-dump JSON: %w", err)
	}
	g := Graph{}
	byID := map[int]Node{}
	for _, o := range objs {
		if o.Type != "PipeWire:Interface:Node" {
			continue
		}
		name := rawString(o.Info.Props, "node.name")
		if name == "" {
			continue
		}
		n := Node{
			ID:                 o.ID,
			Name:               name,
			Description:        rawString(o.Info.Props, "node.description"),
			Class:              rawString(o.Info.Props, "media.class"),
			Channels:           rawInt(o.Info.Props, "audio.channels"),
			Position:           rawStrings(o.Info.Props, "audio.position"),
			Hardware:           rawString(o.Info.Props, "api.alsa.card") != "" || rawString(o.Info.Props, "device.class") == "sound",
			ClockName:          rawString(o.Info.Props, "clock.name"),
			Profile:            rawString(o.Info.Props, "device.profile.name"),
			Card:               rawString(o.Info.Props, "alsa.card"),
			CardName:           rawString(o.Info.Props, "api.alsa.card.name"),
			Device:             rawString(o.Info.Props, "device.name"),
			Nick:               rawString(o.Info.Props, "node.nick"),
			ProfileDescription: rawString(o.Info.Props, "device.profile.description"),
		}
		g.Nodes = append(g.Nodes, n)
		byID[n.ID] = n
	}
	portNode := map[int]string{}
	portName := map[int]string{}
	for _, o := range objs {
		if o.Type != "PipeWire:Interface:Port" {
			continue
		}
		nid := rawInt(o.Info.Props, "node.id")
		n, ok := byID[nid]
		if !ok {
			continue
		}
		name := rawString(o.Info.Props, "port.name")
		dir := rawString(o.Info.Props, "port.direction")
		g.Ports = append(g.Ports, Port{Node: n.Name, Name: name, Direction: dir})
		portNode[o.ID] = n.Name
		portName[o.ID] = name
	}
	for _, o := range objs {
		if o.Type != "PipeWire:Interface:Link" {
			continue
		}
		l := Link{
			OutNode: portNode[o.Info.OutputPortID],
			OutPort: portName[o.Info.OutputPortID],
			InNode:  portNode[o.Info.InputPortID],
			InPort:  portName[o.Info.InputPortID],
		}
		if l.OutNode == "" || l.InNode == "" || l.OutPort == "" || l.InPort == "" {
			continue
		}
		g.Links = append(g.Links, l)
	}
	return g, nil
}

func sortedLinks(links []Link) []Link {
	out := append([]Link(nil), links...)
	sort.Slice(out, func(i, j int) bool { return out[i].key() < out[j].key() })
	return out
}

func isAggregateEndpoint(name string) bool {
	return strings.HasPrefix(strings.TrimSpace(name), "agg_")
}

func (g Graph) hardwareLinks() []Link {
	var out []Link
	for _, l := range g.Links {
		if isAggregateEndpoint(l.OutNode) || isAggregateEndpoint(l.InNode) {
			continue
		}
		if g.hardwareNode(l.OutNode) || g.hardwareNode(l.InNode) {
			out = append(out, l)
		}
	}
	return sortedLinks(out)
}

func (g Graph) HasLink(l Link) bool {
	key := l.key()
	for _, have := range g.Links {
		if have.key() == key {
			return true
		}
	}
	return false
}

func AddLink(l Link) error {
	_, err := runCommand("pw-link", endpoint(l.OutNode, l.OutPort), endpoint(l.InNode, l.InPort))
	return err
}

func (g Graph) hasPort(node, port, dir string) bool {
	for _, p := range g.Ports {
		if p.Node == node && p.Name == port && p.Direction == dir {
			return true
		}
	}
	return false
}

func endpoint(node, port string) string { return strings.TrimSpace(node + ":" + port) }
