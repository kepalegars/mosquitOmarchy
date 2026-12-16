package main

import (
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
	tuikit "mosquitomarchy.local/tui-kit"
)

const (
	evoSliderW      = 69
	evoBoxIW        = evoSliderW + 2
	evoSliderOff    = 2
	evoPickerListH  = 6
	evoMinSectionIW = 17
	evoMinPanHalf   = 7
	evoColGap       = 1
	evoPanMin       = -100.0
	evoPanMax       = 100.0
	evoMixDbMin     = -128.0
	evoMixDbMax     = 6.0
	evoControlsTop  = 2
	evoControlsTail = 5
	evoHsep         = " · "

	evoCoarseDb  = 5.0
	evoFineDb    = 1.0
	evoCoarsePan = 25.0
	evoFinePan   = 5.0
)

const (
	boxTL, boxH, boxTR = '╭', '─', '╮'
	boxV, boxBL, boxBR = '│', '╰', '╯'
	busBL              = '╚'
	busH               = '═'
	busJStart, busJTUp = '╘', '╧'
	busJTDown          = '╦'
	busTR              = '╗'
	slFull             = '▬'
	arrowR             = '▶'
	arrowD, arrowU     = '↓', '↑'
	evoTabSym          = "Tab"
)

const (
	evoWinControls = iota
	evoWinMixer
	evoWinLevels
)

const (
	cNone = iota
	cGreen
	cRed
	cCyan
	cYellow
	cWhite
	cBlue
	cAccent
	cOnAccent
	cBorder
)

type evoStyle struct {
	col, bg   int
	bold, dim bool
	rev       bool
}

var (
	evoDim     = evoStyle{col: cWhite, dim: true}
	evoVal     = evoStyle{col: cWhite}
	evoBold    = evoStyle{col: cWhite, bold: true}
	evoBoldDim = evoStyle{col: cWhite, bold: true, dim: true}
)

type evoCell struct {
	r       rune
	st      evoStyle
	hasRune bool
}

type evoCanvas struct {
	w, h  int
	cells []evoCell
}

func newEvoCanvas(w, h int) *evoCanvas {
	c := &evoCanvas{w: w, h: h, cells: make([]evoCell, w*h)}
	for i := range c.cells {
		c.cells[i] = evoCell{r: ' '}
	}
	return c
}

func (c *evoCanvas) put(x, y int, s string, st evoStyle) {
	if y < 0 || y >= c.h {
		return
	}
	col := 0
	for _, r := range s {
		xx := x + col
		if xx >= 0 && xx < c.w {
			c.cells[y*c.w+xx] = evoCell{r: r, st: st, hasRune: true}
		}
		col++
	}
}

func (c *evoCanvas) repeat(x, y, n int, r rune, st evoStyle) {
	for i := 0; i < n; i++ {
		c.put(x+i, y, string(r), st)
	}
}

func (c *evoCanvas) render(pal [10]lipgloss.Color) string {
	var b strings.Builder
	for y := 0; y < c.h; y++ {
		end := c.w
		for end > 0 {
			cell := c.cells[y*c.w+end-1]
			if cell.r != ' ' || cell.st != (evoStyle{}) {
				break
			}
			end--
		}
		x := 0
		for x < end {
			cell := c.cells[y*c.w+x]
			j := x + 1
			for j < end && c.cells[y*c.w+j].st == cell.st {
				j++
			}
			var run strings.Builder
			for k := x; k < j; k++ {
				run.WriteRune(c.cells[y*c.w+k].r)
			}
			if cell.st == (evoStyle{}) {
				b.WriteString(run.String())
			} else {
				b.WriteString(evoStyleFor(pal, cell.st).Render(run.String()))
			}
			x = j
		}
		if y < c.h-1 {
			b.WriteByte('\n')
		}
	}
	return b.String()
}

func evoStyleFor(pal [10]lipgloss.Color, st evoStyle) lipgloss.Style {
	s := lipgloss.NewStyle()
	if st.col != cNone {
		s = s.Foreground(pal[st.col])
	}
	if st.bg != cNone {
		s = s.Background(pal[st.bg])
	}
	if st.bold {
		s = s.Bold(true)
	}
	if st.dim {
		s = s.Faint(true)
	}
	if st.rev {
		s = s.Reverse(true)
	}
	return s
}

type evoUI struct {
	spec      drivers.Spec
	window    int
	sub       int
	cursor    int
	mxSection int
	mxParam   int
	mixBus    int
	artistMix bool
	inStereo  [2]bool
	outMono   [2]bool
	inMono    [4]evoInputSetting
	inStereoV [2]evoInputSetting
	outMonoV  [4]evoOutputSetting
	outStereo [2]evoOutputSetting
	modesSet  bool
	dotLit    bool
	caretOn   bool

	animGen int
	anims   map[string]evoAnim

	numBuf    string
	statusMsg string
	statusErr bool
	statusGen int

	mode       int
	fileList   []string
	fileCursor int
	fileScroll int
	fileQuery  string
	fileSearch bool
	fileInput  string
	renaming   bool
	renameFrom string
	caretPos   int
}

func (u *evoUI) setWindow(w int) {
	u.window = w
}

// pickerVisible lists the rows the picker shows: fileList indexes matching the
// search, then the "new preset" row (len(fileList)) in save mode.
func (u *evoUI) pickerVisible() []int {
	out := make([]int, 0, len(u.fileList)+1)
	q := strings.ToLower(u.fileQuery)
	for i, f := range u.fileList {
		if q == "" || strings.Contains(strings.ToLower(f), q) {
			out = append(out, i)
		}
	}
	if u.mode == 1 {
		out = append(out, len(u.fileList))
	}
	return out
}

func (u *evoUI) pickerCount() int { return len(u.pickerVisible()) }

func (u *evoUI) pickerSelPos() int {
	for pos, idx := range u.pickerVisible() {
		if idx == u.fileCursor {
			return pos
		}
	}
	return 0
}

func (u *evoUI) pickerScrollTo(pos, n int) {
	if pos < u.fileScroll {
		u.fileScroll = pos
	} else if pos >= u.fileScroll+evoPickerListH {
		u.fileScroll = pos - evoPickerListH + 1
	}
	if u.fileScroll > n-evoPickerListH {
		u.fileScroll = n - evoPickerListH
	}
	if u.fileScroll < 0 {
		u.fileScroll = 0
	}
}

func (u *evoUI) pickerLast() {
	vis := u.pickerVisible()
	if len(vis) == 0 {
		return
	}
	u.fileCursor = vis[len(vis)-1]
	u.pickerScrollTo(len(vis)-1, len(vis))
}

// pickerFirst matches the shared search: every query change jumps to the
// first row that still matches.
func (u *evoUI) pickerFirst() {
	vis := u.pickerVisible()
	if len(vis) == 0 {
		return
	}
	u.fileCursor = vis[0]
	u.fileScroll = 0
}

func (u *evoUI) pickerCloseSearch() {
	u.fileSearch, u.fileQuery = false, ""
	if len(u.fileList) == 0 {
		u.fileCursor, u.fileScroll = 0, 0
		return
	}
	if u.fileCursor >= len(u.fileList) {
		u.fileCursor = len(u.fileList) - 1
	}
	u.pickerScrollTo(u.pickerSelPos(), u.pickerCount())
}

// pickerSearchable: only the load picker has no text field of its own, so
// ctrl+k never steals a keystroke from the save/rename name input.
func (u *evoUI) pickerSearchable() bool { return u.mode == 2 && !u.renaming }

// evoSearchKey mirrors the shared Picker: letters type into the query, arrows
// and paging still move, esc closes and restores the previous row.
func (m *model) evoSearchKey(k string) tea.Cmd {
	u := &m.evo
	if k == "ctrl+k" || (k == "/" && !u.fileSearch) {
		if u.fileSearch {
			u.pickerCloseSearch()
		} else {
			u.fileSearch, u.fileQuery = true, ""
			u.pickerFirst()
		}
		return nil
	}
	switch k {
	case "esc":
		u.pickerCloseSearch()
	case "backspace":
		if r := []rune(u.fileQuery); len(r) > 0 {
			u.fileQuery = string(r[:len(r)-1])
			u.pickerFirst()
		}
	case "up":
		u.pickerMove(-1, false)
	case "down":
		u.pickerMove(1, false)
	case "pgup":
		u.pickerMove(-evoPickerListH, false)
	case "pgdn":
		u.pickerMove(evoPickerListH, false)
	case "home":
		u.pickerFirst()
	case "end":
		u.pickerLast()
	default:
		if len(k) == 1 && k[0] >= 32 && k[0] <= 126 {
			u.fileQuery += k
			u.pickerFirst()
		}
	}
	return nil
}

type evoPresetDeletedMsg struct {
	name string
	err  error
}

type evoElement struct {
	key     string
	sub     string
	label   string
	color   int
	link    string
	chanOut bool
}

type evoGroup struct {
	label    string
	elements []evoElement
}

type evoInputSetting struct {
	gain  float64
	muted bool
}

type evoOutputSetting struct {
	vol   float64
	muted bool
}

type evoMxSection struct {
	key    string
	label  string
	color  int
	params []string
}

func evoNumMixerSources(spec drivers.Spec) int { return (spec.MixerInputs - spec.NumInputs) / 2 }

func evoElements(spec drivers.Spec) []evoElement {
	var els []evoElement
	if spec.Caps.Volume || spec.Caps.Mute {
		els = append(els, evoElement{key: "output", sub: "volume", label: "OUT", color: cGreen})
	}
	if spec.Caps.Gain {
		for i := 0; i < spec.NumInputs; i++ {
			els = append(els, evoElement{key: fmt.Sprintf("input%d", i+1), sub: "gain", label: fmt.Sprintf("IN %d", i+1), color: cBlue})
		}
	}
	if spec.HasMonitor {
		els = append(els, evoElement{key: "monitor", label: "MONITOR", color: cCyan})
	}
	return els
}

func evoGroups(spec drivers.Spec) []evoGroup {
	if spec.NumOutPairs == 1 {
		return []evoGroup{{label: "All", elements: evoElements(spec)}}
	}
	var groups []evoGroup
	if spec.Caps.Gain {
		var inputs []evoElement
		for i := 0; i < spec.NumInputs; i++ {
			inputs = append(inputs, evoElement{key: fmt.Sprintf("input%d", i+1), sub: "gain", label: fmt.Sprintf("IN %d", i+1), color: cBlue})
		}
		groups = append(groups, evoGroup{label: "Inputs", elements: inputs})
	}
	if spec.Caps.Volume || spec.Caps.Mute {
		var outputs []evoElement
		for i := 0; i < spec.NumOutPairs; i++ {
			outputs = append(outputs, evoElement{key: fmt.Sprintf("output%d", i+1), sub: "volume", label: fmt.Sprintf("OUT %d|%d", i*2+1, i*2+2), color: cGreen})
		}
		groups = append(groups, evoGroup{label: "Outputs", elements: outputs})
	}
	if len(groups) == 0 {
		groups = append(groups, evoGroup{label: "All"})
	}
	return groups
}

func evoHasSubsections(spec drivers.Spec) bool { return len(evoGroups(spec)) > 1 }

