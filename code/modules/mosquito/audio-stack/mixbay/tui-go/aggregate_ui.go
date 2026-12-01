package main

import (
	"fmt"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"unicode"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"mosquitomarchy.local/mosquitomixbay-tui/aggregate"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	"mosquitomarchy.local/mosquitomixbay-tui/patchbay"
	tuikit "mosquitomarchy.local/tui-kit"
)

type aggregateView struct {
	loading bool
	err     string
	info    aggregate.Info
	presets []aggregate.Preset
	graph   patchbay.Graph
	picked  map[string]bool

	// The interface picker is a 2-column grid like the EVO controls: column 0 is
	// outputs, column 1 inputs. row is shared and clamped when switching
	// columns, and picked is shared too — one selection map for both sides.
	column int
	row    int
	// open is the folder state per card: a closed card is one row, an open one
	// lists its channel blocks. linked is the per-card stereo pair link.
	open   map[string]bool
	linked map[string]bool
	// labels holds user renames, keyed by block key; loaded from labels.json.
	labels map[string]string
	// draft is loaded once per process, so reopening the picker keeps the view.
	draftLoaded bool

	// detail is non-nil on the read-only aggregate page. It holds the picker
	// state to restore on the way out and the blocks whose interface is gone.
	detail *aggregateDetail
}

type aggregateDetail struct {
	name    string
	graph   patchbay.Graph
	picked  map[string]bool
	row     int
	column  int
	offline map[string]bool
	// labels freezes the block names saved with the recipe, so a member that
	// is offline or connected under a different nick reads the same either way.
	labels map[string]string
}

type aggregateLoadedMsg struct {
	info    aggregate.Info
	presets []aggregate.Preset
	graph   patchbay.Graph
	err     error
}

type aggregateActionMsg struct {
	what  string
	err   error
	added int
}

func loadAggregateCmd() tea.Cmd {
	return func() tea.Msg {
		info, err := aggregate.Status()
		if err != nil {
			return aggregateLoadedMsg{info: info, err: err}
		}
		presets, perr := aggregate.List()
		if perr != nil && perr != aggregate.ErrNoPresets {
			return aggregateLoadedMsg{info: info, err: perr}
		}
		var g patchbay.Graph
		if g2, gerr := patchbay.Snapshot(); gerr == nil {
			g = g2
		}
		return aggregateLoadedMsg{info: info, presets: presets, graph: g}
	}
}

func aggregateSaveCmd(name, display string, outputs, inputs []aggregate.Selection) tea.Cmd {
	return func() tea.Msg {
		if err := aggregate.EnsureWritable(); err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		g, err := patchbay.Snapshot()
		if err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		p, err := aggregate.MakePresetBlocks(name, display, g, outputs, inputs)
		if err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		stampMemberLabels(g, p.Outputs)
		stampMemberLabels(g, p.Inputs)
		if err := aggregate.Save(p, false); err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		return aggregateActionMsg{what: "save"}
	}
}

// stampMemberLabels freezes the block names the picker showed, so the recipe
// page keeps them even when a member is disconnected.
func stampMemberLabels(g patchbay.Graph, members []aggregate.Member) {
	for i := range members {
		for _, n := range g.Nodes {
			if n.Name == members[i].Node {
				members[i].Label = memberLabel(n, members[i].Channels)
				break
			}
		}
	}
}

// memberLabel names one saved member from its node and chosen channels: a
// channel block is "1" or "2", a stereo pair "1/2", a loopback "Loopback".
func memberLabel(n patchbay.Node, channels []string) string {
	blocks := nodeBlocks(n)
	var picked []string
	for _, b := range blocks {
		if len(channels) == 0 || sameChannels(b.channels, channels) || channelsInclude(channels, b.channels) {
			picked = append(picked, b.label)
		}
	}
	if len(picked) == 0 {
		return blockLabel(n)
	}
	return strings.Join(picked, "/")
}

