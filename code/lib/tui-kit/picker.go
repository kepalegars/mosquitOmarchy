package tuikit

import (
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/key"
	"github.com/charmbracelet/bubbles/list"
	tea "github.com/charmbracelet/bubbletea"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

// PickerResultMsg is sent when the user makes a choice or cancels — the
// replacement for ui_select's "echo the chosen value, 0/1/2/3 exit code"
// bash contract. A host model's Update() type-switches on this.
type PickerResultMsg struct {
	Value    string
	Canceled bool
}

// PickerToggleMsg is sent on Tab — a distinct, non-destructive "mark this
// row" action alongside Enter's "act on it now", for screens that need
// multi-select (batch uninstall, or checking/unchecking rows before an
// explicit save). The host owns the actual checked-state and Display
// string (e.g. a leading ✓/○), same convention as the existing manual
// toggle-list screens (execItemsToPicker) — Picker itself stays state-free.
type PickerToggleMsg struct{ Value string }

// PickerActionMsg is the reserved single-key shortcut channel (the kit
// emits it with Key "x"; the host decides what "x" means per screen —
// the audio manager's plugin list uses it to flip the plugin window
// handler classic ⇄ hyprland).
type PickerActionMsg struct{ Key string }

// tabRepeatWindow groups consecutive Tab presses on the same row: inside it
// they are one held gesture — a repeat stream, or a fast double-tap.
// tabRepeatInterval is the MAXIMUM rate of that gesture: the first two presses
// always toggle (a deliberate double-tap unticks instantly), then a held Tab
// keeps toggling at a readable pace instead of locking forever.
var (
	tabRepeatWindow   = 600 * time.Millisecond
	tabRepeatInterval = 100 * time.Millisecond
)

// tabGuardValue/tabGuardCount/tabGuardAt/tabGuardEmit are the Tab repeat
// guard. They live at package scope, NOT on the Picker, because every host
// repaints a toggle by building a brand-new Picker: a guard kept in the
// struct was zeroed by the very rebuild the toggle triggered.
var (
	tabGuardValue string
	tabGuardCount int
	tabGuardAt    time.Time
	tabGuardEmit  time.Time
)

// ResetTabRepeatGuard clears the package-level Tab repeat guard. The guard is
// intentionally process-wide (see above), so test suites that drive Tab
// across independent cases must clear it between them.
func ResetTabRepeatGuard() {
	tabGuardValue, tabGuardCount, tabGuardAt, tabGuardEmit = "", 0, time.Time{}, time.Time{}
}

// PickerSortMsg is sent on Left/Right — cycle the active sort live without
// leaving the list (btop's own column-cycle convention). Dir is -1 (left)
// or +1 (right); the host owns what "sort mode" even means and rebuilds
// the item list in response.
type PickerSortMsg struct{ Dir int }

// PickerItem is one option — the Go equivalent of ui_select's
// "display<TAB>value" pairs, minus the ad-hoc tab-encoding.
type PickerItem struct {
	Display  string
	Sub      string // optional grey subtext line, e.g. the native overlay's value hint
	Value    string
	Disabled bool // rendered greyed out, skipped by navigation, inert on enter
	// Dim styles only the part of Display after DimPrefix; the row stays
	// navigable. Used by the Setup tree for missing-archive rows.
	Dim       bool
	DimPrefix int
	// Badge is an optional short marker (a single glyph like "●") rendered
	// in the theme accent on a fixed leading slot, for a row that needs a
	// state cue the plain Display can't carry. When ANY row in a picker
	// sets Badge, every row reserves the same slot, so the shared text
	// column stays aligned. Leading badges are reserved for compact state
	// marks (e.g. the ○/● checkbox); a badge that should read as a suffix
	// to the row's own label belongs in TrailingBadge instead.
	Badge string
	// BadgeSubtle draws Badge in the muted glyph colour instead of the accent,
	// so a decorative marker sits exactly like a folder's ▢/▣ square and the
	// row reads as one of the categories rather than as a state alert.
	BadgeSubtle bool
	// TrailingBadge is an optional short marker rendered in the theme accent
	// at the END of the row's title ("name  ■") rather than in the leading
	// slot. It is for markers the user explicitly wants after the label
	// (e.g. "this plugin already has an applied fix"), so a row's own text
	// stays in the leading column. When ANY row sets it, every row reserves
	// the same trailing width so the shared column stays aligned.
	TrailingBadge string
	// Accent renders the row's TITLE in a solid theme-accent block even when
	// it is not the focused row — for a row the host wants to stand out (e.g.
	// the "mosquito" setup category). Hosts can toggle it on a timer to make
	// the row blink. Purely additive: untouched rows render exactly as
	// before. Only Display is accented; Suffix is rendered in the ordinary
	// row style, so a trailing count does not blink with it.
	Accent bool
	// Engage marks a primary action button ("Cleanup now!", "Backup now…").
	// Unfocused, its TEXT pulses between the theme accent and white; focused,
	// it stops on plain accent. No background block: this is the text-only
	// counterpart of Accent, so a button reads as active without looking like
	// a selected category.
	Engage bool
	// Bold renders the row's title in bold without Accent's block or the
	// folder glyph, for a plain row that should stand out by weight alone
	// (the "Readme" entry under the plugin tree).
	Bold bool
	// Suffix is optional text appended right after the title in the row's
	// ordinary style (not the Accent block), e.g. a "  (6)" count that must
	// stay in the normal colour next to an accented title.
	Suffix string
	// Fold marks this row as a folder that expands/collapses, and carries the
	// glyph to show for it (FoldCollapsed "▸" or FoldExpanded "▾"). The glyph
	// is drawn IN THE CURSOR SLOT, replacing "▶" while the row is selected —
	// so a folder row shows exactly one marker: the cursor when it is not
	// selected, and the fold state (rotating 90°) when it is. This is why the
	// fold glyph must NOT be part of Display: as a label prefix it used to sit
	// right next to the selection cursor ("▶ ▸ ○  Cursor") and read as a second,
	// competing indicator. Empty = a plain row that only ever shows the cursor.
	Fold string
	// Folder marks this row as a CONTAINER (a category that holds other rows)
	// rather than a selectable item. It swaps the leading ○/● checkbox for a
	// folder glyph and bolds the title, so a folder can be told from a leaf at
	// a glance without reading it — a tree of identical marks is unreadable
	// once it is more than a screen deep.
	//
	// Folders stay SELECTABLE (Enter expands/collapses them); use Heading for a
	// row that is neither.
	Folder bool
	// Flat keeps Folder's folding behaviour but renders the row in the ordinary
	// item style: no leading folder glyph and no bold title. The host puts the
	// mark in Display, where it can line up with its siblings' ○/● checkboxes.
	// Used by a nested bundle row that should look like one of the parent's
	// modules while its children stay indented underneath.
	Flat bool
	// Parent is the id of the folder that CONTAINS this row, for a nested
	// folder or leaf. Empty means top level. Hosts use it to hide a subtree
	// when its ancestor is folded.
	Parent string
	// Filled fills a folder's square in (▢ becomes ▣). The host sets it when
	// the folder is ENTIRELY ticked — open/closed never fills, and neither
	// does the cursor alone. Anything less than full stays an empty square,
	// so a filled square always means "the whole folder goes".
	Filled bool
	// Heading marks a non-selectable section title: the cursor SKIPS it and
	// Enter does nothing, but it still renders as a heading (accent block) and
	// is not greyed out.
	//
	// Disabled was the previous tool for this and is wrong twice over: the
	// cursor still landed on it in some screens, and Disabled renders the title
	// in StyleDisabled, so a section title came out looking like an unavailable
	// option instead of a header.
	Heading bool
	// Section is an opt-in category title. Unlike Heading, it changes how
	// the row is drawn: the kit renders the same fixed accent block as a
	// Back option, without the selected/unselected colour toggle. Pages
	// adopt it one at a time; inert() still skips the cursor.
	Section bool
	// Toggle marks this row as a two-state SETTING rather than an action. Its
	// Display is then expected to be Toggle.Display(true) or
	// Toggle.Display(false) for the CURRENT value, and the kit flips it the
	// moment the row is chosen instead of waiting for the write to land.
	//
	// THE RULE. A toggle must show its new state FIRST and apply it SECOND.
	// Doing it the other way round — write, then re-read to build the label —
	// is what every settings row used to do, and it is wrong in two ways at
	// once: the row cannot update until a subprocess has finished, and because
	// the write is synchronous it freezes the whole TUI meanwhile, so the
	// screen looks dead for as long as the command takes. A setting the user
	// just flipped has to answer instantly, and only then go and do the work.
	//
	// So: on Enter the kit emits PickerToggleOptionMsg carrying the state the
	// row is moving TO, the host repaints with it immediately, and the actual
	// write runs as a command. If the write fails, ToggleOptionCmd hands back
	// the failure with the previous state so the host can put the row back
	// where it was. A toggle never silently disagrees with the real setting.
	Toggle *ToggleSpec
}

// ToggleSpec is the kit-level description of a two-state setting row. The kit
// owns the DISPLAY and the ordering rule; the host owns what the state means
// and how to persist it.
type ToggleSpec struct {
	// On and Off are the two labels. The kit picks by the current value, so a
	// host cannot accidentally show a stale label by rebuilding the row late.
	On  string
	Off string
	// Value is the state the row is showing RIGHT NOW. Hosts flip this
	// optimistically on Enter, before the write completes.
	Value bool
}

// Display returns the label for a state.
func (t ToggleSpec) Display(on bool) string {
	if on {
		return t.On
	}
	return t.Off
}

// PickerToggleOptionMsg is emitted when a Toggle row is chosen. Next is the
// state the row has ALREADY been asked to move to, so the host repaints with
// it before the write finishes. Previous is what it was, which is what the
// host restores if the write fails.
type PickerToggleOptionMsg struct {
	Value    string
	Next     bool
	Previous bool
}

// ToggleOptionResultMsg reports how a toggle write ended, and carries the
// value the setting really has now. On failure the host uses Value to put the
// row back, so a failed toggle never leaves the menu claiming a change that
// did not happen.
type ToggleOptionResultMsg struct {
	Value  string
	On     bool
	Failed bool
	Err    error
}

// ToggleOptionCmd runs a toggle write ASYNCHRONOUSLY and reports the result.
//
// This is the whole point of ToggleSpec: the apply must not run on the UI
// goroutine. apply returns a command so the menu stays responsive, and the
// returned message carries the real resulting state for the host to reconcile
// against — a toggle that only ever moves forward would be a lie the first
// time a write is refused.
func ToggleOptionCmd(value string, on bool, apply func(on bool) (bool, error)) tea.Cmd {
	return func() tea.Msg {
		got, err := apply(on)
		if err != nil {
			return ToggleOptionResultMsg{Value: value, On: !on, Failed: true, Err: err}
		}
		return ToggleOptionResultMsg{Value: value, On: got}
	}
}

// Fold glyphs for PickerItem.Fold. A folder row shows one of these in the
// cursor slot while it is selected; on every other row the slot is either the
// "▶" cursor or blank, so exactly one marker is visible per row.
//
// These are the FULL-SIZE triangles, U+25B6 and U+25BC, on purpose. The small
// ones (U+25B8 ▸ and U+25BE ▾) sit two steps lower in the same block and drew
// visibly smaller than the "▶" that occupies the very same slot on every other
// row, so moving onto a folder made the cursor shrink. One size everywhere.
const (
	FoldCollapsed = "▶"
	FoldExpanded  = "▼"
)

// inert reports whether the cursor must not stop on this row: an unavailable
// option (Disabled) or a section title (Heading). Both are skipped by every
// navigation path and are inert on Enter/Tab; they differ only in how they
// RENDER (greyed vs accent heading), which is why the render switch tests
// Disabled alone.
func inert(pi PickerItem) bool { return pi.Disabled || pi.Heading || pi.Section }

// tabInert also skips dimmed asset rows: they are visible and Enter-able but
// cannot be ticked with Tab.
func tabInert(pi PickerItem) bool { return inert(pi) || pi.Dim }

// Folder icons, drawn in the leading slot in place of the ○/● checkbox.
//
// They are U+25A2/U+25A3, i.e. Geometric Shapes — the SAME Unicode block as
// the fold arrows (U+25B8/U+25BE), the cursor (U+25B6), the tick (U+25A0) and
// the ○/● marks this picker already draws everywhere. A terminal that can
// render the rest of the tree can render these, so the folder no longer needs
// a Nerd Font glyph (U+F07B) to look like a folder: on a machine without
// Nerd Font installed that codepoint was a tofu box, which is exactly the
// "does this font have it?" fragility we were asked to drop.
//
// Empty for closed, filled for open, so the state is legible without relying
// on the fold arrow alone.
const (
	FolderClosed = "▢"
	FolderOpen   = "▣"
)

// trailingBadgeGap is the number of spaces placed between a row's title and
// its TrailingBadge, so the marker reads as a suffix ("name  ■") rather than
// as part of the label.
const trailingBadgeGap = 2

// terminalPickerValues are the picker Values that mean "leave this screen":
// the universal navigation/exit rows every TUI shares. Such rows are drawn
// inside an accent-filled box so "the way out" is always visually obvious,
// regardless of which manager's screen they sit on.
var terminalPickerValues = map[string]bool{
	"quit":   true,
	"close":  true,
	"back":   true,
	"return": true,
	"menu":   true,
	"main":   true,
	"cancel": true,
}

// terminalBoxPad is the number of columns a terminal row's accent box adds
// to its label (Padding(0,1) — one column on each side). It is folded into
// the row-width math so a boxed terminal row can never break the shared
// maxRowW column alignment.
const terminalBoxPad = 2

// isTerminalValue reports whether a picker Value is one of the universal
// terminal/exit rows (case-insensitive, whitespace-tolerant).
func isTerminalValue(v string) bool {
	return terminalPickerValues[strings.ToLower(strings.TrimSpace(v))]
}

// terminalRowStyle renders a terminal row's label inside a solid box filled
// with the theme accent. The text colour is the strongest-contrast
// black/white against that accent — exactly the rule the boxed mosquito
// banner uses (accentForeground) — so the box stays readable on both dark
// and light accent themes. When SELECTED the colours INVERT (box takes the
// text colour, label takes the accent) so the focused exit row is obvious.
// disabled drops the bold weight so an inert terminal row still reads as
// inert while keeping the box shape.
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

// pickerDelegate renders PickerItems, greyed out and never selected-highlighted
// when Disabled is set, and otherwise exactly like list.DefaultDelegate.
type pickerDelegate struct {
	list.DefaultDelegate
	// maxRowW is the width every row is padded to before the block is
	// centered. Because the block is CENTERED, this number decides where the
	// text column sits: left margin = (pane - maxRowW) / 2. So it must not
	// depend on which rows happen to be on screen.
	//
	// contentWidth, when > 0, pins it. Without a pin the widest VISIBLE row
	// wins, and folding a folder therefore reflowed the whole page: opening
	// "lame language models" made its long child rows the new widest, the
	// block grew, and every other line slid left by the difference. A host
	// that knows its full row set pins the width once and folding then only
	// ever adds lines — it never moves one.
	maxRowW      int
	contentWidth int
	// badgeSlot is the fixed leading column width reserved for an item's
	// Badge (0 when no item in the picker sets one). It is part of every
	// row's composed width so badged and unbadged rows keep the same text
	// column.
	badgeSlot int
	// trailSlot is the fixed trailing column width reserved for an item's
	// TrailingBadge (0 when no item in the picker sets one). It is folded
	// into every row's maxRowW so a trailing badge can never overflow the
	// shared, centered row block.
	trailSlot int
	// cursorGlyph, when non-empty, replaces the "▶ " selection cursor on
	// the selected row (a host shows a spinner there while a background
	// job runs, e.g. a plugin rescan). Include the trailing space, like
	// "⠋ ", to keep the 3-column indicator slot stable.
	cursorGlyph string
}

// BusyFrames is the spinner cycle a busy picker shows in place of its
// selection cursor, one frame per host tick.
var BusyFrames = []string{"⠋ ", "⠙ ", "⠹ ", "⠸ ", "⠼ ", "⠴ ", "⠦ ", "⠧ ", "⠇ ", "⠏ "}

// badgeCell renders a row's badge on its fixed leading slot: the accent
// glyph followed by enough spaces to fill badgeSlot, or plain spaces when
// the row has no badge. Returns "" when the picker reserved no slot.
// leadCell renders the row's LEADING slot: the folder glyph for a container
// row, otherwise the ○/● checkbox badge. Returns blank padding of exactly
// d.badgeSlot columns so every row's title starts on the same offset.
//
// A folder draws the SAME square open or closed; the only second state is
// selected, where the square fills in. The muted/bright+bold contrast stays
// on top, and still not the accent: on achraf67 the accent is a lime, and
// an unselected folder glowing green read as a status rather than a shape.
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

// badgeCell renders a row's ○/● leading badge in the accent colour, padded to
// the shared badge column.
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

// trailingCell renders a row's TrailingBadge: two spaces then the accent
// glyph, appended AFTER the title so it reads as a suffix ("name  ■"). It is
// never a leading slot — the title keeps its normal column. Returns "" when
// the row has no badge (the reserved column still exists, so the label does
// not move when a marker is added or removed).
func (d pickerDelegate) trailingCell(pi PickerItem) string {
	if d.trailSlot <= 0 || pi.TrailingBadge == "" {
		return ""
	}
	return strings.Repeat(" ", trailingBadgeGap) + StyleAccent.Render(pi.TrailingBadge)
}

// engagePulseInterval is the accent ↔ white period for PickerItem.Engage rows.
// Same cadence as the loading square: visible, but not a flicker.
const engagePulseInterval = 500 * time.Millisecond

// titleStyleFor picks the terminal accent box for an exit row and the
// ordinary per-row title style otherwise, so the box treatment applies in
// both the normal and the disabled renderer.
func (d pickerDelegate) titleStyleFor(pi PickerItem, index, selected int) lipgloss.Style {
	if isTerminalValue(pi.Value) {
		return terminalRowStyle(false, index == selected)
	}
	if pi.Engage {
		// Always pulse, focused or not: the engagement buttons are the rows
		// that should pull the eye. Alternate the TEXT colour accent ↔ white;
		// the row never gets a block.
		if (time.Now().UnixNano()/int64(engagePulseInterval))%2 == 0 {
			return StyleAccent
		}
		return lipgloss.NewStyle().Foreground(lipgloss.Color("#ffffff")).Bold(true)
	}
	if pi.Accent {
		// A solid accent block, applied regardless of focus, so a host can
		// blink the row (toggle Accent on a timer) and the blink is visible
		// even when the cursor sits on it.
		return lipgloss.NewStyle().Padding(0).
			Background(ColorAccent).
			Foreground(BestContrastOn(ColorAccent)).
			Bold(true)
	}
	return d.titleStyle(index, selected)
}

// folderTitleStyle is titleStyleFor plus BOLD for a container row, so a folder
// reads as a container from the weight alone — it stays identifiable when the
// row is scrolled half out of view or when the leading glyph is easy to miss.
// Everything else (Accent, terminal box) is delegated unchanged.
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

// renderCentered renders one picker row with the text perfectly centered
// horizontally in the list's full width. The selection indicator ("▶ ")
// sits immediately to the left of the text and moves with the text — the
// whole row (indicator + text) is rendered as one line and then centered
// in the row width, so short and long options read as one aligned column
// that starts at the same column on every row — the line's START is the
// anchor, never the center of the option text itself. The
// DefaultDelegate's left-border highlight is stripped (see titleStyle) so
// the centered text doesn't get a stray "│" next to the cursor.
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
	// The title gets what the row leaves after the cursor slot, the badge
	// column, the suffix and the trailing badge column. Deriving the SAME
	// budget fitBlock will clip to is what lets the marquee know whether the
	// text actually overflows — truncating at the full list width first hid
	// the overflow until fitBlock cut it with no chance to scroll.
	marqueeKey := pi.Value + "\x00" + pi.Display + "\x00" + pi.Sub
	now := time.Now()
	// Every overflowing row scrolls, not only the selected one: status lines
	// and long names used to be clipped for good. The selected row still gets
	// its own cycle (restarted when the cursor lands on it); the others share
	// the absolute clock so they never fight over the start time.
	title := MarqueeText(pi.Display, titleAvail, now)
	if index == m.Index() {
		title = selectedMarqueeText(marqueeKey, pi.Display, titleAvail, now)
	}
	suffix := ""
	if pi.Suffix != "" {
		// Secondary metadata (an installed marker, a format list, a size)
		// stays grey even on the selected row, so only the title blinks.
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
	// Fixed 3-column slot before the title: three spaces when unselected,
	// one space + "▶ " (styled) when selected — *exactly* three visible
	// columns in both cases, so the title always starts on the same
	// offset and the ▶ glyph's East-Asian-Ambiguous width quirk can't
	// shift anything for either row of a pair.
	//
	// A FOLDER row swaps "▶" for its fold glyph (▸ collapsed / ▾ expanded) in
	// that same slot, so the cursor and the fold state are ONE marker, never
	// two side by side ("▶ ▾ ○  Cursor"). The slot stays 3 columns wide either
	// way, so no row shifts when the cursor lands on a folder.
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
	// Compose the row (3-col indicator slot + styled title), then snap
	// every row to the uniform width right-padded inside a
	// Width(maxRowW) block, and center that block in the list width:
	// every occupied column is identical across rows — every line starts
	// at the same column (the line's START is the anchor, never the
	// center of the option text), no stair-stepping.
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
		// The description sits on its own line but belongs to the SAME row, so
		// it repeats NEITHER the selection cursor NOR the badge. Both used to
		// be redrawn on the sub-line, which on a ticked row (● / ▶) put a
		// second marker under the row and made the cursor look like it was
		// wandering down the list as you moved. Blank cells of the same width
		// keep the sub-line aligned with its title.
		row += "\n" + "   " + strings.Repeat(" ", d.badgeSlot) + descStyled
	}
	fmt.Fprint(w, fitBlock(row, d.maxRowW, m.Width())) //nolint: errcheck
}

