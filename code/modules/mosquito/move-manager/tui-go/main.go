package main

import (
	"fmt"
	"os"

	tea "github.com/charmbracelet/bubbletea"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--version" {
		fmt.Println("mosquito-move-manager-tui")
		return
	}
	p := tea.NewProgram(initialModel(), tea.WithAltScreen(), tea.WithMouseCellMotion())
	_, err := p.Run()
	removeDiscretionMarker(os.Getpid())
	if err != nil {
		fmt.Fprintln(os.Stderr, "mosquito-move-manager-tui:", err)
		os.Exit(1)
	}
}
