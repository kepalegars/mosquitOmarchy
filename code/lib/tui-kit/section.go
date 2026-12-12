package tuikit

import (
	"fmt"
	"io"
)

func SectionLabel(text string) string {
	return terminalRowStyle(true, false).Render(text)
}

func renderSection(w io.Writer, listW, block int, pi PickerItem) {
	row := "   " + SectionLabel(pi.Display)
	fmt.Fprint(w, fitBlock(row, block, listW)) //nolint: errcheck
}