func (u *evoUI) groups() []evoGroup {
	spec := u.spec
	if spec.NumOutPairs == 1 {
		return []evoGroup{{label: "All", elements: evoElements(spec)}}
	}
	var groups []evoGroup
	if spec.Caps.Gain {
		var inputs []evoElement
		for i := 0; i < spec.NumInputs; i++ {
			pair := i / 2
			if i%2 == 0 && pair < len(u.inStereo) && u.inStereo[pair] && i+1 < spec.NumInputs {
				inputs = append(inputs, evoElement{
					key: fmt.Sprintf("input%d", i+1), link: fmt.Sprintf("input%d", i+2),
					sub: "gain", label: fmt.Sprintf("IN %d|%d", i+1, i+2), color: cBlue,
				})
				i++
				continue
			}
			inputs = append(inputs, evoElement{key: fmt.Sprintf("input%d", i+1), sub: "gain", label: fmt.Sprintf("IN %d", i+1), color: cBlue})
		}
		groups = append(groups, evoGroup{label: "Inputs", elements: inputs})
	}
	if spec.Caps.Volume || spec.Caps.Mute {
		var outputs []evoElement
		for pair := 0; pair < spec.NumOutPairs; pair++ {
			if pair < len(u.outMono) && u.outMono[pair] {
				for ch := pair * 2; ch < pair*2+2; ch++ {
					outputs = append(outputs, evoElement{
						key: fmt.Sprintf("output%d", ch+1), sub: "volume",
						label: fmt.Sprintf("OUT %d", ch+1), color: cGreen, chanOut: true,
					})
				}
				continue
			}
			key := fmt.Sprintf("output%d", pair+1)
			label := fmt.Sprintf("OUT %d|%d", pair*2+1, pair*2+2)
			outputs = append(outputs, evoElement{key: key, sub: "volume", label: label, color: cGreen})
		}
		groups = append(groups, evoGroup{label: "Outputs", elements: outputs})
	}
	if len(groups) == 0 {
		groups = append(groups, evoGroup{label: "All"})
	}
	return groups
}

func (u *evoUI) activeElements() []evoElement {
	groups := u.groups()
	if evoHasSubsections(u.spec) {
		if u.sub < len(groups) {
			return groups[u.sub].elements
		}
		return groups[0].elements
	}
	return groups[0].elements
}

func (e evoElement) keys() []string {
	if e.link != "" {
		return []string{e.key, e.link}
	}
	return []string{e.key}
}

func (e evoElement) pair() int {
	var n int
	if _, err := fmt.Sscanf(e.key, "input%d", &n); err == nil {
		return (n - 1) / 2
	}
	if e.key == "output" {
		return 0
	}
	if _, err := fmt.Sscanf(e.key, "output%d", &n); err == nil {
		if e.chanOut {
			return (n - 1) / 2
		}
		return n - 1
	}
	return 0
}

func (e evoElement) meterKey() string {
	if e.link != "" {
		var n int
		fmt.Sscanf(e.key, "input%d", &n)
		return fmt.Sprintf("input%d_%d", n, n+1)
	}
	if !e.chanOut {
		return e.key
	}
	var n int
	fmt.Sscanf(e.key, "output%d", &n)
	return fmt.Sprintf("outputch%d", n)
}

func evoMixerRows(spec drivers.Spec) [][]evoMxSection {
	inSliders := []string{"pan", "volume"}
	outSliders := []string{"pan_l", "pan_r", "volume"}
	var inputs []evoMxSection
	for i := 0; i < spec.NumInputs; i++ {
		inputs = append(inputs, evoMxSection{
			key: fmt.Sprintf("input%d", i+1), label: fmt.Sprintf("IN %d", i+1),
			color: cBlue, params: append([]string{}, inSliders...),
		})
	}
	var outputs []evoMxSection
	for i := 0; i < evoNumMixerSources(spec); i++ {
		color := cGreen
		label := fmt.Sprintf("PC %d|%d", i*2+1, i*2+2)
		if i >= spec.NumOutPairs {
			color = cYellow
			label = fmt.Sprintf("LOOP %d|%d", i*2+1, i*2+2)
		}
		outputs = append(outputs, evoMxSection{key: fmt.Sprintf("output%d_%d", i*2+1, i*2+2), label: label, color: color, params: append([]string{}, outSliders...)})
	}
	return [][]evoMxSection{inputs, outputs}
}

func (u *evoUI) flatMx() []evoMxSection {
	rows := evoMixerRows(u.spec)
	var out []evoMxSection
	for _, r := range rows {
		out = append(out, r...)
	}
	return out
}

func evoElemValueIn(st drivers.Status, e evoElement) float64 {
	if e.chanOut {
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		if n >= 1 && n <= len(st.OutputChannels) {
			return st.OutputChannels[n-1].VolumeDb
		}
	}
	switch {
	case e.key == "monitor":
		if st.Monitor != nil {
			return float64(*st.Monitor)
		}
		return 0
	case strings.HasPrefix(e.key, "input"):
		var n int
		fmt.Sscanf(e.key, "input%d", &n)
		for _, in := range st.Inputs {
			if in.Name == fmt.Sprintf("input%d", n) {
				return in.GainDb
			}
		}
	case e.key == "output":
		if len(st.Outputs) > 0 {
			return st.Outputs[0].VolumeDb
		}
	default:
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		if n-1 >= 0 && n-1 < len(st.Outputs) {
			return st.Outputs[n-1].VolumeDb
		}
	}
	return 0
}

func (m model) evoElemValue(e evoElement) float64 { return evoElemValueIn(m.status, e) }

func (m model) evoDisplayElem(e evoElement) float64 {
	if !e.chanOut {
		if a, ok := m.evo.anims[e.key]; ok {
			return a.cur
		}
	}
	return m.evoElemValue(e)
}

func evoInputMuted(st drivers.Status, key string) bool {
	var n int
	fmt.Sscanf(key, "input%d", &n)
	for _, in := range st.Inputs {
		if in.Name == fmt.Sprintf("input%d", n) {
			return in.Muted
		}
	}
	return false
}

func evoInputPhantom(st drivers.Status, key string) bool {
	var n int
	fmt.Sscanf(key, "input%d", &n)
	for _, in := range st.Inputs {
		if in.Name == fmt.Sprintf("input%d", n) {
			return in.Phantom
		}
	}
	return false
}

func (m model) evoElemMuted(e evoElement) bool {
	if e.key == "monitor" {
		return false
	}
	if e.chanOut {
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		if n >= 1 && n <= len(m.status.OutputChannels) {
			return m.status.OutputChannels[n-1].Muted
		}
	}
	if strings.HasPrefix(e.key, "input") {
		for _, k := range e.keys() {
			if evoInputMuted(m.status, k) {
				return true
			}
		}
		return false
	}
	idx := 0
	if e.key != "output" {
		fmt.Sscanf(e.key, "output%d", &idx)
		if idx > 0 {
			idx--
		}
	}
	if idx >= 0 && idx < len(m.status.Outputs) {
		return m.status.Outputs[idx].Muted
	}
	return false
}

func (m model) evoElemPhantom(e evoElement) bool {
	if !strings.HasPrefix(e.key, "input") {
		return false
	}
	for _, k := range e.keys() {
		if evoInputPhantom(m.status, k) {
			return true
		}
	}
	return false
}

func (m model) evoElemRange(e evoElement) (float64, float64, float64) {
	switch {
	case e.key == "monitor":
		return 0, 100, 1
	case strings.HasPrefix(e.key, "input"):
		return m.status.Spec.GainMin, m.status.Spec.GainMax, 1
	default:
		return m.status.Spec.VolMin, m.status.Spec.VolMax, 1
	}
}

