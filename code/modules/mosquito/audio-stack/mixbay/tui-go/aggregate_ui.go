package main

import (
	"fmt"
	"sort"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"mosquitomarchy.local/mosquitomixbay-tui/aggregate"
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

func aggregateSaveCmd(name, display string, outputs, inputs []string) tea.Cmd {
	return func() tea.Msg {
		if err := aggregate.EnsureWritable(); err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		g, err := patchbay.Snapshot()
		if err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		p, err := aggregate.MakePreset(name, display, g, outputs, inputs)
		if err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		if err := aggregate.Save(p, false); err != nil {
			return aggregateActionMsg{what: "save", err: err}
		}
		return aggregateActionMsg{what: "save"}
	}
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

func (m model) aggregateItems() []tuikit.PickerItem {
	var items []tuikit.PickerItem
	locked := m.aggregate.info.Locked && !m.aggregate.info.Unlocked
	items = append(items, tuikit.PickerItem{Display: "Aggregate devices", Heading: true})
	switch {
	case m.aggregate.loading:
		items = append(items, tuikit.PickerItem{Display: "  loading…", Disabled: true})
	case m.aggregate.err != "":
		items = append(items, tuikit.PickerItem{Display: "  error: " + m.aggregate.err, Disabled: true})
	default:
		if m.aggregate.info.Active != "" {
			resampled := 0
			for _, member := range m.aggregate.info.Members {
				if member.Drift {
					resampled++
				}
			}
			state := m.aggregate.info.State
			if !m.aggregate.info.LinksOK {
				state += " (link missing)"
			}
			items = append(items, tuikit.PickerItem{
				Display: fmt.Sprintf("  %-28s %-12s %d Hz · resampling %d/%d",
					m.aggregate.info.Active, state, m.aggregate.info.Rate, resampled, len(m.aggregate.info.Members)),
				Disabled: true,
			})
		}
		if len(m.aggregate.presets) == 0 {
			items = append(items, tuikit.PickerItem{Display: "  no aggregate yet", Disabled: true})
		}
		for _, p := range m.aggregate.presets {
			mark := "○"
			state := "saved"
			if m.aggregate.info.Active == p.Name {
				mark, state = "●", "active"
			}
			row := tuikit.PickerItem{
				Display: fmt.Sprintf("%s %-28s %-12s %d out / %d in",
					mark, p.Name, state, len(p.Outputs), len(p.Inputs)),
				Value: "aggregate:" + p.Name,
			}
			if locked {
				row.Disabled = true
				row.Suffix = "  (locked by Live Mode)"
			}
			items = append(items, row)
		}
	}
	// Raw link presets keep the same aligned columns as the profiles list.
	items = append(items, tuikit.PickerItem{Display: "PipeWire links", Heading: true})
	for _, it := range m.patchbayItems() {
		switch it.Value {
		case "save", "refresh", "back":
			continue
		}
		if name, ok := strings.CutPrefix(it.Value, "apply:"); ok {
			it.Display = fmt.Sprintf("○ %-28s %-12s", name, "apply")
			if it.Disabled {
				it.Display = fmt.Sprintf("  %-28s %-12s", name, "unavailable")
			}
		}
		items = append(items, it)
	}
	// Navigation rows end with the regular Back button; New sits right before
	// it. There is no Close row on this screen.
	return append(items,
		tuikit.PickerItem{Display: "New aggregate (n)", Value: "new"},
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
}

// aggregatePickLists splits the live graph into the two columns of the
// interface picker. Both columns share the same selection map and the same row index.
func (m model) aggregatePickLists() ([]string, []string, map[string]patchbay.Node) {
	var outputs, inputs []string
	nodes := map[string]patchbay.Node{}
	for _, n := range m.aggregate.graph.Nodes {
		if strings.HasPrefix(n.Name, "agg_") || strings.Contains(n.Name, ":monitor") || isSuperwhisper(n) {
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

func aggregateRowValue(row int) string { return fmt.Sprintf("row:%d", row) }

// clampAggregateRow mirrors evoClampCursor: switching to a shorter column
// keeps the row index where possible instead of jumping to a different interface.
func (m *model) clampAggregateRow() {
	outputs, inputs, _ := m.aggregatePickLists()
	rows := max(len(outputs), len(inputs))
	if m.aggregate.row < 0 {
		m.aggregate.row = 0
	}
	if m.aggregate.row > rows {
		m.aggregate.row = rows // Back is a real, reachable row
	}
	if m.aggregate.row == rows {
		return
	}
	list := outputs
	if m.aggregate.column == 1 {
		list = inputs
	}
	if m.aggregate.row >= len(list) {
		if len(list) == 0 {
			m.aggregate.row = 0
		} else {
			m.aggregate.row = len(list) - 1
		}
	}
}

func (m model) aggregateRows() int {
	outputs, inputs, _ := m.aggregatePickLists()
	return max(len(outputs), len(inputs))
}

func (m model) onBack() bool { return m.aggregate.row >= m.aggregateRows() }

func (m *model) syncAggregatePick() {
	// This screen renders its own two-column grid; the shared Picker would
	// highlight a whole row, so it is not used here at all.
	m.clampAggregateRow()
}

func (m model) aggregatePickCell(list []string, nodes map[string]patchbay.Node, row, col int) string {
	if row >= len(list) {
		return ""
	}
	name := list[row]
	mark := "[ ]"
	if m.aggregate.picked[name] {
		mark = "[x]"
	}
	label := panelLabel(nodes[name])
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
	outputs, inputs, nodes := m.aggregatePickLists()
	rows := max(len(outputs), len(inputs))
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
	items := []tuikit.PickerItem{{Display: fmt.Sprintf("%-*s  %s", colW, "Outputs", "Inputs"), Disabled: true}}
	for r := 0; r < rows; r++ {
		left := m.aggregatePickCell(outputs, nodes, r, 0)
		right := m.aggregatePickCell(inputs, nodes, r, 1)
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
func (m model) aggregatePickView(w, h int) string {
	outputs, inputs, nodes := m.aggregatePickLists()
	rows := max(len(outputs), len(inputs))
	colW := (w - 6) / 2
	if colW < 12 {
		colW = 12
	}
	if colW > 40 {
		colW = 40
	}
	// The Picker reserved a 3-column indicator slot on every row; keep that
	// margin and pad every line to one block width so the caller can center
	// the whole grid instead of leaving Back stranded at the left edge.
	const slot = "   "
	blockW := len(slot) + colW + 2 + colW
	var b strings.Builder
	b.WriteString(padCell(slot+tuikit.StyleHelp.Render(padCell("Outputs", colW)+"  Inputs"), blockW))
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
	end := min(rows, start+visible)
	for r := start; r < end; r++ {
		left := m.aggregatePickCell(outputs, nodes, r, 0)
		right := m.aggregatePickCell(inputs, nodes, r, 1)
		lp, rp := padCell(left, colW), padCell(right, colW)
		if m.aggregate.column == 0 && m.aggregate.row == r {
			lp = aggregateHighlight(left) + strings.Repeat(" ", max(0, colW-lipgloss.Width(left)))
		}
		if m.aggregate.column == 1 && m.aggregate.row == r {
			rp = aggregateHighlight(right) + strings.Repeat(" ", max(0, colW-lipgloss.Width(right)))
		}
		b.WriteString(padCell(slot+lp+"  "+rp, blockW))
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

// aggregateActiveNode is the interface under the shared (row, column) cursor.
func (m model) aggregateActiveNode() (string, bool) {
	outputs, inputs, _ := m.aggregatePickLists()
	list := outputs
	if m.aggregate.column == 1 {
		list = inputs
	}
	if m.aggregate.row >= len(list) {
		return "", false
	}
	return list[m.aggregate.row], true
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

func (m model) aggregateSelection() ([]string, []string) {
	var outputs, inputs []string
	for _, n := range m.aggregate.graph.Nodes {
		if !m.aggregate.picked[n.Name] {
			continue
		}
		if n.Class == "Audio/Source" {
			inputs = append(inputs, n.Name)
		} else {
			outputs = append(outputs, n.Name)
		}
	}
	sort.Strings(outputs)
	sort.Strings(inputs)
	return outputs, inputs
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
	m.aggregate.picked = map[string]bool{}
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
	case "A":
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
	case "a", "enter", "l":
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
		case "new":
			return m, m.openNewAggregate()
		}
		if m.picker.SelectedValue() == "refresh" {
			m.aggregate.loading = true
			m.syncPicker()
			return m, loadAggregateCmd()
		}
		if name, ok := m.selectedAggregate(); ok {
			if m.aggregate.info.Locked && !m.aggregate.info.Unlocked {
				m.toast, _ = m.toast.SetWarn("Aggregate devices are locked by Live Mode")
				return m, nil
			}
			if m.aggregate.info.Active == name {
				m.confirm = tuikit.NewConfirm(fmt.Sprintf("Deactivate aggregate “%s”? The virtual output disappears.", name), "Cancel", "Deactivate")
				m.confirmAct = func() tea.Cmd {
					return aggregateSimpleCmd("deactivate", func() error { return aggregate.Deactivate(false) })
				}
			} else {
				m.confirm = tuikit.NewConfirm(fmt.Sprintf("Activate aggregate “%s”? A new output appears in the audio panel.", name), "Cancel", "Activate")
				m.confirmAct = func() tea.Cmd { return aggregateActivateCmd(name) }
			}
			m.push(scrConfirm)
			return m, nil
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

func (m *model) toggleAggregateActive() {
	name, ok := m.aggregateActiveNode()
	if !ok {
		return
	}
	if m.aggregate.picked == nil {
		m.aggregate.picked = map[string]bool{}
	}
	m.aggregate.picked[name] = !m.aggregate.picked[name]
	m.syncAggregatePick()
}

// aggregatePickKey owns the 2-column grid. It handles every key itself:
// tuikit.Picker is not used here, and h/arrows move the cursor to the other
// column while tab toggles selection and enter/l is the action key.
func (m model) aggregatePickKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	switch msg.String() {
	case "esc", "backspace":
		m.pop()
		return m, nil
	case "h", "left", "right":
		if !m.onBack() {
			m.aggregate.column = 1 - m.aggregate.column
			m.syncAggregatePick()
		}
		return m, nil
	case "j", "down":
		m.aggregate.row++
		m.syncAggregatePick()
		return m, nil
	case "k", "up":
		if m.aggregate.row > 0 {
			m.aggregate.row--
		}
		m.syncAggregatePick()
		return m, nil
	case "tab":
		if !m.onBack() {
			m.toggleAggregateActive()
		}
		return m, nil
	case "enter", "l":
		if m.onBack() {
			m.pop()
			return m, nil
		}
		return m, m.promptAggregateName()
	}
	return m, nil
}
