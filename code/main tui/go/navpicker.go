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

func (p navPicker) SetContentWidth(w int) navPicker {
	p.Picker = p.Picker.SetContentWidth(w)
	return p
}

func (p navPicker) SetHelpKeys(keys ...key.Binding) navPicker {
	p.Picker = p.Picker.SetHelpKeys(keys...)
	return p
}

func (p navPicker) WithFoldState() navPicker {
	p.Picker = p.Picker.WithFoldState()
	return p
}

func (p navPicker) SelectValue(value string) navPicker {
	p.Picker = p.Picker.SelectValue(value)
	return p
}

func (p navPicker) SelectIndex(i int) navPicker {
	p.Picker = p.Picker.SelectIndex(i)
	return p
}

func (p navPicker) Update(msg tea.Msg) (navPicker, tea.Cmd) {
	if km, ok := msg.(tea.KeyMsg); ok {
		switch km.String() {
		case "down", "j", "pgdown", "f", "d":
			return p.step(1), nil
		case "up", "k", "pgup", "b", "u":
			return p.step(-1), nil
		case "home", "g":
			return p.selectFirst(), nil
		case "end", "G":
			return p.selectLast(), nil
		}
	}
	var cmd tea.Cmd
	p.Picker, cmd = p.Picker.Update(msg)
	return p, cmd
}

func (p navPicker) step(dir int) navPicker {
	cur := p.selectedIndex()
	next := -1
	for i := cur + dir; i >= 0 && i < len(p.items); i += dir {
		if p.items[i].Disabled || p.items[i].Heading {
			continue
		}
		next = i
		break
	}
	if next < 0 {
		return p
	}
	p.Picker = p.Picker.SelectIndex(next)
	return p
}

func (p navPicker) selectFirst() navPicker {
	for i := 0; i < len(p.items); i++ {
		if !p.items[i].Disabled && !p.items[i].Heading {
			p.Picker = p.Picker.SelectIndex(i)
			return p
		}
	}
	return p
}

func (p navPicker) selectLast() navPicker {
	for i := len(p.items) - 1; i >= 0; i-- {
		if !p.items[i].Disabled && !p.items[i].Heading {
			p.Picker = p.Picker.SelectIndex(i)
			return p
		}
	}
	return p
}

func (p navPicker) Index() int {
	return p.selectedIndex()
}

func (p navPicker) selectedIndex() int {
	return p.IndexOf(p.SelectedValue())
}

func (p navPicker) Len() int { return len(p.items) }

func (p navPicker) IndexOf(v string) int {
	for i := range p.items {
		if p.items[i].Value == v {
			return i
		}
	}
	return -1
}

func (p navPicker) RowVisible(v string) bool {
	i := p.IndexOf(v)
	if i < 0 {
		return false
	}
	perPage := p.Picker.VisibleRows()
	if perPage <= 0 {
		return true
	}
	page := p.Index() / perPage
	start := page * perPage
	return i >= start && i < start+perPage
}

func (p navPicker) KeepCursor(prev string) navPicker {
	if i := p.IndexOf(prev); i >= 0 {
		return p.SelectIndex(i)
	}
	return p
}