// titleStyle builds the per-row title style AT RENDER TIME so the colors
// always come from the live theme vars (ApplyTheme recolors open pickers
// on the next frame). The bubbles SelectedTitle's left border is NOT
// inherited — this picker draws its own "▶ " indicator in a fixed left
// slot, so a border would only add a stray "│".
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
	// Compose disabled rows EXACTLY like renderCentered (same fixed 3-col
	// indicator slot, same badge slot, same maxRowW padding, same
	// full-width centering) so a greyed row shares the same visual column
	// as the enabled ones — the previous width-based centering put disabled
	// rows on a different column (the user's "Schwung / Move as Bitwig
	// controller aren't aligned like the other options").
	avail := textWidth
	if isTerminalValue(pi.Value) {
		avail -= terminalBoxPad
		if avail < 1 {
			avail = 1
		}
	}
	// The Suffix is part of the row and must be measured and drawn here. It was
	// silently dropped, so every greyed row lost the one thing that explained
	// WHY it is greyed: the preinstalls screen shows "(already removed)" and
	// "(your own app — kept)" through Suffix, so a disabled row read as a bare
	// name with no reason attached.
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
		// A terminal row keeps its accent box even while disabled: the box
		// is what marks it as the way out, and the disabled cue is carried
		// by the dropped bold weight (see terminalRowStyle).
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