func sameChannels(a, b []string) bool {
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

// channelsInclude reports whether every channel of block is in chosen. Whole
// blocks (no channel list) match only with sameChannels or an empty choice.
func channelsInclude(chosen, block []string) bool {
	if len(block) == 0 {
		return false
	}
	for _, c := range block {
		found := false
		for _, x := range chosen {
			if x == c {
				found = true
				break
			}
		}
		if !found {
			return false
		}
	}
	return true
}

func aggregateActivateCmd(name string) tea.Cmd {
	return func() tea.Msg {
		p, err := aggregate.Load(name)
		if err != nil {
			return aggregateActionMsg{what: "activate", err: err}
		}
		if err := aggregate.Activate(p, false); err != nil {
			return aggregateActionMsg{what: "activate", err: err}
		}
		return aggregateActionMsg{what: "activate"}
	}
}

func aggregateSimpleCmd(what string, act func() error) tea.Cmd {
	return func() tea.Msg {
		return aggregateActionMsg{what: what, err: act()}
	}
}

// panelLabel mirrors the audio panel's Model.js nodeLabel(): nickname first,
// then description, then the raw node name, with the same cosmetic cleanup.
func panelLabel(n patchbay.Node) string {
	raw := n.Nick
	if raw == "" {
		raw = n.ProfileDescription
	}
	if raw == "" {
		raw = n.Description
	}
	if raw == "" {
		raw = n.Name
	}
	s := strings.TrimSpace(raw)
	lower := strings.ToLower(s)
	for _, p := range []string{"sof-soundwire ", "sof-soundwire\t", "built-in audio ", "builtinaudio ", "built in audio "} {
		if strings.HasPrefix(lower, p) {
			s = strings.TrimSpace(s[len(p):])
			break
		}
	}
	lower = strings.ToLower(s)
	if strings.HasSuffix(lower, " output") {
		s = strings.TrimSpace(s[:len(s)-len(" output")])
	} else if strings.HasSuffix(lower, " input") {
		s = strings.TrimSpace(s[:len(s)-len(" input")])
	}
	return strings.ReplaceAll(s, "Microphones", "Microphone")
}

// isSuperwhisper keeps the dictation app's virtual endpoints out of every
// aggregate picker, regardless of how PipeWire named them.
func isSuperwhisper(n patchbay.Node) bool {
	for _, s := range []string{n.Name, n.Description, n.Nick, n.ProfileDescription} {
		if strings.Contains(strings.ToLower(s), "superwhisper") {
			return true
		}
	}
	return false
}

// isRawProNode reports the raw ALSA Pro Audio endpoint of a card. The split
// loops (evo8_main_output, evo8_mic_1_2, …) carry the same channels through
// the foundation, so the raw node is an implementation detail once they exist.
func isRawProNode(n patchbay.Node) bool {
	return strings.Contains(n.Name, ".pro-output-") || strings.Contains(n.Name, ".pro-input-")
}

// blockLabel names one selectable block without the card's long PipeWire
// description. Split loops become "1/2", "3/4" or "Loopback"; a raw Pro node,
// which is the same channels, is marked "Pro". The label comes from the NODE
// NAME only, so an offline member (no live node, hence no nick) reads exactly
// like an online one.
func blockLabel(n patchbay.Node) string {
	name := strings.ToLower(n.Name)
	if isRawProNode(n) {
		return "Pro 1/2"
	}
	switch {
	case strings.HasSuffix(name, "main_output"):
		return "1/2"
	case strings.HasSuffix(name, "output_3_4"), strings.HasSuffix(name, "mic_3_4"):
		return "3/4"
	case strings.HasSuffix(name, "mic_1_2"):
		return "1/2"
	case strings.HasSuffix(name, "loopback_output"), strings.HasSuffix(name, "loopback_capture"):
		return "Loopback"
	}
	// Any other card's split pair: foo_3_4, foo.3_4.
	if a, ok := numberedPair(name); ok {
		return strconv.Itoa(a) + "/" + strconv.Itoa(a+1)
	}
	if strings.Contains(name, "loopback") {
		return "Loopback"
	}
	return panelLabel(n)
}

var pairSuffix = regexp.MustCompile(`[._](\d+)[._](\d+)$`)

// pickBlock is one selectable channel block of a card. Channels is the
// PipeWire position list this block carries (one entry for a channel block,
// two for a whole stereo block such as a loopback). num is the display channel
// number used by the stereo link, or 0 for a whole block.
type pickBlock struct {
	node     string
	channels []string
	num      int
	label    string
}

func blockKey(node string, channels []string) string {
	if len(channels) == 0 {
		return node
	}
	return node + "#" + strings.Join(channels, ",")
}

// splitKey parses a block key back into its node and channels.
func splitKey(key string) (string, []string) {
	i := strings.LastIndex(key, "#")
	if i < 0 {
		return key, nil
	}
	node, rest := key[:i], key[i+1:]
	if rest == "" {
		return node, nil
	}
	return node, strings.Split(rest, ",")
}

// positions is a node's channel map. Split loops expose audio.position without
// audio.channels, so both are read; an unknown map falls back to the engine's
// FL/FR default.
func positions(n patchbay.Node) []string {
	if len(n.Position) > 0 {
		return append([]string(nil), n.Position...)
	}
	if n.Channels > 0 {
		out := make([]string, 0, n.Channels)
		for i := 0; i < n.Channels; i++ {
			out = append(out, []string{"FL", "FR"}[i%2])
		}
		return out
	}
	return nil
}

// channelFirst returns the first display channel number of a numbered split
// node: main_output starts at 1, foo_3_4 at 3. Zero means "not numbered".
func channelFirst(name string) int {
	name = strings.ToLower(name)
	if strings.HasSuffix(name, "main_output") || strings.HasSuffix(name, "main_input") {
		return 1
	}
	if a, ok := numberedPair(name); ok {
		return a
	}
	return 0
}

// numberedPair reads a "<a>_<b>" suffix only when b is a+1: the split loops
// are _1_2 and _3_4, while a device serial such as _57.1 must not look like
// channels 57 and 58.
func numberedPair(name string) (int, bool) {
	m := pairSuffix.FindStringSubmatch(name)
	if m == nil {
		return 0, false
	}
	a, _ := strconv.Atoi(m[1])
	b, _ := strconv.Atoi(m[2])
	if a <= 0 || b != a+1 {
		return 0, false
	}
	return a, true
}

func isLoopbackName(name string) bool {
	return strings.Contains(strings.ToLower(name), "loopback")
}

// nodeBlocks expands one PipeWire node into the blocks the folder shows. A
// numbered split loop becomes one block per channel (1, 2, 3, 4); a loopback
// stays whole; any other card keeps its single whole-node block.
//
// The engine channels stay FL/FR by position, exactly like the old whole-node
// members: the display numbers are per card, not PipeWire positions.
func nodeBlocks(n patchbay.Node) []pickBlock {
	if isLoopbackName(n.Name) {
		return []pickBlock{{node: n.Name, label: "Loopback"}}
	}
	first := channelFirst(n.Name)
	if first > 0 {
		count := len(positions(n))
		if count == 0 {
			count = 2
		}
		out := make([]pickBlock, 0, count)
		for i := 0; i < count; i++ {
			num := first + i
			out = append(out, pickBlock{
				node:     n.Name,
				channels: []string{[]string{"FL", "FR"}[i%2]},
				num:      num,
				label:    strconv.Itoa(num),
			})
		}
		return out
	}
	return []pickBlock{{node: n.Name, label: blockLabel(n)}}
}

// aggregatePresetOnline mirrors the audio foundation's online/offline column:
// every member must still be in the live graph, otherwise activation cannot
// bind that member.
func aggregatePresetOnline(p aggregate.Preset, nodes map[string]bool) bool {
	if len(p.Outputs)+len(p.Inputs) == 0 {
		return false
	}
	for _, group := range [][]aggregate.Member{p.Outputs, p.Inputs} {
		for _, mem := range group {
			if !nodes[mem.Node] {
				return false
			}
		}
	}
	return true
}

func (m model) aggregateItems() []tuikit.PickerItem {
	var items []tuikit.PickerItem
	locked := m.aggregate.info.Locked && !m.aggregate.info.Unlocked
	items = append(items, tuikit.PickerItem{Display: "Aggregate devices", Heading: true, Section: true})
	switch {
	case m.aggregate.loading:
		items = append(items, tuikit.PickerItem{Display: "  loading…", Disabled: true})
	case m.aggregate.err != "":
		items = append(items, tuikit.PickerItem{Display: "  error: " + m.aggregate.err, Disabled: true})
	default:
		if len(m.aggregate.presets) == 0 {
			items = append(items, tuikit.PickerItem{Display: "  no aggregate yet", Disabled: true})
		}
		nodes := make(map[string]bool, len(m.aggregate.graph.Nodes))
		for _, n := range m.aggregate.graph.Nodes {
			nodes[n.Name] = true
		}
		for _, p := range m.aggregate.presets {
			// Deactivated is its own state; an active recipe with a missing
			// member reads offline, and only a fully connected one is online.
			badge, offline := "[deactivated]", false
			if m.aggregate.info.Active == p.Name {
				if aggregatePresetOnline(p, nodes) {
					badge = "[■ online]"
				} else {
					badge, offline = "[offline]", true
				}
			}
			// Reuse the old status line's column widths: the badge sits where
			// "active" used to, and the counts follow it.
			prefix := fmt.Sprintf("  %-28s %-12s ", p.Name, badge)
			row := tuikit.PickerItem{
				Display:   prefix + fmt.Sprintf("%d out / %d in", len(p.Outputs), len(p.Inputs)),
				Dim:       offline,
				DimPrefix: len([]rune(prefix)),
				Value:     "aggregate:" + p.Name,
			}
			if locked {
				row.Disabled = true
				row.Suffix = "  (locked by Live Mode)"
			}
			items = append(items, row)
		}
	}
	// Raw link presets keep the same aligned columns as the profiles list.
	items = append(items, tuikit.PickerItem{Display: "PipeWire links", Heading: true, Section: true})
	for _, it := range m.patchbayItems() {
		switch it.Value {
		case "save", "refresh", "back":
			continue
		}
		if name, ok := strings.CutPrefix(it.Value, "apply:"); ok {
			state := "apply"
			if it.Disabled {
				state = "unavailable"
			}
			it.Display = fmt.Sprintf("  %-28s %-9s", name, state)
		} else if it.Value == "" && it.Disabled {
			// Status rows (No presets yet, Loading…, Error:…) belong to
			// this section, not to the page: indent them like "no
			// aggregate yet" under the heading above.
			r := []rune(it.Display)
			it.Display = "  " + string(unicode.ToLower(r[0])) + string(r[1:])
		}
		items = append(items, it)
	}
	// Creation moved to Settings → Aggregate devices; this list is only for
	// saved recipes. There is no Close row on this screen.
	return append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
}

// aggregatePickLists splits the live graph into the two columns of the
// interface picker. Both columns share the same selection map and the same row index.
func (m model) aggregatePickLists() ([]string, []string, map[string]patchbay.Node) {
	var outputs, inputs []string
	nodes := map[string]patchbay.Node{}
	// A split loop is the aggregate's real block for that pair; the raw Pro
	// node would add a second, silently overlapping 1/2 path. Hide it while
	// creating a recipe, but keep it on the detail page: an old recipe may
	// genuinely contain it, and the page must show what will be activated.
	splitCards := map[string]bool{}
	if m.aggregate.detail == nil {
		for _, n := range m.aggregate.graph.Nodes {
			if strings.HasSuffix(n.Name, "_main_output") || strings.HasSuffix(n.Name, "_mic_1_2") {
				splitCards[aggregateGroupKey(n)] = true
			}
		}
	}
	for _, n := range m.aggregate.graph.Nodes {
		if strings.HasPrefix(n.Name, "agg_") || strings.Contains(n.Name, ":monitor") || isSuperwhisper(n) {
			continue
		}
		if splitCards[aggregateGroupKey(n)] && isRawProNode(n) {
			continue
		}
		if n.Class != "Audio/Sink" && n.Class != "Audio/Source" {
			continue
		}
		nodes[n.Name] = n
		if n.Class == "Audio/Source" {
			inputs = append(inputs, n.Name)
		} else {
			outputs = append(outputs, n.Name)
		}
	}
	byLabel := func(names []string) {
		sort.Slice(names, func(i, j int) bool {
			li, lj := panelLabel(nodes[names[i]]), panelLabel(nodes[names[j]])
			if li != lj {
				return li < lj
			}
			return names[i] < names[j]
		})
	}
	byLabel(outputs)
	byLabel(inputs)
	return outputs, inputs, nodes
}

// pickEntry is one selectable cell. A folder entry is a card header (one per
// side); a block entry is one channel block or a whole loopback.
type pickEntry struct {
	key   string
	label string
	empty bool // a row where this side has no node (asymmetric card)

	// Folder header fields.
	folder  bool
	cardKey string
	side    string // "in" or "out"
	open    bool
	hasSel  bool
	total   int
	sel     int

	// Block fields.
	node     string
	channels []string
	num      int
	linked   bool
}

type aggregateGroup struct {
	key     string
	label   string
	outputs []string
	inputs  []string
	votes   map[string]int
}

func aggregateGroupKey(n patchbay.Node) string {
	lowerName := strings.ToLower(n.Name)
	blob := strings.ToLower(n.Name + " " + n.Description + " " + n.Nick + " " + n.CardName)
	// A registry match wins over the raw ALSA card name: otherwise the EVO 8
	// raw node ("EVO8") and its split loopbacks ("EVO 8") form two groups.
	for _, spec := range drivers.Registry() {
		id := strings.ReplaceAll(strings.ToLower(spec.ID), "-", "_")
		if strings.HasPrefix(lowerName, id+"_") ||
			(n.CardName != "" && strings.Contains(strings.ToLower(n.CardName), id)) ||
			strings.Contains(blob, strings.ToLower(spec.Display)) {
			return spec.ID
		}
	}
	// ALSA can expose several cards with the SAME card name (the Radeon HDMI
	// card and the ALC257 analog card are both "HD-Audio Generic"). The card
	// index keeps them apart instead of merging HDMI into the analog block.
	if n.CardName != "" {
		if n.Card != "" {
			return n.CardName + ":" + n.Card
		}
		return n.CardName
	}
	if n.Card != "" {
		return n.Card
	}
	return n.Name
}

// aggregateGroups collapses split nodes back into one row per physical card.
func (m model) aggregateGroups() []aggregateGroup {
	outputs, inputs, nodes := m.aggregatePickLists()
	groups := map[string]*aggregateGroup{}
	get := func(n patchbay.Node) *aggregateGroup {
		key := aggregateGroupKey(n)
		g, ok := groups[key]
		if !ok {
			g = &aggregateGroup{key: key, votes: map[string]int{}}
			groups[key] = g
		}
		label := n.Nick
		if label == "" {
			label = n.CardName
		}
		if label == "" {
			label = n.Description
		}
		if label == "" {
			label = key
		}
		g.votes[label]++
		return g
	}
	for _, name := range outputs {
		g := get(nodes[name])
		g.outputs = append(g.outputs, name)
	}
	for _, name := range inputs {
		g := get(nodes[name])
		g.inputs = append(g.inputs, name)
	}
	var out []aggregateGroup
	for _, g := range groups {
		// The most common nickname wins: the raw EVO node says "EVO8", its
		// six split nodes say "EVO 8", and the card is shown once as "EVO 8".
		bestN := 0
		for _, n := range g.votes {
			if n > bestN {
				bestN = n
			}
		}
		var tied []string
		for label, n := range g.votes {
			if n == bestN {
				tied = append(tied, label)
			}
		}
		sort.Strings(tied)
		best := g.key
		if len(tied) > 0 {
			best = tied[0]
		}
		if len(tied) > 1 {
			// HDMI 0 / HDMI 1 / HDMI 2 tie: show the shared family name.
			first := strings.Fields(best)
			common := len(first) > 0
			if common {
				for _, l := range tied[1:] {
					f := strings.Fields(l)
					if len(f) == 0 || f[0] != first[0] {
						common = false
						break
					}
				}
			}
			if common {
				best = first[0]
			}
		}
		g.label = best
		out = append(out, *g)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].label < out[j].label })
	return out
}