func clampf(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func (m model) evoElemFrac(e evoElement, val float64) float64 {
	lo, hi, _ := m.evoElemRange(e)
	if hi == lo {
		return 0
	}
	return clampf((val-lo)/(hi-lo), 0, 1)
}

func (m model) evoMxCell(section, param string) float64 {
	c := m.status.Mixer[drivers.MixerKey(section, m.evo.readBus())]
	switch param {
	case "volume":
		return c.VolumeDb
	case "pan":
		return c.Pan
	case "pan_l":
		return c.PanL
	case "pan_r":
		return c.PanR
	}
	return 0
}

type evoHint struct {
	key, desc string
	col       int
}

type evoRender struct {
	c       *evoCanvas
	m       model
	u       *evoUI
	spec    drivers.Spec
	boxAttr evoStyle
}

func (r *evoRender) put(x, y int, s string, st evoStyle) { r.c.put(x, y, s, st) }

func evoPalette() [10]lipgloss.Color {
	var p [10]lipgloss.Color
	p[cGreen] = tuikit.ColorGreen
	p[cRed] = tuikit.ColorRed
	p[cCyan] = tuikit.ColorCyan
	p[cYellow] = tuikit.ColorYellow
	p[cWhite] = tuikit.ColorOnSurface
	p[cBlue] = tuikit.ColorBlue
	p[cAccent] = tuikit.ColorAccent
	p[cOnAccent] = tuikit.BestContrastOn(tuikit.ColorAccent)
	p[cBorder] = tuikit.ColorOnSurface
	return p
}

func evoSecDim(spec drivers.Spec) (int, int) {
	if spec.NumOutPairs == 1 {
		return evoMinSectionIW + 10, evoMinPanHalf + 5
	}
	return evoMinSectionIW, evoMinPanHalf
}

func (r *evoRender) sectionIW() int { iw, _ := evoSecDim(r.spec); return iw }
func (r *evoRender) panHalf() int   { _, ph := evoSecDim(r.spec); return ph }
func (r *evoRender) maxPan() int    { return 2 }

func evoMeterRows(spec drivers.Spec) int {
	return 1
}

func (r *evoRender) sectionH() int { return r.maxPan()*2 + 5 + evoMeterRows(r.spec) }

func (r *evoRender) boxTop(row, cx int, label string, active bool, iw int, attr *evoStyle) {
	var st evoStyle
	switch {
	case attr != nil:
		st = *attr
	case active:
		st = evoStyle{col: cWhite, bold: true}
	default:
		st = evoStyle{col: cBorder, dim: true}
	}
	dashes := iw - len([]rune(label)) - 2
	if dashes < 0 {
		dashes = 0
	}
	r.put(cx, row, string(boxTL)+" ", st)
	r.put(cx+2, row, label, st)
	r.put(cx+2+len([]rune(label)), row, " "+strings.Repeat(string(boxH), dashes)+string(boxTR), st)
	r.boxAttr = st
}

func (r *evoRender) boxSide(row, cx, iw int) {
	r.put(cx, row, string(boxV), r.boxAttr)
	r.put(cx+iw+1, row, string(boxV), r.boxAttr)
}

func (r *evoRender) boxBot(row, cx, iw int) {
	r.put(cx, row, string(boxBL)+strings.Repeat(string(boxH), iw)+string(boxBR), r.boxAttr)
}

func (r *evoRender) hslider(row, x int, frac float64, muted, clip, sel bool, color, w int) {
	slots := w * 2
	filled := int(math.Round(float64(slots) * frac))
	if filled < 0 {
		filled = 0
	}
	if filled > slots {
		filled = slots
	}
	full, partial := filled/2, filled%2
	fillCol := color
	if muted {
		fillCol = cRed
	}
	fillSt := evoStyle{col: fillCol, dim: !sel}
	emptySt := evoStyle{col: cBorder, dim: !sel}
	pos := x
	if full > 0 {
		r.c.repeat(pos, row, full, slFull, fillSt)
		pos += full
	}
	if partial > 0 {
		r.put(pos, row, string(slFull), fillSt)
		pos++
	}
	if empty := w - full - partial; empty > 0 {
		r.c.repeat(pos, row, empty, boxH, emptySt)
	}
	if clip && w > 0 {
		r.c.put(x+w-1, row, string(slFull), evoStyle{col: cRed, bold: true})
	}
}

func (r *evoRender) panSlider(row, x int, frac float64, sel bool, color, w int) {
	half := w / 2
	fillSt := evoStyle{col: color, dim: !sel}
	emptySt := evoStyle{col: cBorder, dim: !sel}
	r.c.repeat(x, row, w, boxH, emptySt)
	leftSlots := int(math.Round((1 - frac) * float64(half) * 2))
	if leftSlots < 0 {
		leftSlots = 0
	}
	if leftSlots > half*2 {
		leftSlots = half * 2
	}
	rightSlots := half*2 - leftSlots
	lf, lp := leftSlots/2, leftSlots%2
	rf, rp := rightSlots/2, rightSlots%2
	if lf > 0 {
		r.c.repeat(x+half-lf, row, lf, slFull, fillSt)
	}
	if lp > 0 {
		r.put(x+half-lf-1, row, string(slFull), fillSt)
	}
	if rf > 0 {
		r.c.repeat(x+half+1, row, rf, slFull, fillSt)
	}
	if rp > 0 {
		r.put(x+half+1+rf, row, string(slFull), fillSt)
	}
	r.put(x+half, row, string(boxV), evoStyle{col: cWhite, bold: true})
}

func (r *evoRender) muteInd(row, x int, muted bool) {
	if muted {
		r.put(x, row, "[m]", evoStyle{col: cRed, bold: true})
	} else {
		r.put(x, row, "[m]", evoDim)
	}
}

func (r *evoRender) phantomInd(row, x int, on bool) {
	if on {
		r.put(x, row, "[48V]", evoStyle{col: cYellow, bold: true})
	} else {
		r.put(x, row, "[48V]", evoDim)
	}
}

func (r *evoRender) drawTabBar(row, cx, sectionW int) {
	lineAttr := evoStyle{col: cAccent}
	active := evoStyle{col: cOnAccent, bg: cAccent, bold: true}
	pages := r.m.pages()
	x := cx + 1
	activeX, activeW := -1, 0
	for _, p := range pages {
		attr := evoVal
		if r.u.window == p.win {
			attr = active
			activeX, activeW = x, len([]rune(p.label))
		}
		r.put(x, row, p.label, attr)
		x += len([]rune(p.label)) + 1
	}
	name := r.spec.Display
	if r.spec.Version != "" {
		name += " - " + r.spec.Version
	}
	dot := "● "
	dotAttr := evoStyle{col: cAccent}
	nameAttr := evoStyle{col: cAccent, bold: true}
	if !r.m.status.Online {
		dot, dotAttr = "○ ", evoStyle{col: cAccent}
		if r.u.dotLit {
			dotAttr.col = cRed
		}
	} else if !r.u.dotLit {
		dotAttr = evoVal
	}
	rightX := cx + sectionW - len([]rune(name)) - len([]rune(dot))
	r.put(rightX, row, dot, dotAttr)
	r.put(rightX+len([]rune(dot)), row, name, nameAttr)
	r.c.repeat(cx, row+1, sectionW, boxH, lineAttr)
	if activeX >= 0 {
		r.put(activeX, row+1, strings.Repeat(" ", activeW), lineAttr)
	}
}

func (r *evoRender) drawSection(row, cx, idx, sw, bw int, forceInactive bool) int {
	els := r.u.activeElements()
	e := els[idx]
	active := r.u.cursor == idx && !forceInactive
	val := r.m.evoDisplayElem(e)
	frac := r.m.evoElemFrac(e, val)
	muted := r.m.evoElemMuted(e)
	r.boxTop(row, cx, e.label, active, bw, nil)
	row++
	r.boxSide(row, cx, bw)
	if e.sub == "" {
		r.panSlider(row, cx+evoSliderOff, frac, active, e.color, sw)
	} else {
		clip := false
		if src, chans := evoMeterChannels(r.spec, e.key); src != "" {
			clip = r.m.clipActiveAny(src, chans)
		}
		r.hslider(row, cx+evoSliderOff, frac, muted, clip, active, e.color, sw)
	}
	row++
	r.boxSide(row, cx, bw)
	lblAttr := evoVal
	if active {
		lblAttr = evoBold
	}
	dialActive := active && r.u.numBuf != ""
	if e.sub == "" {
		r.put(cx+evoSliderOff, row, "IN", lblAttr)
		pct := fmt.Sprintf("Mix: %3.0f%%", val)
		mid := cx + evoSliderOff + (sw-len([]rune(pct)))/2
		attr := lblAttr
		if dialActive {
			attr = evoStyle{col: cYellow, bold: true}
		}
		r.put(mid, row, pct, attr)
		r.put(cx+evoSliderOff+sw-3, row, "OUT", lblAttr)
	} else {
		vlabel := "Gain:"
		if strings.HasPrefix(e.key, "output") {
			vlabel = "Vol:"
		}
		valStr := fmt.Sprintf("%-5s %+6.1f dB", vlabel, val)
		attr := lblAttr
		switch {
		case dialActive:
			attr = evoStyle{col: cYellow, bold: true}
		case muted:
			attr = evoStyle{col: cRed}
		}
		r.put(cx+evoSliderOff, row, valStr, attr)
		if strings.HasPrefix(e.key, "input") {
			r.phantomInd(row, cx+bw-9, r.m.evoElemPhantom(e))
		}
		if e.key != "monitor" {
			r.muteInd(row, cx+bw-3, muted)
		}
	}
	row++
	if evoMeterRows(r.spec) == 1 {
		r.boxSide(row, cx, bw)
		r.drawKeyMeter(row, cx+2, bw-2, e.meterKey(), e.color)
		row++
	}
	r.boxBot(row, cx, bw)
	return row + 1
}

func (r *evoRender) drawControlsBody(row, cx, mixerW int) int {
	if evoHasSubsections(r.spec) {
		return r.drawControlsTwoCol(row, cx, mixerW)
	}
	bw := mixerW - 2
	sw := bw - evoSliderOff
	els := r.u.activeElements()
	for idx := range els {
		row = r.drawSection(row, cx, idx, sw, bw, false)
		if idx < len(els)-1 {
			row++
		}
	}
	return row + 1
}

func (r *evoRender) drawControlsTwoCol(row, cx, mixerW int) int {
	colW := (mixerW - evoColGap) / 2
	colBw := colW - 2
	colSw := colBw - evoSliderOff
	saved := r.u.sub
	groups := r.u.groups()
	drawCol := func(sub, colX int) int {
		r.u.sub = sub
		rrow := row
		els := groups[sub].elements
		for idx := range els {
			rrow = r.drawSection(rrow, colX, idx, colSw, colBw, saved != sub)
			if idx < len(els)-1 {
				rrow++
			}
		}
		return rrow
	}
	left := drawCol(0, cx)
	right := drawCol(1, cx+colW+evoColGap)
	r.u.sub = saved
	if right > left {
		return right + 1
	}
	return left + 1
}

func (r *evoRender) drawMixerSection(topRow, cx, secIdx int, compact bool) {
	sections := r.u.flatMx()
	if secIdx < 0 || secIdx >= len(sections) {
		return
	}
	s := sections[secIdx]
	selSec := r.u.mxSection == secIdx
	var panIdx []int
	volIdx := -1
	for i, p := range s.params {
		if strings.HasPrefix(p, "pan") {
			panIdx = append(panIdx, i)
		}
		if p == "volume" {
			volIdx = i
		}
	}
	volVal := r.m.evoMxCell(s.key, "volume")
	muted := r.m.evoMxMuted(s.key)
	connected := volVal > evoMixDbMin
	var boxAttr *evoStyle
	if connected || muted {
		st := evoStyle{col: cWhite}
		if muted {
			st.col = cRed
		}
		if selSec {
			st.bold = true
		}
		boxAttr = &st
	}
	siw := r.sectionIW()
	r.boxTop(topRow, cx, s.label, selSec, siw, boxAttr)
	if muted && siw-len([]rune(s.label))-2 >= 4 {
		r.put(cx+siw-3, topRow, " [m]", evoStyle{col: cRed, bold: true})
	}
	row := topRow + 1
	slots := len(panIdx)
	if !compact {
		slots = r.maxPan()
	}
	panW := 2*r.panHalf() + 1
	for slot := 0; slot < slots; slot++ {
		r.boxSide(row, cx, siw)
		if slot < len(panIdx) {
			pi := panIdx[slot]
			p := s.params[pi]
			val := r.m.evoMxCell(s.key, p)
			sel := selSec && r.u.mxParam == pi
			r.panSlider(row, cx+2, (val-evoPanMin)/(evoPanMax-evoPanMin), sel, s.color, panW)
		}
		row++
		r.boxSide(row, cx, siw)
		if slot < len(panIdx) {
			pi := panIdx[slot]
			p := s.params[pi]
			val := r.m.evoMxCell(s.key, p)
			sel := selSec && r.u.mxParam == pi
			plabel := "Pan"
			if p == "pan_l" {
				plabel = "Pan L"
			} else if p == "pan_r" {
				plabel = "Pan R"
			}
			attr := evoVal
			switch {
			case sel && r.u.numBuf != "":
				attr = evoStyle{col: cYellow, bold: true}
			case muted:
				attr = evoStyle{col: cRed, bold: sel}
			case sel:
				attr = evoBold
			}
			txt := fmt.Sprintf("%-*s %+5.0f", siw-8, plabel+":", val)
			if len([]rune(txt)) > siw-2 {
				txt = string([]rune(txt)[:siw-2])
			}
			r.put(cx+2, row, txt, attr)
		}
		row++
	}
	r.boxSide(row, cx, siw)
	row++
	volFrac := clampf((volVal-evoMixDbMin)/(evoMxMaxForKey(s.key)-evoMixDbMin), 0, 1)
	volSel := selSec && r.u.mxParam == volIdx
	r.boxSide(row, cx, siw)
	mclip := false
	if src, chans := evoMeterChannels(r.spec, s.key); src != "" {
		mclip = r.m.clipActiveAny(src, chans)
	}
	r.hslider(row, cx+2, volFrac, false, mclip, volSel, s.color, siw-2)
	row++
	r.boxSide(row, cx, siw)
	volAttr := evoVal
	switch {
	case volSel && r.u.numBuf != "":
		volAttr = evoStyle{col: cYellow, bold: true}
	case muted:
		volAttr = evoStyle{col: cRed, bold: volSel}
	case volSel:
		volAttr = evoBold
	}
	vtxt := fmt.Sprintf("%-*s %+6.1f dB", siw-12, "Vol:", volVal)
	if len([]rune(vtxt)) > siw-2 {
		vtxt = string([]rune(vtxt)[:siw-2])
	}
	r.put(cx+2, row, vtxt, volAttr)
	row++
	if evoMeterRows(r.spec) == 1 {
		r.boxSide(row, cx, siw)
		r.drawKeyMeter(row, cx+2, siw-2, s.key, s.color)
		row++
	}
	r.boxBot(row, cx, siw)
}

func evoMixOutputLabel(spec drivers.Spec, i int) string {
	left := i*2 + 1
	if spec.NumOutPairs == 1 {
		left = spec.NumInputs + 1
	}
	return fmt.Sprintf("%d|%d", left, left+1)
}

func (r *evoRender) drawBusRoute(row, cx, width int) {
	secOW := r.sectionIW() + 3
	busAttr := evoStyle{col: cAccent}
	rows := evoMixerRows(r.spec)
	wall := map[int]bool{}
	for i, s := range rows[0] {
		if r.m.evoMxCell(s.key, "volume") > evoMixDbMin {
			wall[i*secOW] = true
		}
	}
	outWall := map[int]bool{}
	for i, s := range rows[1] {
		if r.m.evoMxCell(s.key, "volume") > evoMixDbMin {
			outWall[i*secOW+r.sectionIW()+1] = true
		}
	}
	busChars := func(n int) string {
		var sb strings.Builder
		for p := 0; p < n; p++ {
			up, down := wall[p], outWall[p]
			switch {
			case p == 0 && !up:
				sb.WriteRune(busH)
			case p == 0:
				sb.WriteRune(busJStart)
			case up && down:
				sb.WriteRune(busJTDown)
			case up:
				sb.WriteRune(busJTUp)
			case down:
				sb.WriteRune(busJTDown)
			default:
				sb.WriteRune(busH)
			}
		}
		return sb.String()
	}
	if r.spec.NumOutPairs == 1 {
		label := fmt.Sprintf(" MIX %s ", evoMixOutputLabel(r.spec, 0))
		jx := cx + width - len([]rune(label)) - 1
		r.put(cx, row+1, busChars(width), busAttr)
		r.put(jx, row+1, label, busAttr)
		return
	}
	var mixLabels []string
	for i := 0; i < r.spec.NumOutPairs; i++ {
		mixLabels = append(mixLabels, "MIX "+evoMixOutputLabel(r.spec, i))
	}
	labelW := 0
	for _, l := range mixLabels {
		if len([]rune(l)) > labelW {
			labelW = len([]rune(l))
		}
	}
	jx := cx + width - (3 + labelW)
	mixOutput := r.u.mixBus
	selAttr := evoStyle{col: cAccent, bold: true}
	unselAttr := evoVal
	if !r.u.artistMix {
		r.put(cx, row+1, busChars(jx-cx), busAttr)
		r.put(jx, row+1, string(busJTDown), busAttr)
		r.put(jx+1, row+1, string(arrowR)+" "+mixLabels[0], selAttr)
		r.put(jx, row+2, string(busBL), busAttr)
		r.put(jx+1, row+2, string(arrowR)+" "+mixLabels[1], selAttr)
		return
	}
	if mixOutput == 0 {
		r.put(cx, row+1, busChars(jx-cx+1), busAttr)
		r.put(jx+1, row+1, string(arrowR)+" "+mixLabels[0], selAttr)
		r.put(jx+3, row+2, mixLabels[1], unselAttr)
		return
	}
	r.put(cx, row+1, busChars(jx-cx), busAttr)
	r.put(jx, row+1, string(busTR), busAttr)
	r.put(jx+3, row+1, mixLabels[0], unselAttr)
	r.put(jx, row+2, string(busBL), busAttr)
	r.put(jx+1, row+2, string(arrowR)+" "+mixLabels[1], selAttr)
}

func (r *evoRender) drawMixerBody(row, cx int) int {
	secOW := r.sectionIW() + 3
	rows := evoMixerRows(r.spec)
	flat := 0
	for i := range rows[0] {
		r.drawMixerSection(row, cx+i*secOW, flat, true)
		flat++
	}
	row += r.sectionH() - 2
	maxRowLen := len(rows[0])
	if len(rows[1]) > maxRowLen {
		maxRowLen = len(rows[1])
	}
	r.drawBusRoute(row, cx, maxRowLen*secOW-1)
	row += 3
	for i := range rows[1] {
		r.drawMixerSection(row, cx+i*secOW, flat, false)
		flat++
	}
	return row + r.sectionH() + 1
}

func (r *evoRender) drawHints(row, col int, hints []evoHint, dim evoStyle) int {
	for i, h := range hints {
		if i > 0 {
			r.put(col, row, evoHsep, dim)
			col += len([]rune(evoHsep))
		}
		kc := h.col
		if kc == cNone {
			kc = cWhite
		}
		r.put(col, row, h.key, evoStyle{col: kc, bold: true})
		col += len([]rune(h.key))
		r.put(col, row, h.desc, dim)
		col += len([]rune(h.desc))
	}
	return col
}

func (r *evoRender) currentUnit() string {
	if r.u.window == 0 {
		els := r.u.activeElements()
		if r.u.cursor < len(els) && els[r.u.cursor].sub == "" {
			return "%"
		}
		return "dB"
	}
	sections := r.u.flatMx()
	if r.u.mxSection < len(sections) {
		ps := sections[r.u.mxSection].params
		if r.u.mxParam < len(ps) && ps[r.u.mxParam] == "volume" {
			return "dB"
		}
	}
	return ""
}

func (r *evoRender) drawStatusBar(row, cx, sectionW int) int {
	return r.drawStatusBarWith(row, cx, sectionW, r.u.numBuf, r.currentUnit(),
		[]evoHint{{key: "s", desc: " save"}, {key: "o", desc: " load"}, {key: "q", desc: " close"}}, false)
}

func (r *evoRender) drawStatusBarWith(row, cx, sectionW int, numBuf, unit string, hints []evoHint, vim bool) int {
	dim := evoDim
	if numBuf != "" {
		attr := evoStyle{col: cYellow}
		prefix := "= " + numBuf
		x := cx + (sectionW-len([]rune(prefix))-1-len([]rune(unit)))/2
		if x < cx {
			x = cx
		}
		r.put(x, row, prefix, attr)
		r.put(x+len([]rune(prefix))+1, row, " "+unit, attr)
	} else if r.u.statusMsg != "" {
		attr := evoStyle{col: cYellow}
		if r.u.statusErr {
			attr = evoStyle{col: cRed, bold: true}
		}
		x := cx + (sectionW-len([]rune(r.u.statusMsg)))/2
		if x < cx {
			x = cx
		}
		r.put(x, row, r.u.statusMsg, attr)
	}
	row++
	if numBuf != "" {
		setKey, cancelKey := "↵", "Esc"
		if vim {
			setKey, cancelKey = "↵/l", "Esc/h"
		}
		hints = append([]evoHint{
			{key: setKey, desc: ":set", col: cYellow},
			{key: cancelKey, desc: ":cancel", col: cYellow},
		}, hints...)
	}
	hintsW := 1
	for _, h := range hints {
		hintsW += len([]rune(h.key)) + len([]rune(h.desc))
	}
	hintsW += len([]rune(evoHsep))*(len(hints)-1) + 1
	dashes := sectionW - 1 - hintsW
	if dashes < 0 {
		dashes = 0
	}
	lineAttr := evoStyle{col: cAccent}
	r.c.repeat(cx, row, dashes, boxH, lineAttr)
	r.put(cx+sectionW-1, row, string(boxH), lineAttr)
	r.drawHints(row, cx+dashes+1, hints, dim)
	return row + 1
}

func evoStepLabel(param string, coarse bool) string {
	return " ±" + fmt.Sprintf("%g", evoAdjustStep(param, coarse))
}

func artistMixState(on bool) string {
	if on {
		return "on"
	}
	return "off"
}

func (r *evoRender) controlsHelp() ([]evoHint, []evoHint) {
	var nav []evoHint
	if evoHasSubsections(r.spec) {
		nav = append(nav, evoHint{key: "←→/hl", desc: " column"})
	}
	nav = append(nav,
		evoHint{key: "↑↓/jk", desc: " row"},
		evoHint{key: evoTabSym, desc: " view"},
	)
	els := r.u.activeElements()
	if r.u.cursor < len(els) {
		e := els[r.u.cursor]
		if e.key != "monitor" {
			nav = append(nav, evoHint{key: "m", desc: " mute"})
			nav = append(nav, evoHint{key: "O", desc: " mono/stereo"})
		}
		if strings.HasPrefix(e.key, "input") {
			nav = append(nav, evoHint{key: "P", desc: " 48V"})
		}
	}
	set := []evoHint{
		{key: "Ctrl+←→", desc: evoStepLabel("volume", true)},
		{key: "Ctrl+Shift+←→", desc: evoStepLabel("volume", false)},
		{key: "0-9", desc: " dial"},
		{key: "r", desc: " reset"},
		{key: "R", desc: " all"},
	}
	return nav, set
}

func (r *evoRender) mixerHelp() ([]evoHint, []evoHint) {
	sections := r.u.flatMx()
	param := "volume"
	if r.u.mxSection < len(sections) {
		ps := sections[r.u.mxSection].params
		if r.u.mxParam < len(ps) {
			param = ps[r.u.mxParam]
		}
	}
	nav := []evoHint{
		{key: "←/→ h/l", desc: " source"},
		{key: "↑↓ j/k", desc: " row"},
		{key: "m", desc: " mute"},
		{key: "Space", desc: " pan/vol"},
		{key: evoTabSym, desc: " view"},
	}
	set := []evoHint{
		{key: "Ctrl+←→", desc: evoStepLabel(param, true)},
		{key: "Ctrl+Shift+←→", desc: evoStepLabel(param, false)},
		{key: "0-9", desc: " dial"},
	}
	if r.spec.NumOutPairs > 1 {
		nav = append(nav,
			evoHint{key: "M", desc: " mix", col: cCyan},
			evoHint{key: "A", desc: " artist mix: " + artistMixState(r.u.artistMix), col: cCyan},
		)
		set = append(set,
			evoHint{key: "r", desc: " reset"},
			evoHint{key: "R", desc: " all"},
		)
	}
	return nav, set
}

func (r *evoRender) drawHelpFooter(row, cx int, nav, set []evoHint) int {
	r.drawHints(row, cx+1, nav, evoDim)
	r.drawHints(row+1, cx+1, set, evoDim)
	return row + 2
}

func evoControlsBodyH(groups []evoGroup) int {
	secH := 4 + evoMeterRows(drivers.EVO8Spec)
	if len(groups) > 1 {
		h := 0
		for _, g := range groups {
			n := len(g.elements)
			if v := n*secH + (n - 1); v > h {
				h = v
			}
		}
		return h + 1
	}
	n := len(groups[0].elements)
	return n*secH + (n - 1)
}

func (m model) evoConfigDir() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".config", "audient-evo-py", m.status.Spec.ID)
}

