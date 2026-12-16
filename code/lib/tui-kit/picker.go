package tuikit

import (
	"fmt"
	"io"
	"strings"
	"time"
	"unicode"

	"github.com/charmbracelet/bubbles/key"
	"github.com/charmbracelet/bubbles/list"
	tea "github.com/charmbracelet/bubbletea"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

type PickerResultMsg struct {
	Value    string
	Canceled bool
}

type PickerToggleMsg struct{ Value string }

type PickerActionMsg struct{ Key string }

var (
	tabRepeatWindow   = 600 * time.Millisecond
	tabRepeatInterval = 100 * time.Millisecond
)

var (
	tabGuardValue string
	tabGuardCount int
	tabGuardAt    time.Time
	tabGuardEmit  time.Time
)

func ResetTabRepeatGuard() {
	tabGuardValue, tabGuardCount, tabGuardAt, tabGuardEmit = "", 0, time.Time{}, time.Time{}
}

type PickerSortMsg struct{ Dir int }

type PickerItem struct {
	Display       string
	Sub           string
	Value         string
	Disabled      bool
	Dim           bool
	DimPrefix     int
	Badge         string
	BadgeSubtle   bool
	TrailingBadge string
	Accent        bool
	Engage        bool
	Bold          bool
	Suffix        string
	Fold          string
	Folder        bool
	Flat          bool
	Parent        string
	Filled        bool
	Heading       bool
	Section       bool
	Toggle        *ToggleSpec
	// Search is extra text matched by ctrl+k search (vendor, format, info).
	Search string
}

type ToggleSpec struct {
	On    string
	Off   string
	Value bool
}

func (t ToggleSpec) Display(on bool) string {
	if on {
		return t.On
	}
	return t.Off
}

type PickerToggleOptionMsg struct {
	Value    string
	Next     bool
	Previous bool
}

type ToggleOptionResultMsg struct {
	Value  string
	On     bool
	Failed bool
	Err    error
}

func ToggleOptionCmd(value string, on bool, apply func(on bool) (bool, error)) tea.Cmd {
	return func() tea.Msg {
		got, err := apply(on)
		if err != nil {
			return ToggleOptionResultMsg{Value: value, On: !on, Failed: true, Err: err}
		}
		return ToggleOptionResultMsg{Value: value, On: got}
	}
}

const (
	FoldCollapsed = "▶"
	FoldExpanded  = "▼"
)

func inert(pi PickerItem) bool { return pi.Disabled || pi.Heading || pi.Section }

func tabInert(pi PickerItem) bool { return inert(pi) || pi.Dim }

const (
	FolderClosed = "▢"
	FolderOpen   = "▣"
)

const trailingBadgeGap = 2

var terminalPickerValues = map[string]bool{
	"quit":   true,
	"close":  true,
	"back":   true,
	"return": true,
	"menu":   true,
	"main":   true,
	"cancel": true,
}

const terminalBoxPad = 2

func isTerminalValue(v string) bool {
	return terminalPickerValues[strings.ToLower(strings.TrimSpace(v))]
}

func terminalRowStyle(disabled, selected bool) lipgloss.Style {
	bg, fg := ColorAccent, accentForeground()
	if selected {
		bg, fg = fg, bg
	}
	s := lipgloss.NewStyle().
		Background(bg).
		Foreground(fg).
		Padding(0, 1)
	if disabled {
		return s.Bold(false)
	}
	return s.Bold(true)
}

func (i PickerItem) Title() string       { return i.Display }
func (i PickerItem) Description() string { return i.Sub }
func (i PickerItem) FilterValue() string { return i.Display }

type pickerDelegate struct {
	list.DefaultDelegate
	maxRowW      int
	contentWidth int
	badgeSlot    int
	trailSlot    int
	cursorGlyph  string
}

var BusyFrames = []string{"⠋ ", "⠙ ", "⠹ ", "⠸ ", "⠼ ", "⠴ ", "⠦ ", "⠧ ", "⠇ ", "⠏ "}

func (d pickerDelegate) leadCell(pi PickerItem, selected bool) string {
	if d.badgeSlot <= 0 {
		return ""
	}
	if pi.Folder {
		if pi.Flat {
			return strings.Repeat(" ", d.badgeSlot)
		}
		st := lipgloss.NewStyle().Foreground(ColorSubtle)
		glyph := FolderClosed
		if selected {
			st = lipgloss.NewStyle().Foreground(ColorOnSurface).Bold(true)
		}
		if pi.Filled {
			glyph = FolderOpen
		}
		return st.Render(glyph) + strings.Repeat(" ", max(0, d.badgeSlot-1))
	}
	return d.badgeCell(pi)
}

func (d pickerDelegate) badgeCell(pi PickerItem) string {
	if d.badgeSlot <= 0 {
		return ""
	}
	if pi.Badge == "" {
		return strings.Repeat(" ", d.badgeSlot)
	}
	badge := ansi.Truncate(pi.Badge, d.badgeSlot, "")
	pad := d.badgeSlot - lipgloss.Width(badge)
	if pad < 0 {
		pad = 0
	}
	style := StyleAccent
	if pi.BadgeSubtle {
		style = lipgloss.NewStyle().Foreground(ColorSubtle)
	}
	return style.Render(badge) + strings.Repeat(" ", pad)
}

func (d pickerDelegate) trailingCell(pi PickerItem) string {
	if d.trailSlot <= 0 || pi.TrailingBadge == "" {
		return ""
	}
	return strings.Repeat(" ", trailingBadgeGap) + StyleAccent.Render(pi.TrailingBadge)
}

const engagePulseInterval = 500 * time.Millisecond

func (d pickerDelegate) titleStyleFor(pi PickerItem, index, selected int) lipgloss.Style {
	if isTerminalValue(pi.Value) {
		return terminalRowStyle(false, index == selected)
	}
	if pi.Engage {
		if (time.Now().UnixNano()/int64(engagePulseInterval))%2 == 0 {
			return StyleAccent
		}
		return lipgloss.NewStyle().Foreground(lipgloss.Color("#ffffff")).Bold(true)
	}
	if pi.Accent {
		return lipgloss.NewStyle().Padding(0).
			Background(ColorAccent).
			Foreground(BestContrastOn(ColorAccent)).
			Bold(true)
	}
	return d.titleStyle(index, selected)
}

func (d pickerDelegate) folderTitleStyle(pi PickerItem, index, selected int) lipgloss.Style {
	st := d.titleStyleFor(pi, index, selected)
	if (pi.Folder && !pi.Flat) || pi.Bold {
		st = st.Bold(true)
	}
	return st
}

func (d pickerDelegate) Render(w io.Writer, m list.Model, index int, item list.Item) {
	pi, ok := item.(PickerItem)
	if ok && pi.Section {
		renderSection(w, m.Width(), d.maxRowW, pi)
		return
	}
	if ok && pi.Disabled {
		d.renderDisabled(w, m, pi, time.Now())
		return
	}
	d.renderCentered(w, m, index, item)
}

func (d pickerDelegate) renderCentered(w io.Writer, m list.Model, index int, item list.Item) {
	if m.Width() <= 0 {
		return
	}
	pi, _ := item.(PickerItem)
	desc := pi.Sub

	textWidth := m.Width()
	if textWidth <= 0 {
		textWidth = 1
	}
	avail := textWidth
	if isTerminalValue(pi.Value) {
		avail -= terminalBoxPad
		if avail < 1 {
			avail = 1
		}
	}
	suffixW := lipgloss.Width(pi.Suffix)
	titleAvail := avail - 3 - d.badgeSlot - suffixW - d.trailSlot
	if titleAvail < 1 {
		titleAvail = 1
	}
	marqueeKey := pi.Value + "\x00" + pi.Display + "\x00" + pi.Sub
	now := time.Now()
	title := MarqueeText(pi.Display, titleAvail, now)
	if index == m.Index() {
		title = selectedMarqueeText(marqueeKey, pi.Display, titleAvail, now)
	}
	suffix := ""
	if pi.Suffix != "" {
		suffix = StyleDisabled.Render(pi.Suffix)
	}
	titleStyled := ""
	styled := d.folderTitleStyle(pi, index, m.Index()).Render(title)
	if pi.Dim {
		r := []rune(title)
		n := pi.DimPrefix
		if n > len(r) {
			n = len(r)
		}
		if n < 0 {
			n = 0
		}
		styled = d.folderTitleStyle(pi, index, m.Index()).Render(string(r[:n])) +
			StyleDisabled.Render(string(r[n:]))
	}
	titleStyled = d.leadCell(pi, index == m.Index()) + styled + suffix + d.trailingCell(pi)
	indicator := "   "
	if index == m.Index() {
		glyph := "▶ "
		if pi.Fold != "" {
			glyph = pi.Fold + " "
		}
		if d.cursorGlyph != "" {
			glyph = d.cursorGlyph
		}
		indicator = " " + lipgloss.NewStyle().Foreground(ColorAccent).Bold(true).Render(glyph)
	}
	row := indicator + titleStyled
	if d.ShowDescription && desc != "" {
		descAvail := avail - 3 - d.badgeSlot
		if descAvail < 1 {
			descAvail = 1
		}
		if index == m.Index() {
			desc = selectedMarqueeText(marqueeKey, desc, descAvail, now)
		} else {
			desc = MarqueeText(desc, descAvail, now)
		}
		descStyled := d.descStyle(index, m.Index()).Render(desc)
		row += "\n" + "   " + strings.Repeat(" ", d.badgeSlot) + descStyled
	}
	fmt.Fprint(w, fitBlock(row, d.maxRowW, m.Width())) //nolint: errcheck
}

func (d pickerDelegate) titleStyle(index, selected int) lipgloss.Style {
	if index == selected {
		return lipgloss.NewStyle().Padding(0).Foreground(ColorAccent).Bold(true)
	}
	return lipgloss.NewStyle().Padding(0).Foreground(lipgloss.AdaptiveColor{
		Light: "#1a1a1a", Dark: "#dddddd",
	})
}

func (d pickerDelegate) descStyle(index, selected int) lipgloss.Style {
	if index == selected {
		return lipgloss.NewStyle().Padding(0).Foreground(ColorAccent)
	}
	return lipgloss.NewStyle().Padding(0).Foreground(lipgloss.AdaptiveColor{
		Light: "#A49FA5", Dark: "#777777",
	})
}

func (d pickerDelegate) renderDisabled(w io.Writer, m list.Model, pi PickerItem, now time.Time) {
	if m.Width() <= 0 {
		return
	}
	textWidth := m.Width()
	if textWidth <= 0 {
		textWidth = 1
	}
	avail := textWidth
	if isTerminalValue(pi.Value) {
		avail -= terminalBoxPad
		if avail < 1 {
			avail = 1
		}
	}
	suffixW := lipgloss.Width(pi.Suffix)
	titleAvail := avail - 3 - d.badgeSlot - suffixW - d.trailSlot
	if titleAvail < 1 {
		titleAvail = 1
	}
	title := MarqueeText(pi.Display, titleAvail, now)
	suffix := ""
	if pi.Suffix != "" {
		suffix = StyleDisabled.Render(pi.Suffix)
	}
	var titleStyled string
	if isTerminalValue(pi.Value) {
		titleStyled = terminalRowStyle(true, false).Render(title)
	} else {
		titleStyled = StyleDisabled.Render(title)
	}
	row := "   " + d.badgeCell(pi) + titleStyled + suffix + d.trailingCell(pi)
	if d.ShowDescription && pi.Sub != "" {
		descAvail := avail - 3 - d.badgeSlot
		if descAvail < 1 {
			descAvail = 1
		}
		desc := MarqueeText(pi.Sub, descAvail, now)
		row += "\n" + "   " + d.badgeCell(pi) + StyleDisabled.Render(desc)
	}
	fmt.Fprint(w, fitBlock(row, d.maxRowW, m.Width())) //nolint: errcheck
}

func RowsWidth(items []PickerItem) int {
	if len(items) == 0 {
		return 0
	}
	rowW, _, _, _ := rowMetrics(items)
	return rowW
}

func (p Picker) SetContentWidth(w int) Picker {
	p.contentW = w
	if p.ready {
		return p.applyPin()
	}
	return p
}

func newPickerDelegate(maxRowW, badgeSlot, trailSlot int, compact bool) pickerDelegate {
	return newPickerDelegateCursor(maxRowW, badgeSlot, trailSlot, compact, "")
}

func newPickerDelegateCursor(maxRowW, badgeSlot, trailSlot int, compact bool, cursorGlyph string) pickerDelegate {
	d := list.NewDefaultDelegate()
	d = *tuneDelegate(d, compact)
	return pickerDelegate{DefaultDelegate: d, maxRowW: maxRowW, badgeSlot: badgeSlot, trailSlot: trailSlot, cursorGlyph: cursorGlyph}
}

func (p Picker) BusyGlyph() string { return p.busyGlyph }

func (p Picker) SetBusyGlyph(glyph string) Picker {
	if !p.ready {
		return p
	}
	p.busyGlyph = glyph
	p.list.SetDelegate(newPickerDelegateCursor(p.rowW, p.badgeSlot, p.trailSlot, p.compact, glyph))
	return p
}

func tuneDelegate(d list.DefaultDelegate, compact bool) *list.DefaultDelegate {
	d.SetSpacing(0)
	if compact {
		d.ShowDescription = false
		d.SetHeight(1)
	}
	return &d
}

type Picker struct {
	list       list.Model
	ready      bool
	helpOpen   bool
	extraHints []string
	helpNote   string
	panelW     int

	contentW                   int
	rowW, badgeSlot, trailSlot int
	compact                    bool
	treeOpen                   map[string]bool
	foldKeys                   bool
	busyGlyph                  string

	allItems      []PickerItem
	searchItems   []PickerItem
	searchOpen    bool
	searchQuery   string
	searchPrev    string
	searchPrevIdx int
	panelH        int
}

func NewPicker(header string, items []PickerItem) Picker { return newPicker(header, items, Picker{}) }

func (p Picker) WithTree(open map[string]bool) Picker {
	p.treeOpen = open
	return p
}

func (p Picker) WithFoldState() Picker {
	p.foldKeys = true
	return p
}

// WithSearchItems supplies the full flattened set searched while ctrl+k is
// open (collapsed tree children are not in the visible rows).
func (p Picker) WithSearchItems(items []PickerItem) Picker {
	p.searchItems = append([]PickerItem(nil), items...)
	if p.searchOpen && p.searchQuery != "" {
		p = p.applySearch(true)
	}
	return p
}

// WithSearchState restores an active search across a host rebuild.
func (p Picker) WithSearchState(open bool, query string) Picker {
	p.searchOpen = open
	p.searchQuery = query
	if !open {
		p.searchQuery = ""
	}
	p = p.applySearch(false)
	if p.searchOpen && p.searchQuery != "" {
		p = p.clampDisabled(1)
	}
	return p
}

func (p Picker) Searching() bool     { return p.searchOpen }
func (p Picker) SearchQuery() string { return p.searchQuery }

func (p Picker) SearchStatus() string {
	items := p.list.Items()
	total, pos := 0, 0
	sel := p.list.Index()
	for i, it := range items {
		if pi, ok := it.(PickerItem); ok && inert(pi) {
			continue
		}
		total++
		if i <= sel {
			pos = total
		}
	}
	return fmt.Sprintf("%d/%d", pos, total)
}

func pickerSearchNorm(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// SearchNorm is the query normalisation every mosquito search uses: lowercase,
// letters and digits only, so spacing and punctuation never matter.
func SearchNorm(s string) string { return pickerSearchNorm(s) }

// SearchMatch reports whether text matches query with the Picker's rules. An
// empty query matches everything. Hand-rolled pickers (mixbay's EVO preset
// list) use it so ctrl+k behaves the same there.
func SearchMatch(text, query string) bool {
	q := pickerSearchNorm(query)
	return q == "" || strings.Contains(pickerSearchNorm(text), q)
}

func (p Picker) listItemsFrom(items []PickerItem) []list.Item {
	litems := make([]list.Item, len(items))
	for i, it := range items {
		litems[i] = it
	}
	return litems
}

func (p Picker) applySearch(jumpFirst bool) Picker {
	if !p.ready {
		return p
	}
	items := p.allItems
	if p.searchOpen && pickerSearchNorm(p.searchQuery) != "" {
		src := p.searchItems
		if src == nil {
			src = p.allItems
		}
		items = make([]PickerItem, 0, len(src))
		for _, it := range src {
			if it.Section || it.Heading {
				continue
			}
			if SearchMatch(it.Display+" "+it.Sub+" "+it.Suffix+" "+it.Search, p.searchQuery) {
				items = append(items, it)
			}
		}
	}
	p.list.SetItems(p.listItemsFrom(items))
	if jumpFirst && len(items) > 0 {
		p.list.Select(0)
		p = p.clampDisabled(1)
	}
	if p.panelW > 0 || p.panelH > 0 {
		p = p.resizeList()
	}
	return p
}

func (p Picker) openSearch() Picker {
	p.searchOpen = true
	p.searchQuery = ""
	p.searchPrev = p.SelectedValue()
	p.searchPrevIdx = p.list.Index()
	p = p.applySearch(false)
	return p.resizeList()
}

func (p Picker) closeSearch() Picker {
	if !p.searchOpen {
		return p
	}
	prev, idx := p.searchPrev, p.searchPrevIdx
	cur := p.SelectedValue()
	p.searchOpen = false
	p.searchQuery = ""
	p = p.applySearch(false)
	for _, want := range []string{prev, cur} {
		if want == "" {
			continue
		}
		for i, it := range p.Items() {
			if it.Value == want {
				return p.SelectIndex(i).resizeList()
			}
		}
	}
	if idx < 0 {
		idx = 0
	}
	return p.SelectIndex(idx).resizeList()
}

func (p Picker) SelectValue(value string) Picker {
	if value == "" {
		return p
	}
	for i, it := range p.Items() {
		if it.Value == value {
			return p.SelectIndex(i)
		}
	}
	return p
}

func rowMetrics(items []PickerItem) (maxRowW, badgeSlot, trailSlot int, hasSub bool) {
	trailSlot = trailingBadgeGap + 1
	for _, it := range items {
		if it.Folder {
			if bw := lipgloss.Width(FolderClosed) + 1; bw > badgeSlot {
				badgeSlot = bw
			}
		}
		if it.Badge != "" {
			if bw := lipgloss.Width(it.Badge) + 1; bw > badgeSlot {
				badgeSlot = bw
			}
		}
		if it.TrailingBadge != "" {
			if tw := lipgloss.Width(it.TrailingBadge) + trailingBadgeGap; tw > trailSlot {
				trailSlot = tw
			}
		}
	}
	for _, it := range items {
		if it.Sub != "" {
			hasSub = true
		}
		w := lipgloss.Width("  "+" "+it.Display) + 1 + badgeSlot + trailSlot + lipgloss.Width(it.Suffix)
		if isTerminalValue(it.Value) || it.Section {
			w += terminalBoxPad
		}
		if w > maxRowW {
			maxRowW = w
		}
	}
	return maxRowW, badgeSlot, trailSlot, hasSub
}

func newPicker(header string, items []PickerItem, p0 Picker) Picker {
	litems := make([]list.Item, len(items))
	maxRowW, badgeSlot, trailSlot, hasSub := rowMetrics(items)
	delegate := newPickerDelegate(maxRowW, badgeSlot, trailSlot, !hasSub)
	for i, it := range items {
		litems[i] = it
	}
	l := list.New(litems, delegate, 0, 0)
	l.Title = header
	l.Styles.Title = StyleHeader
	l.SetShowTitle(false)
	l.SetShowStatusBar(false)
	l.SetFilteringEnabled(false)
	l.SetShowHelp(false)
	p := Picker{list: l, ready: true, contentW: p0.contentW, panelW: p0.panelW, rowW: maxRowW, badgeSlot: badgeSlot, trailSlot: trailSlot, compact: !hasSub, allItems: append([]PickerItem(nil), items...)}
	p = p.clampDisabled(1)
	p = p.applyPin()
	return p
}

func (p Picker) applyPin() Picker {
	if !p.ready {
		return p
	}
	w := p.contentW
	if w < p.rowW {
		w = p.rowW
	}
	if w == p.rowW {
		return p
	}
	p.rowW = w
	p.list.SetDelegate(newPickerDelegateCursor(w, p.badgeSlot, p.trailSlot, p.compact, p.busyGlyph))
	return p
}

const searchZoneRows = 3

func (p Picker) SetSize(w, h int) Picker {
	if !p.ready {
		return p
	}
	p.panelW = w
	p.panelH = h
	return p.resizeList()
}

func (p Picker) resizeList() Picker {
	w := p.panelW
	h := p.panelH
	if p.searchOpen {
		h -= searchZoneRows
		if h < 1 {
			h = 1
		}
	}
	p.list.Paginator.TotalPages = 1
	for i := 0; i < 4; i++ {
		perPage, total := p.list.Paginator.PerPage, p.list.Paginator.TotalPages
		p.list.SetSize(w, h)
		if p.list.Paginator.PerPage == perPage && p.list.Paginator.TotalPages == total {
			break
		}
	}
	return p
}

func (p Picker) SetHelpKeys(keys ...key.Binding) Picker {
	p.list.AdditionalShortHelpKeys = func() []key.Binding { return keys }
	p.list.AdditionalFullHelpKeys = func() []key.Binding { return keys }
	p.extraHints = nil
	for _, k := range keys {
		if h := k.Help(); h.Key != "" {
			p.extraHints = append(p.extraHints, h.Key+" "+h.Desc)
		}
	}
	return p
}

func (p Picker) SetHelpNote(note string) Picker {
	p.helpNote = note
	return p
}

func (p Picker) ShortcutsHint() string {
	if !p.ready {
		return ""
	}
	isTree := p.treeOpen != nil || p.foldKeys
	hasEnterHint := false
	for _, h := range p.extraHints {
		if strings.HasPrefix(h, "enter ") {
			hasEnterHint = true
			break
		}
	}
	nav := []string{"↑/k up", "↓/j down"}
	if !hasEnterHint {
		if isTree {
			nav = append(nav, "enter select")
		} else {
			nav = append(nav, "enter/l select")
		}
	}
	if p.searchOpen {
		return StyleHelp.Render(fmt.Sprintf("search %s · ctrl+k close · esc clear", p.SearchStatus()))
	}
	tail := []string{"ctrl+k search", "esc/h/q back", "? help", scrollPageHint}

	extras := append([]string{}, p.extraHints...)

	var primary, rest []string
	for _, h := range extras {
		if strings.HasPrefix(h, "enter ") {
			if !isTree {
				h = strings.Replace(h, "enter ", "enter/l ", 1)
			}
			primary = append(primary, h)
		} else if isTree && (strings.HasSuffix(h, " fold/unfold") || strings.HasSuffix(h, " fold")) {
			primary = append(primary, h)
		} else {
			rest = append(rest, h)
		}
	}
	extras = rest

	fit := func() string {
		parts := append(append([]string{}, nav...), primary...)
		parts = append(parts, extras...)
		parts = append(parts, tail...)
		return strings.Join(parts, " · ")
	}

	plain := fit()
	w := p.panelW
	if w <= 0 || lipgloss.Width(plain) <= w {
		return StyleHelp.Render(plain)
	}

	// Paging goes first: rows and actions matter more in a narrow bar.
	if idx := indexOf(tail, scrollPageHint); idx >= 0 {
		tail = append(tail[:idx], tail[idx+1:]...)
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	if idx := indexOf(tail, "? help"); idx >= 0 {
		tail = append(tail[:idx], tail[idx+1:]...)
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	for _, k := range []string{"↑/k up", "↓/j down", "enter/l select"} {
		if idx := indexOf(nav, k); idx >= 0 {
			nav = append(nav[:idx], nav[idx+1:]...)
			if lipgloss.Width(fit()) <= w {
				return StyleHelp.Render(fit())
			}
		}
	}
	for len(extras) > 0 {
		extras = extras[:len(extras)-1]
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	if idx := indexOf(tail, "esc/h/q back"); idx >= 0 {
		tail = append(tail[:idx], tail[idx+1:]...)
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	return StyleHelp.Render(TruncateLine(fit(), w))
}

func indexOf(hay []string, needle string) int {
	for i, h := range hay {
		if h == needle {
			return i
		}
	}
	return -1
}

func (p Picker) Init() tea.Cmd { return nil }

func (p Picker) Update(msg tea.Msg) (Picker, tea.Cmd) {
	if !p.ready {
		return p, nil
	}
	if mm, ok := msg.(tea.MouseMsg); ok && mm.Action == tea.MouseActionPress {
		switch mm.Button {
		case tea.MouseButtonWheelUp:
			out, _ := p.advanceUp()
			return out, nil
		case tea.MouseButtonWheelDown:
			out, _ := p.advanceDown()
			return out, nil
		}
	}
	switch m := msg.(type) {
	case tea.KeyMsg:
		k := m.String()
		if k == "ctrl+k" {
			if p.searchOpen {
				return p.closeSearch(), nil
			}
			return p.openSearch(), nil
		}
		if p.searchOpen {
			switch k {
			case "esc":
				return p.closeSearch(), nil
			case "backspace":
				if p.searchQuery == "" {
					return p, nil
				}
				r := []rune(p.searchQuery)
				p.searchQuery = string(r[:len(r)-1])
				return p.applySearch(p.searchQuery != ""), nil
			}
			if m.Type == tea.KeyRunes && len(m.Runes) > 0 {
				for _, r := range m.Runes {
					if !unicode.IsPrint(r) {
						return p, nil
					}
				}
				p.searchQuery += string(m.Runes)
				return p.applySearch(true), nil
			}
			if key.Matches(m, p.list.KeyMap.CursorDown, p.list.KeyMap.CursorUp,
				p.list.KeyMap.NextPage, p.list.KeyMap.PrevPage,
				p.list.KeyMap.GoToStart, p.list.KeyMap.GoToEnd) {
				var cmd tea.Cmd
				p.list, cmd = p.list.Update(msg)
				if dir, isNav := navDirection(m, &p.list); isNav {
					p = p.clampDisabled(dir)
				}
				return p, cmd
			}
			return p, nil
		}
		if k == "/" {
			return p.openSearch(), nil
		}
		switch {
		case key.Matches(m, key.NewBinding(key.WithKeys("ctrl+c", "esc", "h", "q", "backspace"))):
			return p, func() tea.Msg { return PickerResultMsg{Canceled: true} }
		case key.Matches(m, key.NewBinding(key.WithKeys("enter"))):
			return p.confirm()
		case key.Matches(m, key.NewBinding(key.WithKeys("l"))):
			if p.treeOpen != nil {
				return p.toggleFold()
			}
			if p.foldKeys {
				return p.toggleFoldSort()
			}
			return p.confirm()
		case key.Matches(m, key.NewBinding(key.WithKeys("tab"))):
			if it, ok := p.list.SelectedItem().(PickerItem); ok {
				if tabInert(it) {
					return p, nil
				}
				now := time.Now()
				if it.Value == tabGuardValue && now.Sub(tabGuardAt) < tabRepeatWindow {
					tabGuardAt = now
					if tabGuardCount < 2 {
						tabGuardCount++
						tabGuardEmit = now
						return p, func() tea.Msg { return PickerToggleMsg{Value: it.Value} }
					}
					if now.Sub(tabGuardEmit) < tabRepeatInterval {
						return p, nil
					}
					tabGuardEmit = now
					return p, func() tea.Msg { return PickerToggleMsg{Value: it.Value} }
				}
				tabGuardValue, tabGuardCount, tabGuardAt, tabGuardEmit = it.Value, 1, now, now
				return p, func() tea.Msg { return PickerToggleMsg{Value: it.Value} }
			}
			return p, nil
		case key.Matches(m, key.NewBinding(key.WithKeys("x"))):
			return p, func() tea.Msg { return PickerActionMsg{Key: "x"} }
		case key.Matches(m, key.NewBinding(key.WithKeys("?"))):
			p.helpOpen = !p.helpOpen
			return p, nil
		case key.Matches(m, key.NewBinding(key.WithKeys("down", "j"))):
			out, moved := p.advanceDown()
			if !moved {
				return p, nil
			}
			return out, nil
		case key.Matches(m, key.NewBinding(key.WithKeys("up", "k"))):
			out, moved := p.advanceUp()
			if !moved {
				return p, nil
			}
			return out, nil
		case key.Matches(m, key.NewBinding(key.WithKeys("left"))):
			return p.foldKey(-1)
		case key.Matches(m, key.NewBinding(key.WithKeys("right"))):
			return p.foldKey(1)
		}
	}
	var cmd tea.Cmd
	p.list, cmd = p.list.Update(msg)
	if km, ok := msg.(tea.KeyMsg); ok {
		if dir, isNav := navDirection(km, &p.list); isNav {
			p = p.clampDisabled(dir)
		}
	}
	return p, cmd
}

func (p Picker) confirm() (Picker, tea.Cmd) {
	if it, ok := p.list.SelectedItem().(PickerItem); ok {
		if inert(it) {
			return p, nil
		}
		if it.Toggle != nil {
			return p, func() tea.Msg {
				return PickerToggleOptionMsg{Value: it.Value, Next: !it.Toggle.Value, Previous: it.Toggle.Value}
			}
		}
		return p, func() tea.Msg { return PickerResultMsg{Value: it.Value} }
	}
	return p, nil
}

func (p Picker) closedFolderParent() (string, bool) {
	v := p.SelectedValue()
	for _, it := range p.Items() {
		if it.Value == v && it.Folder && it.Fold == FoldCollapsed {
			return TreeParentCategory(p.Items(), v)
		}
	}
	return "", false
}

func (p Picker) toggleFold() (Picker, tea.Cmd) {
	if parent, ok := p.closedFolderParent(); ok {
		return p.SelectValue(parent), nil
	}
	folder, focusOnly, ok := TreeFoldIntent(p.Items(), p.SelectedValue())
	if !ok {
		return p, nil
	}
	open := !p.treeOpen[folder]
	if focusOnly {
		open = p.treeOpen[folder]
	}
	p.treeOpen[folder] = open
	return p, func() tea.Msg { return TreeFoldMsg{Folder: folder, Open: open, Cursor: folder} }
}

func (p Picker) toggleFoldSort() (Picker, tea.Cmd) {
	if parent, ok := p.closedFolderParent(); ok {
		return p.SelectValue(parent), nil
	}
	folder, focusOnly, ok := TreeFoldIntent(p.Items(), p.SelectedValue())
	if !ok {
		return p, nil
	}
	if focusOnly {
		return p.SelectValue(folder), nil
	}
	dir := 1
	for _, it := range p.Items() {
		if it.Value == folder && it.Fold == FoldExpanded {
			dir = -1
			break
		}
	}
	return p, func() tea.Msg { return PickerSortMsg{Dir: dir} }
}

func (p Picker) foldKey(dir int) (Picker, tea.Cmd) {
	if dir < 0 {
		if parent, ok := p.closedFolderParent(); ok {
			return p.SelectValue(parent), nil
		}
	}
	if p.treeOpen != nil {
		if folder, focusOnly, ok := TreeFoldIntent(p.Items(), p.SelectedValue()); ok {
			open := dir > 0
			if focusOnly && dir < 0 {
				open = p.treeOpen[folder]
			}
			p.treeOpen[folder] = open
			cursor := p.SelectedValue()
			if !open || focusOnly {
				cursor = folder
			}
			return p, func() tea.Msg {
				return TreeFoldMsg{Folder: folder, Open: open, Cursor: cursor}
			}
		}
	}
	return p, func() tea.Msg { return PickerSortMsg{Dir: dir} }
}

func (p Picker) advanceDown() (Picker, bool) {
	if !p.ready {
		return p, false
	}
	items := p.list.Items()
	n := len(items)
	start := p.list.Index()
	for i := start + 1; i < n; i++ {
		if it, ok := items[i].(PickerItem); ok && inert(it) {
			continue
		}
		p.list.Select(i)
		return p, true
	}
	return p, false
}

func (p Picker) advanceUp() (Picker, bool) {
	if !p.ready {
		return p, false
	}
	items := p.list.Items()
	start := p.list.Index()
	for i := start - 1; i >= 0; i-- {
		if it, ok := items[i].(PickerItem); ok && inert(it) {
			continue
		}
		p.list.Select(i)
		return p, true
	}
	return p, false
}

func navDirection(m tea.KeyMsg, l *list.Model) (int, bool) {
	switch {
	case key.Matches(m, l.KeyMap.CursorDown),
		key.Matches(m, l.KeyMap.NextPage),
		key.Matches(m, l.KeyMap.GoToEnd):
		return 1, true
	case key.Matches(m, l.KeyMap.CursorUp),
		key.Matches(m, l.KeyMap.PrevPage),
		key.Matches(m, l.KeyMap.GoToStart):
		return -1, true
	}
	return 0, false
}

func (p Picker) clampDisabled(dir int) Picker {
	total := len(p.list.Items())
	if total == 0 {
		return p
	}
	move := func(d int) {
		if d > 0 {
			p.list.CursorDown()
		} else {
			p.list.CursorUp()
		}
	}
	onDisabled := func() bool {
		it, ok := p.list.SelectedItem().(PickerItem)
		return !ok || inert(it)
	}
	for step := 0; step < total && onDisabled(); step++ {
		move(dir)
	}
	if !onDisabled() {
		return p
	}
	for step := 0; step < total && onDisabled(); step++ {
		move(-dir)
	}
	return p
}

const FrameRows = 2

func (p Picker) View() string {
	if !p.ready {
		return ""
	}
	if p.helpOpen {
		return StyleModal.Render(p.FullHelpText())
	}
	p.list.Styles.Title = StyleHeader
	p.list.Styles.NoItems = lipgloss.NewStyle().
		Foreground(ColorSubtle).
		Width(p.list.Width()).
		Align(lipgloss.Center)
	body := p.list.View()
	if p.searchOpen {
		body += "\n" + p.filterBox()
	}
	return StyleFrame.Render(body)
}

func (p Picker) filterBox() string {
	inner := p.searchQuery + "▏"
	if p.searchQuery == "" {
		inner = lipgloss.NewStyle().Foreground(ColorDisabled).Render("search")
	}
	fieldW := 44
	if p.panelW > 0 {
		if maxW := p.panelW - 10; maxW < fieldW {
			fieldW = maxW
		}
	}
	if fieldW < 1 {
		fieldW = 1
	}
	inner = ansi.Truncate(inner, fieldW, "…")
	inner = lipgloss.NewStyle().Width(fieldW).Align(lipgloss.Center).Render(inner)
	box := lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(ColorAccent).
		Foreground(ColorAccent).
		Padding(0, 4).
		Render(inner)
	w := p.panelW
	if w <= 0 {
		return box
	}
	return lipgloss.NewStyle().Width(w).Align(lipgloss.Center).Render(box)
}

func (p Picker) FullHelpText() string {
	base := []string{
		"↑/k · ↓/j      move (no wrap)",
	}
	if p.treeOpen != nil || p.foldKeys {
		base = append(base, "enter          select the highlighted row")
	} else {
		base = append(base, "enter/l        select the highlighted row")
	}
	base = append(base,
		"pgup/pgdn · b/f · u/d  page by a screen",
		"home/end · g/G jump to the first / last row",
		"ctrl+k · /     search the rows on this page",
	)
	if p.treeOpen != nil || p.foldKeys {
		base = append(base, "l              toggle the folder the cursor is in")
	}
	base = append(base,
		"esc/h/q · ctrl+c cancel / back",
		"?              close this help",
	)
	extras := append([]string{}, p.extraHints...)
	if p.treeOpen == nil && !p.foldKeys {
		for i, h := range extras {
			if strings.HasPrefix(h, "enter ") {
				extras[i] = strings.Replace(h, "enter ", "enter/l ", 1)
			}
		}
	}
	all := append(base, extras...)
	lines := []string{
		StyleHeader.Render("Shortcuts"),
		"",
		StyleHelp.Render(strings.Join(all, "\n")),
		"",
	}
	if p.helpNote != "" {
		lines = append(lines, StyleHelp.Render(p.helpNote), "")
	}
	lines = append(lines, StyleHelp.Render("press ? or any other key to close"))
	return lipgloss.JoinVertical(lipgloss.Center, lines...)
}

func (p Picker) Index() int {
	if !p.ready {
		return 0
	}
	return p.list.Index()
}

func (p Picker) Items() []PickerItem {
	out := make([]PickerItem, 0, len(p.list.Items()))
	for _, it := range p.list.Items() {
		if pi, ok := it.(PickerItem); ok {
			out = append(out, pi)
		}
	}
	return out
}

func (p Picker) VisibleRows() int {
	if !p.ready {
		return 0
	}
	return p.list.Paginator.PerPage
}

func (p Picker) SelectIndex(i int) Picker {
	if !p.ready {
		return p
	}
	n := len(p.list.Items())
	if n == 0 {
		return p
	}
	if i < 0 {
		i = 0
	}
	if i >= n {
		i = n - 1
	}
	p.list.Select(i)
	p = p.clampDisabled(1)
	return p
}

func (p Picker) SelectedValue() string {
	if it, ok := p.list.SelectedItem().(PickerItem); ok {
		return it.Value
	}
	return ""
}

func blockFor(maxRowW, listW int) int {
	if maxRowW <= 0 || maxRowW > listW {
		return listW
	}
	return maxRowW
}

func fitBlock(row string, maxRowW, listW int) string {
	block := blockFor(maxRowW, listW)
	row = lipgloss.NewStyle().Width(block).Align(lipgloss.Left).Render(truncateToLines(row, block))
	return lipgloss.NewStyle().Width(listW).MaxWidth(listW).Align(lipgloss.Center).Render(row)
}

func truncateToLines(s string, w int) string {
	lines := strings.Split(s, "\n")
	for i, l := range lines {
		lines[i] = ansi.Truncate(l, w, "")
	}
	return strings.Join(lines, "\n")
}