// pickCard is one physical card in the picker. Inputs and outputs are kept
// together so their rows align before any alphabetical order inside a side.
type pickCard struct {
	key     string
	label   string
	inputs  []pickEntry
	outputs []pickEntry
}

// cardBlocks returns the entries of one side. Folder headers are not included.
func (c pickCard) side(side string) []pickEntry {
	if side == "in" {
		return c.inputs
	}
	return c.outputs
}

// pickCards builds the card folders. In the creation picker each side lists
// its channel blocks; on the read-only detail page it lists one whole node per
// saved member, so an old recipe reads exactly as stored.
func (m model) pickCards() []pickCard {
	groups := m.aggregateGroups()
	_, _, nodes := m.aggregatePickLists()
	cards := make([]pickCard, 0, len(groups))
	for _, g := range groups {
		c := pickCard{key: g.key, label: g.label}
		addSide := func(names []string, side string) []pickEntry {
			var out []pickEntry
			for _, name := range names {
				n := nodes[name]
				if m.aggregate.detail != nil {
					label := m.aggregate.detail.labels[name]
					if label == "" {
						label = blockLabel(n)
					}
					out = append(out, pickEntry{key: name, label: label, node: name})
					continue
				}
				for _, b := range nodeBlocks(n) {
					key := blockKey(b.node, b.channels)
					label := b.label
					if custom := m.aggregate.labels[key]; custom != "" {
						label = custom
					}
					e := pickEntry{key: key, label: label, node: b.node, channels: b.channels, num: b.num, cardKey: g.key}
					if b.num > 0 && m.aggregate.linked[pairKey(g.key, b.num)] {
						e.linked = true
						e.label = "~" + label
					}
					out = append(out, e)
				}
			}
			return out
		}
		c.inputs = addSide(g.inputs, "in")
		c.outputs = addSide(g.outputs, "out")
		if len(c.inputs)+len(c.outputs) == 0 {
			continue
		}
		order := func(entries []pickEntry) {
			sort.SliceStable(entries, func(i, j int) bool {
				ni, nj := entries[i].num, entries[j].num
				// Numbered channels first in numeric order; a whole block
				// (Loopback) goes last.
				if (ni == 0) != (nj == 0) {
					return nj == 0
				}
				if ni != nj {
					return ni < nj
				}
				return entries[i].label < entries[j].label
			})
		}
		order(c.inputs)
		order(c.outputs)
		cards = append(cards, c)
	}
	// Cards with a counterpart on both sides come first: a one-sided block
	// (HDMI) must never sit above a card that can actually be linked.
	sort.SliceStable(cards, func(i, j int) bool {
		li := len(cards[i].inputs) > 0 && len(cards[i].outputs) > 0
		lj := len(cards[j].inputs) > 0 && len(cards[j].outputs) > 0
		if li != lj {
			return li
		}
		return cards[i].label < cards[j].label
	})
	return cards
}

