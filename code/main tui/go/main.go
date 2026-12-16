package main

import (
	"fmt"
	"os"
	"path/filepath"
	"syscall"

	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func main() {
	if len(os.Args) > 1 {
		for _, a := range os.Args[1:] {
			if a == "--status" || a == "status" {
				out, err := runQuick("status")
				if err != nil {
					fmt.Fprintln(os.Stderr, "mosquitomarchy-tui:", err)
					os.Exit(1)
				}
				fmt.Print(string(out))
				return
			}
			if a == "--help" || a == "-h" {
				fmt.Println("mosquitomarchy-tui: the manager TUI. Headless: --status (print the module status JSON lines).")
				return
			}
		}
	}
	m := initialModel()
	for _, a := range os.Args[1:] {
		if a == "--update" || a == "update" {
			m.updateSelected = map[string]bool{}
			m.push(scrUpdate)
			m.updatePicker = newNavPicker("", []tuikit.PickerItem{{Display: "checking…", Value: "", Disabled: true}})
			break
		}
	}
	p := tea.NewProgram(m, tea.WithAltScreen(), tea.WithMouseCellMotion())
	final, err := p.Run()
	if err != nil {
		fmt.Fprintln(os.Stderr, "mosquitomarchy-tui:", err)
		os.Exit(1)
	}
	if fm, ok := final.(model); ok && fm.restart {
		restartThroughDispatcher()
	}
}

func restartThroughDispatcher() {
	exe, err := os.Executable()
	if err != nil {
		fmt.Fprintln(os.Stderr, "mosquitomarchy-tui: restart: cannot locate executable:", err)
		os.Exit(1)
	}
	disp := filepath.Join(filepath.Dir(exe), "mosquitomarchy")
	args := append([]string{disp}, os.Args[1:]...)
	if st, err := os.Stat(disp); err == nil && !st.IsDir() && st.Mode()&0o111 != 0 {
		if err := syscall.Exec(disp, args, os.Environ()); err != nil {
			fmt.Fprintln(os.Stderr, "mosquitomarchy-tui: restart: exec dispatcher:", err)
		}
	}
	if err := syscall.Exec(exe, os.Args, os.Environ()); err != nil {
		fmt.Fprintln(os.Stderr, "mosquitomarchy-tui: restart: exec:", err)
		os.Exit(1)
	}
}