// newPickerDelegate builds a fresh delegate at call time (inside NewPicker,
// never as a package-level var).
//
// The base bubbles item styles originally baked the accent/selection colors
// in at NewPicker time — which broke live theme following: once a TUI was
// running, an Omarchy theme switch never reached rows that the picker had
// already styled. Accent (and selection bolding) is now applied AT RENDER
// TIME in titleStyle/descStyle from the live package vars, so ApplyTheme()
// recolors every open picker on the next frame. Both NormalTitle's
// built-in `Padding(0,0,0,2)` and SelectedTitle's `Padding(0,0,0,1)` are
// bypassed entirely: the delegate builds styles from scratch instead of
// inheriting them, so the centering math in renderCentered operates on the
// actual title text only.
// RowsWidth returns the row-block width a picker of these items would use.
// A host measures its FULL row set with this — every folder open — and pins
// the result with SetContentWidth, so the centered text column is a constant
// of the screen instead of a function of the fold state.
func RowsWidth(items []PickerItem) int {
	if len(items) == 0 {
		return 0
	}
	// Exact by construction: it is the very same rowMetrics() the renderer
	// uses, so the width a host pins and the width rows are drawn at cannot
	// drift apart. It deliberately does NOT build a throwaway list.Model to
	// read the number back off it — measuring used to cost a whole second
	// picker construction on every rebuild of every screen.
	rowW, _, _, _ := rowMetrics(items)
	return rowW
}