// pairKey names one stereo link: the card and the first channel of its pair.
func pairKey(cardKey string, num int) string {
	first := num
	if num%2 == 0 {
		first = num - 1
	}
	return cardKey + ":" + strconv.Itoa(first)
}

// folderEntry turns a card side into its header row.
func (m model) folderEntry(c pickCard, side string) pickEntry {
	entries := c.side(side)
	sel := 0
	for _, e := range entries {
		if m.aggregate.picked[e.key] {
			sel++
		}
	}
	return pickEntry{
		key:     "folder:" + c.key + ":" + side,
		label:   fmt.Sprintf("%s %d/%d", c.label, sel, len(entries)),
		folder:  true,
		cardKey: c.key,
		side:    side,
		open:    m.aggregate.open[c.key],
		hasSel:  sel > 0,
		total:   len(entries),
		sel:     sel,
	}
}

// pickInputs and pickOutputs are the flattened cursor orders. They follow the
// card blocks, not independent alphabetic lists, so a card with more outputs
// than inputs cannot drift out of alignment with its own inputs.
// pickInputs/pickOutputs are index-aligned with the rendered rows: a side
// with no node on a row holds an empty entry instead of shifting the next
// card up. That is what keeps the cursor visible after an asymmetric card.
func (m model) pickInputs() []pickEntry {
	var out []pickEntry
	for _, r := range m.aggregatePickRows() {
		if r.left != nil {
			out = append(out, *r.left)
		} else {
			out = append(out, pickEntry{empty: true})
		}
	}
	return out
}

func (m model) pickOutputs() []pickEntry {
	var out []pickEntry
	for _, r := range m.aggregatePickRows() {
		if r.right != nil {
			out = append(out, *r.right)
		} else {
			out = append(out, pickEntry{empty: true})
		}
	}
	return out
}

// toggleFolder opens or closes one card folder.
func (m *model) toggleFolder(entry pickEntry) {
	if m.aggregate.open == nil {
		m.aggregate.open = map[string]bool{}
	}
	m.aggregate.open[entry.cardKey] = !m.aggregate.open[entry.cardKey]
	m.saveAggregateDraft()
	m.syncAggregatePick()
}

// toggleCardSide selects the whole side, or clears it when it was fully
// selected. A partially selected side becomes fully selected first.
func (m *model) toggleCardSide(entry pickEntry) {
	if m.aggregate.picked == nil {
		m.aggregate.picked = map[string]bool{}
	}
	var card pickCard
	for _, c := range m.pickCards() {
		if c.key == entry.cardKey {
			card = c
			break
		}
	}
	entries := card.side(entry.side)
	all := true
	for _, e := range entries {
		if !m.aggregate.picked[e.key] {
			all = false
			break
		}
	}
	for _, e := range entries {
		m.aggregate.picked[e.key] = !all
	}
	m.saveAggregateDraft()
	m.syncAggregatePick()
}

// toggleStereoLink links or unlinks the 1↔2 or 3↔4 pair of a block. Enabling
// the link aligns the pair on the block's current state.
func (m *model) toggleStereoLink(entry pickEntry) {
	if m.aggregate.linked == nil {
		m.aggregate.linked = map[string]bool{}
	}
	key := pairKey(entry.cardKey, entry.num)
	on := !m.aggregate.linked[key]
	if on {
		m.aggregate.linked[key] = true
	} else {
		delete(m.aggregate.linked, key)
	}
	if on && m.aggregate.picked != nil {
		state := m.aggregate.picked[entry.key]
		for _, c := range m.pickCards() {
			if c.key != entry.cardKey {
				continue
			}
			for _, e := range append(append([]pickEntry{}, c.inputs...), c.outputs...) {
				if e.num > 0 && pairKey(c.key, e.num) == key {
					m.aggregate.picked[e.key] = state
				}
			}
		}
	}
	verb := "linked"
	if !on {
		verb = "unlinked"
	}
	first := entry.num
	if first%2 == 0 {
		first--
	}
	m.toast, _ = m.toast.SetOK(fmt.Sprintf("channels %d↔%d %s", first, first+1, verb))
	m.saveAggregateDraft()
	m.syncAggregatePick()
}

// saveAggregateDraft persists the picker view. It is user state, so a write
// failure must never block the picker.
func (m *model) saveAggregateDraft() {
	if m.aggregate.detail != nil {
		return
	}
	_ = aggregate.SaveDraft(aggregate.Draft{
		Picked: m.aggregate.picked,
		Open:   m.aggregate.open,
		Linked: m.aggregate.linked,
	})
}

// resetAggregateDraft forgets the selection, the folder state and the links.
func (m *model) resetAggregateDraft() {
	m.aggregate.picked = map[string]bool{}
	m.aggregate.open = map[string]bool{}
	m.aggregate.linked = map[string]bool{}
	m.aggregate.row, m.aggregate.column = 0, 0
	_ = aggregate.ClearDraft()
}

func aggregateRowValue(row int) string { return fmt.Sprintf("row:%d", row) }

// clampAggregateRow mirrors evoClampCursor: switching to a shorter column
// keeps the row index where possible instead of jumping to a different interface.
func (m *model) clampAggregateRow() {
	rows := m.aggregateRows()
	if m.aggregate.row < 0 {
		m.aggregate.row = 0
	}
	if m.aggregate.row > rows {
		m.aggregate.row = rows // Back is a real, reachable row
	}
	if m.aggregate.row == rows {
		return
	}
	list := m.aggregateSide()
	if m.aggregate.row >= len(list) {
		m.aggregate.row = max(0, len(list)-1)
	}
	// A side with no node on this row must never hold the cursor. Prefer the
	// nearest row above, then below; never fall through to Back by accident.
	if m.aggregate.row < rows && m.aggregate.row < len(list) && list[m.aggregate.row].empty {
		found := false
		for i := m.aggregate.row - 1; i >= 0; i-- {
			if i < len(list) && !list[i].empty {
				m.aggregate.row = i
				found = true
				break
			}
		}
		if !found {
			for i := m.aggregate.row + 1; i < len(list); i++ {
				if !list[i].empty {
					m.aggregate.row = i
					found = true
					break
				}
			}
		}
		if !found {
			m.aggregate.row = rows
		}
	}
}

func (m model) aggregateRows() int {
	return max(len(m.pickOutputs()), len(m.pickInputs()))
}

func (m model) onBack() bool { return m.aggregate.row >= m.aggregateRows() }

func (m *model) syncAggregatePick() {
	// This screen renders its own two-column grid; the shared Picker would
	// highlight a whole row, so it is not used here at all.
	m.clampAggregateRow()
}

func (m model) aggregatePickCell(list []pickEntry, row, col int) string {
	if row >= len(list) {
		return ""
	}
	entry := list[row]
	if entry.empty {
		return ""
	}
	mark := "[ ]"
	if m.aggregate.picked[entry.key] {
		mark = "[x]"
	}
	label := entry.label
	// Exactly one cursor, before the selection box, and no gap between the
	// box and the label. Both pointers are two columns wide so the two
	// columns stay aligned whichever cell holds the cursor.
	pointer := "  "
	if m.aggregate.column == col && m.aggregate.row == row {
		pointer = "▶ "
	}
	return pointer + mark + label
}

func (m model) aggregatePickItems() []tuikit.PickerItem {
	inputs, outputs := m.pickInputs(), m.pickOutputs()
	rows := max(len(inputs), len(outputs))
	if rows == 0 {
		return []tuikit.PickerItem{
			{Display: "No audio nodes in the PipeWire graph", Disabled: true},
			{Display: "Back", Value: "back"},
		}
	}
	colW := (m.w - 6) / 2
	if colW < 12 {
		colW = 12
	}
	if colW > 40 {
		colW = 40
	}
	items := []tuikit.PickerItem{{Display: fmt.Sprintf("%-*s  %s", colW, "Inputs", "Outputs"), Disabled: true}}
	for r := 0; r < rows; r++ {
		left := m.aggregatePickCell(inputs, r, 0)
		right := m.aggregatePickCell(outputs, r, 1)
		items = append(items, tuikit.PickerItem{
			Display: fmt.Sprintf("%-*s  %s", colW, left, right),
			Value:   aggregateRowValue(r),
		})
	}
	return append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
}

