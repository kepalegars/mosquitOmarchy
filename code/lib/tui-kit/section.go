package tuikit

import (
	"fmt"
	"io"

	"github.com/charmbracelet/lipgloss"
)

// SectionTitleBox renders a category title as a framed header spanning width.
// Picker rows with PickerItem.Section use it, so a heading can never be read as
// a selectable option; hosts with a custom view (the live-mode-style screens)
// can call it directly and get the same treatment without owning any style.
//
// The frame is part of the kit rather than of any one manager so the layout
// can be rolled out page by page without each page growing its own box code.
func SectionTitleBox(text string, width int) string {
	if width < 8 {
		width = 8
	}
	// lipgloss Width() already includes horizontal padding; only the
	// rounded border is outside it.
	inner := width - 2
	if inner < 1 {
		inner = 1
	}
	return lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(ColorBorder).
		Foreground(ColorHeader).Bold(true).
		Width(inner).Align(lipgloss.Center).
		Padding(0, 1).
		Render(TruncateLine(text, max(1, inner-2)))
}

// renderSection draws one section row inside the picker's uniform block, so
// the frame lines up with the options below it no matter where the block is
// centered in the pane.
func renderSection(w io.Writer, listW, block int, pi PickerItem) {
	box := SectionTitleBox(pi.Display, blockFor(block, listW))
	fmt.Fprint(w, fitBlock(box, block, listW)) //nolint: errcheck
}
