package main

import (
	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

type navPicker struct {
	tuikit.Picker
	items []tuikit.PickerItem
}

func newNavPicker(header string, items []tuikit.PickerItem) navPicker {
	return navPicker{Picker: tuikit.NewPicker(header, items), items: items}
}

func (p navPicker) SetSize(w, h int) navPicker {
	p.Picker = p.Picker.SetSize(w, h)
	return p
}

func (p navPicker) SetHelpKeys(keys ...key.Binding) navPicker {
	p.Picker = p.Picker.SetHelpKeys(keys...)
	return p
}

func (p navPicker) SelectIndex(i int) navPicker {
	p.Picker = p.Picker.SelectIndex(i)
	return p
}

func (p navPicker) WithSearchState(open bool, query string) navPicker {
	p.Picker = p.Picker.WithSearchState(open, query)
	return p
}

// carrySearch keeps an open ctrl+k search (and its selected row) across a
// picker rebuild, the way the main TUI, APM and live-mode do.
func (p navPicker) carrySearch(old navPicker) navPicker {
	if !old.Searching() {
		return p
	}
	p = p.WithSearchState(true, old.SearchQuery())
	sel := old.SelectedValue()
	for i, it := range p.Items() {
		if it.Value == sel {
			return p.SelectIndex(i)
		}
	}
	return p
}

func (p navPicker) Update(msg tea.Msg) (navPicker, tea.Cmd) {
	var cmd tea.Cmd
	p.Picker, cmd = p.Picker.Update(msg)
	return p, cmd
}

func (p navPicker) Index() int {
	return p.selectedIndex()
}

func (p navPicker) selectedIndex() int {
	v := p.SelectedValue()
	for i := range p.items {
		if p.items[i].Value == v {
			return i
		}
	}
	return 0
}