func (m model) evoScanFiles() []string {
	out := []string{drivers.ProtectedConfigName + ".json"}
	entries, err := os.ReadDir(m.evoConfigDir())
	if err != nil {
		return out
	}
	var rest []string
	for _, e := range entries {
		n := e.Name()
		if e.IsDir() || strings.HasPrefix(n, ".") || !strings.HasSuffix(n, ".json") || n == out[0] {
			continue
		}
		rest = append(rest, n)
	}
	sort.Strings(rest)
	return append(out, rest...)
}

func (m model) evoView() string {
	w, h := m.contentSize()
	pal := evoPalette()
	if m.evo.mode != 0 {
		return m.evoFilePicker(w, h, pal)
	}
	spec := m.evo.spec
	if spec.ID == "" {
		c := newEvoCanvas(w, h)
		msg := "loading…"
		x, y := (w-len([]rune(msg)))/2, h/2
		if x < 0 {
			x = 0
		}
		if y < 0 {
			y = 0
		}
		c.put(x, y, msg, evoDim)
		return c.render(pal)
	}
	rows := evoMixerRows(spec)
	maxRowLen := len(rows[0])
	if len(rows[1]) > maxRowLen {
		maxRowLen = len(rows[1])
	}
	siw, _ := evoSecDim(spec)
	mixerW := maxRowLen*(siw+3) - 1
	cx := (w - mixerW) / 2
	if cx < 0 {
		cx = 0
	}
	u := m.evo
	page, ok := m.currentPage()
	if ok {
		u.window = page.win
	}
	bodyH := evoControlsBodyH(u.groups())
	if !m.hasBlock("controlsGrid") && m.hasBlock("mixerGrid") {
		bodyH = 2*10 + 2
	}
	header := 0
	if m.hasBlock("tabBar") {
		header = evoControlsTop
	}
	totalH := header + bodyH + evoControlsTail
	c := newEvoCanvas(w, h)
	if h < totalH || w < mixerW {
		msg := fmt.Sprintf("Terminal too small (%dx%d, need %dx%d)", w, h, mixerW, totalH)
		c.put(0, 0, msg, evoVal)
		return c.render(pal)
	}
	row := (h - totalH) / 2
	if row < 0 {
		row = 0
	}
	r := &evoRender{c: c, m: m, u: &u, spec: spec}
	if header > 0 {
		r.drawTabBar(row, cx, mixerW)
		row += header
	}
	var nav, set []evoHint
	levels := page.block == "levelsColumns"
	switch {
	case levels:
		row = r.drawLevelsBody(row, cx, mixerW)
		nav, set = r.levelsHelp()
		if m.hasBlock("statusBar") {
			row = r.drawLevelsStatusBar(row, cx, mixerW)
		}
	case page.block == "mixerGrid":
		row = r.drawMixerBody(row, cx)
		nav, set = r.mixerHelp()
	default:
		row = r.drawControlsBody(row, cx, mixerW)
		nav, set = r.controlsHelp()
	}
	if !levels && m.hasBlock("statusBar") {
		row = r.drawStatusBar(row, cx, mixerW)
	}
	if m.hasBlock("help") {
		r.drawHelpFooter(row+1, cx, nav, set)
	}
	return c.render(pal)
}