// aggregateHighlight styles ONE cell, never a whole row: the same accent bold
// the renderer used before, without painting a background block.
func aggregateHighlight(s string) string { return tuikit.StyleAccent.Render(s) }

// aggregateBackStyle mirrors tui-kit's terminalRowStyle for a "back" row:
// the box inverts when focused. Using the same construction keeps the Back
// button in the picker screen identical to the one in the menu above it.
func aggregateBackStyle(selected bool) lipgloss.Style {
	bg, fg := tuikit.ColorAccent, tuikit.BestContrastOn(tuikit.ColorAccent)
	if selected {
		bg, fg = fg, bg
	}
	return lipgloss.NewStyle().Background(bg).Foreground(fg).Padding(0, 1).Bold(true)
}

func padCell(s string, width int) string {
	if n := width - lipgloss.Width(s); n > 0 {
		return s + strings.Repeat(" ", n)
	}
	return s
}

// aggregatePickView draws the two-column grid itself. tuikit.Picker always
// styles the whole selected row, so it is deliberately not used here.
type pickRow struct {
	left, right *pickEntry
	cardRows    int
	sub         int
	cardKey     string
	linked      bool // both sides exist, so this card gets a tree
	folder      bool // a card header row: no tree, no branch
}

func (m model) aggregatePickRows() []pickRow {
	var out []pickRow
	for _, c := range m.pickCards() {
		// The read-only detail page shows its members directly, without a
		// folder header: a recipe is a fixed list, not a navigable tree.
		withFolder := m.aggregate.detail == nil
		if withFolder {
			r := pickRow{cardKey: c.key, folder: true}
			if len(c.inputs) > 0 {
				e := m.folderEntry(c, "in")
				r.left = &e
			}
			if len(c.outputs) > 0 {
				e := m.folderEntry(c, "out")
				r.right = &e
			}
			out = append(out, r)
			if !m.aggregate.open[c.key] {
				continue
			}
		}
		n := max(len(c.inputs), len(c.outputs))
		linked := len(c.inputs) > 0 && len(c.outputs) > 0
		for i := 0; i < n; i++ {
			r := pickRow{cardRows: n, sub: i, cardKey: c.key, linked: linked}
			if i < len(c.inputs) {
				e := c.inputs[i]
				r.left = &e
			}
			if i < len(c.outputs) {
				e := c.outputs[i]
				r.right = &e
			}
			out = append(out, r)
		}
	}
	return out
}

func padLeft(s string, width int) string {
	if n := width - lipgloss.Width(s); n > 0 {
		return strings.Repeat(" ", n) + s
	}
	return s
}

// aggregateCell draws the label right-aligned against the centre on the input
// side and left-aligned on the output side, with the filled/hollow circle
// facing the connector. The cursor sits on the far side of the circle, so the
// two columns mirror each other.
func (m model) aggregateCell(e *pickEntry, row, col, textW int) string {
	if e == nil || e.empty {
		// Same width as a filled cell, or an empty side would shift the other
		// column by one on that row.
		return strings.Repeat(" ", textW+3)
	}
	marker := "○"
	if e.folder {
		marker = "▸"
		if e.open {
			marker = "▾"
		}
	} else if m.aggregate.picked[e.key] {
		marker = "●"
	}
	cursor := " "
	offline := !e.folder && m.aggregate.detail != nil && m.aggregate.detail.offline[e.node]
	active := m.aggregate.row == row && m.aggregate.column == col && !offline
	if active {
		cursor = "◀"
		if col == 1 {
			cursor = "▶"
		}
	}
	cell := ""
	if col == 0 {
		// Input: text, one space, marker, then a left-pointing cursor.
		cell = padLeft(e.label, textW) + " " + marker + cursor
	} else {
		// Output: right-pointing cursor, marker, one space, then text.
		cell = cursor + marker + " " + padCell(e.label, textW)
	}
	if offline {
		return tuikit.StyleDisabled.Render(cell)
	}
	if active {
		return aggregateHighlight(cell)
	}
	return cell
}