// SetContentWidth pins the row-block width so folding a folder never reflows
// the page. Pass the width measured over the FULL row set — every folder open —
// which is what RowsWidth returns for the same items built expanded. Pin it to
// the same number on every rebuild and the text column stops moving no matter
// what the user opens or closes.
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

// BusyGlyph reports the current cursor replacement ("" = normal "▶").
func (p Picker) BusyGlyph() string { return p.busyGlyph }

// SetBusyGlyph swaps the selection cursor for a glyph ("" restores "▶").
// Hosts show BusyFrames here, one per tick, while a background job runs so
// the cursor slot itself says something is happening.
func (p Picker) SetBusyGlyph(glyph string) Picker {
	if !p.ready {
		return p
	}
	p.busyGlyph = glyph
	p.list.SetDelegate(newPickerDelegateCursor(p.rowW, p.badgeSlot, p.trailSlot, p.compact, glyph))
	return p
}

// tuneDelegate applies the layout that belongs to the ROWS, not to the
// delegate's width. compact means no row carries a sub-line, so the list must
// use one terminal line per row and no spacer between rows.
//
// It has to be a separate step, re-applied every time the delegate is rebuilt,
// because bubbles keeps the delegate behind an interface and the only way to
// re-derive it for a pinned width is to build a fresh one — which silently
// reset ShowDescription/Height/Spacing to their defaults. Every pinned picker
// then rendered TWO lines per row with a blank line between them (the blank
// band down the middle of Setup) and paginated at half its real size.
func tuneDelegate(d list.DefaultDelegate, compact bool) *list.DefaultDelegate {
	// Spacing is the gap BETWEEN options, and no screen here ever wants one:
	// every picker in this TUI is a dense menu where a blank line reads as a
	// separator that does not exist. Crucially it is cleared whether or not
	// the rows carry a sub-line — bubbles' DefaultDelegate writes
	// Spacing()+1 newlines between items, so the default spacing=1 was adding
	// a blank terminal row after EVERY option.
	d.SetSpacing(0)
	if compact {
		// No row carries a sub-line, so a row is exactly one terminal line and
		// the list can show one option per line of the pane.
		d.ShowDescription = false
		d.SetHeight(1)
	}
	return &d
}