func (m model) evoFilePicker(w, h int, pal [10]lipgloss.Color) string {
	c := newEvoCanvas(w, h)
	u := &m.evo
	boxW := evoBoxIW + 2
	cx := (w - boxW) / 2
	if cx < 0 {
		cx = 0
	}
	action := "SAVE"
	if u.mode == 2 {
		action = "LOAD"
	}
	totalH := evoPickerListH + 3
	if u.mode == 1 || u.renaming {
		totalH += 2
	}
	if u.fileSearch {
		totalH++
	}
	row := (h - totalH) / 2
	if row < 0 {
		row = 0
	}
	dim := evoDim
	frame := evoStyle{col: cAccent, bold: true}
	pathStr := m.evoConfigDir() + "/"
	maxPath := evoBoxIW - len([]rune(action)) - 5
	if maxPath < 4 {
		maxPath = 4
	}
	if len([]rune(pathStr)) > maxPath {
		rr := []rune(pathStr)
		pathStr = "…" + string(rr[len(rr)-(maxPath-1):])
	}
	title := action + " " + pathStr
	titleDashes := evoBoxIW - len([]rune(title)) - 3
	if titleDashes < 0 {
		titleDashes = 0
	}
	c.put(cx, row, string(boxTL)+string(boxH)+" ", frame)
	c.put(cx+3, row, title, evoBold)
	c.put(cx+3+len([]rune(title)), row, " "+strings.Repeat(string(boxH), titleDashes)+string(boxTR), frame)
	row++
	r := &evoRender{c: c, m: m, u: u, spec: m.status.Spec, boxAttr: frame}
	r.boxSide(row, cx, evoBoxIW)
	row++
	total := u.pickerCount()
	vis := u.pickerVisible()
	for i := 0; i < evoPickerListH; i++ {
		r.boxSide(row, cx, evoBoxIW)
		pos := u.fileScroll + i
		if total == 0 && i == 0 {
			c.put(cx+evoSliderOff, row, "(no configs found)", evoDim)
		} else if pos < total {
			idx := vis[pos]
			sentinel := idx == len(u.fileList)
			sel := idx == u.fileCursor
			pre := "  "
			if sel {
				if sentinel {
					pre = "+ "
				} else {
					pre = string(arrowR) + " "
				}
			}
			attr := evoVal
			if sel {
				attr = evoBold
			}
			text := pre
			if sentinel {
				text += "new preset…"
			} else {
				f := u.fileList[idx]
				text += f
				if f == drivers.ProtectedConfigName+".json" {
					text += "  (read-only)"
				}
			}
			if rr := []rune(text); len(rr) > evoBoxIW-2 {
				text = string(rr[:evoBoxIW-2])
			}
			c.put(cx+evoSliderOff, row, text, attr)
		}
		row++
	}
	if u.fileSearch {
		r.boxSide(row, cx, evoBoxIW)
		x := cx + evoSliderOff
		c.put(x, row, "Search ", evoVal)
		x += len([]rune("Search "))
		if u.fileQuery == "" {
			c.put(x, row, "type to filter…", evoDim)
			x += len([]rune("type to filter…"))
		} else {
			c.put(x, row, u.fileQuery, evoBold)
			x += len([]rune(u.fileQuery))
		}
		if u.caretOn {
			c.put(x, row, " ", evoStyle{col: cWhite, rev: true})
			x++
		}
		count := fmt.Sprintf("%d/%d", u.pickerSelPos()+1, total)
		if total == 0 {
			count = "0/0"
		}
		if x+1+len(count) <= cx+evoBoxIW {
			c.put(cx+evoBoxIW-len(count), row, count, evoDim)
		}
		row++
	}
	if u.mode == 1 || u.renaming {
		r.boxSide(row, cx, evoBoxIW)
		fileX := cx + evoSliderOff
		label := "File: "
		if u.renaming {
			label = "Rename "
		}
		c.put(fileX, row, label, evoVal)
		fileX += len([]rune(label))
		nameAttr := evoVal
		if u.pickerEditable() {
			nameAttr = evoBold
		}
		pos := u.caretPos
		if pos < 0 {
			pos = 0
		}
		if pos > len(u.fileInput) {
			pos = len(u.fileInput)
		}
		editable := u.pickerEditable()
		caretVisible := editable && u.caretOn
		if u.fileInput == "" {
			if caretVisible {
				c.put(fileX, row, " ", evoStyle{col: cWhite, rev: true})
				fileX++
			}
			c.put(fileX, row, "type a name…", evoDim)
			fileX += len([]rune("type a name…"))
		} else {
			before, after := u.fileInput[:pos], u.fileInput[pos:]
			c.put(fileX, row, before, nameAttr)
			fileX += len([]rune(before))
			if caretVisible {
				if len(after) > 0 {
					_, size := utf8.DecodeRuneInString(after)
					c.put(fileX, row, after[:size], evoStyle{col: cWhite, rev: true})
					fileX++
					after = after[size:]
				} else {
					c.put(fileX, row, " ", evoStyle{col: cWhite, rev: true})
					fileX++
				}
			}
			c.put(fileX, row, after, nameAttr)
			fileX += len([]rune(after))
		}
		c.put(fileX, row, ".json", evoDim)
		row++
		r.boxSide(row, cx, evoBoxIW)
		if u.statusMsg != "" {
			attr := evoStyle{col: cYellow}
			if u.statusErr {
				attr = evoStyle{col: cRed, bold: true}
			}
			msg := u.statusMsg
			if rr := []rune(msg); len(rr) > evoBoxIW-2 {
				msg = string(rr[:evoBoxIW-2])
			}
			c.put(cx+evoSliderOff, row, msg, attr)
		}
		row++
	}
	act := "save"
	if u.mode == 2 {
		act = "load"
	}
	hints := []evoHint{
		{key: "Tab", desc: " " + string(arrowD) + string(arrowU)},
		{key: "↵/l", desc: " " + act},
		{key: "q", desc: " close"},
	}
	if (u.mode == 1 || u.renaming) && u.pickerEditable() {
		hints[1].key, hints[2].key, hints[2].desc = "↵", "Esc", " cancel"
	}
	if u.mode == 1 {
		hints = append(hints, evoHint{key: "r", desc: " rename"})
	}
	if u.mode == 2 {
		hints = append(hints, evoHint{key: "r", desc: " rename"}, evoHint{key: "d", desc: " delete"})
	}
	if u.pickerSearchable() {
		if u.fileSearch {
			hints = append(hints, evoHint{key: "esc", desc: " clear"})
		} else {
			hints = append(hints, evoHint{key: "ctrl+k", desc: " search"})
		}
	}
	contentW := len([]rune(evoHsep)) * (len(hints) - 1)
	for _, hh := range hints {
		contentW += len([]rune(hh.key)) + len([]rune(hh.desc))
	}
	botDashes := evoBoxIW - (1 + contentW + 2)
	if botDashes < 0 {
		botDashes = 0
	}
	c.put(cx, row, string(boxBL)+strings.Repeat(string(boxH), botDashes), frame)
	col := cx + 1 + botDashes + 1
	col = r.drawHints(row, col, hints, dim)
	c.put(col, row, " "+string(boxH), frame)
	c.put(cx+evoBoxIW+1, row, string(boxBR), frame)
	return c.render(pal)
}

func evoAdjustKey(k string) (dir int, coarse bool, ok bool) {
	switch k {
	case "ctrl+left", "ctrl+h":
		return -1, true, true
	case "ctrl+right", "ctrl+l":
		return 1, true, true
	case "ctrl+shift+left":
		return -1, false, true
	case "ctrl+shift+right":
		return 1, false, true
	}
	return 0, false, false
}

func evoAdjustStep(param string, coarse bool) float64 {
	switch param {
	case "pan", "pan_l", "pan_r":
		if coarse {
			return evoCoarsePan
		}
		return evoFinePan
	}
	if coarse {
		return evoCoarseDb
	}
	return evoFineDb
}

func (m model) evoOffline() bool { return !m.session.canWrite() }

func (u *evoUI) setStatus(msg string, err bool) {
	u.statusMsg, u.statusErr = msg, err
	u.statusGen++
}

type evoStatusExpireMsg struct{ gen int }

func evoStatusTick(gen int) tea.Cmd {
	return tea.Tick(3*time.Second, func(time.Time) tea.Msg { return evoStatusExpireMsg{gen: gen} })
}

type evoDotBlinkMsg struct{}

func evoDotBlinkTick() tea.Cmd {
	return tea.Tick(700*time.Millisecond, func(time.Time) tea.Msg { return evoDotBlinkMsg{} })
}

func (u *evoUI) evoStatus(msg string, err bool) tea.Cmd {
	u.setStatus(msg, err)
	return evoStatusTick(u.statusGen)
}

func (m model) isEvoDevice() bool {
	switch m.preset {
	case "evo8", "evo4":
		return true
	case "ugm192", "single-pair":
		return false
	case "auto":
		return m.status.Spec.Backend == drivers.BackendEvoRaw
	}
	return m.deviceID == drivers.DevEVO8 || m.deviceID == drivers.DevEVO4
}

func (m *model) evoEnter() {
	if m.controlModel() != modelGrid {
		return
	}
	m.evo.spec = m.status.Spec
	m.evo.setWindow(evoWinControls)
	if p, ok := m.currentPage(); ok {
		m.evo.setWindow(p.win)
	}
	m.evo.sub = 0
	m.evo.cursor = 0
	m.evo.mxSection = 0
	m.evo.mxParam = 1
	m.evo.mixBus = 0
	m.evo.artistMix = !m.ui.ArtistMixOff
	m.evo.inStereo = [2]bool{}
	m.evo.outMono = [2]bool{}
	m.evo.inMono = [4]evoInputSetting{}
	m.evo.inStereoV = [2]evoInputSetting{}
	m.evo.outMonoV = [4]evoOutputSetting{}
	m.evo.outStereo = [2]evoOutputSetting{}
	m.evo.modesSet = false
	m.evo.numBuf = ""
	m.evo.mode = 0
	m.evo.caretOn = true
	m.evo.caretPos = 0
	m.evo.clearAnims()
}