// aggregatePickView draws inputs on the left and outputs on the right. Cards
// are rendered as consecutive blocks, so their two sides align even when one
// has more nodes than the other. A card block is tied together by a small tree:
// a horizontal bar for a single row, or two spines joined in the middle for a
// split card. Blocks never share rows, so trees cannot overlap.
func (m model) aggregatePickView(w, h int) string {
	rowsInfo := m.aggregatePickRows()
	rows := len(rowsInfo)
	labelW := 8
	for _, r := range rowsInfo {
		for _, e := range []*pickEntry{r.left, r.right} {
			if e == nil || e.empty {
				continue
			}
			if n := lipgloss.Width(e.label); n > labelW {
				labelW = n
			}
		}
	}
	if labelW > 36 {
		labelW = 36
	}
	const centerW = 3
	const leadW = 6 // one space + at least one dash before the spine
	const slot = "   "
	cellW := labelW + 3 // text + one space + cursor + circle (mirrored)
	blockW := len(slot) + cellW + leadW + 1 + centerW + 1 + leadW + cellW

	var b strings.Builder
	// Column titles line up with the text, not with the circle column: the
	// input side is right-aligned like its labels, the output side starts on
	// the first letter of its labels.
	header := padLeft("Inputs", labelW) +
		strings.Repeat(" ", cellW-labelW+leadW+1+centerW+1+leadW+3) +
		padCell("Outputs", labelW)
	b.WriteString(padCell(slot+tuikit.StyleHelp.Render(header), blockW))
	b.WriteString("\n")

	visible := h - 4
	if visible < 3 {
		visible = 3
	}
	start := 0
	if rows > visible && m.aggregate.row >= visible {
		start = m.aggregate.row - visible + 1
	}
	if maxRows := max(0, rows-visible); start > maxRows {
		start = maxRows
	}
	selected := func(e *pickEntry) bool {
		if e == nil || e.empty {
			return false
		}
		if e.folder {
			// A closed folder with checked blocks still shows a lead to the
			// centre; an open one is drawn by its blocks.
			return !e.open && e.hasSel
		}
		if !m.aggregate.picked[e.key] {
			return false
		}
		return m.aggregate.detail == nil || !m.aggregate.detail.offline[e.node]
	}
	hasSelL, hasSelR := false, false
	leftBranch, rightBranch := make([]bool, rows), make([]bool, rows)
	leftValid, rightValid := make([]bool, rows), make([]bool, rows)
	for r, info := range rowsInfo {
		leftValid[r], rightValid[r] = selected(info.left), selected(info.right)
		leftBranch[r], rightBranch[r] = leftValid[r], rightValid[r]
		hasSelL = hasSelL || leftValid[r]
		hasSelR = hasSelR || rightValid[r]
	}
	// A tentative link is shown when the cursor has already validated one
	// side and now hovers an unvalidated cell in the other column.
	suggestRow := -1
	if !m.onBack() && m.aggregate.row < rows {
		r := m.aggregate.row
		if m.aggregate.column == 0 && !selected(rowsInfo[r].left) && hasSelR && rowsInfo[r].left != nil && !rowsInfo[r].left.empty {
			leftBranch[r] = true
			suggestRow = r
		}
		if m.aggregate.column == 1 && !selected(rowsInfo[r].right) && hasSelL && rowsInfo[r].right != nil && !rowsInfo[r].right.empty {
			rightBranch[r] = true
			suggestRow = r
		}
	}
	minL, maxL, minR, maxR := -1, -1, -1, -1
	for r := 0; r < rows; r++ {
		if leftBranch[r] {
			if minL < 0 {
				minL = r
			}
			maxL = r
		}
		if rightBranch[r] {
			if minR < 0 {
				minR = r
			}
			maxR = r
		}
	}
	showTree := minL >= 0 && minR >= 0
	center := 0
	leftTop, leftBot, rightTop, rightBot := 0, 0, 0, 0
	leftSpineAccent := make([]bool, rows)
	rightSpineAccent := make([]bool, rows)
	if showTree {
		// A preview puts the bar on the hovered row: the grey lead then always
		// ends on the bar, never somewhere in the middle of a spine.
		if suggestRow >= 0 {
			center = suggestRow
		} else {
			lo, hi := max(minL, minR), min(maxL, maxR)
			if lo > hi {
				center = (minL + maxR) / 2
			} else {
				center = (lo + hi) / 2
			}
			center = max(center, minL)
			center = min(center, maxL)
			center = max(center, minR)
			center = min(center, maxR)
		}
		// The spines always reach the centre bar, even when the two sides do
		// not overlap: otherwise a vertical would stop in mid-air.
		leftTop, leftBot = min(minL, center), max(maxL, center)
		rightTop, rightBot = min(minR, center), max(maxR, center)
		// A spine cell is full colour while it carries a checked branch to
		// the bar. Cells that only serve a hover suggestion stay grey, and
		// they stay grey all the way up to the bar.
		for r := 0; r < rows; r++ {
			if leftValid[r] {
				for x := min(r, center); x <= max(r, center); x++ {
					leftSpineAccent[x] = true
				}
			}
			if rightValid[r] {
				for x := min(r, center); x <= max(r, center); x++ {
					rightSpineAccent[x] = true
				}
			}
		}
	}
	// Left spine: dashes come from the input circle and the bar leaves to
	// the right. The right spine is the mirror image.
	// Every glyph carries an arm for each line that actually reaches the
	// cell: a corner without the arm of the dash that stops on it leaves a
	// half-cell hole. A bar row that is also a branch is therefore a tee
	// (┬/┴) or a cross (┼), never a bare corner.
	leftGlyph := func(r int) string {
		if leftTop == leftBot {
			return "─"
		}
		switch r {
		case leftTop:
			if r == center {
				if leftBranch[r] {
					return "┬"
				}
				return "┌"
			}
			return "┐"
		case leftBot:
			if r == center {
				if leftBranch[r] {
					return "┴"
				}
				return "└"
			}
			return "┘"
		}
		if r == center {
			if leftBranch[r] {
				return "┼"
			}
			return "├"
		}
		if leftBranch[r] {
			return "┤"
		}
		return "│"
	}
	rightGlyph := func(r int) string {
		if rightTop == rightBot {
			return "─"
		}
		switch r {
		case rightTop:
			if r == center {
				if rightBranch[r] {
					return "┬"
				}
				return "┐"
			}
			return "┌"
		case rightBot:
			if r == center {
				if rightBranch[r] {
					return "┴"
				}
				return "┘"
			}
			return "└"
		}
		if r == center {
			if rightBranch[r] {
				return "┼"
			}
			return "┤"
		}
		if rightBranch[r] {
			return "├"
		}
		return "│"
	}

	end := min(rows, start+visible)
	for r := start; r < end; r++ {
		info := rowsInfo[r]
		leftCell := m.aggregateCell(info.left, r, 0, labelW)
		rightCell := m.aggregateCell(info.right, r, 1, labelW)
		if info.folder {
			// A header spans the two columns without a tree: it separates
			// cards instead of joining them.
			b.WriteString(padCell(slot+leftCell+strings.Repeat(" ", leadW)+strings.Repeat(" ", centerW+2)+strings.Repeat(" ", leadW)+rightCell, blockW))
			b.WriteString("\n")
			continue
		}
		spaces := strings.Repeat(" ", leadW)
		leftDash, rightDash := spaces, spaces
		spineL, spineR, centerPart := " ", " ", strings.Repeat(" ", centerW)
		if showTree {
			lineDash := strings.Repeat("─", leadW)
			if r >= leftTop && r <= leftBot {
				spineL = leftGlyph(r)
				if leftBranch[r] {
					leftDash = lineDash
				}
			}
			if r >= rightTop && r <= rightBot {
				spineR = rightGlyph(r)
				if rightBranch[r] {
					rightDash = lineDash
				}
			}
			if r == center {
				centerPart = strings.Repeat("─", centerW)
			}
			// A lead is grey only when it is the hover suggestion; a spine
			// cell is accent whenever a checked branch uses it to reach the
			// bar, and the bar is accent once both sides have a checked cell.
			style := func(accent bool) lipgloss.Style {
				if accent {
					return tuikit.StyleAccent
				}
				return tuikit.StyleDisabled
			}
			conn := style(leftValid[r]).Render(leftDash) +
				style(leftSpineAccent[r]).Render(spineL) +
				style(hasSelL && hasSelR).Render(centerPart) +
				style(rightSpineAccent[r]).Render(spineR) +
				style(rightValid[r]).Render(rightDash)
			b.WriteString(padCell(slot+leftCell+conn+rightCell, blockW))
		} else {
			b.WriteString(padCell(slot+leftCell+spaces+strings.Repeat(" ", centerW+2)+spaces+rightCell, blockW))
		}
		b.WriteString("\n")
	}
	// Same Back row as the menu above: 3-column indicator slot plus the
	// boxed terminal style, with the cursor in front of the box, never on it.
	indicator := "   "
	if m.onBack() {
		indicator = " ▶ "
	}
	back := aggregateBackStyle(m.onBack()).Render("Back")
	b.WriteString(padCell(indicator+back, blockW))
	return b.String()
}

// aggregateActiveEntry is the cell under the shared (row, column) cursor.
func (m model) aggregateSide() []pickEntry {
	if m.aggregate.column == 0 {
		return m.pickInputs()
	}
	return m.pickOutputs()
}

func (m model) aggregateActiveEntry() (pickEntry, bool) {
	list := m.aggregateSide()
	if m.aggregate.row >= len(list) {
		return pickEntry{}, false
	}
	entry := list[m.aggregate.row]
	return entry, !entry.empty
}

// aggregateMove steps over rows where the active side has no node, so the
// cursor never vanishes after an asymmetric card.
func (m *model) aggregateMove(dir int) {
	rows := m.aggregateRows()
	for {
		next := m.aggregate.row + dir
		if next < 0 || next > rows {
			return
		}
		m.aggregate.row = next
		if next == rows {
			return
		}
		list := m.aggregateSide()
		if next < len(list) && !list[next].empty {
			return
		}
	}
}

func (m *model) promptAggregateName() tea.Cmd {
	outputs, inputs := m.aggregateSelection()
	if len(outputs)+len(inputs) == 0 {
		m.toast, _ = m.toast.SetWarn("Pick at least one output or input")
		return nil
	}
	m.text = tuikit.NewTextInput("Aggregate device name:", "")
	m.textAct = func(name string) tea.Cmd {
		name = strings.TrimSpace(name)
		if name == "" {
			m.toast, _ = m.toast.SetErr("A name is required")
			return nil
		}
		return aggregateSaveCmd(name, name, outputs, inputs)
	}
	m.push(scrInput)
	return m.text.Init()
}