// Picker wraps bubbles/list as a full-screen option picker.
type Picker struct {
	list     list.Model
	ready    bool
	helpOpen bool
	// extraHints are the human-readable hint strings of any custom keys
	// registered through SetHelpKeys, kept here so ShortcutsHint() can
	// produce a single-line "↑/k up · ↓/j down · enter/l select · esc/h/q back ·
	// ? more · tab select · ←/→ sort" string without re-implementing
	// bubbles' help renderer.
	extraHints []string
	// helpNote is an optional freestanding line shown in the "?" overlay
	// under the shortcuts — a path, a caveat, anything that isn't a key
	// binding (SetHelpNote). Empty = no note.
	helpNote string
	// panelW is the panel width last passed to SetSize, i.e. how wide the
	// shortcut bar may be. Set by SetSize; SetContentWidth does not touch it,
	// because the row block and the bar are sized independently.
	panelW int

	// contentW pins the row-block width across rebuilds. 0 = derive it from
	// whatever rows are currently visible, which makes the centered block
	// jump every time a folder opens or closes. See SetContentWidth.
	contentW int
	// The measurements behind the current delegate, kept so a pinned width
	// can rebuild it (bubbles' list.Model keeps its delegate unexported).
	rowW, badgeSlot, trailSlot int
	// compact records that no row carries a sub-line, i.e. the delegate must
	// stay one terminal line per row. applyPin rebuilds the delegate, and a
	// rebuilt delegate that forgets this is what put a blank line between
	// every module and halved the visible list.
	compact bool
	// treeOpen is the host's SHARED open/closed state for a folder tree, handed
	// over by WithTree. When it is set, ← and → stop being sort keys and become
	// the fold gesture: they open or close the folder the CURSOR IS IN, which
	// may be a child row rather than the folder's own title. When it is nil the
	// arrows keep their original meaning, so a settings screen that cycles a
	// value with ←/→ is unaffected.
	treeOpen map[string]bool
	// foldKeys marks a folder tree whose host folds it through PickerSortMsg
	// instead of TreeFoldMsg (the main TUI rebuilds per screen). It changes
	// only what `l` does: toggle the folder under the cursor, never confirm.
	foldKeys bool
	// busyGlyph, when non-empty, replaces the selection cursor (SetBusyGlyph):
	// a host shows BusyFrames here while a background job runs.
	busyGlyph string
}

// NewPicker builds a picker. It starts unpinned; call SetContentWidth on the
// result to keep the text column still across folds.
func NewPicker(header string, items []PickerItem) Picker { return newPicker(header, items, Picker{}) }

// WithTree declares that this picker is a folder tree and hands the kit the
// host's shared open/closed map. It is what makes the fold gesture UNIVERSAL:
// every host that marks its containers with PickerItem.Folder and passes its map
// here gets ←/→ on "the folder the cursor is in" without writing the gesture.
//
// The map is shared by reference, so the kit's flip is immediately what the
// host's next rebuild reads. Re-declare it on every rebuild — a new Picker is a
// new value, and a tree picker that forgot its map would fall back to sorting.
//
// A host rebuilds on TreeFoldMsg:
//
//	case tuikit.TreeFoldMsg:
//	    m.rebuildTreePicker()
//	    m.picker = m.picker.SelectValue(msg.Cursor)
func (p Picker) WithTree(open map[string]bool) Picker {
	p.treeOpen = open
	return p
}

// WithFoldState declares that this picker is a folder tree whose host folds it
// by handling PickerSortMsg itself (the mosquitomarchy TUI rebuilds every
// screen from its own open map). It changes one key: `l` toggles the folder the
// cursor is in, and never confirms, so `enter` stays the only way to act on a
// tree row.
//
// The fold direction is read from the folder row's own Fold glyph, so the host
// does not have to hand the kit its open map.
func (p Picker) WithFoldState() Picker {
	p.foldKeys = true
	return p
}

// SelectValue puts the cursor back on the row carrying value, and leaves the
// picker untouched when no row has it. Rebuilding a tree changes the row count,
// so the old INDEX is meaningless — a host that restored an index either landed
// on a different plugin or past the end of a shorter list. Matching by value is
// what keeps the cursor on the plugin the user was looking at.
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

// newPicker is NewPicker with the pin a SetContentWidth call already recorded,
// so a pin survives the host's rebuild-then-pin cycle.