func (m *model) evoRebindSpec() {
	m.evo.spec = m.status.Spec
	if groups := len(evoGroups(m.evo.spec)); m.evo.sub >= groups {
		m.evo.sub = 0
	}
	if els := len(m.evo.activeElements()); m.evo.cursor >= els {
		if els == 0 {
			m.evo.cursor = 0
		} else {
			m.evo.cursor = els - 1
		}
	}
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		m.evo.mxSection = 0
	}
	if m.evo.mxSection >= 0 && m.evo.mxSection < len(sections) {
		if params := len(sections[m.evo.mxSection].params); m.evo.mxParam >= params {
			m.evo.mxParam = 0
		}
	}
	if m.evo.mixBus >= m.evo.spec.NumOutPairs {
		m.evo.mixBus = 0
	}
	m.evo.numBuf = ""
	m.evo.mode = 0
	m.evo.clearAnims()
}

func (m *model) evoQuitConfirm() tea.Cmd {
	m.confirm = tuikit.NewConfirm("Quit mosquito-mixbay?", "No", "Yes")
	m.confirmAct = func() tea.Cmd {
		m.quit = true
		return tea.Quit
	}
	m.push(scrConfirm)
	return nil
}

func (m *model) evoCloseCard() tea.Cmd {
	u := &m.evo
	m.pop()
	if m.top() == scrMixer {
		u.setWindow(evoWinMixer)
	} else if m.hasBlock("controlsGrid") {
		u.setWindow(evoWinControls)
	} else if p, ok := m.currentPage(); ok {
		u.setWindow(p.win)
	}
	u.numBuf = ""
	u.statusMsg = ""
	return fetchStatus(m.deviceID)
}

func (m *model) evoKey(k string) tea.Cmd {
	u := &m.evo
	if u.mode != 0 {
		return m.evoPickerKey(k)
	}
	if u.window == evoWinLevels {
		return m.evoLevelsKey(k)
	}
	switch k {
	case "q":
		return m.evoCloseCard()
	case "esc", "backspace":
		if k == "backspace" && u.numBuf != "" {
			u.numBuf = u.numBuf[:len(u.numBuf)-1]
			return nil
		}
		if u.numBuf != "" {
			u.numBuf = ""
			return nil
		}
		if u.statusMsg != "" {
			u.statusMsg = ""
			return nil
		}
		return m.evoCloseCard()
	case "s":
		u.mode, u.fileInput = 1, ""
		u.fileSearch, u.fileQuery = false, ""
		u.renaming, u.renameFrom = false, ""
		u.caretPos = 0
		u.statusMsg = ""
		u.fileList = m.evoScanFiles()
		u.fileCursor, u.fileScroll = 0, 0
		return nil
	case "o":
		files := m.evoScanFiles()
		if len(files) == 0 {
			return m.evo.evoStatus("No configs in "+m.evoConfigDir(), true)
		}
		u.mode, u.fileList, u.fileCursor, u.fileScroll = 2, files, 0, 0
		u.fileSearch, u.fileQuery = false, ""
		return nil
	case "tab":
		m.cyclePage()
		u.numBuf = ""
		return nil
	case "enter":
		if u.numBuf == "" {
			return nil
		}
		v, err := strconv.ParseFloat(u.numBuf, 64)
		u.numBuf = ""
		if err != nil {
			return nil
		}
		if u.window == 0 {
			return m.evoSetVal(v)
		}
		return m.evoMxSetVal(v)
	}
	if len(k) == 1 {
		c := k[0]
		if c == '-' && u.numBuf == "" {
			u.numBuf = "-"
			return nil
		}
		if c == '.' && !strings.Contains(u.numBuf, ".") && len(u.numBuf) < 8 {
			u.numBuf += "."
			return nil
		}
		if c >= '0' && c <= '9' && len(u.numBuf) < 8 {
			u.numBuf += k
			return nil
		}
	}
	if u.window == 0 {
		return m.evoControlsKey(k)
	}
	return m.evoMixerKey(k)
}

func (m *model) evoClampCursor() {
	els := m.evo.activeElements()
	if len(els) == 0 {
		m.evo.cursor = 0
		return
	}
	if m.evo.cursor >= len(els) {
		m.evo.cursor = len(els) - 1
	}
}

func (m *model) evoControlsKey(k string) tea.Cmd {
	els := m.evo.activeElements()
	ngroups := len(evoGroups(m.evo.spec))
	if dir, coarse, ok := evoAdjustKey(k); ok {
		return m.evoAdjust(dir, coarse)
	}
	switch k {
	case "j", "J", "down":
		m.evo.cursor = (m.evo.cursor + 1) % len(els)
	case "k", "K", "up":
		m.evo.cursor = (m.evo.cursor - 1 + len(els)) % len(els)
	case "l", "L", "right":
		if ngroups > 1 {
			m.evo.sub = (m.evo.sub + 1) % ngroups
			m.evoClampCursor()
		}
	case "h", "H", "left":
		if ngroups > 1 {
			m.evo.sub = (m.evo.sub - 1 + ngroups) % ngroups
			m.evoClampCursor()
		}
	case "m":
		return m.evoToggleMute()
	case "P":
		return m.evoTogglePhantom()
	case "O":
		return m.evoToggleMonoStereo()
	case "r":
		if m.evo.cursor >= len(els) {
			return nil
		}
		e := els[m.evo.cursor]
		neutral := 0.0
		switch {
		case e.key == "monitor":
			neutral = 50
		case strings.HasPrefix(e.key, "output"):
			neutral = m.status.Spec.VolMin
		}
		return m.evoSetVal(neutral)
	case "R":
		m.confirm = tuikit.NewConfirm("Reset the Controls page to defaults?", "Cancel", "Reset")
		m.confirmAct = func() tea.Cmd { return m.evoResetControls() }
		m.push(scrConfirm)
		return nil
	}
	return nil
}

func (m *model) evoAdjust(dir int, coarse bool) tea.Cmd {
	els := m.evo.activeElements()
	if m.evo.cursor >= len(els) {
		return nil
	}
	e := els[m.evo.cursor]
	step := evoAdjustStep(e.key, coarse)
	return m.evoSetVal(m.evoElemValue(e) + float64(dir)*step)
}

func (m *model) evoSetVal(val float64) tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	els := m.evo.activeElements()
	if m.evo.cursor >= len(els) {
		return nil
	}
	e := els[m.evo.cursor]
	lo, hi, _ := m.evoElemRange(e)
	val = clampf(val, lo, hi)
	dev := m.deviceID
	switch {
	case e.key == "monitor":
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetMonitor(int(math.Round(val))) }, "")
	case e.chanOut:
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		return m.applyCmd(dev, func(d drivers.Driver) error {
			if oc, ok := d.(drivers.OutputChannelDriver); ok {
				return oc.SetOutputChannel(n, val)
			}
			return d.SetVolume((n-1)/2, val)
		}, "")
	case e.key == "output":
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetVolume(0, val) }, "")
	case strings.HasPrefix(e.key, "output"):
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetVolume(n-1, val) }, "")
	case strings.HasPrefix(e.key, "input"):
		keys := e.keys()
		return m.applyCmd(dev, func(d drivers.Driver) error {
			for _, k := range keys {
				var n int
				fmt.Sscanf(k, "input%d", &n)
				if err := d.SetGain(n, val); err != nil {
					return err
				}
			}
			return nil
		}, "")
	}
	return nil
}

func (m *model) evoToggleMute() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	els := m.evo.activeElements()
	if m.evo.cursor >= len(els) {
		return nil
	}
	e := els[m.evo.cursor]
	if e.key == "monitor" {
		return nil
	}
	on := !m.evoElemMuted(e)
	dev := m.deviceID
	if e.chanOut {
		var n int
		fmt.Sscanf(e.key, "output%d", &n)
		return m.applyCmd(dev, func(d drivers.Driver) error {
			if oc, ok := d.(drivers.OutputChannelDriver); ok {
				return oc.SetOutputChannelMute(n, on)
			}
			name := "output"
			if m.evo.spec.NumOutPairs > 1 {
				name = fmt.Sprintf("output%d", (n-1)/2+1)
			}
			return d.SetMute(name, on)
		}, "")
	}
	if strings.HasPrefix(e.key, "input") {
		keys := e.keys()
		return m.applyCmd(dev, func(d drivers.Driver) error {
			for _, k := range keys {
				if err := d.SetMute(k, on); err != nil {
					return err
				}
			}
			return nil
		}, "")
	}
	return m.applyCmd(dev, func(d drivers.Driver) error { return d.SetMute(e.key, on) }, "")
}

func (m *model) evoTogglePhantom() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	els := m.evo.activeElements()
	if m.evo.cursor >= len(els) {
		return nil
	}
	e := els[m.evo.cursor]
	if !strings.HasPrefix(e.key, "input") {
		return nil
	}
	on := !m.evoElemPhantom(e)
	keys := e.keys()
	return m.applyCmd(m.deviceID, func(d drivers.Driver) error {
		for _, k := range keys {
			var n int
			fmt.Sscanf(k, "input%d", &n)
			if err := d.SetPhantom(n, on); err != nil {
				return err
			}
		}
		return nil
	}, "")
}

func evoColOffset(row int, rows [][]evoMxSection) int {
	off := 0
	for r := 0; r < row; r++ {
		off += len(rows[r])
	}
	return off
}

func (m *model) evoMxRowCol() (int, int) {
	idx := m.evo.mxSection
	rows := evoMixerRows(m.evo.spec)
	for r, row := range rows {
		if idx < len(row) {
			return r, idx
		}
		idx -= len(row)
	}
	return 0, 0
}

func (m *model) evoSelectMx(idx int) {
	sections := m.evo.flatMx()
	if idx < 0 || idx >= len(sections) {
		return
	}
	m.evo.mxSection = idx
	m.evo.mxParam = len(sections[idx].params) - 1
}

func (u *evoUI) readBus() int {
	if !u.artistMix {
		return 0
	}
	return u.mixBus
}

func (m *model) evoMxMuted(key string) bool {
	return m.status.Mixer[drivers.MixerKey(key, m.evo.readBus())].Muted
}

func (m *model) evoMxToggleMute() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		return nil
	}
	key := sections[m.evo.mxSection].key
	on := !m.evoMxMuted(key)
	dev := m.deviceID
	buses := []int{m.evo.mixBus}
	if !m.evo.artistMix {
		buses = buses[:0]
		for b := 0; b < drivers.MixBuses(m.evo.spec); b++ {
			buses = append(buses, b)
		}
	}
	return m.applyCmd(dev, func(d drivers.Driver) error {
		mm, ok := d.(drivers.MixerMuteDriver)
		if !ok {
			return fmt.Errorf("%s has no return mute", d.Spec().Display)
		}
		for _, bus := range buses {
			if err := mm.SetMixerMute(key, on, bus); err != nil {
				return err
			}
		}
		return nil
	}, "")
}