// aggregateSelection turns the picked block keys into channel-aware members.
// All blocks of one node are merged in channel order, so selecting 1 and 2 is
// a stereo member instead of two mono rules.
func (m model) aggregateSelection() ([]aggregate.Selection, []aggregate.Selection) {
	outs := map[string][]string{}
	ins := map[string][]string{}
	whole := map[string]bool{}
	classOf := map[string]string{}
	for _, n := range m.aggregate.graph.Nodes {
		classOf[n.Name] = n.Class
	}
	cards := m.pickCards()
	cardOf := func(key string) (pickCard, bool) {
		for _, c := range cards {
			if c.key == key {
				return c, true
			}
		}
		return pickCard{}, false
	}
	var add func(pickEntry, string)
	add = func(e pickEntry, side string) {
		if e.folder {
			c, ok := cardOf(e.cardKey)
			if !ok {
				return
			}
			for _, b := range c.side(side) {
				add(b, side)
			}
			return
		}
		if e.node == "" {
			return
		}
		target := &outs
		if side == "in" {
			target = &ins
		}
		if len(e.channels) == 0 {
			whole[e.node] = true
			return
		}
		(*target)[e.node] = append((*target)[e.node], e.channels...)
	}
	for key, on := range m.aggregate.picked {
		if !on {
			continue
		}
		if rest, ok := strings.CutPrefix(key, "folder:"); ok {
			i := strings.LastIndex(rest, ":")
			if i < 0 {
				continue
			}
			cardKey, side := rest[:i], rest[i+1:]
			c, ok := cardOf(cardKey)
			if !ok {
				continue
			}
			for _, b := range c.side(side) {
				add(b, side)
			}
			continue
		}
		node, channels := splitKey(key)
		if _, live := classOf[node]; !live {
			// A draft from a previous session can name an interface that is
			// gone; it must not block saving a valid new selection.
			continue
		}
		side := "out"
		if classOf[node] == "Audio/Source" {
			side = "in"
		}
		add(pickEntry{node: node, channels: channels}, side)
	}
	order := func(set map[string][]string) []aggregate.Selection {
		names := make([]string, 0, len(set)+len(whole))
		seen := map[string]bool{}
		for name := range set {
			seen[name] = true
			names = append(names, name)
		}
		for name := range whole {
			if !seen[name] {
				names = append(names, name)
			}
		}
		sort.Strings(names)
		var out []aggregate.Selection
		for _, name := range names {
			if whole[name] {
				out = append(out, aggregate.Selection{Node: name})
				continue
			}
			ch := append([]string(nil), set[name]...)
			// FL before FR; the engine channels are FL/FR by position.
			sort.Strings(ch)
			out = append(out, aggregate.Selection{Node: name, Channels: ch})
		}
		return out
	}
	return order(outs), order(ins)
}

func (m model) selectedAggregate() (string, bool) {
	v := m.picker.SelectedValue()
	if !strings.HasPrefix(v, "aggregate:") {
		return "", false
	}
	return strings.TrimPrefix(v, "aggregate:"), true
}

func (m *model) openNewAggregate() tea.Cmd {
	if !m.aggregate.info.Available {
		m.toast, _ = m.toast.SetWarn("Aggregate devices need pw-cli and pw-dump")
		return nil
	}
	if m.aggregate.info.Locked && !m.aggregate.info.Unlocked {
		m.toast, _ = m.toast.SetWarn("Aggregate devices are locked by Live Mode")
		return nil
	}
	// The picker view is user state: reloading the draft keeps the selection
	// and the open folders across a Mixbay restart.
	m.aggregate.picked = map[string]bool{}
	m.aggregate.open = map[string]bool{}
	m.aggregate.linked = map[string]bool{}
	if m.aggregate.draftLoaded {
		// A running process already owns the live state; only a fresh start
		// re-reads the file.
	} else {
		d := aggregate.LoadDraft()
		if d.Picked != nil {
			m.aggregate.picked = d.Picked
		}
		if d.Open != nil {
			m.aggregate.open = d.Open
		}
		if d.Linked != nil {
			m.aggregate.linked = d.Linked
		}
		m.aggregate.labels = aggregate.LoadLabels()
		m.aggregate.draftLoaded = true
	}
	m.aggregate.column, m.aggregate.row = 0, 0
	m.push(scrAggregatePick)
	m.syncAggregatePick()
	return loadAggregateCmd()
}

func (m model) aggregateKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	k := msg.String()
	switch k {
	case "esc", "backspace", "h":
		m.pop()
		return m, nil
	case "r":
		m.aggregate.loading = true
		m.patchbay.loading = true
		m.syncPicker()
		return m, tea.Batch(loadAggregateCmd(), loadPatchbayCmd())
	case "n":
		return m, m.openNewAggregate()
	case "s":
		return m, m.promptPatchbaySave()
	case "p":
		if m.aggregate.info.Locked && !m.aggregate.info.Unlocked {
			m.toast, _ = m.toast.SetWarn("Aggregate devices are locked by Live Mode")
			return m, nil
		}
		m.confirm = tuikit.NewConfirm("Restore links removed from the active aggregate?", "Cancel", "Repair")
		m.confirmAct = func() tea.Cmd {
			return aggregateSimpleCmd("repair", func() error {
				_, err := aggregate.Repair()
				return err
			})
		}
		m.push(scrConfirm)
		return m, nil
	case "L":
		if !m.aggregate.info.Locked {
			m.toast, _ = m.toast.SetOK("Aggregate devices are not locked")
			return m, nil
		}
		title := "Unlock aggregate devices for this session?"
		if m.aggregate.info.Unlocked {
			title = "Re-lock aggregate devices for this session?"
		}
		m.confirm = tuikit.NewConfirm(title, "Cancel", "Confirm")
		m.confirmAct = func() tea.Cmd {
			return aggregateSimpleCmd("unlock", func() error { return aggregate.SetUnlocked(!m.aggregate.info.Unlocked) })
		}
		m.push(scrConfirm)
		return m, nil
	case "a", "enter":
		if k == "enter" {
			// Enter opens the read-only page for that recipe; Enter there is
			// the activation confirmation ("enter enter").
			if name, ok := m.selectedAggregate(); ok {
				m.openAggregateDetail(name)
				return m, nil
			}
		}
		switch m.picker.SelectedValue() {
		case "back":
			m.pop()
			return m, nil
		case "quit":
			m.confirm = tuikit.NewConfirm("Quit mosquito-mixbay?", "No", "Yes")
			m.confirmAct = func() tea.Cmd {
				m.quit = true
				return tea.Quit
			}
			m.push(scrConfirm)
			return m, nil
		}
		if m.picker.SelectedValue() == "refresh" {
			m.aggregate.loading = true
			m.syncPicker()
			return m, loadAggregateCmd()
		}
		if name, ok := m.selectedAggregate(); ok {
			return m.confirmAggregateToggle(name)
		}
	}
	if k == "d" {
		if name, ok := m.selectedAggregate(); ok {
			if m.aggregate.info.Locked && !m.aggregate.info.Unlocked {
				m.toast, _ = m.toast.SetWarn("Aggregate devices are locked by Live Mode")
				return m, nil
			}
			m.confirm = tuikit.NewConfirm(fmt.Sprintf("Delete aggregate “%s”?", name), "Cancel", "Delete")
			m.confirmAct = func() tea.Cmd { return aggregateSimpleCmd("delete", func() error { return aggregate.Delete(name) }) }
			m.push(scrConfirm)
			return m, nil
		}
	}
	// Raw link presets keep their original Enter-to-apply behaviour.
	if strings.HasPrefix(m.picker.SelectedValue(), "apply:") {
		return m.patchbayKey(msg)
	}
	var cmd tea.Cmd
	m.picker, cmd = m.picker.Update(msg)
	return m, cmd
}

