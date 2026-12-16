package main

import (
	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

type navPicker struct {
	tuikit.Picker
}

func newNavPicker(header string, items []tuikit.PickerItem) navPicker {
	return navPicker{Picker: tuikit.NewPicker(header, items)}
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

func (p navPicker) WithSearchItems(items []tuikit.PickerItem) navPicker {
	p.Picker = p.Picker.WithSearchItems(items)
	return p
}

func (p navPicker) WithSearchState(open bool, query string) navPicker {
	p.Picker = p.Picker.WithSearchState(open, query)
	return p
}

func (p navPicker) carrySearch(old navPicker) navPicker {
	if !old.Searching() {
		return p
	}
	sel := old.SelectedValue()
	p = p.WithSearchState(true, old.SearchQuery())
	if sel != "" {
		return p.KeepCursor(sel)
	}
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
	var cmd tea.Cmd
	p.Picker, cmd = p.Picker.Update(msg)
	return p, cmd
}

func (p navPicker) selectFirst() navPicker {
	for i, it := range p.Picker.Items() {
		if !it.Disabled && !it.Heading && !it.Section {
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
	return p.Picker.Index()
}

func (p navPicker) Len() int { return len(p.Picker.Items()) }

func (p navPicker) IndexOf(v string) int {
	for i, it := range p.Picker.Items() {
		if it.Value == v {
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

func (m *model) activePicker() *navPicker {
	switch m.top() {
	case scrMain:
		return &m.mainPicker
	case scrStatus:
		return &m.statusPicker
	case scrSetup:
		return &m.setupPicker
	case scrSetupCat:
		return &m.setupCatPicker
	case scrUpdate:
		return &m.updatePicker
	case scrHealth:
		return &m.healthPicker
	case scrKB:
		return &m.kbPicker
	case scrKBList:
		return &m.kbListPicker
	case scrKBCat:
		return &m.kbCatPicker
	case scrKBItems:
		return &m.kbItemPicker
	case scrKBKeys:
		return &m.kbKeyPicker
	case scrBackup, scrBackupRestore:
		return &m.backupPicker
	case scrMenuEntries:
		return &m.menuEntriesPicker
	case scrSettings:
		return &m.pickPicker
	case scrWebappBrowser:
		return &m.webappPicker
	case scrCleanup:
		return &m.cleanupPicker
	case scrAddons:
		return &m.addonsPicker
	case scrBackupOptions:
		return &m.backupOptPicker
	case scrBackupApps:
		return &m.backupAppsPicker
	case scrBackupAppSettings:
		return &m.backupAppPicker
	case scrRestoreOptions:
		return &m.restorePicker
	case scrRestoreApps:
		return &m.restoreAppsPicker
	case scrQuickFixes:
		return &m.quickFixPicker
	case scrThemeFolder:
		return &m.themeFolderPicker
	case scrThemeImage:
		return &m.themeImagePicker
	case scrThemeDone:
		return &m.themeDonePicker
	case scrThemeUninstall:
		return &m.themeUninstallPicker
	case scrThemeRestore:
		return &m.themeRestorePicker
	}
	return nil
}