func (m *model) evoMixerKey(k string) tea.Cmd {
	rows := evoMixerRows(m.evo.spec)
	r, c := m.evoMxRowCol()
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		return nil
	}
	nparams := len(sections[m.evo.mxSection].params)
	if dir, coarse, ok := evoAdjustKey(k); ok {
		return m.evoMxAdjust(dir, coarse)
	}
	switch k {
	case "l", "L", "right":
		if c+1 < len(rows[r]) {
			m.evoSelectMx(evoColOffset(r, rows) + c + 1)
		} else {
			m.evoSelectMx(evoColOffset(r, rows))
		}
	case "h", "H", "left":
		if c > 0 {
			m.evoSelectMx(evoColOffset(r, rows) + c - 1)
		} else {
			m.evoSelectMx(evoColOffset(r, rows) + len(rows[r]) - 1)
		}
	case "j", "J", "down":
		if len(rows) > 1 {
			nr := (r + 1) % len(rows)
			cc := c
			if cc >= len(rows[nr]) {
				cc = len(rows[nr]) - 1
			}
			m.evoSelectMx(evoColOffset(nr, rows) + cc)
		}
	case "k", "K", "up":
		if len(rows) > 1 {
			nr := (r - 1 + len(rows)) % len(rows)
			cc := c
			if cc >= len(rows[nr]) {
				cc = len(rows[nr]) - 1
			}
			m.evoSelectMx(evoColOffset(nr, rows) + cc)
		}
	case "m":
		return m.evoMxToggleMute()
	case "M":
		if !m.evo.artistMix {
			return m.evo.evoStatus("Artist Mix off — OUT 1|2 ⇄ 3|4 (same mix), volumes independent", false)
		}
		if m.evo.spec.NumOutPairs > 1 {
			m.evo.mixBus = (m.evo.mixBus + 1) % m.evo.spec.NumOutPairs
		}
	case "A":
		if m.evo.spec.NumOutPairs <= 1 {
			return m.evo.evoStatus("Artist Mix needs two output pairs", false)
		}
		m.evo.artistMix = !m.evo.artistMix
		if !m.evo.artistMix {
			m.evo.mixBus = 0
		}
		m.ui.ArtistMixOff = !m.evo.artistMix
		_ = saveUIPrefs(m.ui)
		if m.evo.artistMix {
			return m.evo.evoStatus("Artist Mix on — OUT 1|2 and 3|4 have separate mixes", false)
		}
		return m.evo.evoStatus("Artist Mix off — OUT 1|2 ⇄ 3|4 (same mix), volumes independent", false)
	case "r":
		return m.evoResetMxParam()
	case "R":
		scope := "the linked mixer"
		if m.evo.artistMix {
			scope = drivers.BusLabelFor(m.evo.spec, m.evo.mixBus)
		}
		m.confirm = tuikit.NewConfirm("Reset "+scope+" to defaults?", "Cancel", "Reset")
		m.confirmAct = func() tea.Cmd { return m.evoResetMixer() }
		m.push(scrConfirm)
		return nil
	case " ":
		m.evo.mxParam = (m.evo.mxParam + 1) % nparams
	}
	return nil
}

func (m *model) evoMxAdjust(dir int, coarse bool) tea.Cmd {
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		return nil
	}
	s := sections[m.evo.mxSection]
	if m.evo.mxParam >= len(s.params) {
		return nil
	}
	param := s.params[m.evo.mxParam]
	step := evoAdjustStep(param, coarse)
	return m.evoMxSetValTo(s.key, param, m.evoMxCell(s.key, param)+float64(dir)*step)
}

func (m *model) evoMxSetVal(v float64) tea.Cmd {
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		return nil
	}
	s := sections[m.evo.mxSection]
	if m.evo.mxParam >= len(s.params) {
		return nil
	}
	return m.evoMxSetValTo(s.key, s.params[m.evo.mxParam], v)
}

func (m *model) evoMxSetValTo(key, param string, val float64) tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	c := m.status.Mixer[drivers.MixerKey(key, m.evo.readBus())]
	vol, pan, panL, panR := c.VolumeDb, c.Pan, c.PanL, c.PanR
	switch param {
	case "volume":
		vol = clampf(val, evoMixDbMin, evoMxMaxForKey(key))
	case "pan":
		pan = clampf(val, evoPanMin, evoPanMax)
	case "pan_l":
		panL = clampf(val, evoPanMin, evoPanMax)
	case "pan_r":
		panR = clampf(val, evoPanMin, evoPanMax)
	}
	dev := m.deviceID
	buses := []int{m.evo.mixBus}
	if !m.evo.artistMix {
		buses = buses[:0]
		for b := 0; b < drivers.MixBuses(m.evo.spec); b++ {
			buses = append(buses, b)
		}
	}
	var n int
	if _, err := fmt.Sscanf(key, "input%d", &n); err == nil {
		return m.applyCmd(dev, func(d drivers.Driver) error {
			for _, bus := range buses {
				if err := d.SetMixerInput(n, vol, pan, bus); err != nil {
					return err
				}
			}
			return nil
		}, "")
	}
	var l, rr int
	if _, err := fmt.Sscanf(key, "output%d_%d", &l, &rr); err == nil {
		return m.applyCmd(dev, func(d drivers.Driver) error {
			for _, bus := range buses {
				if err := d.SetMixerOutput((l-1)/2, vol, panL, panR, bus); err != nil {
					return err
				}
			}
			return nil
		}, "")
	}
	return nil
}

func evoMxMaxForKey(key string) float64 {
	if strings.HasPrefix(key, "output") {
		return 0
	}
	return evoMixDbMax
}

func evoMxDefault(param string) float64 {
	switch param {
	case "volume":
		return evoMixDbMin
	case "pan":
		return 0
	case "pan_l":
		return evoPanMin
	case "pan_r":
		return evoPanMax
	}
	return 0
}

func (m *model) evoResetMxParam() tea.Cmd {
	sections := m.evo.flatMx()
	if m.evo.mxSection >= len(sections) {
		return nil
	}
	s := sections[m.evo.mxSection]
	if m.evo.mxParam >= len(s.params) {
		return nil
	}
	param := s.params[m.evo.mxParam]
	return m.evoMxSetValTo(s.key, param, evoMxDefault(param))
}

func (m *model) evoResetMixer() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	dev := m.deviceID
	spec := m.evo.spec
	buses := []int{m.evo.mixBus}
	if !m.evo.artistMix {
		buses = buses[:0]
		for bus := 0; bus < drivers.MixBuses(spec); bus++ {
			buses = append(buses, bus)
		}
	}
	what := "mixer reset"
	if m.evo.artistMix {
		what = "mixer reset: " + drivers.BusLabelFor(spec, m.evo.mixBus)
	}
	return m.applyCmd(dev, func(d drivers.Driver) error {
		for _, bus := range buses {
			if r, ok := d.(drivers.MixerBusResetDriver); ok {
				if err := r.ResetMixerBus(bus); err != nil {
					return err
				}
				continue
			}
			for i := 0; i < spec.NumInputs; i++ {
				if err := d.SetMixerInput(i+1, evoMixDbMin, 0, bus); err != nil {
					return err
				}
			}
			for i := 0; i < evoNumMixerSources(spec); i++ {
				if err := d.SetMixerOutput(i, evoMixDbMin, evoPanMin, evoPanMax, bus); err != nil {
					return err
				}
			}
			if srcs := evoNumMixerSources(spec); srcs > 0 {
				if err := d.SetMixerOutput(0, 0, evoPanMin, evoPanMax, bus); err != nil {
					return err
				}
			}
		}
		return nil
	}, what)
}

func (m *model) evoResetControls() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — reconnecting", true)
	}
	m.evo.inStereo = [2]bool{}
	m.evo.outMono = [2]bool{}
	m.evo.inMono = [4]evoInputSetting{}
	m.evo.inStereoV = [2]evoInputSetting{}
	m.evo.outMonoV = [4]evoOutputSetting{}
	m.evo.outStereo = [2]evoOutputSetting{}
	m.evo.modesSet = false
	m.evoClampCursor()
	dev := m.deviceID
	return m.applyCmd(dev, func(d drivers.Driver) error {
		if r, ok := d.(drivers.ControlsResetDriver); ok {
			return r.ResetControls()
		}
		return fmt.Errorf("controls reset unavailable for this device")
	}, "controls reset")
}

func (m *model) evoToggleMonoStereo() tea.Cmd {
	els := m.evo.activeElements()
	if m.evo.cursor >= len(els) {
		return nil
	}
	e := els[m.evo.cursor]
	if e.key == "monitor" {
		return nil
	}
	pair := e.pair()
	isInput := strings.HasPrefix(e.key, "input")
	if isInput && pair < len(m.evo.inStereo) {
		if pair*2+1 >= m.evo.spec.NumInputs {
			return m.evo.evoStatus("that input has no pair", true)
		}
	} else if !isInput && pair < len(m.evo.outMono) {
	} else {
		return nil
	}
	if m.evo.modesSet {
		if isInput {
			m.evoCaptureInputPair(pair)
		} else {
			m.evoCaptureOutputPair(pair)
		}
	} else {
		m.evoSeedModeValues()
	}
	if isInput {
		m.evo.inStereo[pair] = !m.evo.inStereo[pair]
	} else {
		m.evo.outMono[pair] = !m.evo.outMono[pair]
	}
	for i, ne := range m.evo.activeElements() {
		if ne.pair() == pair {
			m.evo.cursor = i
			break
		}
	}
	m.evoClampCursor()
	a, b := pair*2+1, pair*2+2
	if isInput {
		state := "mono"
		if m.evo.inStereo[pair] {
			state = "linked (stereo)"
		}
		return m.evoApplyModePair(pair, true, fmt.Sprintf("IN %d|%d: %s", a, b, state))
	}
	state := "stereo"
	if m.evo.outMono[pair] {
		state = "split (mono)"
	}
	return m.evoApplyModePair(pair, false, fmt.Sprintf("OUT %d|%d: %s", a, b, state))
}

func (m *model) evoSeedModeValues() {
	st := m.status
	for p := 0; p < st.Spec.NumOutPairs; p++ {
		pv := evoOutputSetting{vol: st.Outputs[p].VolumeDb, muted: st.Outputs[p].Muted}
		m.evo.outStereo[p] = pv
		for k := 0; k < 2; k++ {
			ch := p*2 + k
			c := pv
			if ch < len(st.OutputChannels) {
				c = evoOutputSetting{vol: st.OutputChannels[ch].VolumeDb, muted: st.OutputChannels[ch].Muted}
			}
			m.evo.outMonoV[ch] = c
		}
	}
	for i := 0; i < st.Spec.NumInputs; i++ {
		v := evoInputSetting{gain: st.Inputs[i].GainDb, muted: st.Inputs[i].Muted}
		m.evo.inMono[i] = v
		if i%2 == 0 {
			m.evo.inStereoV[i/2] = v
		}
	}
	m.evo.modesSet = true
}

func (m *model) evoCaptureInputPair(pair int) {
	st := m.status
	if m.evo.inStereo[pair] {
		if i := pair * 2; i < len(st.Inputs) {
			m.evo.inStereoV[pair] = evoInputSetting{gain: st.Inputs[i].GainDb, muted: st.Inputs[i].Muted}
		}
		return
	}
	for k := 0; k < 2; k++ {
		if i := pair*2 + k; i < len(st.Inputs) {
			m.evo.inMono[i] = evoInputSetting{gain: st.Inputs[i].GainDb, muted: st.Inputs[i].Muted}
		}
	}
}

func (m *model) evoCaptureOutputPair(pair int) {
	st := m.status
	if m.evo.outMono[pair] {
		for k := 0; k < 2; k++ {
			if ch := pair*2 + k; ch < len(st.OutputChannels) {
				m.evo.outMonoV[ch] = evoOutputSetting{vol: st.OutputChannels[ch].VolumeDb, muted: st.OutputChannels[ch].Muted}
			}
		}
		return
	}
	if pair < len(st.Outputs) {
		m.evo.outStereo[pair] = evoOutputSetting{vol: st.Outputs[pair].VolumeDb, muted: st.Outputs[pair].Muted}
	}
}