// confirmAggregateToggle is shared by the list's a and Enter paths. Both carry
// the same restart warning and Live Mode fence.
func (m model) confirmAggregateToggle(name string) (tea.Model, tea.Cmd) {
	if m.aggregate.info.Locked && !m.aggregate.info.Unlocked {
		m.toast, _ = m.toast.SetWarn("Aggregate devices are locked by Live Mode")
		return m, nil
	}
	if m.aggregate.info.Active == name {
		m.confirm = tuikit.NewConfirm(fmt.Sprintf("Deactivate aggregate “%s”? The virtual output disappears. PipeWire restarts briefly — audio will cut.", name), "Cancel", "Deactivate")
		m.confirmAct = func() tea.Cmd {
			return aggregateSimpleCmd("deactivate", func() error { return aggregate.Deactivate(false) })
		}
	} else {
		m.confirm = tuikit.NewConfirm(fmt.Sprintf("Activate aggregate “%s”? A new output appears in the audio panel. PipeWire restarts briefly — audio will cut.", name), "Cancel", "Activate")
		m.confirmAct = func() tea.Cmd { return aggregateActivateCmd(name) }
	}
	m.push(scrConfirm)
	return m, nil
}

// openAggregateDetail reuses the picker grid in read-only mode, with only the
// recipe's blocks. Missing interfaces are kept as grey blocks: hiding them
// would make a disconnected recipe look empty instead of unavailable.
func (m *model) openAggregateDetail(name string) {
	var p aggregate.Preset
	found := false
	for _, preset := range m.aggregate.presets {
		if preset.Name == name {
			p, found = preset, true
			break
		}
	}
	if !found {
		if loaded, err := aggregate.Load(name); err == nil {
			p, found = loaded, true
		}
	}
	if !found {
		m.toast, _ = m.toast.SetErr("aggregate not found: " + name)
		return
	}
	m.aggregate.detail = &aggregateDetail{
		name:    name,
		graph:   m.aggregate.graph,
		picked:  m.aggregate.picked,
		row:     m.aggregate.row,
		column:  m.aggregate.column,
		offline: map[string]bool{},
		labels:  map[string]string{},
	}
	live := map[string]patchbay.Node{}
	for _, n := range m.aggregate.graph.Nodes {
		live[n.Name] = n
	}
	var nodes []patchbay.Node
	add := func(members []aggregate.Member) {
		for _, mem := range members {
			if mem.Label != "" {
				m.aggregate.detail.labels[mem.Node] = mem.Label
			}
			n, ok := live[mem.Node]
			if !ok {
				n = patchbay.Node{Name: mem.Node, Class: mem.Class, Profile: mem.Profile, Card: mem.Card, Device: mem.Device}
				m.aggregate.detail.offline[mem.Node] = true
			}
			nodes = append(nodes, n)
		}
	}
	add(p.Outputs)
	add(p.Inputs)
	m.aggregate.graph = patchbay.Graph{Nodes: nodes}
	// The page is read-only and shows one whole block per saved member, so
	// "picked" fills them and the tree joins the card's two sides.
	m.aggregate.picked = map[string]bool{}
	for _, group := range [][]aggregate.Member{p.Outputs, p.Inputs} {
		for _, mem := range group {
			m.aggregate.picked[mem.Node] = true
		}
	}
	m.aggregate.row, m.aggregate.column = 0, 0
	m.push(scrAggregateDetail)
}

func (m *model) closeAggregateDetail() {
	d := m.aggregate.detail
	if d == nil {
		return
	}
	m.aggregate.graph = d.graph
	m.aggregate.picked = d.picked
	m.aggregate.row, m.aggregate.column = d.row, d.column
	m.aggregate.detail = nil
}

func (m model) aggregateDetailKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	k := msg.String()
	switch k {
	case "esc", "backspace", "q", "h":
		m.closeAggregateDetail()
		m.pop()
		return m, nil
	case "j", "down":
		m.aggregateMove(1)
		return m, nil
	case "k", "up":
		m.aggregateMove(-1)
		return m, nil
	case "enter":
		// This page is read-only: Enter only leaves it from the Back row.
		if m.onBack() {
			m.closeAggregateDetail()
			m.pop()
		}
		return m, nil
	}
	return m, nil
}

func (m *model) toggleAggregateActive() {
	entry, ok := m.aggregateActiveEntry()
	if !ok {
		return
	}
	if entry.folder {
		m.toggleCardSide(entry)
		return
	}
	if m.aggregate.picked == nil {
		m.aggregate.picked = map[string]bool{}
	}
	state := !m.aggregate.picked[entry.key]
	m.aggregate.picked[entry.key] = state
	// A stereo link moves the whole pair together.
	if entry.num > 0 && m.aggregate.linked[pairKey(entry.cardKey, entry.num)] {
		for _, c := range m.pickCards() {
			if c.key != entry.cardKey {
				continue
			}
			for _, e := range append(append([]pickEntry{}, c.inputs...), c.outputs...) {
				if e.num > 0 && pairKey(c.key, e.num) == pairKey(entry.cardKey, entry.num) {
					m.aggregate.picked[e.key] = state
				}
			}
		}
	}
	m.saveAggregateDraft()
	m.syncAggregatePick()
}

// renameAggregateBlock renames the block under the cursor. An empty value
// restores the automatic name.
func (m *model) renameAggregateBlock(entry pickEntry) tea.Cmd {
	if entry.folder || entry.node == "" {
		return nil
	}
	current := entry.label
	if strings.HasPrefix(current, "~") {
		current = current[1:]
	}
	m.text = tuikit.NewTextInput("Block name (empty = automatic):", current)
	m.textAct = func(name string) tea.Cmd {
		name = strings.TrimSpace(name)
		if m.aggregate.labels == nil {
			m.aggregate.labels = map[string]string{}
		}
		if name == "" {
			delete(m.aggregate.labels, entry.key)
		} else {
			m.aggregate.labels[entry.key] = name
		}
		if err := aggregate.SaveLabels(m.aggregate.labels); err != nil {
			m.toast, _ = m.toast.SetErr("could not save block name: " + err.Error())
		}
		return nil
	}
	m.push(scrInput)
	return m.text.Init()
}

// aggregatePickKey owns the 2-column grid. It handles every key itself:
// tuikit.Picker is not used here, and h/arrows move the cursor to the other
// column while tab toggles selection and enter/l is the action key.
func (m model) aggregatePickKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	switch msg.String() {
	case "esc", "backspace", "q":
		m.saveAggregateDraft()
		m.pop()
		return m, nil
	case "h", "left", "right":
		if !m.onBack() {
			m.aggregate.column = 1 - m.aggregate.column
			m.syncAggregatePick()
		}
		return m, nil
	case "j", "down":
		m.aggregateMove(1)
		m.syncAggregatePick()
		return m, nil
	case "k", "up":
		m.aggregateMove(-1)
		m.syncAggregatePick()
		return m, nil
	case "tab":
		if !m.onBack() {
			m.toggleAggregateActive()
		}
		return m, nil
	case "S":
		if !m.onBack() {
			if entry, ok := m.aggregateActiveEntry(); ok && !entry.folder && entry.num > 0 {
				m.toggleStereoLink(entry)
			} else {
				m.toast, _ = m.toast.SetWarn("Stereo link applies to channels 1↔2 and 3↔4")
			}
		}
		return m, nil
	case "r":
		if !m.onBack() {
			if entry, ok := m.aggregateActiveEntry(); ok {
				return m, m.renameAggregateBlock(entry)
			}
		}
		return m, nil
	case "c":
		m.resetAggregateDraft()
		m.syncAggregatePick()
		return m, nil
	case "enter", "l":
		if m.onBack() {
			m.pop()
			return m, nil
		}
		if entry, ok := m.aggregateActiveEntry(); ok && entry.folder {
			m.toggleFolder(entry)
			return m, nil
		}
		return m, m.promptAggregateName()
	}
	return m, nil
}
