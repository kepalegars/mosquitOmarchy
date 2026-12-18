package main

import (
	"fmt"
	"os"

	tea "github.com/charmbracelet/bubbletea"
)

func main() {
	if len(os.Args) == 3 && os.Args[1] == "--plugin-meta" {
		if err := runPluginMeta(os.Args[2]); err != nil {
			fmt.Fprintln(os.Stderr, "mosquito-audio-plugin-manager-tui:", err)
			os.Exit(1)
		}
		return
	}
	p := tea.NewProgram(initialModel(), tea.WithAltScreen(), tea.WithMouseCellMotion())
	if _, err := p.Run(); err != nil {
		fmt.Fprintln(os.Stderr, "mosquito-audio-plugin-manager-tui:", err)
		os.Exit(1)
	}
}