func (m *model) evoApplyModePair(pair int, isInput bool, what string) tea.Cmd {
	u := &m.evo
	spec := m.evo.spec
	return m.applyCmd(m.deviceID, func(d drivers.Driver) error {
		if isInput {
			for k := 0; k < 2; k++ {
				i := pair*2 + k
				if i >= spec.NumInputs {
					break
				}
				v := u.inMono[i]
				if u.inStereo[pair] {
					v = u.inStereoV[pair]
				}
				if err := d.SetGain(i+1, v.gain); err != nil {
					return err
				}
				if err := d.SetMute(fmt.Sprintf("input%d", i+1), v.muted); err != nil {
					return err
				}
			}
			return nil
		}
		name := "output"
		if spec.NumOutPairs > 1 {
			name = fmt.Sprintf("output%d", pair+1)
		}
		if u.outMono[pair] {
			for k := 0; k < 2; k++ {
				ch := pair*2 + k
				v := u.outMonoV[ch]
				if oc, ok := d.(drivers.OutputChannelDriver); ok {
					if err := oc.SetOutputChannelMute(ch+1, v.muted); err != nil {
						return err
					}
					if err := oc.SetOutputChannel(ch+1, v.vol); err != nil {
						return err
					}
					continue
				}
				if err := d.SetMute(name, v.muted); err != nil {
					return err
				}
				if err := d.SetVolume(pair, v.vol); err != nil {
					return err
				}
			}
			return nil
		}
		v := u.outStereo[pair]
		if err := d.SetMute(name, v.muted); err != nil {
			return err
		}
		return d.SetVolume(pair, v.vol)
	}, what)
}

func (u *evoUI) pickerMove(delta int, wrap bool) {
	vis := u.pickerVisible()
	n := len(vis)
	if n == 0 {
		return
	}
	pos := u.pickerSelPos()
	if wrap {
		pos = (pos + delta%n + n) % n
	} else {
		pos += delta
		if pos < 0 {
			pos = 0
		}
		if pos > n-1 {
			pos = n - 1
		}
	}
	u.fileCursor = vis[pos]
	u.pickerScrollTo(pos, n)
}

func (m *model) evoPickerKey(k string) tea.Cmd {
	u := &m.evo
	if u.pickerSearchable() && (u.fileSearch || k == "ctrl+k" || k == "/") {
		return m.evoSearchKey(k)
	}
	if (u.mode == 1 || u.renaming) && u.pickerEditable() {
		switch k {
		case "h", "j", "k", "l", "q":
			u.pickerInsertChar(k)
			return nil
		}
	}
	moved := false
	switch k {
	case "esc", "backspace":
		if k == "backspace" && (u.mode == 1 || u.renaming) && u.pickerEditable() {
			if u.caretPos > 0 {
				_, size := utf8.DecodeLastRuneInString(u.fileInput[:u.caretPos])
				u.fileInput = u.fileInput[:u.caretPos-size] + u.fileInput[u.caretPos:]
				u.caretPos -= size
			}
			return nil
		}
		if u.renaming {
			u.renaming, u.renameFrom = false, ""
			if u.fileCursor < len(u.fileList) {
				u.fileInput = strings.TrimSuffix(u.fileList[u.fileCursor], ".json")
			}
			u.caretPos = len(u.fileInput)
			return nil
		}
		u.mode = 0
		u.fileSearch, u.fileQuery = false, ""
		return nil
	case "r":
		if u.mode != 1 && u.mode != 2 {
			return nil
		}
		if u.fileCursor >= len(u.fileList) {
			return u.evoStatus("the “new preset” row has no name to rename", true)
		}
		f := u.fileList[u.fileCursor]
		if f == drivers.ProtectedConfigName+".json" {
			return u.evoStatus("“"+drivers.ProtectedConfigName+"” is read-only", true)
		}
		u.renaming = true
		u.renameFrom = f
		u.fileInput = strings.TrimSuffix(f, ".json")
		u.caretPos = len(u.fileInput)
		return nil
	case "left":
		if (u.mode == 1 || u.renaming) && u.pickerEditable() && u.caretPos > 0 {
			_, size := utf8.DecodeLastRuneInString(u.fileInput[:u.caretPos])
			u.caretPos -= size
			return nil
		}
	case "right":
		if (u.mode == 1 || u.renaming) && u.pickerEditable() && u.caretPos < len(u.fileInput) {
			_, size := utf8.DecodeRuneInString(u.fileInput[u.caretPos:])
			u.caretPos += size
			return nil
		}
	case "home":
		if (u.mode == 1 || u.renaming) && u.pickerEditable() {
			u.caretPos = 0
			return nil
		}
	case "end":
		if (u.mode == 1 || u.renaming) && u.pickerEditable() {
			u.caretPos = len(u.fileInput)
			return nil
		}
	case "delete":
		if (u.mode == 1 || u.renaming) && u.pickerEditable() && u.caretPos < len(u.fileInput) {
			_, size := utf8.DecodeRuneInString(u.fileInput[u.caretPos:])
			u.fileInput = u.fileInput[:u.caretPos] + u.fileInput[u.caretPos+size:]
			return nil
		}
	case "h":
		u.mode = 0
		u.fileSearch, u.fileQuery = false, ""
		return nil
	case "q":
		u.mode = 0
		u.renaming = false
		u.fileSearch, u.fileQuery = false, ""
		return nil
	case "up", "k":
		u.pickerMove(-1, false)
		moved = true
	case "down", "j":
		u.pickerMove(1, false)
		moved = true
	case "shift+tab":
		u.pickerMove(-1, true)
		moved = true
	case "tab":
		u.pickerMove(1, true)
		moved = true
	case "d", "D":
		if u.mode != 2 || u.renaming {
			return nil
		}
		if u.fileCursor >= len(u.fileList) {
			return nil
		}
		f := u.fileList[u.fileCursor]
		if f == drivers.ProtectedConfigName+".json" {
			return u.evoStatus("“"+drivers.ProtectedConfigName+"” is read-only", true)
		}
		path := filepath.Join(m.evoConfigDir(), f)
		name := strings.TrimSuffix(f, ".json")
		m.confirm = tuikit.NewConfirm("Delete preset “"+name+"”?", "Cancel", "Delete")
		m.confirmAct = func() tea.Cmd {
			return func() tea.Msg {
				return evoPresetDeletedMsg{name: name, err: os.Remove(path)}
			}
		}
		m.push(scrConfirm)
		return nil
	case "enter", "l":
		name := strings.TrimSpace(strings.TrimSuffix(u.fileInput, ".json"))
		if u.renaming {
			return m.evoCommitRename(name)
		}
		if u.mode == 2 {
			if len(u.fileList) > 0 && u.fileCursor < len(u.fileList) {
				picked := u.fileList[u.fileCursor]
				u.mode = 0
				u.fileSearch, u.fileQuery = false, ""
				if picked == drivers.ProtectedConfigName+".json" {
					return m.evoLoadDefault()
				}
				path := filepath.Join(m.evoConfigDir(), picked)
				return tea.Batch(
					m.evo.evoStatus("loading "+picked, false),
					m.evoLoadFrom(path),
				)
			}
			u.mode = 0
			u.fileSearch, u.fileQuery = false, ""
			return nil
		}
		if name == "" {
			return u.evoStatus("name your config first", true)
		}
		if strings.EqualFold(name, drivers.ProtectedConfigName) {
			u.fileInput = ""
			u.caretPos = 0
			return u.evoStatus("“"+drivers.ProtectedConfigName+"” is read-only — name a new config", true)
		}
		if err := evoValidName(name); err != nil {
			return u.evoStatus(err.Error(), true)
		}
		u.mode = 0
		return m.evoSaveTo(filepath.Join(m.evoConfigDir(), name+".json"))
	default:
		if (u.mode == 1 || u.renaming) && u.pickerEditable() && len(k) == 1 {
			c := k[0]
			if c >= 32 && c <= 126 {
				u.pickerInsertChar(k)
			}
		}
	}
	if moved && (u.mode == 1 || u.mode == 2) {
		u.renaming, u.renameFrom = false, ""
		if u.fileCursor < len(u.fileList) {
			u.fileInput = strings.TrimSuffix(u.fileList[u.fileCursor], ".json")
		} else {
			u.fileInput = ""
		}
		u.caretPos = len(u.fileInput)
	}
	return nil
}

func (u *evoUI) pickerInsertChar(k string) {
	maxLen := evoBoxIW - len("File: ") - len(".json") - 1
	if len(u.fileInput) < maxLen {
		u.fileInput = u.fileInput[:u.caretPos] + k + u.fileInput[u.caretPos:]
		u.caretPos++
	}
}

func (u *evoUI) pickerEditable() bool {
	return u.renaming || u.fileCursor >= len(u.fileList)
}

func evoValidName(name string) error {
	if name == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\\") {
		return fmt.Errorf("invalid name — letters, digits and dashes only")
	}
	return nil
}

func (m *model) evoCommitRename(name string) tea.Cmd {
	u := &m.evo
	if name == "" {
		return u.evoStatus("name your config first", true)
	}
	if err := evoValidName(name); err != nil {
		return u.evoStatus(err.Error(), true)
	}
	if strings.EqualFold(name, drivers.ProtectedConfigName) {
		return u.evoStatus("“"+drivers.ProtectedConfigName+"” is reserved", true)
	}
	dir := m.evoConfigDir()
	to := name + ".json"
	if to == u.renameFrom {
		u.renaming, u.renameFrom = false, ""
		return nil
	}
	if _, err := os.Stat(filepath.Join(dir, to)); err == nil {
		return u.evoStatus(to+" already exists", true)
	}
	if err := os.Rename(filepath.Join(dir, u.renameFrom), filepath.Join(dir, to)); err != nil {
		return u.evoStatus("rename failed: "+err.Error(), true)
	}
	u.renaming, u.renameFrom = false, ""
	u.fileList = m.evoScanFiles()
	u.fileCursor, u.fileScroll = 0, 0
	for i, f := range u.fileList {
		if f == to {
			u.fileCursor = i
		}
	}
	u.fileInput = strings.TrimSuffix(to, ".json")
	u.caretPos = len(u.fileInput)
	return u.evoStatus("renamed to "+to, false)
}

func (m *model) evoSaveTo(path string) tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — snapshot not saved", true)
	}
	dev := m.deviceID
	return m.applyCmd(dev, func(d drivers.Driver) error {
		if s, ok := d.(drivers.PresetDriver); ok {
			return s.SaveTo(path)
		}
		return d.Save()
	}, "saved "+filepath.Base(path))
}

func (m *model) evoLoadFrom(path string) tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — snapshot not applied", true)
	}
	dev := m.deviceID
	return m.applyCmd(dev, func(d drivers.Driver) error {
		if l, ok := d.(drivers.PresetDriver); ok {
			return l.LoadFrom(path)
		}
		return d.Load()
	}, "")
}

func (m *model) evoLoadDefault() tea.Cmd {
	if m.evoOffline() {
		return m.evo.evoStatus("interface offline — default not applied", true)
	}
	dev := m.deviceID
	return m.applyCmd(dev, func(d drivers.Driver) error {
		if r, ok := d.(drivers.ResetDriver); ok {
			return r.ResetToDefaults()
		}
		return fmt.Errorf("default preset unavailable for this device")
	}, "default preset applied")
}