// rowMetrics is what the delegate needs to lay a picker's rows out on a
// uniform grid: the block width, the leading badge column and the trailing
// marker column. It is measured by ONE function so the width a host pins and
// the width the renderer uses can never drift apart.
func rowMetrics(items []PickerItem) (maxRowW, badgeSlot, trailSlot int, hasSub bool) {
	// Reserve one fixed leading slot for badges when any row sets one, so a
	// badged row and an unbadged row still share the same title column.
	// The trailing column is reserved UNCONDITIONALLY, on every picker, whether
	// or not any row currently carries a marker. Reserving it only when a badge
	// appears is what made a row jump: the row block is centered, so widening
	// it by the badge width re-centered the whole list and every other option
	// slid left to make room. With the column always present, a marker appears
	// and disappears without moving a single label, and every screen in the app
	// lines its markers up in the same place.
	trailSlot = trailingBadgeGap + 1
	for _, it := range items {
		// A folder reserves the leading slot on its own: without this a tree
		// of pure folders (no ○/● badges anywhere) had badgeSlot == 0, so the
		// folder glyph was clipped away and the folder rendered identically to
		// a leaf — the one case the glyph exists to disambiguate.
		if it.Folder {
			// Both folder glyphs are one column wide, so measuring the closed
			// one covers the open one too.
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
		// Measure through lipgloss.Width on the EXACT composition the
		// delegate draws ("  " indicator slot + single space + text),
		// not through a separate width function — the ▶ glyph is
		// East-Asian-Ambiguous and ansi.StringWidth/lipgloss.Width can
		// disagree by one column on it, which left the row blocks
		// different widths and the shared column misaligned. +2 keeps
		// one spare column so no composed row can ever exceed the
		// uniform width. The badge slot and (for an exit row) the accent
		// box padding are part of what the delegate actually draws.
		w := lipgloss.Width("  "+" "+it.Display) + 1 + badgeSlot + trailSlot + lipgloss.Width(it.Suffix)
		if isTerminalValue(it.Value) || it.Section {
			w += terminalBoxPad // the accent block needs one column each side
		}
		// A description deliberately does NOT widen the block. It is drawn on
		// its own line and already clipped to the pane width at render time
		// (see renderCentered), so measuring its full length here only pushed
		// the whole list sideways for nothing: one 118-column "bring back
		// omarchy's agentic stuff" blurb turned a 57-column block into a
		// 118-column one that no longer fitted the 92-column pane. The block
		// is defined by the row's FIRST line — indicator, badge, title,
		// suffix — and that is what has to line up.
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
	// The bubbles title row is NEVER rendered: every screen's label is
	// owned by the universal layout's accent title (screenTitle), so a
	// header string like "Settings" would print TWICE — once colored in
	// the title bar and once inside the picker frame (the user's report:
	// "dans les sous menus tu as mis deux fois les titres").
	l.SetShowTitle(false)
	l.SetShowStatusBar(false)
	l.SetFilteringEnabled(false)
	// Disable bubbles' built-in help line: hosts render the shortcut hint
	// separately (the universal layout pins it to the bottom of the screen,
	// not in the centred body).
	l.SetShowHelp(false)
	p := Picker{list: l, ready: true, contentW: p0.contentW, panelW: p0.panelW, rowW: maxRowW, badgeSlot: badgeSlot, trailSlot: trailSlot, compact: !hasSub}
	p = p.clampDisabled(1)
	p = p.applyPin()
	return p
}

// applyPin re-derives the delegate with the pinned block width when a host set
// one, taking the LARGER of the pin and the rows actually present: a pin
// measured over the full set can never clip a row, and a pin that turns out
// too small still grows to fit what is on screen.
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

func (p Picker) SetSize(w, h int) Picker {
	if !p.ready {
		// A zero Picker has no delegate; resizing one would nil-deref inside
		// bubbles' updatePagination and crash the whole TUI on the first
		// WindowSizeMsg (see live-mode's launch bug). Treat it as inert.
		return p
	}
	// bubbles' updatePagination() computes the new PerPage from the
	// PREVIOUS page count's pagination-view height (it subtracts the
	// current pagination dots, then sets TotalPages). That leaves TWO
	// self-consistent fixed points for the same (w,h) depending on the
	// picker's history: a fresh list starts with TotalPages=9 (built at
	// height 0) and gets stuck reserving two pagination rows, while a list
	// last laid out tall — all rows on one page, TotalPages=1, no dots
	// reserved — converges the other way. The boxed exit row then flickers
	// in for one frame on a pop and vanishes on the next rebuild. Seed
	// TotalPages=1 so the first pass measures with no pagination row, then
	// iterate until PerPage/TotalPages stabilize: the result depends only
	// on (w,h) and the item count, never on the previous size.
	// panelW is how wide the SHORTCUT BAR may be, as opposed to contentW which
	// is the width of the row block. They are different numbers and the bar
	// needs the wider one: contentW gets pinned to the widest row (a tree
	// column can be 40 columns while the window is 92), so budgeting the bar
	// against it sheds every hint on a screen whose rows happen to be narrow.
	p.panelW = w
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

// SetHelpKeys adds extra shortcut hints to the picker's own help bar
// (alongside the built-in up/down/quit/?), for a screen-specific key like
// Tab or Left/Right whose meaning the host owns (see PickerToggleMsg/
// PickerSortMsg) -- purely cosmetic, every shortcut belongs in the help bar
// rather than hand-written into a header/title string.
//
// SetHelpKeys also accumulates the additional keys' human-readable hints
// into a single line returned by ShortcutsHint() — hosts render this at
// the bottom of the screen (the universal layout pins it to the very last
// row, not in the centred body), so every screen's shortcut bar is
// identical for every picker that didn't add custom keys.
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

// SetHelpNote appends a freestanding line to the picker's "?" help overlay,
// below the shortcut list — a path, a caveat, anything that isn't a key
// binding. The host decides the wording (e.g. the audio plugin manager's
// Settings help shows the manual quarantine access paths). Empty string
// removes any previously set note. Purely cosmetic; see FullHelpText.
func (p Picker) SetHelpNote(note string) Picker {
	p.helpNote = note
	return p
}

// ShortcutsHint returns the canonical single-line shortcut bar for this
// picker: the built-in navigation keys ("↑/k up · ↓/j down · enter/l select ·
// esc/h/q back · ? help") plus any custom hints registered through SetHelpKeys
// ("tab select", "←/→ sort", …). Empty for a zero Picker.
//
// The bar is a FIXED number of rows (BarRows) — every layout budget subtracts
// exactly that — so the hint has to fit the window on ONE line. It did not, and
// the overflow was invisible: the bar is the bottom-most block, so a hint wider
// than the window simply ran off the bottom edge. Measured on the Setup tree at
// 100 columns: a 123-column hint, with "enter install selection" — the one hint
// that tells the user what Enter does on that screen — silently off-screen.
//
// So the hint is built to fit: the navigation keys come first (they apply
// everywhere), then the screen's own hints in registration order, and the tail
// is dropped while it does not fit. Which hints get sacrificed is a deliberate
// answer to "what is this screen for" — SetHelpKeys is called most-important
// first — and the ones that fall off are all still on the help screen.
//
// BottomBar truncates whatever is left as a final net, so the row contract
// holds even if a host sizes the picker to something unexpected.
func (p Picker) ShortcutsHint() string {
	if !p.ready {
		return ""
	}
	isTree := p.treeOpen != nil || p.foldKeys
	// When the host registered its own "enter …" hint, drop the generic
	// "enter select" so the bar doesn't advertise two meanings for enter.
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
			// On a tree `l` folds, so it cannot share Enter's hint.
			nav = append(nav, "enter select")
		} else {
			nav = append(nav, "enter/l select")
		}
	}
	// Least important first: these are identical on every screen and are
	// all listed on the help screen, so they are the first things to go when
	// the bar has to shrink. The screen's OWN hints go only after these, and
	// then from the tail — they are the only description of what this
	// particular screen's keys do.
	tail := []string{"esc/h/q back", "? help"}

	extras := append([]string{}, p.extraHints...)

	// The Enter hint is the screen's PRIMARY action — "enter install
	// selection", "enter to run" — so it is pinned directly after the
	// navigation keys and is never the thing that gets shed. Measured on the
	// Setup tree at 100 columns: it is registered LAST, so a tail-first trim
	// dropped exactly the one hint that tells the user what Enter does on that
	// screen, which is the whole point of the screen.
	var primary, rest []string
	for _, h := range extras {
		if strings.HasPrefix(h, "enter ") {
			// On a plain list `l` is the same action as Enter, so the bar
			// shows one combined key. On a tree `l` folds and Enter
			// validates: two jobs, two hints.
			if !isTree {
				h = strings.Replace(h, "enter ", "enter/l ", 1)
			}
			primary = append(primary, h)
		} else if isTree && (strings.HasSuffix(h, " fold/unfold") || strings.HasSuffix(h, " fold")) {
			// The fold gesture is the one thing a tree screen cannot do
			// without its hint; pin it next to Enter like a primary action.
			primary = append(primary, h)
		} else {
			rest = append(rest, h)
		}
	}
	extras = rest

	// Rebuilt on every fit() call: the shed loop above edits nav and tail,
	// and a frozen mid is why dropping "? help" never actually shortened
	// the bar.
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

	// 1. "? help" is the least useful thing on a cramped bar: every key is
	// listed on the ? overlay anyway. Drop it first so the screen's own hints
	// and esc/h survive at normal terminal widths.
	if idx := indexOf(tail, "? help"); idx >= 0 {
		tail = append(tail[:idx], tail[idx+1:]...)
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	// 2. Then shed the SCREEN's own hints from the tail. esc/h (the way out)
	// and the actions are not things a user should have to guess.
	for len(extras) > 0 {
		extras = extras[:len(extras)-1]
		if lipgloss.Width(fit()) <= w {
			return StyleHelp.Render(fit())
		}
	}
	// 3. Only if the universal keys alone still do not fit, shed the least
	// useful of them: redundant vim/arrow aliases, and esc/h last of all.
	for _, k := range []string{"↑/k up", "↓/j down", "enter/l select", "esc/h/q back"} {
		if idx := indexOf(tail, k); idx >= 0 {
			tail = append(tail[:idx], tail[idx+1:]...)
			if lipgloss.Width(fit()) <= w {
				return StyleHelp.Render(fit())
			}
			continue
		}
		if idx := indexOf(nav, k); idx >= 0 {
			nav = append(nav[:idx], nav[idx+1:]...)
			if lipgloss.Width(fit()) <= w {
				return StyleHelp.Render(fit())
			}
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
		return p, nil // zero Picker: inert (see SetSize)
	}
	switch m := msg.(type) {
	case tea.KeyMsg:
		switch {
		case key.Matches(m, key.NewBinding(key.WithKeys("ctrl+c", "esc", "h", "q", "backspace"))):
			// Backspace means "back" on every picker: it leaves the screen
			// exactly like Esc. The host keeps Backspace for its own live
			// filter / text-input screens by handling it before the picker
			// ever sees the key, so this only affects plain lists.
			return p, func() tea.Msg { return PickerResultMsg{Canceled: true} }
		case key.Matches(m, key.NewBinding(key.WithKeys("enter"))):
			return p.confirm()
		case key.Matches(m, key.NewBinding(key.WithKeys("l"))):
			// Vim's "right": confirm on a plain list, but a tree treats it as
			// the single-key fold toggle so a stray `l` can never install a
			// whole selection. `enter` remains the only validation on trees.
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
				// Tab toggles the CURRENT item only — the cursor stays
				// exactly where it is (the user's rule: multi-selecting
				// with Tab must not move the selection; Down/Up navigate).
				//
				// The first two fast presses always toggle (a deliberate
				// double-tap unticks instantly). After that a held Tab keeps
				// toggling, but no faster than tabRepeatInterval so the row
				// stays readable. Nothing ever locks the key.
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
			// Reserved host-side shortcut channel: the host decides what
			// "x" means per screen (the audio manager's plugin list uses
			// it to flip the plugin window handler). A plain single key
			// is safe — the picker has no text filter.
			return p, func() tea.Msg { return PickerActionMsg{Key: "x"} }
		case key.Matches(m, key.NewBinding(key.WithKeys("?"))):
			// "?" opens/closes the picker's own shortcut-overlay (the
			// old bubbles "?" toggled nothing visible once the built-in
			// help line was disabled — the user reported "?" as buggy).
			// Overlay replace-IN-PLACE: no host wiring needed, no other
			// screen moves, the picker keeps its size.
			p.helpOpen = !p.helpOpen
			return p, nil
		case key.Matches(m, key.NewBinding(key.WithKeys("down", "j"))):
			// Down arrow moves down within the current page only — it
			// never crosses a page boundary, so the cursor can never
			// jump from the bottom of the list to the top. Multi-page
			// lists require an explicit NextPage action (pgdown/right/l)
			// to advance pages. This matches the multi-select Tab
			// no-wrap rule: once a user has scrolled to the bottom of
			// the visible list, additional Down presses are no-ops
			// rather than wrap-and-then-have-to-scroll-back.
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

// confirm chooses the selected row: the shared body of Enter and of `l` on a
// picker that is not a tree.
func (p Picker) confirm() (Picker, tea.Cmd) {
	if it, ok := p.list.SelectedItem().(PickerItem); ok {
		if inert(it) {
			return p, nil // inert: never choose a heading or an unavailable option
		}
		// A toggle row is not an action, it is a setting: choosing it
		// asks for the OTHER state. The message carries that state so
		// the host can repaint the row immediately and write
		// afterwards (see PickerItem.Toggle for why the order is not
		// negotiable).
		if it.Toggle != nil {
			return p, func() tea.Msg {
				return PickerToggleOptionMsg{Value: it.Value, Next: !it.Toggle.Value, Previous: it.Toggle.Value}
			}
		}
		return p, func() tea.Msg { return PickerResultMsg{Value: it.Value} }
	}
	return p, nil
}

// closedFolderParent is the walk-up gesture for a folder that is already
// collapsed: folding it again would do nothing, so go to the category above.
func (p Picker) closedFolderParent() (string, bool) {
	v := p.SelectedValue()
	for _, it := range p.Items() {
		if it.Value == v && it.Folder && it.Fold == FoldCollapsed {
			return TreeParentCategory(p.Items(), v)
		}
	}
	return "", false
}

// toggleFold is `l` on a WithTree picker: flip the folder the cursor is in and
// let the host rebuild on TreeFoldMsg.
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
		// A leaf only moves the cursor to its folder; the fold state stays.
		open = p.treeOpen[folder]
	}
	p.treeOpen[folder] = open
	return p, func() tea.Msg { return TreeFoldMsg{Folder: folder, Open: open, Cursor: folder} }
}

// toggleFoldSort is `l` on a WithFoldState picker: the direction that flips the
// folder's current fold glyph, sent as the PickerSortMsg the host already
// handles.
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

// foldKey is ←/→ on a picker declared with WithTree.
//
// It acts on THE FOLDER THE CURSOR IS IN, not on the row the cursor happens to
// be on: a host that only ever looked at the selected row's own value got "no
// folder here" while the cursor sat on a plugin, and closing the vendor then
// meant walking the cursor back up to the vendor's title first. ← is for
// "close the thing I am inside of", so it has to work from anywhere inside it.
//
// On a row that belongs to no folder it emits PickerSortMsg exactly as before,
// which is what keeps a settings screen that cycles a value with ←/→ working.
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

// advanceDown moves the cursor to the next SELECTABLE row, crossing page
// boundaries (so the pagination dots are actually reachable with ↓/j). It
// skips greyed/Disabled rows and never wraps: at the last selectable row it
// returns false. list.Select also updates the paginator page.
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
	return p, false // already at the last selectable row
}

// advanceUp moves the cursor to the previous SELECTABLE row, crossing page
// boundaries (the pagination dots are reachable with ↑/k). Skips Disabled
// rows, never wraps.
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
	return p, false // already at the first selectable row
}

// navDirection reports whether the key moves the cursor, and in which
// direction, so disabled items can be skipped during navigation.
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

// clampDisabled nudges the cursor off a disabled item in the given direction,
// sweeping back the other way if it ran into the end of the list (e.g. the
// last item is disabled and the user pressed "down").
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

// FrameRows is what a picker's own frame adds around the list: one row above
// and one below (StyleFrame's Padding(1, 2)).
//
// A host budgets a picker's height as if that height were the whole block, and
// it is not: Picker.View() returns the framed list, so it is FrameRows taller
// than the height it was given. Forgetting those two rows is how a screen ends
// up taller than the terminal — and bubbletea clips from the TOP, so the title
// disappears rather than the list being cut at the bottom. That is exactly what
// the live-mode manager showed: no boxed mosquito, and the "live mode manager"
// subtitle gone.
//
// Exported so the number is read from the style that produces it rather than
// guessed per host, and so it cannot drift when the frame changes.
const FrameRows = 2

func (p Picker) View() string {
	if !p.ready {
		return "" // zero Picker: nothing to draw (see SetSize)
	}
	if p.helpOpen {
		// "?" opened the shortcut overlay: replace the list body with
		// the complete shortcut list in-place (same size modal), any
		// other key press goes through Update and toggles it off first
		// — so no host wiring is needed anywhere.
		return StyleModal.Render(p.FullHelpText())
	}
	// Re-stamp the bubbles title style from the live package var on every
	// render so a theme switch mid-flight reaches an already-built picker,
	// and re-stamp the delegate's per-row styles the same way (rows are
	// styled at render time — see titleStyle/descStyle — but the TITLE
	// style is stored on the bubbles model itself and would otherwise
	// keep the accent captured when NewPicker ran).
	p.list.Styles.Title = StyleHeader
	// Each row is centered inside the picker's own width by renderCentered
	// (which pads every row to maxRowW first so widths match and every
	// line starts at the same column — the anchor is the line's START,
	// not the center of the option text). bubbles composes those rows
	// vertically; StyleFrame wraps the whole panel with Padding(1, 2).
	body := p.list.View()
	return StyleFrame.Render(body)
}

// FullHelpText renders the picker's complete shortcut list as a centered
// modal body for the "?" overlay: the base keys first, then every custom
// hint registered via SetHelpKeys, then a close hint.
func (p Picker) FullHelpText() string {
	base := []string{
		"↑/k · ↓/j      move (no wrap)",
		"enter          select the highlighted row",
	}
	if p.treeOpen != nil || p.foldKeys {
		base = append(base, "l              toggle the folder the cursor is in")
	} else {
		base[1] = "enter/l        select the highlighted row"
	}
	base = append(base,
		"esc/h/q · ctrl+c cancel / back",
		"?              close this help",
	)
	// The bottom bar combines Enter's host hint with `l`; the overlay must say
	// the same thing, or the two help surfaces disagree about the keys.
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

// Index returns the cursor 0-based ABSOLUTE row position across the whole
// (paginated) item list — bubbles's Cursor() is page-local, which made
// page-crossing and selection-preservation wrong. Hosts use it to preserve
// the selection across a screen rebuild (the Live
// Mode Manager re-creates its picker after every settings change —
// without re-selecting, Enter-on-a-row sent the cursor flying back to
// the top of the list on every save).
func (p Picker) Index() int {
	if !p.ready {
		return 0
	}
	return p.list.Index()
}

// Items exposes the rendered rows so a host can answer structural questions
// about the list it is showing — which folder a row sits under, for instance —
// without keeping its own parallel copy of the tree.
func (p Picker) Items() []PickerItem {
	out := make([]PickerItem, 0, len(p.list.Items()))
	for _, it := range p.list.Items() {
		if pi, ok := it.(PickerItem); ok {
			out = append(out, pi)
		}
	}
	return out
}

// VisibleRows is how many item rows fit in the current viewport, or 0 when the
// picker has not been sized yet (nothing is known to be on screen, so callers
// should treat that as "assume visible" rather than skip work).
func (p Picker) VisibleRows() int {
	if !p.ready {
		return 0
	}
	return p.list.Paginator.PerPage
}

// SelectIndex moves the cursor to the given 0-based row. The index is
// CLAMPED to the real range: bubbles' list.Select does not clamp, so a
// rebuild that shortens the list (e.g. collapsing a folder removes its
// children) used to leave the cursor past the end and panic on the next
// render/selection. No-op on a zero Picker.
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
	// Never come to rest on an inert row. Hosts call SelectIndex to PRESERVE
	// the cursor across a rebuild, and a rebuild can insert a heading before
	// the row that was focused — which parked the cursor on a section title
	// where Enter does nothing. Step forward to the next selectable row, or
	// back if this was the last row.
	p = p.clampDisabled(1)
	return p
}

// SelectedValue returns the Value of the row the cursor is on, "", empty.
// Host models use it to key screen-wide shortcuts (e.g. Left/Right adjusting
// only the thermal-limit row) off the current selection.
func (p Picker) SelectedValue() string {
	if it, ok := p.list.SelectedItem().(PickerItem); ok {
		return it.Value
	}
	return ""
}

// blockFor is the uniform row-block width a picker can genuinely center.
//
// The pinned width is measured over the FULL tree — every folder open — so one
// long branch can push it past the pane: "lame language models (ai..)" and its
// children measure 118 columns inside a 92-column list. A block wider than the
// list cannot be centered, because lipgloss first *wraps* the over-long row at
// listW — inventing a second line that then throws the list's pagination off —
// and afterwards has no slack left to center. Each row also kept its own
// start, so a Setup page's modules began on a different column each.
//
// Clamping the block to the list width turns that into the degenerate case of
// centering — a block as wide as the list is already in place — and gives every
// row on every page the same left edge, which is what made Setup and Uninstall
// read as two different layouts.
func blockFor(maxRowW, listW int) int {
	if maxRowW <= 0 || maxRowW > listW {
		return listW
	}
	return maxRowW
}

// fitBlock pads row out to the uniform block width, then centers that block in
// the list. Every line is cut to the block first, so lipgloss has nothing left
// to wrap — see truncateToLines.
func fitBlock(row string, maxRowW, listW int) string {
	block := blockFor(maxRowW, listW)
	row = lipgloss.NewStyle().Width(block).Align(lipgloss.Left).Render(truncateToLines(row, block))
	return lipgloss.NewStyle().Width(listW).MaxWidth(listW).Align(lipgloss.Center).Render(row)
}

// truncateToLines cuts every line down to w columns, ANSI-aware, before the row
// is handed to lipgloss.
//
// lipgloss WRAPS a string wider than Width — MaxWidth does not stop it, it only
// clips the result afterwards — so an over-long row grew a second line out of
// nowhere. Inside a list that phantom line is the blank line that appeared
// between modules, and it desynchronised the list's pagination as well. Lines
// are cut per line because a row may legitimately be two lines tall when it
// carries a description.
func truncateToLines(s string, w int) string {
	lines := strings.Split(s, "\n")
	for i, l := range lines {
		lines[i] = ansi.Truncate(l, w, "")
	}
	return strings.Join(lines, "\n")
}
