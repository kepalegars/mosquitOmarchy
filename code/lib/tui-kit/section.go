package tuikit

import (
	"fmt"
	"io"
)

// SectionLabel renders an inert category title with the same accent block as
// the picker's Back/quit options — but fixed: no selected inversion, since the
// cursor can never land on a section. Hosts with a custom view can call it
// directly and get the same treatment without owning any style.
//
// Keeping this in the kit means a manager adopts the layout by setting
// PickerItem.Section; no page grows its own box code.
func SectionLabel(text string) string {
	return terminalRowStyle(true, false).Render(text)
}

// renderSection draws one section row inside the picker's uniform block, so
// the block lines up with the options below it no matter where it is centered
// in the pane.
func renderSection(w io.Writer, listW, block int, pi PickerItem) {
	row := "   " + SectionLabel(pi.Display)
	fmt.Fprint(w, fitBlock(row, block, listW)) //nolint: errcheck
}
