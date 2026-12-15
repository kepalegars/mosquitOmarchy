package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode"

	"github.com/charmbracelet/lipgloss"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

const readmeSentinel = "__readme__"

func itemsToPicker(items []Item) []tuikit.PickerItem {
	out := make([]tuikit.PickerItem, len(items))
	for i, it := range items {
		out[i] = tuikit.PickerItem{Display: it.Display, Value: it.Value}
	}
	return out
}

func backupConfirmText(m model) string {
	when := "date only"
	if strings.TrimSpace(m.backupLabel) != "" {
		when = m.backupLabel
	}
	return fmt.Sprintf(
		"Snapshot %s?\n\nScope: %s\nLabel: %s\nEntries: %d\nPayload: %s\nPrefix total: %s (left out: %s)\nCompression: %s\n\nThe archive is written to ~/.local/state/audio-plugin-manager/prefix-backups.",
		baseName(m.backupPrefix), backupScopeLabel(m.backupEstimate.scope), when,
		m.backupEstimate.entries, humanBytes(m.backupEstimate.selected),
		humanBytes(m.backupEstimate.prefix), humanBytes(m.backupEstimate.excluded),
		backupCompressionLabel(m.backupCompression()))
}

func (m model) backupCompression() string {
	switch m.status.BackupCompression {
	case "fastest", "smallest":
		return m.status.BackupCompression
	}
	return "fastest"
}

func backupCompressionLabel(c string) string {
	switch c {
	case "fastest":
		return "fastest"
	}
	return "smallest"
}

func (m *model) rebuildBackupPicker() {
	var items []tuikit.PickerItem
	for _, b := range m.backupCache {
		when := b.Date
		if t, err := time.Parse(time.RFC3339, b.Date); err == nil {
			when = t.Format("2006-01-02 15:04")
		}
		label := when
		if b.Label != "" {
			label += " · " + b.Label
		}
		label += " · " + b.Scope + " · " + humanBytes(b.Bytes)
		if b.Entries > 0 {
			label += fmt.Sprintf(" · %d entries", b.Entries)
		}
		items = append(items, tuikit.PickerItem{Display: label, Value: b.Archive})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	m.picker = tuikit.NewPicker("Wine prefix snapshots — enter: log · r: restore · d: delete", items).
		SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "restore")),
			key.NewBinding(key.WithKeys("d"), key.WithHelp("d", "delete")),
		)
}

func settingsHelpKeys(current string) []key.Binding {
	keys := []key.Binding{
		key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
		key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
	}
	if _, ok := defaultSettingValue(current); ok {
		keys = append(keys, key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "reset")))
	}
	keys = append(keys, key.NewBinding(key.WithKeys("R"), key.WithHelp("R", "reset all")))
	return keys
}

func (m *model) enterCmd() tea.Cmd {
	switch m.top() {
	case scrMain:
		m.loading = true
		return fetchStatus()
	case scrSettings:
		m.picker = tuikit.NewPicker("Settings", m.settingsItemsWithPending()).
			SetSize(m.contentSize()).
			SetHelpNote(settingsHelpNote())
		m.refreshSettingsHelp()
		return nil
	case scrVstMenu:
		m.picker = tuikit.NewPicker("Windows VST Plugins (Wine)", m.vstMenuItemsWithPending()).
			SetSize(m.contentSize())
		m.refreshSettingsHelp()
		return nil
	case scrPluginList:
		m.loading = true
		m.pluginCache = nil
		m.pluginChecked = nil
		m.pluginOrig = nil
		return fetchAllPluginsFor("plugins")
	case scrUninstallPick:
		m.loading = true
		m.uninstallCache = nil
		m.uninstallChecked = map[string]bool{}
		return fetchPluginFolders("uninstall")
	case scrInstallPrefixChoice:
		rec := m.installRecommendedPrefix
		const (
			noPrefixLabel = "No, choose another prefix"
			yesUseLabel   = "Yes, use it"
		)
		switch {
		case knownPluginInstaller(m.installFile) && rec != "":
			def := m.installDefaultPrefix
			extra := "\n\n" + rec
			if rec == def {
				extra += "\n(this is the default prefix)"
			} else {
				extra += "\n(not the default: " + def + ")"
			}
			m.confirm = tuikit.NewConfirm(
				"Install into the DEFAULT wine prefix?"+extra,
				noPrefixLabel, yesUseLabel).SetFocus(1)
		case knownPluginInstaller(m.installFile):
			m.confirm = tuikit.NewConfirm(
				"Install into the DEFAULT wine prefix?"+
					"\n\n",
				noPrefixLabel, yesUseLabel).SetFocus(1)
		default:
			m.confirm = tuikit.NewConfirm(
				"Install into the default wine prefix?",
				noPrefixLabel, "Yes").SetFocus(1)
		}
		return nil
	case scrSuperfileInstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Superfile isn't installed. Install it now (pacman, official repo — opens a terminal for the sudo password) and switch to it?",
			"No", "Yes, install")
		return nil
	case scrInstallPrefixPick:
		m.loading = true
		return prefixListCmd(m.installFile)
	case scrInstallPrefixName:
		m.input = tuikit.NewTextInput("Name of the new wine prefix (e.g. 'early' → ~/.wine-early):", "")
		return m.input.Init()
	case scrPrefixMovePluginPick:
		m.loading = true
		return fetchPrefixedPlugins()
	case scrPrefixMoveTargetPick:
		m.loading = true
		return fetchPrefixes()
	case scrPrefixMoveTargetName:
		m.input = tuikit.NewTextInput("Name of the new prefix (e.g. 'early' → ~/.wine-early):", "")
		return m.input.Init()
	case scrPrefixMoveConfirm:
		m.confirm = tuikit.NewConfirm(
			"Move '"+m.moveKey+"' from "+baseName(m.moveFrom)+" to "+baseName(m.moveTo)+"?", "No", "Yes")
		return nil
	case scrStandalonePick:
		m.loading = true
		m.standaloneCache = nil
		return fetchItems("standalone", "list-standalones")
	case scrPrefixPrefPick:
		m.loading = true
		return fetchPrefixes()
	case scrPrefixPrefRisk:
		p := m.prefixPrefChoice
		m.confirm = tuikit.NewConfirm(
			"Use '"+baseName(p)+"' as the default wine prefix?\n\n"+
				"The manager's defaults are built around ~/.wine-vst so that plugin\n"+
				"installs stay out of the prefix your regular Windows applications use.\n"+
				"Pointing it at a shared prefix ("+baseName(p)+") means plugin installers\n"+
				"write into the same place as everything else, which can pull a plugin's\n"+
				"own DLLs over an app's.\n\n"+
				"Existing plugins are NOT moved — only NEW installs go here.\n"+
				"You can set this back to \"automatic\" at any time.",
			"Cancel", "I understand, use it")
		return nil
	case scrPrefixBackupPick:
		m.loading = true
		return fetchPrefixes()
	case scrPrefixBackupLabel:
		m.input = tuikit.NewTextInput(
			"Label for this snapshot (optional, e.g. before-install):", m.backupLabel)
		return m.input.Init()
	case scrPrefixBackups:
		if len(m.backupCache) > 0 {
			m.rebuildBackupPicker()
			return fetchBackupList()
		}
		m.loading = true
		return fetchBackupList()
	case scrLaunchExePick:
		m.picker = tuikit.NewPicker(
			"Launch an executable in the default prefix — how do you want to pick it?",
			[]tuikit.PickerItem{
				{Display: "Browse to a file…", Value: "browse"},
				{Display: "List the executables already in the prefix", Value: "list"},
				{Display: "Back", Value: "back"},
			}).SetSize(m.contentSize())
		return nil
	case scrLaunchExeBrowse:
		m.launchExePrefix = currentDefaultPrefix()
		if m.status.FilePicker == "superfile" && m.status.SuperfileInstalled {
			return pickFileViaSuperfileEmbeddedInPrefix(m.launchExePrefix)
		}
		m.loading = true
		return fetchPath("pick-exe-in-prefix", "pick-exe-in-prefix", m.launchExePrefix)
	case scrLaunchExeList:
		m.launchExePrefix = currentDefaultPrefix()
		m.loading = true
		return fetchPrefixExes(m.launchExePrefix)
	case scrStandaloneManage:
		m.loading = true
		return fetchManageStandalones()
	case scrExecsToggle:
		m.loading = true
		return fetchExecToggle()
	case scrQuitConfirm:
		m.confirm = tuikit.NewConfirm("Close the mosquito Audio Plugin Manager?", "No", "Yes")
		return nil
	case scrFixPluginPick:
		m.loading = true
		m.fixPluginCache = nil
		m.fixAppliedPlugins = nil
		return tea.Batch(fetchAllPluginsFor("fixes"), fetchAppliedFixPlugins())
	case scrFixChoose:
		m.loading = true
		m.fixCache = nil
		m.fixChecked = nil
		m.fixOrig = nil
		m.fixScope = ""
		m.fixVendorPlugins = nil
		m.fixAppliedBy = nil
		m.fixCandidate = nil
		m.fixGlobalApplied = nil
		m.fixPendingApply = nil
		m.fixPendingRemove = nil
		m.fixOverride = nil
		m.fixFolderExpanded = nil
		if m.fixVendor != "" {
			return tea.Batch(fetchFixesForVendorCmd(m.fixVendor), fetchAppliedGlobalFixes())
		}
		return tea.Batch(fetchPluginFixes(m.fixPlugin), fetchAppliedGlobalFixes())
	}
	return nil
}

func (m *model) startWizardFinish() tea.Cmd {
	m.push(scrWizardDaw)
	m.runner = tuikit.NewRunner().SetSize(m.contentSize())
	var cmd tea.Cmd
	m.runner, cmd = m.runner.Start("First launch — preparing yabridge",
		actionsBin(), "wizard-finish")
	return cmd
}

func baseName(p string) string {
	p = sanitizeDisplay(p)
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			return p[i+1:]
		}
	}
	return p
}

func currentDefaultPrefix() string {
	out, err := runQuick("default-prefix")
	if err != nil {
		return ""
	}
	var v struct {
		Path string `json:"path"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
		return ""
	}
	return v.Path
}

func splitPair(s string) (string, string) {
	for i := 0; i < len(s); i++ {
		if s[i] == '\x1f' {
			return s[:i], s[i+1:]
		}
	}
	return s, ""
}

func execItemsToPicker(items []ExecToggleItem) []tuikit.PickerItem {
	out := make([]tuikit.PickerItem, len(items))
	for i, it := range items {
		mark := "○"
		if it.Shown {
			mark = "●"
		}
		out[i] = tuikit.PickerItem{Display: mark + "  " + it.Display, Value: it.Value}
	}
	return out
}

type uninstallTreeItem struct {
	Folder    bool
	Value     string
	Display   string
	Plugins   []Item
	Subgroups []uninstallTreeItem
	Formats   string
}

func vendorNode(folder Item, children []Item) uninstallTreeItem {
	node := uninstallTreeItem{
		Folder:  true,
		Value:   folder.Value,
		Display: folder.Display,
	}
	byGroup := map[string][]Item{}
	var groupOrder []string
	for _, c := range children {
		if c.Group == "" {
			node.Plugins = append(node.Plugins, c)
			continue
		}
		if _, seen := byGroup[c.Group]; !seen {
			groupOrder = append(groupOrder, c.Group)
		}
		byGroup[c.Group] = append(byGroup[c.Group], c)
	}
	for _, g := range groupOrder {
		node.Subgroups = append(node.Subgroups, uninstallTreeItem{
			Folder:  true,
			Value:   folder.Value + "\x00" + g,
			Display: g,
			Plugins: byGroup[g],
		})
	}
	return node
}

func uninstallTree(items []Item) []uninstallTreeItem {
	pluginsByParent := map[string][]Item{}
	var standalone []Item
	for _, it := range items {
		if it.Kind == "folder" {
			continue
		}
		if it.Parent == "" {
			standalone = append(standalone, it)
		} else {
			pluginsByParent[it.Parent] = append(pluginsByParent[it.Parent], it)
		}
	}
	out := []uninstallTreeItem{}
	emittedStandalone := map[string]bool{}
	for _, it := range items {
		if it.Kind != "folder" {
			continue
		}
		out = append(out, vendorNode(it, pluginsByParent[it.Value]))
	}
	for _, it := range standalone {
		_ = emittedStandalone
		out = append(out, uninstallTreeItem{
			Folder:  false,
			Value:   it.Value,
			Display: it.Display,
			Formats: it.Formats,
			Plugins: nil,
		})
	}
	return out
}

func isFolderRow(items []Item, value string) bool {
	for _, it := range items {
		if it.Value == value {
			return it.Kind == "folder"
		}
	}
	return false
}

func isSelectableFolder(items []Item, value string) bool {
	return strings.Contains(value, "\x00") || isFolderRow(items, value)
}

func expandFolderTarget(items []Item, folderValue string) []string {
	vendorValue, line, isSub := strings.Cut(folderValue, "\x00")
	var out []string
	for _, it := range items {
		if it.Kind == "folder" {
			continue
		}
		if isSub {
			if it.Parent == vendorValue && it.Group == line {
				out = append(out, it.Value)
			}
			continue
		}
		if it.Parent == folderValue {
			out = append(out, it.Value)
		}
	}
	return out
}

func toggleFolderPlugins(items []Item, folderValue string, checked map[string]bool) {
	vendorValue, line, isSub := strings.Cut(folderValue, "\x00")
	inFolder := func(it Item) bool {
		if !isSub {
			return it.Parent == folderValue
		}
		return it.Parent == vendorValue && it.Group == line
	}
	anyUnchecked := false
	for _, it := range items {
		if inFolder(it) && !checked[it.Value] {
			anyUnchecked = true
			break
		}
	}
	target := anyUnchecked
	for _, it := range items {
		if inFolder(it) {
			checked[it.Value] = target
		}
	}
}

func treeItemsToPicker(items []uninstallTreeItem, checked map[string]bool, expanded map[string]bool) []tuikit.PickerItem {
	return treeRows(items, checked, expanded, 0)
}

func treeRows(items []uninstallTreeItem, checked map[string]bool, expanded map[string]bool, depth int) []tuikit.PickerItem {
	out := []tuikit.PickerItem{}
	pad := strings.Repeat("  ", depth+1)
	for _, n := range items {
		if n.Folder {
			marked := 0
			total := 0
			for _, p := range n.Plugins {
				total++
				if checked[p.Value] {
					marked++
				}
			}
			for _, g := range n.Subgroups {
				for _, p := range g.Plugins {
					total++
					if checked[p.Value] {
						marked++
					}
				}
			}
			fold := tuikit.FoldCollapsed
			if expanded[n.Value] {
				fold = tuikit.FoldExpanded
			}
			display := pad + n.Display
			folder := tuikit.PickerItem{
				Display: display,
				Value:   n.Value,
				Fold:    fold,
				Folder:  true,
				Filled:  total > 0 && marked == total,
			}
			if depth > 0 {
				folder.Display = pad + n.Display
			}
			if total > 0 {
				folder.Suffix = fmt.Sprintf("  %d/%d", marked, total)
			}
			out = append(out, folder)
			if expanded[n.Value] {
				blocks := make([]tuikit.TreeBlock, 0, len(n.Subgroups)+len(n.Plugins))
				for _, sg := range n.Subgroups {
					blocks = append(blocks, tuikit.TreeBlock{Label: sg.Display, Data: sg})
				}
				for _, p := range n.Plugins {
					blocks = append(blocks, tuikit.TreeBlock{Label: p.Display, Data: p})
				}
				blocks = tuikit.MergeTreeBlocks(blocks)
				childPad := pad + "    "
				for bi, b := range blocks {
					branch := "├─ "
					if bi == len(blocks)-1 {
						branch = "└─ "
					}
					switch child := b.Data.(type) {
					case uninstallTreeItem:
						total, marked := 0, 0
						for _, p := range child.Plugins {
							total++
							if checked[p.Value] {
								marked++
							}
						}
						filled := total > 0 && marked == total
						mark := "□"
						if filled {
							mark = "■"
						}
						fold := tuikit.FoldCollapsed
						if expanded[child.Value] {
							fold = tuikit.FoldExpanded
						}
						row := tuikit.PickerItem{
							Display: childPad + branch + mark + " " + child.Display,
							Value:   child.Value,
							Fold:    fold,
							Folder:  true,
							Filled:  filled,
							Flat:    true,
						}
						if total > 0 {
							row.Suffix = fmt.Sprintf("  %d/%d", marked, total)
						}
						out = append(out, row)
						if expanded[child.Value] {
							grandPad := childPad + "    "
							for pi, p := range child.Plugins {
								out = append(out, pluginRow(p, checked, grandPad, pi == len(child.Plugins)-1, depth+2))
							}
						}
					case Item:
						row := pluginRow(child, checked, childPad, bi == len(blocks)-1, depth+1)
						row.Parent = n.Value
						out = append(out, row)
					}
				}
			}
			continue
		}
		mark := "○"
		if checked[n.Value] {
			mark = "●"
		}
		row := tuikit.PickerItem{Display: mark + "  " + n.Display, Value: n.Value}
		row.Suffix = formatSuffix(n.Formats)
		out = append(out, row)
	}
	return out
}

func pluginRow(p Item, checked map[string]bool, pad string, last bool, depth int) tuikit.PickerItem {
	pmark := "○"
	if checked[p.Value] {
		pmark = "●"
	}
	branch := "├─ "
	if last {
		branch = "└─ "
	}
	row := tuikit.PickerItem{
		Display: pad + branch + pmark + "  " + p.Display,
		Value:   p.Value,
	}
	row.Suffix = p.FormatSuffix()
	return row
}

var orphanFormatOrder = []string{"vst2", "vst3", "clap", "lv2"}

func orphanFolderOf(it Item) string {
	f := it.Folder
	if f == "" && it.Formats != "" {
		f = strings.Split(it.Formats, ",")[0]
	}
	f = strings.ToLower(strings.TrimSpace(f))
	switch f {
	case "vst2", "vst3", "clap", "lv2":
		return f
	}
	return "other"
}

func orphanTree(items []Item) []uninstallTreeItem {
	byFolder := map[string][]Item{}
	for _, it := range items {
		f := orphanFolderOf(it)
		byFolder[f] = append(byFolder[f], it)
	}
	out := []uninstallTreeItem{}
	emit := func(f string) {
		kids := byFolder[f]
		if len(kids) == 0 {
			return
		}
		out = append(out, uninstallTreeItem{
			Folder: true, Value: "orphan-folder:" + f, Display: f, Plugins: kids,
		})
	}
	for _, f := range orphanFormatOrder {
		emit(f)
	}
	seen := map[string]bool{}
	for _, it := range items {
		f := orphanFolderOf(it)
		if seen[f] {
			continue
		}
		seen[f] = true
		known := false
		for _, k := range orphanFormatOrder {
			if k == f {
				known = true
			}
		}
		if !known {
			emit(f)
		}
	}
	return out
}

func orphanDisplay(items []Item, value string) string {
	for _, it := range items {
		if it.Value == value {
			if it.Display != "" {
				return it.Display
			}
		}
	}
	return baseName(value)
}

func toggleOrphanFolder(items []Item, folderValue string, checked map[string]bool) {
	f := strings.TrimPrefix(folderValue, "orphan-folder:")
	anyUnchecked := false
	for _, it := range items {
		if orphanFolderOf(it) == f && !checked[it.Value] {
			anyUnchecked = true
			break
		}
	}
	for _, it := range items {
		if orphanFolderOf(it) == f {
			checked[it.Value] = anyUnchecked
		}
	}
}

func (m *model) rebuildOrphanPicker() {
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	if m.orphanChecked == nil {
		m.orphanChecked = map[string]bool{}
	}
	for _, n := range orphanTree(m.orphanCache) {
		if _, ok := m.folderExpanded[n.Value]; !ok {
			m.folderExpanded[n.Value] = true
		}
	}
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker("Found on disk but not tracked — tab to pick, enter to track:",
			treeItemsToPicker(orphanTree(m.orphanCache), m.orphanChecked, m.folderExpanded)).SetSize(m.contentSize()).
			SetHelpKeys(
				key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
				key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
				key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "track")),
			).WithTree(m.folderExpanded)
	})
}

func (m *model) rebuildUninstallPicker() {
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	header := "Uninstall which plugin(s)?"
	if m.filterText != "" {
		items := filteredLeafRows(m.uninstallCache, m.filterText, m.uninstallChecked)
		if len(items) == 0 {
			items = noMatchRows()
		}
		m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
			return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
				SetHelpKeys(
					key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
					key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
					key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
					key.NewBinding(key.WithKeys("x"), key.WithHelp("x", "open folder")),
					key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "uninstall selection")),
				)
		})
		return
	}
	items := treeItemsToPicker(uninstallTree(m.uninstallCache), m.uninstallChecked, m.folderExpanded)
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
			SetHelpKeys(
				key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
				key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
				key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
				key.NewBinding(key.WithKeys("x"), key.WithHelp("x", "open folder")),
				key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
				key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "uninstall selection")),
			).WithTree(m.folderExpanded)
	})
}

func (m model) runFixPlan(toApply, toRemove []string) tea.Cmd {
	plan := m.fixChangePlan(toApply, toRemove)
	if len(plan) == 0 {
		return func() tea.Msg { return actionErrMsg{err: errors.New("no plugin to change")} }
	}
	type fixRun struct {
		id     string
		title  string
		remove bool
		labels []string
	}
	var runs []*fixRun
	byKey := map[string]*fixRun{}
	for _, ch := range plan {
		key := ch.Title + "\x00" + boolLabel(ch.Remove)
		r, ok := byKey[key]
		if !ok {
			r = &fixRun{title: ch.Title, remove: ch.Remove}
			for _, id := range append(append([]string{}, toApply...), toRemove...) {
				if m.fixTitleOf(id) == ch.Title && m.fixSideOf(id) == ch.Remove {
					r.id = id
					break
				}
			}
			byKey[key] = r
			runs = append(runs, r)
		}
		r.labels = append(r.labels, ch.Label)
	}

	return func() tea.Msg {
		var done []string
		for _, r := range runs {
			labels := compactLabels(r.labels)
			if len(labels) == 0 {
				continue
			}
			if !r.remove && m.fixVendor != "" && m.coversWholeSelection(labels) {
				if _, err := runQuick(append([]string{"apply-fixes-vendor", m.fixVendor}, r.id)...); err != nil {
					return actionErrMsg{err: err}
				}
				done = append(done, r.title)
				continue
			}
			verb := "apply-fixes-plugins"
			if r.remove {
				verb = "remove-fixes-plugins"
			}
			if _, err := runQuickStdin(strings.Join(labels, "\n")+"\n", verb, r.id); err != nil {
				return actionErrMsg{err: err}
			}
			done = append(done, r.title)
		}
		if len(done) == 0 {
			return actionErrMsg{err: errors.New("no plugin to change")}
		}
		return fixesDoneMsg{what: fmt.Sprintf("%s to %s",
			pluralFixes(len(done)),
			pluralPlugins(len(m.fixChangeLabels(plan))))}
	}
}

func (m model) fixSideOf(id string) bool {
	for _, r := range m.fixPendingRemove {
		if r == id {
			return true
		}
	}
	return false
}

func (m model) fixChangeLabels(plan []fixChange) []string {
	var out []string
	for _, ch := range plan {
		out = append(out, ch.Label)
	}
	return compactLabels(out)
}

func (m model) fixAppliedNote(it FixItem) string {
	with := compactLabels(m.fixAppliedBy[it.ID])
	if it.Scope == "global" {
		if m.fixGlobalApplied[it.ID] {
			return "\n\nalready applied — this is a global rule, so it applies to the whole desktop, not to plugins"
		}
		return "\n\nnot applied yet — this is a global rule, so it applies to the whole desktop, not to plugins"
	}
	if m.fixVendor == "" {
		if it.Applied {
			name := m.fixScope
			if name == "" {
				name = "this plugin"
			}
			return "\n\nalready applied for " + name
		}
		return "\n\nnot applied yet"
	}

	total := len(m.fixVendorPlugins)
	switch {
	case len(with) == 0:
		return fmt.Sprintf("\n\nnot applied to any of the %d %s plugins yet", total, m.fixScope)
	case len(with) >= total:
		if total == 1 {
			return fmt.Sprintf("\n\nalready applied to %s", with[0])
		}
		return fmt.Sprintf("\n\nalready applied to all %d %s plugins", total, m.fixScope)
	}

	without := make([]string, 0, total-len(with))
	have := map[string]bool{}
	for _, n := range with {
		have[n] = true
	}
	for _, n := range m.fixVendorPlugins {
		if !have[n] {
			without = append(without, n)
		}
	}
	minor, minorTitle, minorCount := with, "with it", len(with)
	if len(without) < len(with) {
		minor, minorTitle, minorCount = without, "without it", len(without)
	}

	var b strings.Builder
	if len(with) == 1 && len(without) == 1 {
		fmt.Fprintf(&b, "\n\npartially applied — %s has it, %s does not.", with[0], without[0])
		return b.String()
	}
	fmt.Fprintf(&b, "\n\npartially applied — %d of the %d %s plugins.", len(with), total, m.fixScope)
	const maxNames = 6
	fmt.Fprintf(&b, "\n\n%d %s:", minorCount, minorTitle)
	for i, n := range minor {
		if i >= maxNames {
			fmt.Fprintf(&b, "\n  …and %d more", minorCount-maxNames)
			break
		}
		fmt.Fprintf(&b, "\n  %s", n)
	}
	return b.String()
}

type fixChange struct {
	Label  string
	Title  string
	Remove bool
}

func (m model) fixApplyLabels(id string) []string {
	have := map[string]bool{}
	for _, n := range m.fixAppliedBy[id] {
		have[n] = true
	}
	if m.fixVendor == "" {
		return compactLabels([]string{pluginStemOf(m.fixPlugin)})
	}
	if m.fixIsPartial(id) {
		var out []string
		for _, n := range m.fixVendorPlugins {
			if !have[n] {
				out = append(out, n)
			}
		}
		return compactLabels(out)
	}
	return compactLabels(m.fixVendorPlugins)
}

func (m model) fixRemoveLabels(id string) []string {
	if have := compactLabels(m.fixAppliedBy[id]); len(have) > 0 {
		return have
	}
	if m.fixVendor == "" {
		return compactLabels([]string{pluginStemOf(m.fixPlugin)})
	}
	return nil
}

func (m model) fixChangePlan(toApply, toRemove []string) []fixChange {
	var out []fixChange
	seen := map[string]bool{}
	add := func(labels []string, title string, remove bool) {
		for _, l := range labels {
			key := l + "\x00" + title
			if seen[key] {
				continue
			}
			seen[key] = true
			out = append(out, fixChange{Label: l, Title: title, Remove: remove})
		}
	}
	for _, id := range sortedFixIDs(toApply) {
		title := m.fixTitleOf(id)
		add(m.fixApplyLabels(id), title, false)
	}
	for _, id := range sortedFixIDs(toRemove) {
		title := m.fixTitleOf(id)
		add(m.fixRemoveLabels(id), title, true)
	}
	return out
}

func (m model) fixTitleOf(id string) string {
	if it, ok := m.fixItemByID(id); ok && it.Title != "" {
		return it.Title
	}
	return id
}

func compactLabels(in []string) []string {
	seen := map[string]bool{}
	var out []string
	for _, l := range in {
		if l == "" || seen[l] {
			continue
		}
		seen[l] = true
		out = append(out, l)
	}
	return out
}

func sortedFixIDs(ids []string) []string {
	out := append([]string{}, ids...)
	sort.Strings(out)
	return out
}

func (m model) fixChangeNames(plan []fixChange) []string {
	byFix := map[string][]string{}
	var order []string
	for _, ch := range plan {
		key := ch.Title + "\x00" + boolLabel(ch.Remove)
		if _, seen := byFix[key]; !seen {
			order = append(order, key)
		}
		byFix[key] = append(byFix[key], ch.Label)
	}
	var rows []string
	for _, key := range order {
		title, mode, _ := strings.Cut(key, "\x00")
		labels := compactLabels(byFix[key])
		verb := "write"
		if mode == "remove" {
			verb = "strip"
		}
		rows = append(rows, fmt.Sprintf("%s — %s (%d)", verb, title, len(labels)))
		for _, l := range labels {
			rows = append(rows, "  "+l)
		}
	}
	return rows
}

func (m model) fixAlreadyHolding(toApply []string) int {
	seen := map[string]bool{}
	for _, id := range toApply {
		if !m.fixIsPartial(id) {
			continue
		}
		for _, n := range m.fixAppliedBy[id] {
			seen[n] = true
		}
	}
	return len(seen)
}

func (m model) coversWholeSelection(labels []string) bool {
	all := m.fixVendorPlugins
	if m.fixVendor == "" {
		all = []string{pluginStemOf(m.fixPlugin)}
	}
	if len(all) == 0 || len(labels) != len(all) {
		return false
	}
	seen := map[string]bool{}
	for _, l := range labels {
		seen[l] = true
	}
	for _, l := range all {
		if !seen[l] {
			return false
		}
	}
	return true
}

func fixKindsIn(plan []fixChange, remove bool) int {
	seen := map[string]bool{}
	for _, ch := range plan {
		if ch.Remove == remove {
			seen[ch.Title] = true
		}
	}
	return len(seen)
}

func fixPluginsIn(plan []fixChange, remove bool) int {
	seen := map[string]bool{}
	for _, ch := range plan {
		if ch.Remove == remove {
			seen[ch.Label] = true
		}
	}
	return len(seen)
}

func pluralFixes(n int) string {
	if n == 1 {
		return "1 fix"
	}
	return fmt.Sprintf("%d fixes", n)
}

func pluralPlugins(n int) string {
	if n == 1 {
		return "1 plugin"
	}
	return fmt.Sprintf("%d plugins", n)
}

func boolLabel(b bool) string {
	if b {
		return "remove"
	}
	return "write"
}

func (m model) fixApplyConfirm(toApply, toRemove []string) tuikit.Confirm {
	plan := m.fixChangePlan(toApply, toRemove)
	writes, strips := fixKindsIn(plan, false), fixKindsIn(plan, true)
	plugins := map[string]bool{}
	for _, ch := range plan {
		plugins[ch.Label] = true
	}

	var msg string
	scope := m.fixScope
	if m.fixVendor != "" {
		scope = "the " + m.fixScope + " suite"
	}
	switch {
	case writes > 0 && strips > 0:
		msg = fmt.Sprintf("This will apply %s to %s of %s,\nand remove %s from %s.",
			pluralFixes(writes), pluralPlugins(fixPluginsIn(plan, false)), scope,
			pluralFixes(strips), pluralPlugins(fixPluginsIn(plan, true)))
	case writes > 0:
		msg = fmt.Sprintf("This will apply %s to %s of %s.\nFiles are rewritten in place.",
			pluralFixes(writes), pluralPlugins(fixPluginsIn(plan, false)), scope)
	case strips > 0:
		msg = fmt.Sprintf("This will remove %s from %s of %s.",
			pluralFixes(strips), pluralPlugins(fixPluginsIn(plan, true)), scope)
	default:
		msg = "No plugin of " + scope + " carries this fix."
	}
	if n := m.fixAlreadyHolding(toApply); n > 0 {
		verb := "carry"
		if n == 1 {
			verb = "carries"
		}
		msg += fmt.Sprintf("\n\n%s already %s it and will NOT be touched.", pluralPlugins(n), verb)
	}

	rows := m.fixChangeNames(plan)
	if len(rows) == 0 {
		rows = []string{"No plugin will be touched"}
	}

	yes := "Apply"
	if writes == 0 && strips > 0 {
		yes = "Remove"
	}
	_, ch := m.contentSize()
	maxRows := ch - 14
	if maxRows < 3 {
		maxRows = 3
	}
	title := fmt.Sprintf("What this touches (%d plugin(s))", len(plugins))
	return tuikit.NewConfirm(msg, "Back", yes).SetList(title, rows, maxRows)
}

func fixTargetCount(m model, toApply []string) int { return len(toApply) }

func (m model) fixItemByID(id string) (FixItem, bool) {
	for _, it := range m.fixCache {
		if it.ID == id {
			return it, true
		}
	}
	return FixItem{}, false
}

func (m model) fixIsPartial(id string) bool {
	n, ok := m.fixCandidate[id]
	return ok && n > 1 && len(m.fixAppliedBy[id]) > 0 && len(m.fixAppliedBy[id]) < n
}

func pluginItemsAsItems(items []PluginItem) []Item {
	out := make([]Item, len(items))
	for i, it := range items {
		out[i] = Item{Display: it.Display, Value: it.Value, Kind: it.Kind, Parent: it.Parent,
			Formats: it.Formats, Group: it.Group}
	}
	return out
}

const fixCategoryValuePrefix = "__fixcat__:"

func fixCategoryOf(it FixItem) string {
	if it.Category == "" {
		return "Other"
	}
	return it.Category
}

func fixIsPluginSpecific(it FixItem) bool { return it.Plugin != "" }

func fixMarkOf(it FixItem, checked, orig map[string]bool, override map[string]int, globalApplied map[string]bool) string {
	switch override[it.ID] {
	case 1:
		return "●"
	case 2:
		return "○"
	}
	if !checked[it.ID] {
		return "○"
	}
	if orig[it.ID] && it.IsPartial() {
		return "◐"
	}
	return "●"
}

func fixItemsToPicker(items []FixItem, checked, orig map[string]bool, override map[string]int, expanded map[string]bool, globalApplied map[string]bool) []tuikit.PickerItem {
	var generic, specific []FixItem
	for _, it := range items {
		if fixIsPluginSpecific(it) {
			specific = append(specific, it)
		} else {
			generic = append(generic, it)
		}
	}

	out := []tuikit.PickerItem{}
	sep := fixSeparator(items)
	if len(generic) > 0 {
		out = append(out, tuikit.PickerItem{Display: fixGenericTitle(), Value: fixGenericTitleValue, Accent: true, Heading: true})
	}
	out = append(out, fixCategoryGroup(generic, checked, orig, override, expanded, false, globalApplied)...)

	if len(specific) > 0 {
		out = append(out, tuikit.PickerItem{Display: sep, Value: fixSeparatorValue, Disabled: true, Heading: true})
		out = append(out, tuikit.PickerItem{Display: fixSpecificTitle(), Value: fixSpecificTitleValue, Accent: true, Heading: true})
		out = append(out, fixCategoryGroup(specific, checked, orig, override, expanded, true, globalApplied)...)
	}
	return out
}

const (
	fixSeparatorValue     = "__fixsep__"
	fixSpecificTitleValue = "__fixspectitle__"
	fixGenericTitleValue  = "__fixgenerictitle__"
)

const childIndent = "    └─ "

func fixSeparator(items []FixItem) string {
	width := 0
	for _, it := range items {
		if w := lipgloss.Width(childIndent + it.Title + fixRowTags(it)); w > width {
			width = w
		}
	}
	if width < 8 {
		width = 28
	}
	return strings.Repeat("─", width)
}

func fixGenericTitle() string { return "Applies to any plugin" }

func fixSpecificTitle() string { return "Plugin specific fixes" }

func fixCategoryGroup(items []FixItem, checked, orig map[string]bool, override map[string]int, expanded map[string]bool, groupByPlugin bool, globalApplied map[string]bool) []tuikit.PickerItem {
	keyFor := func(it FixItem) string { return fixCategoryOf(it) }
	if groupByPlugin {
		keyFor = func(it FixItem) string { return it.Plugin }
	}
	hasCategory := false
	for _, it := range items {
		if fixCategoryOf(it) != "" || it.Category != "" {
			hasCategory = true
			break
		}
	}
	out := []tuikit.PickerItem{}
	if !hasCategory {
		for _, it := range items {
			out = append(out, tuikit.PickerItem{Display: fixMarkOf(it, checked, orig, override, globalApplied) + "  " + it.Title + fixRowTags(it), Value: it.ID})
		}
		return out
	}
	seen := map[string]bool{}
	lastOf := map[string]int{}
	for i, it := range items {
		lastOf[keyFor(it)] = i
	}
	for i, it := range items {
		cat := keyFor(it)
		if !seen[cat] {
			seen[cat] = true
			fold := tuikit.FoldCollapsed
			if expanded[cat] {
				fold = tuikit.FoldExpanded
			}
			entry := tuikit.PickerItem{
				Display: cat,
				Value:   fixCategoryValuePrefix + cat,
				Fold:    fold,
				Folder:  true,
			}
			done, total := 0, 0
			for _, other := range items {
				if keyFor(other) != cat {
					continue
				}
				total++
				if checked[other.ID] {
					done++
				}
			}
			if total > 0 {
				entry.Suffix = fmt.Sprintf("  %d/%d", done, total)
			}
			out = append(out, entry)
		}
		if !expanded[cat] {
			continue
		}
		mark := fixMarkOf(it, checked, orig, override, globalApplied)
		branch := "├─ "
		if lastOf[cat] == i {
			branch = "└─ "
		}
		out = append(out, tuikit.PickerItem{
			Display: "    " + branch + it.Title + fixRowTags(it),
			Badge:   mark,
			Value:   it.ID,
		})
	}
	return out
}

func fixRowTags(it FixItem) string {
	var tags string
	if it.Scope == "global" {
		tags += "  [global]"
	}
	switch it.Vst {
	case "vst2":
		tags += "  [VST2 only]"
	case "vst3":
		tags += "  [VST3 only]"
	}
	return tags
}

func sortedFixItems(items []FixItem, desc bool) []FixItem {
	out := make([]FixItem, len(items))
	copy(out, items)
	sort.SliceStable(out, func(i, j int) bool {
		ci, cj := fixCategoryOf(out[i]), fixCategoryOf(out[j])
		if ci != cj {
			if desc {
				return ci > cj
			}
			return ci < cj
		}
		if out[i].Title != out[j].Title {
			if desc {
				return out[i].Title > out[j].Title
			}
			return out[i].Title < out[j].Title
		}
		return out[i].ID < out[j].ID
	})
	return out
}

func fixSortLabel(desc bool) string {
	if desc {
		return "category, title (Z→A)"
	}
	return "category, title (A→Z)"
}

func (m *model) toggleFixValue(value string) {
	if m.fixOverride == nil {
		m.fixOverride = map[string]int{}
	}
	if m.fixIsPartial(value) {
		next := (m.fixOverride[value] + 1) % 3
		m.fixOverride[value] = next
		switch next {
		case 1:
			m.fixChecked[value] = true
		case 2:
			m.fixChecked[value] = false
		default:
			m.fixChecked[value] = m.fixOrig[value]
		}
		return
	}
	if strings.HasPrefix(value, fixCategoryValuePrefix) {
		cat := strings.TrimPrefix(value, fixCategoryValuePrefix)
		anyUnchecked := false
		for _, it := range m.fixCache {
			if fixCategoryOf(it) == cat && !m.fixChecked[it.ID] {
				anyUnchecked = true
				break
			}
		}
		for _, it := range m.fixCache {
			if fixCategoryOf(it) == cat {
				m.fixChecked[it.ID] = anyUnchecked
				m.fixOverride[it.ID] = 0
			}
		}
		return
	}
	m.fixChecked[value] = !m.fixChecked[value]
}

func (m *model) rebuildFixPicker() {
	if m.fixFolderExpanded == nil {
		m.fixFolderExpanded = map[string]bool{}
	}
	for _, it := range m.fixCache {
		for _, k := range []string{fixCategoryOf(it), it.Plugin} {
			if k == "" {
				continue
			}
			if _, ok := m.fixFolderExpanded[k]; !ok {
				m.fixFolderExpanded[k] = true
			}
		}
	}
	header := ""
	sidx := m.picker.Index()
	m.picker = tuikit.NewPicker(header,
		fixItemsToPicker(sortedFixItems(m.fixCache, m.fixSortDesc), m.fixChecked, m.fixOrig, m.fixOverride, m.fixFolderExpanded, m.fixGlobalApplied)).
		SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab", "x"), key.WithHelp("tab/x", "toggle")),
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "apply")),
		).WithTree(m.fixFolderExpanded)
	m.picker = m.picker.SelectIndex(sidx)
}

const fixAppliedBadge = "■"

func (m *model) rebuildFixPluginPicker() {
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	title := "Plugin fixes — which plugin?"
	if m.fixVendor != "" {
		title = "Plugin fixes — every " + m.fixVendor + " plugin"
	}
	sidx := m.picker.Index()
	if m.filterText != "" {
		items := filteredLeafRows(pluginItemsAsItems(m.fixPluginCache), m.filterText, m.pluginChecked)
		if len(m.fixAppliedPlugins) > 0 {
			for i := range items {
				if m.fixAppliedPlugins[pluginStemOf(items[i].Value)] {
					items[i].TrailingBadge = fixAppliedBadge
				}
			}
		}
		if len(items) == 0 {
			items = noMatchRows()
		}
		m.picker = tuikit.NewPicker(title, items).
			SetSize(m.contentSize()).
			SetHelpKeys(
				key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
				key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
				key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
				key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "next")),
			)
		m.picker = m.picker.SelectIndex(sidx)
		return
	}
	tree := uninstallTree(pluginItemsAsItems(m.fixPluginCache))
	items := treeItemsToPicker(tree, m.pluginChecked, m.folderExpanded)
	if len(m.fixAppliedPlugins) > 0 {
		folders := map[string]bool{}
		for _, n := range tree {
			if n.Folder {
				folders[n.Value] = true
			}
		}
		for i := range items {
			if folders[items[i].Value] {
				if folderHoldsAppliedFix(tree, items[i].Value, m.fixAppliedPlugins) {
					items[i].TrailingBadge = fixAppliedBadge
				}
				continue
			}
			if m.fixAppliedPlugins[pluginStemOf(items[i].Value)] {
				items[i].TrailingBadge = fixAppliedBadge
			}
		}
	}
	m.picker = tuikit.NewPicker(title, items).
		SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("i"), key.WithHelp("i", "info")),
			key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
			key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
			key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "next")),
		).WithTree(m.folderExpanded)
	m.picker = m.picker.SelectIndex(sidx)
}

func vendorOfFolder(items []PluginItem, folderValue string) string {
	if v, ok := strings.CutPrefix(folderValue, "vendor:"); ok {
		return v
	}
	for _, it := range items {
		if it.Kind == "plugin" && it.Parent == folderValue && it.Vendor != "" {
			return it.Vendor
		}
	}
	return ""
}

func folderHoldsAppliedFix(tree []uninstallTreeItem, folderValue string, applied map[string]bool) bool {
	if len(applied) == 0 {
		return false
	}
	for _, n := range tree {
		if !n.Folder || n.Value != folderValue {
			continue
		}
		for _, p := range n.Plugins {
			if applied[pluginStemOf(p.Value)] {
				return true
			}
		}
	}
	return false
}

func pluginListHelpKeys() []key.Binding {
	return []key.Binding{
		key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
		key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
		key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
		key.NewBinding(key.WithKeys("left", "right", "l"), key.WithHelp("←/→/l", "fold/unfold")),
		key.NewBinding(key.WithKeys("x"), key.WithHelp("x", "window handler")),
		key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "info")),
	}
}

func (m *model) rebuildPluginPicker() {
	header := "Installed plugins — sort: " + sortModeLabel(m.status.SortMode)
	if len(m.pluginCache) == 0 {
		header = "No plugin found — see the Readme below for where DAWs must point"
	}
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	if m.filterText != "" {
		items := filteredLeafRows(pluginItemsAsItems(m.pluginCache), m.filterText, m.pluginChecked)
		if len(items) == 0 {
			items = noMatchRows()
		}
		m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
			return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
				SetHelpKeys(
					key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
					key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
					key.NewBinding(key.WithKeys("s"), key.WithHelp("s", "sort")),
					key.NewBinding(key.WithKeys("x"), key.WithHelp("x", "window handler")),
					key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "info")),
				)
		})
		return
	}
	items := treeItemsToPicker(uninstallTree(pluginItemsAsItems(m.pluginCache)), m.pluginChecked, m.folderExpanded)
	items = append(items, tuikit.PickerItem{Display: "  Readme", Badge: "📖", BadgeSubtle: true, Bold: true, Value: readmeSentinel})
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
			SetHelpKeys(pluginListHelpKeys()...).WithTree(m.folderExpanded)
	})
}

func (m *model) rebuildStandalonePicker() {
	var items []tuikit.PickerItem
	if m.filterText != "" {
		q := strings.ToLower(m.filterText)
		for _, it := range m.standaloneCache {
			if strings.Contains(strings.ToLower(it.Display), q) {
				items = append(items, tuikit.PickerItem{Display: it.Display, Value: it.Value})
			}
		}
		if len(items) == 0 {
			items = noMatchRows()
		}
	} else {
		items = itemsToPicker(m.standaloneCache)
	}
	header := "Launch a standalone executable (via wine)?"
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
			SetHelpKeys(
				key.NewBinding(key.WithKeys("F"), key.WithHelp("F", "search")),
				key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "launch")),
			)
	})
}

func (m model) pluginDirty() bool {
	for k, v := range m.pluginChecked {
		if m.pluginOrig[k] != v {
			return true
		}
	}
	return false
}

func (m model) pluginDirtyCounts() (toHide, toShow int) {
	for k, v := range m.pluginChecked {
		if m.pluginOrig[k] == v {
			continue
		}
		if v {
			toShow++
		} else {
			toHide++
		}
	}
	return
}

func isSearchScreen(s screen) bool {
	switch s {
	case scrPluginList, scrUninstallPick, scrStandalonePick, scrFixPluginPick:
		return true
	}
	return false
}

func filteredLeafRows(items []Item, query string, checked map[string]bool) []tuikit.PickerItem {
	q := strings.ToLower(query)
	if q == "" {
		return nil
	}
	matches := func(s string) bool { return strings.Contains(strings.ToLower(s), q) }
	folderName := map[string]string{}
	folderHit := map[string]bool{}
	groupHit := map[string]bool{}
	for _, it := range items {
		if it.Kind == "folder" {
			folderName[it.Value] = it.Display
			if matches(it.Display) {
				folderHit[it.Value] = true
			}
			continue
		}
		if it.Group != "" && matches(it.Group) {
			groupHit[it.Parent+"\x00"+it.Group] = true
		}
	}
	out := make([]tuikit.PickerItem, 0, len(items))
	for _, it := range items {
		if it.Kind == "folder" {
			continue
		}
		if !(folderHit[it.Parent] || groupHit[it.Parent+"\x00"+it.Group] ||
			matches(it.Display) || matches(it.Formats)) {
			continue
		}
		parts := make([]string, 0, 3)
		if f := folderName[it.Parent]; f != "" {
			parts = append(parts, f)
		}
		if it.Group != "" {
			parts = append(parts, it.Group)
		}
		parts = append(parts, it.Display)
		mark := "○"
		if checked[it.Value] {
			mark = "●"
		}
		out = append(out, tuikit.PickerItem{
			Display: strings.Join(parts, " › "),
			Value:   it.Value,
			Badge:   mark,
			Suffix:  formatSuffix(it.Formats),
		})
	}
	return out
}

func noMatchRows() []tuikit.PickerItem {
	return []tuikit.PickerItem{{Display: "No match — esc clears the filter", Value: "__no_match__", Heading: true}}
}

func trimLastRune(s string) string {
	r := []rune(s)
	if len(r) == 0 {
		return s
	}
	return string(r[:len(r)-1])
}

func (m *model) rebuildSearchScreen() {
	switch m.top() {
	case scrPluginList:
		m.rebuildPluginPicker()
	case scrUninstallPick:
		m.rebuildUninstallPicker()
	case scrStandalonePick:
		m.rebuildStandalonePicker()
	case scrFixPluginPick:
		m.rebuildFixPluginPicker()
	}
}

func (m model) updateScreen(msg tea.Msg) (tea.Model, tea.Cmd) {
	if isSearchScreen(m.top()) {
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "F", "shift+F":
				if m.filterOpen {
					m.filterOpen = false
					m.filterText = ""
				} else {
					m.filterOpen = true
				}
				m.rebuildSearchScreen()
				return m, nil
			}
			if m.filterOpen {
				switch {
				case km.String() == "backspace" && m.filterText != "":
					m.filterText = trimLastRune(m.filterText)
					m.rebuildSearchScreen()
					m.picker = m.picker.SelectIndex(0)
					return m, nil
				case km.String() == "backspace":
					return m, nil
				case km.String() == "esc":
					m.filterOpen = false
					m.filterText = ""
					m.rebuildSearchScreen()
					return m, nil
				}
				if len(km.Runes) == 1 && unicode.IsPrint(km.Runes[0]) {
					m.filterText += string(km.Runes[0])
					m.rebuildSearchScreen()
					m.picker = m.picker.SelectIndex(0)
					return m, nil
				}
			}
		}
	}
	switch m.top() {

	case scrMain:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.push(scrQuitConfirm)
				return m, m.enterCmd()
			}
			return m.handleMainChoice(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrResetAllConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			return m.resetAllSettings()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrSettings:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "r":
				return m.resetSetting(m.picker.SelectedValue())
			case "R":
				m.confirm = tuikit.NewConfirm(
					"Reset every value on this page to its default?", "Cancel", "Reset all")
				m.push(scrResetAllConfirm)
				return m, nil
			}
		}
		if dm, ok := msg.(settingsDwellMsg); ok {
			if m.top() != scrSettings || dm.seq != m.settingsDwellSeq {
				return m, nil
			}
			if dm.row == "" {
				return m, m.applyAllPending()
			}
			return m, m.applySettingPending(dm.row)
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled && m.scanBusy {
				m.scanGen++
				m.scanBusy = false
				m.picker = m.picker.SetBusyGlyph("")
				m.toast, _ = m.toast.SetWarn("scan cancelled")
				return m, nil
			}
			if res.Canceled || res.Value == "back" {
				cmd := m.applyAllPending()
				if m.top() == scrSettings {
					m.pop()
				}
				return m, tea.Batch(cmd, m.enterCmd())
			}
			applyCmd := m.applyAllPendingExcept(res.Value)
			mm, cmd := m.handleAudioSettingsChoice(res.Value)
			return mm, tea.Batch(applyCmd, cmd)
		}
		if sm, ok := msg.(tuikit.PickerSortMsg); ok {
			return m.cycleLoadedSetting(sm.Dir)
		}
		before := m.picker.SelectedValue()
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		after := m.picker.SelectedValue()
		if before != after {
			m.refreshSettingsHelp()
		}
		var applyCmd tea.Cmd
		if before != "" && before != after {
			applyCmd = m.applySettingPending(before)
		}
		return m, tea.Batch(cmd, applyCmd)

	case scrWizardRoot:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			return m, m.startWizardFinish()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrRunnerSuccessConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				log := m.installLog
				if log == "" {
					log = m.runner.Output()
				}
				m.info = tuikit.NewLogInfo(log).SetSize(m.contentSize()).ScrollToRecap()
				m.nav = []screen{scrMain, scrInfo}
				return m, nil
			}
			m.nav = []screen{scrMain}
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrVstMenu:
		if km, ok := msg.(tea.KeyMsg); ok {
			switch km.String() {
			case "r":
				return m.resetSetting(m.picker.SelectedValue())
			case "R":
				m.confirm = tuikit.NewConfirm(
					"Reset every value on this page to its default?", "Cancel", "Reset all")
				m.push(scrResetAllConfirm)
				return m, nil
			}
		}
		if dm, ok := msg.(settingsDwellMsg); ok {
			if m.top() != scrVstMenu || dm.seq != m.settingsDwellSeq {
				return m, nil
			}
			if dm.row == "" {
				return m, m.applyAllPending()
			}
			return m, m.applySettingPending(dm.row)
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				cmd := m.applyAllPending()
				if m.top() == scrVstMenu {
					m.pop()
				}
				return m, tea.Batch(cmd, m.enterCmd())
			}
			applyCmd := m.applyAllPendingExcept(res.Value)
			mm, cmd := m.handleVstMenuChoice(res.Value)
			return mm, tea.Batch(applyCmd, cmd)
		}
		if sm, ok := msg.(tuikit.PickerSortMsg); ok {
			return m.cycleLoadedSetting(sm.Dir)
		}
		before := m.picker.SelectedValue()
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		after := m.picker.SelectedValue()
		if before != after {
			m.refreshSettingsHelp()
		}
		var applyCmd tea.Cmd
		if before != "" && before != after {
			applyCmd = m.applySettingPending(before)
		}
		return m, tea.Batch(cmd, applyCmd)

	case scrPluginList:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "s" {
			return m, cycleSortForPage(sortPage(m.top()))
		}
		if pl, ok := msg.(pluginListMsg); ok {
			m.loading = false
			if pl.err != nil {
				m.toast, _ = m.toast.SetErr(pl.err.Error())
				m.pop()
				return m, m.enterCmd()
			}
			if pl.mode != "" {
				m.status.SortMode = pl.mode
			}
			m.pluginCache = pl.items
			if m.pluginChecked == nil {
				m.pluginChecked = map[string]bool{}
				m.pluginOrig = map[string]bool{}
			}
			for _, it := range pl.items {
				if it.Kind == "folder" {
					continue
				}
				if _, ok := m.pluginChecked[it.Value]; !ok {
					m.pluginChecked[it.Value] = it.Enabled
					m.pluginOrig[it.Value] = it.Enabled
				}
			}
			m.rebuildPluginPicker()
			return m, nil
		}
		if tg, ok := msg.(tuikit.PickerToggleMsg); ok {
			if tg.Value == readmeSentinel {
				return m, nil
			}
			rows := pluginItemsAsItems(m.pluginCache)
			if isSelectableFolder(rows, tg.Value) {
				toggleFolderPlugins(rows, tg.Value, m.pluginChecked)
			} else {
				m.pluginChecked[tg.Value] = !m.pluginChecked[tg.Value]
			}
			m.rebuildPluginPicker()
			return m, nil
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			return m, m.requestPluginHandlerChange(togglePluginHandlerTarget(m.status.PluginWinHandler))
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			m.rebuildPluginPicker()
			m.picker = m.picker.SelectValue(fm.Cursor)
			return m, nil
		}
		if sd, ok := msg.(pluginSaveDoneMsg); ok {
			m.loading = false
			if sd.err != nil {
				m.toast, _ = m.toast.SetErr(sd.err.Error())
				return m, nil
			}
			m.toast, _ = m.toast.SetOK(sd.what)
			m.pop()
			return m, m.enterCmd()
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				if m.pluginDirty() {
					toHide, toShow := m.pluginDirtyCounts()
					m.confirm = tuikit.NewConfirm(
						fmt.Sprintf("Save visibility changes? %d to hide, %d to show", toHide, toShow),
						"Discard", "Save")
					m.push(scrPluginListSaveConfirm)
					return m, nil
				}
				m.pop()
				return m, m.enterCmd()
			}
			if res.Value == readmeSentinel {
				m.loading = true
				return m, fetchText("plugin-list-readme", "readme-text")
			}
			m.loading = true
			return m, fetchText("plugin-detail-info", "plugin-detail", res.Value)
		}
		if tm, ok := msg.(textMsg); ok && (tm.kind == "plugin-list-readme" || tm.kind == "plugin-detail-info") {
			m.loading = false
			if tm.err != nil {
				m.toast, _ = m.toast.SetErr(tm.err.Error())
				return m, nil
			}
			m.info = tuikit.NewInfo(tm.text).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrFixPluginPick:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			m.info = tuikit.NewInfo(
				"Plugin fixes — pick which plugin the fixes target.\n\n" +
					"The next screen lists the available fixes (window/input handling, " +
					"cursor warping…) with a plain-language description; press i there " +
					"to read what a given fix does before applying it.\n\n" +
					"Fixes are per-plugin and reversible: re-open this screen and untick " +
					"them, or use 'Cleanup inconsistencies' in Settings.").SetSize(m.contentSize())
			m.push(scrInfo)
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "s" {
			return m, cycleSortForPage(sortPage(m.top()))
		}
		if pl, ok := msg.(pluginListMsg); ok {
			m.loading = false
			if pl.err != nil {
				m.toast, _ = m.toast.SetErr(pl.err.Error())
				m.pop()
				return m, m.enterCmd()
			}
			if pl.mode != "" {
				m.status.SortMode = pl.mode
			}
			m.fixPluginCache = pl.items
			if m.pluginChecked == nil {
				m.pluginChecked = map[string]bool{}
				m.pluginOrig = map[string]bool{}
			}
			for _, it := range pl.items {
				if it.Kind == "folder" {
					continue
				}
				if _, ok := m.pluginChecked[it.Value]; !ok {
					m.pluginChecked[it.Value] = it.Enabled
					m.pluginOrig[it.Value] = it.Enabled
				}
			}
			m.rebuildFixPluginPicker()
			return m, nil
		}
		if af, ok := msg.(appliedFixPluginsMsg); ok {
			if af.err != nil {
				m.toast, _ = m.toast.SetWarn("could not read applied fixes")
				return m, nil
			}
			m.fixAppliedPlugins = af.plugins
			m.rebuildFixPluginPicker()
			return m, nil
		}
		if ag, ok := msg.(appliedGlobalFixesMsg); ok {
			if ag.err != nil {
				m.toast, _ = m.toast.SetWarn("could not read global fixes")
				return m, nil
			}
			m.fixGlobalApplied = ag.applied
			m.rebuildFixPicker()
			return m, nil
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			if m.folderFoldedByUser == nil {
				m.folderFoldedByUser = map[string]bool{}
			}
			m.folderFoldedByUser[fm.Folder] = true
			m.rebuildFixPluginPicker()
			m.picker = m.picker.SelectValue(fm.Cursor)
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			if isFolderRow(pluginItemsAsItems(m.fixPluginCache), res.Value) {
				if vendor := vendorOfFolder(m.fixPluginCache, res.Value); vendor != "" {
					m.fixVendor = vendor
					m.fixPlugin = ""
					m.fixChecked = map[string]bool{}
					m.fixOrig = map[string]bool{}
					m.push(scrFixChoose)
					m.loading = true
					return m, fetchFixesForVendorCmd(vendor)
				}
				if m.folderExpanded == nil {
					m.folderExpanded = map[string]bool{}
				}
				if m.folderFoldedByUser == nil {
					m.folderFoldedByUser = map[string]bool{}
				}
				m.folderFoldedByUser[res.Value] = true
				if m.folderExpanded[res.Value] {
					m.folderExpanded[res.Value] = false
				} else {
					m.folderExpanded[res.Value] = true
				}
				m.rebuildFixPluginPicker()
				return m, nil
			}
			m.fixPlugin = res.Value
			m.fixVendor = ""
			m.push(scrFixChoose)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrFixChoose:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			if v := m.picker.SelectedValue(); v != "" && !strings.HasPrefix(v, fixCategoryValuePrefix) {
				for _, it := range m.fixCache {
					if it.ID != v {
						continue
					}
					txt := it.Title
					if it.Description != "" {
						txt += "\n\n" + it.Description
					}
					txt += "\n\nscope: " + it.Scope
					if it.Category != "" {
						txt += "   ·   category: " + it.Category
					}
					switch it.Vst {
					case "vst2":
						txt += "\n\napplies to: VST2 only"
					case "vst3":
						txt += "\n\napplies to: VST3 only"
					default:
						txt += "\n\napplies to: this product's VST2 and VST3 (one fix covers both)"
					}
					txt += m.fixAppliedNote(it)
					m.info = tuikit.NewInfo(txt).SetSize(m.contentSize())
					m.push(scrInfo)
					return m, nil
				}
			}
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "s" {
			m.fixSortDesc = !m.fixSortDesc
			m.rebuildFixPicker()
			return m, nil
		}
		if fm, ok := msg.(fixesMsg); ok {
			m.loading = false
			if fm.err != nil {
				m.toast, _ = m.toast.SetErr(fm.err.Error())
				m.pop()
				return m, m.enterCmd()
			}
			m.fixCache = fm.items
			m.fixVendorPlugins = fm.vendorPlugins
			if fm.vendor != "" {
				m.fixScope = fm.vendor
			} else {
				m.fixScope = pluginStemOf(m.fixPlugin)
			}
			m.fixAppliedBy = map[string][]string{}
			m.fixCandidate = map[string]int{}
			for _, it := range fm.items {
				m.fixAppliedBy[it.ID] = it.AppliedTo
				m.fixCandidate[it.ID] = it.Candidates
			}
			if m.fixChecked == nil {
				m.fixChecked = map[string]bool{}
				m.fixOrig = map[string]bool{}
			}
			for _, it := range fm.items {
				if _, ok := m.fixChecked[it.ID]; !ok {
					applied := it.Applied
					if it.Scope == "global" && m.fixGlobalApplied != nil {
						applied = m.fixGlobalApplied[it.ID]
					}
					m.fixChecked[it.ID] = applied
					m.fixOrig[it.ID] = applied
				}
			}
			m.rebuildFixPicker()
			return m, nil
		}
		if tg, ok := msg.(tuikit.PickerToggleMsg); ok {
			m.toggleFixValue(tg.Value)
			m.rebuildFixPicker()
			return m, nil
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			m.toggleFixValue(m.picker.SelectedValue())
			m.rebuildFixPicker()
			return m, nil
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			m.rebuildFixPicker()
			m.picker = m.picker.SelectValue(fm.Cursor)
			return m, nil
		}
		if df, ok := msg.(fixesDoneMsg); ok {
			m.loading = false
			m.toast, _ = m.toast.SetOK(df.what)
			m.pop()
			return m, m.enterCmd()
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			var toApply, toRemove []string
			for id, v := range m.fixChecked {
				switch m.fixOverride[id] {
				case 1:
					toApply = append(toApply, id)
					continue
				case 2:
					toRemove = append(toRemove, id)
					continue
				}
				if v && !m.fixOrig[id] {
					toApply = append(toApply, id)
				}
				if !v && m.fixOrig[id] {
					toRemove = append(toRemove, id)
				}
			}
			if len(toApply) == 0 && len(toRemove) == 0 {
				m.toast, _ = m.toast.SetWarn("no change")
				return m, nil
			}
			m.fixPendingApply = toApply
			m.fixPendingRemove = toRemove
			m.confirm = m.fixApplyConfirm(toApply, toRemove)
			m.push(scrFixApplyConfirm)
			return m, nil
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrFixApplyConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, nil
			}
			m.loading = true
			return m, m.runFixPlan(m.fixPendingApply, m.fixPendingRemove)
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPluginListSaveConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, nil
			}
			if !res.Yes {
				for k := range m.pluginChecked {
					m.pluginChecked[k] = m.pluginOrig[k]
				}
				m.pop()
				m.pop()
				return m, m.enterCmd()
			}
			byValue := map[string]PluginItem{}
			for _, it := range m.pluginCache {
				byValue[it.Value] = it
			}
			var toToggle []string
			for k, v := range m.pluginChecked {
				if m.pluginOrig[k] == v {
					continue
				}
				if it, ok := byValue[k]; ok {
					toToggle = append(toToggle, it.AllValues()...)
					continue
				}
				toToggle = append(toToggle, k)
			}
			m.pop()
			m.loading = true
			return m, saveHiddenChangesCmd(toToggle)
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrInfo:
		if _, ok := msg.(tuikit.InfoCopiedMsg); ok {
			c := msg.(tuikit.InfoCopiedMsg)
			if c.Err != nil {
				m.toast, _ = m.toast.SetErr("copy failed: " + c.Err.Error())
			} else {
				m.toast, _ = m.toast.SetOK(fmt.Sprintf("copied to the clipboard (%d bytes)", c.Bytes))
			}
			return m, nil
		}
		if _, ok := msg.(tuikit.InfoDismissedMsg); ok {
			m.pop()
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.info, cmd = m.info.Update(msg)
		return m, cmd

	case scrReconcileMissingInfo:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			if !res.Yes {
				what := fmt.Sprintf("kept in the log: %d plugin(s)", len(m.missingKeys))
				args := append([]string{"add-missing"}, m.missingKeys...)
				return m, runFireAndForget(what, args...)
			}
			m.confirm = tuikit.NewConfirm(
				fmt.Sprintf("Really remove %d plugin(s) from the log EVERYWHERE? Their files are already gone on this computer. This also clears their generated menu entries.", len(m.missingKeys)),
				"Keep in log", "Remove everywhere")
			m.push(scrReconcileMissingRemove)
			return m, nil
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrReconcileMissingRemove:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if !res.Canceled && res.Yes {
				what := fmt.Sprintf("removed everywhere: %d plugin(s)", len(m.missingKeys))
				keys := m.missingKeys
				m.missingKeys = nil
				m.pop()
				m.pop()
				return m, removeMissingCmd(what, keys)
			}
			m.pop()
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrCleanupConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			return m, cleanupCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrDriveAliasConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, nil
			}
			m.loading = true
			return m, driveCleanupCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPrefixTempsConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, nil
			}
			m.replace(scrPrefixTempsRunning)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Emptying wine prefix temp folders", actionsBin(), "cleanup-prefix-temps")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrQuarantineClearConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			return m, quarantineClearCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrQuarantineClearDone:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.info = tuikit.NewInfo(m.quarantineDetail).
					SetSize(m.contentSize())
				m.pop()
				m.push(scrInfo)
				return m, nil
			}
			m.pop()
			m.nav = []screen{scrMain}
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPluginHandlerConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			delete(m.settingsPending, "toggle_plugin_handler")
			if res.Canceled || !res.Yes {
				m.pendingHandlerMode = ""
				return m, m.enterCmd()
			}
			mode := m.pendingHandlerMode
			m.pendingHandlerMode = ""
			m.loading = true
			return m, setPluginHandlerCmd(mode)
		}
		var cmd tea.Cmd
		m.infoConfirm, cmd = m.infoConfirm.Update(msg)
		return m, cmd

	case scrUninstallPick:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "s" {
			return m, cycleSortForPage(sortPage(m.top()))
		}
		if it, ok := msg.(itemsMsg); ok && it.kind == "uninstall" {
			m.loading = false
			if it.err != nil {
				m.toast, _ = m.toast.SetErr(it.err.Error())
				m.pop()
				return m, m.enterCmd()
			}
			if len(it.items) == 0 {
				m.info = tuikit.NewInfo("No plugin to uninstall — nothing installed yet.").SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			m.uninstallCache = it.items
			m.rebuildUninstallPicker()
			return m, nil
		}
		if pl, ok := msg.(pluginListMsg); ok {
			m.loading = false
			if pl.err != nil {
				m.toast, _ = m.toast.SetErr(pl.err.Error())
				return m, nil
			}
			if pl.mode != "" {
				m.status.SortMode = pl.mode
			}
			m.uninstallCache = pluginItemsAsItems(pl.items)
			m.rebuildUninstallPicker()
			return m, nil
		}
		if tg, ok := msg.(tuikit.PickerToggleMsg); ok {
			if isSelectableFolder(m.uninstallCache, tg.Value) {
				toggleFolderPlugins(m.uninstallCache, tg.Value, m.uninstallChecked)
			} else {
				m.uninstallChecked[tg.Value] = !m.uninstallChecked[tg.Value]
			}
			m.rebuildUninstallPicker()
			return m, nil
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			return m, openFolderCmd(m.picker.SelectedValue())
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			m.rebuildUninstallPicker()
			m.picker = m.picker.SelectValue(fm.Cursor)
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			var targets []string
			for _, it := range m.uninstallCache {
				if m.uninstallChecked[it.Value] {
					targets = append(targets, it.Value)
				}
			}
			if len(targets) == 0 {
				targets = expandFolderTarget(m.uninstallCache, res.Value)
				if len(targets) == 0 {
					m.toast, _ = m.toast.SetWarn("nothing to remove in that folder")
					return m, nil
				}
			}
			m.uninstallTargets = targets
			m.push(scrUninstallConfirm)
			if len(targets) == 1 {
				m.confirm = tuikit.NewConfirm("Remove '"+baseName(targets[0])+"'? (files are quarantined, nothing is destroyed)", "No", "Yes")
			} else {
				m.confirm = tuikit.NewConfirm(fmt.Sprintf("Remove %d plugins? (files are quarantined, nothing is destroyed)", len(targets)), "No", "Yes")
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrUninstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if !res.Yes {
				return m, m.enterCmd()
			}
			m.replace(scrUninstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			args := append([]string{"uninstall-batch"}, m.uninstallTargets...)
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Uninstalling", actionsBin(), args...)
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrInstallPrefixChoice:
		if m.installIsKnownManager() {
			m.confirm = tuikit.NewConfirm(
				"This is a plugin manager that is already installed here.\n\n"+
					"Re-running it as an installer installs nothing and leaves every plugin\n"+
					"it writes untracked. The clean route is \"Launch a standalone executable\" in\n"+
					"Settings, which watches the plugins folder while it is open.\n\n"+
					"Open it from there instead?",
				"Run it anyway", "Open it from Settings")
			m.replace(scrKnownManagerReopen)
			return m, nil
		}
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			if res.Yes {
				m.installNew = false
				return m, tea.Batch(fetchPath("default-prefix", "default-prefix"))
			}
			m.push(scrInstallPrefixPick)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrInstallPrefixName:
		if res, ok := msg.(tuikit.InputResultMsg); ok {
			if res.Canceled || res.Value == "" {
				m.pop()
				m.pop()
				return m, m.enterCmd()
			}
			return m, fetchPath("create-prefix", "create-prefix", res.Value)
		}
		var cmd tea.Cmd
		m.input, cmd = m.input.Update(msg)
		return m, cmd

	case scrInstallPrefixPick:
		if pf, ok := msg.(prefixesMsg); ok {
			m.loading = false
			var items []tuikit.PickerItem
			for _, p := range pf.items {
				items = append(items, tuikit.PickerItem{Display: p.Label, Value: p.Path})
			}
			items = append(items, tuikit.PickerItem{Display: "Create a new prefix", Value: "__new__"})
			header := "Install into which prefix?"
			if def := m.installDefaultPrefix; def != "" {
				header += " (default: " + baseName(def) + ")"
			}
			m.picker = tuikit.NewPicker(header, items).SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			if res.Value == "__new__" {
				m.installNew = true
				m.push(scrInstallPrefixName)
				return m, m.enterCmd()
			}
			m.installNew = false
			return m, tea.Batch(fetchPath("install-into-prefix", "install-into-prefix", m.installFile, res.Value))
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrStandalonePick:
		if it, ok := msg.(itemsMsg); ok && it.kind == "standalone" {
			m.loading = false
			if len(it.items) == 0 {
				m.info = tuikit.NewInfo("No standalone executable registered yet — install a plugin via the manager first.").SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			m.standaloneCache = it.items
			m.rebuildStandalonePicker()
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			m.pop()
			if res.Canceled {
				return m, m.enterCmd()
			}
			return m, tea.Batch(m.enterCmd(), runFireAndForget("launched", "launch-standalone", res.Value))
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixPrefPick:
		if pf, ok := msg.(prefixesMsg); ok {
			m.loading = false
			items := []tuikit.PickerItem{
				{Display: "Automatic (the manager decides)", Value: "__auto__"},
			}
			for _, p := range pf.items {
				d := p.Label
				if p.Path == m.status.DefaultPrefix {
					d += "   ← in use"
				}
				items = append(items, tuikit.PickerItem{Display: d, Value: p.Path})
			}
			m.picker = tuikit.NewPicker(
				"Default wine prefix — installs go here, and \"launch an executable\" runs there:",
				items).SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			m.pop()
			if res.Canceled {
				return m, m.enterCmd()
			}
			if res.Value == "__auto__" {
				return m, tea.Batch(
					runFireAndForget("default prefix: automatic", "set-default-prefix", "auto"),
					fetchStatus())
			}
			m.prefixPrefChoice = res.Value
			m.push(scrPrefixPrefRisk)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixPrefRisk:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if !res.Yes {
				return m, m.enterCmd()
			}
			return m, tea.Batch(
				runFireAndForget("default prefix: "+baseName(m.prefixPrefChoice),
					"set-default-prefix", m.prefixPrefChoice),
				fetchStatus())
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPrefixBackupPick:
		if pf, ok := msg.(prefixesMsg); ok {
			m.loading = false
			if pf.err != nil {
				m.toast, _ = m.toast.SetErr(pf.err.Error())
				m.pop()
				return m, m.enterCmd()
			}
			if len(pf.items) <= 1 {
				if len(pf.items) == 1 {
					m.backupPrefix = pf.items[0].Path
				}
				m.replace(scrPrefixBackupLabel)
				return m, m.enterCmd()
			}
			var items []tuikit.PickerItem
			for _, p := range pf.items {
				d := p.Label
				if p.Path == m.backupPrefix {
					d += "   ← default"
				}
				items = append(items, tuikit.PickerItem{Display: d, Value: p.Path})
			}
			m.picker = tuikit.NewPicker("Back up which wine prefix?", items).SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.backupPrefix = res.Value
			m.replace(scrPrefixBackupLabel)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixBackupLabel:
		if be, ok := msg.(backupEstimateMsg); ok {
			m.loading = false
			if be.err != nil {
				m.toast, _ = m.toast.SetErr(be.err.Error())
				return m, nil
			}
			m.backupEstimate = be
			m.confirm = tuikit.NewConfirm(backupConfirmText(m), "No", "Yes, snapshot")
			m.replace(scrPrefixBackupConfirm)
			return m, m.enterCmd()
		}
		if res, ok := msg.(tuikit.InputResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.backupLabel = res.Value
			m.loading = true
			return m, fetchBackupEstimate(m.backupPrefix, m.backupScope)
		}
		var cmd tea.Cmd
		m.input, cmd = m.input.Update(msg)
		return m, cmd

	case scrPrefixBackupConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			m.backupAction = "create"
			m.replace(scrPrefixBackupRunning)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Snapshotting "+baseName(m.backupPrefix),
				actionsBin(), "prefix-backup-create", m.backupPrefix, m.backupLabel, m.backupScope, "force")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPrefixBackupRunning:
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.pop()
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			if m.runner.Done() {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrPrefixBackups:
		if bl, ok := msg.(backupListMsg); ok {
			m.loading = false
			if bl.err != nil {
				m.backupDeleted = false
				m.toast, _ = m.toast.SetErr(bl.err.Error())
				return m, nil
			}
			m.backupCache = bl.items
			m.status.PrefixBackupCount = len(bl.items)
			// Deleting the last one leaves no list to show: go back instead.
			if m.backupDeleted {
				m.backupDeleted = false
				if len(bl.items) == 0 {
					m.pop()
					m.toast, _ = m.toast.SetOK("last snapshot deleted")
					return m, m.enterCmd()
				}
			}
			m.rebuildBackupPicker()
			return m, nil
		}
		if lm, ok := msg.(backupLogMsg); ok {
			m.loading = false
			if lm.err != nil {
				m.toast, _ = m.toast.SetErr(lm.err.Error())
				return m, nil
			}
			m.info = tuikit.NewLogInfo(lm.text).SetSize(m.contentSize())
			m.push(scrInfo)
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok {
			archive := m.picker.SelectedValue()
			if archive != "" {
				switch km.String() {
				case "r":
					m.backupArchive = archive
					m.backupAction = "restore"
					m.confirm = tuikit.NewConfirm(
						"Restore this snapshot?\n\nThe current plugin files and app data are moved\n"+
							"aside as *.before-restore-<time>, then the snapshot is put back.",
						"No", "Yes, restore")
					m.push(scrPrefixBackupActionConfirm)
					return m, m.enterCmd()
				case "d":
					m.backupArchive = archive
					m.backupAction = "delete"
					m.confirm = tuikit.NewConfirm(
						"Delete this snapshot?\n\nThe archive and its sidecar are removed. The prefix itself is untouched.",
						"No", "Yes, delete")
					m.push(scrPrefixBackupActionConfirm)
					return m, m.enterCmd()
				}
			}
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			m.loading = true
			return m, fetchBackupLog(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixBackupActionConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			if m.backupAction == "delete" {
				m.pop()
				m.loading = true
				m.backupDeleted = true
				return m, deleteBackupAndRefetch(m.backupArchive)
			}
			m.replace(scrPrefixBackupRunning)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Restoring the snapshot",
				actionsBin(), "prefix-backup-restore", m.backupArchive)
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrLaunchExePick:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			switch res.Value {
			case "browse":
				m.push(scrLaunchExeBrowse)
			case "list":
				m.push(scrLaunchExeList)
			}
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrLaunchExeBrowse:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "q" {
			m.pop()
			return m, m.enterCmd()
		}
		if pm, ok := msg.(pathMsg); ok && (pm.kind == "pick-exe-in-prefix" || pm.kind == "pick-file") {
			m.pop()
			if pm.err != nil {
				m.toast, _ = m.toast.SetErr(pm.err.Error())
				return m, m.enterCmd()
			}
			if pm.path == "" {
				return m, m.enterCmd()
			}
			m.launchExeFile = pm.path
			return m, launchExeCmd(m.launchExePrefix, pm.path)
		}
		return m, nil

	case scrLaunchExeList:
		if pe, ok := msg.(prefixExesMsg); ok {
			m.loading = false
			if len(pe.items) == 0 {
				m.info = tuikit.NewInfo(
					"No .exe found in " + baseName(m.launchExePrefix) +
						" (outside the windows/ system folder).\n\nUse \"Browse to a file…\" to point at one anywhere in the prefix.").
					SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			items := make([]tuikit.PickerItem, 0, len(pe.items))
			for _, e := range pe.items {
				items = append(items, tuikit.PickerItem{
					Display: e.Display,
					Value:   e.Path,
					Sub:     e.Rel,
				})
			}
			m.picker = tuikit.NewPicker(
				"Launch which executable? (in "+baseName(m.launchExePrefix)+")", items).
				SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			m.pop()
			if res.Canceled {
				return m, m.enterCmd()
			}
			m.launchExeFile = res.Value
			return m, launchExeCmd(m.launchExePrefix, res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrStandaloneManage:
		if ms, ok := msg.(manageStandalonesMsg); ok {
			m.loading = false
			if ms.err != nil {
				m.toast, _ = m.toast.SetErr(ms.err.Error())
				return m, nil
			}
			if ms.items == nil {
				m.loading = true
				return m, fetchManageStandalones()
			}
			if len(ms.items) == 0 {
				m.info = tuikit.NewInfo("No standalone executable is registered any more.").SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			items := make([]tuikit.PickerItem, 0, len(ms.items))
			for _, it := range ms.items {
				label := it.Display
				switch {
				case it.Missing:
					label += "  (file is gone)"
				case it.Manager:
					label += "  (plugin manager — open it from here)"
				}
				items = append(items, tuikit.PickerItem{Display: label, Value: it.Value})
			}
			m.rememberCursorHere()
			m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
				return tuikit.NewPicker("Registered standalones — enter/l removes the entry, the file is left alone:", items).
					SetSize(m.contentSize()).
					SetHelpKeys(key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "untrack")))
			})
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.rememberCursorHere()
			return m, forgetStandaloneCmd(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrKnownManagerReopen:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.nav = []screen{scrMain, scrSettings}
				m.picker = tuikit.NewPicker("Settings", m.settingsItemsWithPending()).
					SetSize(m.contentSize()).
					SetHelpNote(settingsHelpNote())
				m.refreshSettingsHelp()
				return m, m.enterCmd()
			}
			m.pop()
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrExecsToggle:
		if et, ok := msg.(execToggleMsg); ok {
			m.loading = false
			if len(et.items) == 0 {
				m.info = tuikit.NewInfo("No standalone executable registered yet — install a plugin via the manager first.").SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
				return tuikit.NewPicker("Toggle which executables appear in the menu — keep picking, esc/h/q to finish:", execItemsToPicker(et.items)).
					SetSize(m.contentSize()).
					SetHelpKeys(
						key.NewBinding(key.WithKeys("tab", "x"), key.WithHelp("tab/x", "toggle")),
						key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle")),
					)
			})
			return m, nil
		}
		if tg, ok := msg.(tuikit.PickerToggleMsg); ok {
			m.rememberCursorHere()
			return m, toggleExecAndRefetch(tg.Value)
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			m.rememberCursorHere()
			return m, toggleExecAndRefetch(m.picker.SelectedValue())
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.rememberCursorHere()
			return m, toggleExecAndRefetch(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrInstallFixesConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if !res.Yes || res.Canceled {
				m.nav = []screen{scrMain}
				m.fixPromptPlugin, m.fixPromptName = "", ""
				return m, nil
			}
			m.confirm = m.recommendedFixesConfirm()
			m.replace(scrInstallFixesHow)
			return m, nil
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrInstallFixesHow:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if !res.Yes || res.Canceled {
				m.fixPlugin = m.fixPromptPlugin
				m.fixVendor = m.installFixVendor
				m.nav = []screen{scrMain, scrFixChoose}
				return m, m.enterCmd()
			}
			var ids []string
			for _, it := range m.installFixItems {
				if it.Scope == "plugin" && !it.Applied {
					ids = append(ids, it.ID)
				}
			}
			m.nav = []screen{scrMain}
			if len(ids) == 0 {
				m.confirm = m.installSuccessConfirm()
				m.replace(scrRunnerSuccessConfirm)
				return m, nil
			}
			args := append([]string{"apply-fixes", m.fixPromptPlugin}, ids...)
			m.replace(scrInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start(
				fmt.Sprintf("Applying %d fix(es)", len(ids)), actionsBin(), args...)
			m.pendingInstallSuccess = true
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrReconcileOrphansTick:
		if ro, ok := msg.(reconcileOrphansMsg); ok {
			if len(ro.items) == 0 {
				m.pop()
				return m, nil
			}
			m.orphanCache = ro.items
			m.orphanChecked = map[string]bool{}
			m.rebuildOrphanPicker()
			return m, nil
		}
		if tg, ok := msg.(tuikit.PickerToggleMsg); ok {
			if strings.HasPrefix(tg.Value, "orphan-folder:") {
				toggleOrphanFolder(m.orphanCache, tg.Value, m.orphanChecked)
			} else {
				m.orphanChecked[tg.Value] = !m.orphanChecked[tg.Value]
			}
			m.rebuildOrphanPicker()
			return m, nil
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			m.rebuildOrphanPicker()
			m.picker = m.picker.SelectValue(fm.Cursor)
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, nil
			}
			var targets []string
			for _, it := range m.orphanCache {
				if m.orphanChecked[it.Value] {
					targets = append(targets, it.Value)
				}
			}
			if len(targets) == 0 {
				m.toast, _ = m.toast.SetWarn("nothing tab-checked — the rest stays untracked")
				return m, nil
			}
			m.orphanTargets = targets
			total := 0
			for _, it := range m.orphanCache {
				if m.orphanChecked[it.Value] {
					total++
				}
			}
			rest := ""
			if total < len(m.orphanCache) {
				rest = " The rest stays untracked."
			}
			if len(targets) == 1 {
				m.confirm = tuikit.NewConfirm(fmt.Sprintf("Track '%s'?%s", orphanDisplay(m.orphanCache, targets[0]), rest), "No", "Yes")
			} else {
				m.confirm = tuikit.NewConfirm(fmt.Sprintf("Track %d plugins?%s", len(targets), rest), "No", "Yes")
			}
			m.push(scrOrphansConfirm)
			return m, nil
		}

		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrOrphansConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if !res.Yes {
				m.pop()
				return m, nil
			}
			m.nav = []screen{scrMain}
			m.syncPickerToTop()
			m.toast, _ = m.toast.SetWarn(fmt.Sprintf("tracking %d plugin(s)…", len(m.orphanTargets)))
			return m, addOrphans(m.orphanTargets)
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPrefixMovePluginPick:
		if pp, ok := msg.(prefixedPluginsMsg); ok {
			m.loading = false
			if pp.err != nil || len(pp.items) == 0 {
				m.info = tuikit.NewInfo("No prefix to manage — nothing installed yet.").SetSize(m.contentSize())
				m.replace(scrInfo)
				return m, nil
			}
			items := make([]tuikit.PickerItem, len(pp.items))
			for i, it := range pp.items {
				items[i] = tuikit.PickerItem{Display: it.Display, Value: it.Key + "\x1f" + it.Prefix}
			}
			m.picker = tuikit.NewPicker("Manage prefixes — move a plugin to another prefix:", items).SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			key, prefix := splitPair(res.Value)
			m.moveKey = key
			m.moveFrom = prefix
			m.push(scrPrefixMoveTargetPick)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixMoveTargetPick:
		if pf, ok := msg.(prefixesMsg); ok {
			m.loading = false
			var items []tuikit.PickerItem
			for _, p := range pf.items {
				if p.Path == m.moveFrom {
					continue
				}
				items = append(items, tuikit.PickerItem{Display: p.Label, Value: p.Path})
			}
			items = append(items, tuikit.PickerItem{Display: "New prefix", Value: "__new__"})
			m.picker = tuikit.NewPicker("Move to which prefix? (currently "+baseName(m.moveFrom)+")", items).SetSize(m.contentSize())
			return m, nil
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			if res.Value == "__new__" {
				m.moveNew = true
				m.push(scrPrefixMoveTargetName)
				return m, m.enterCmd()
			}
			m.moveTo = res.Value
			m.push(scrPrefixMoveConfirm)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrPrefixMoveTargetName:
		if res, ok := msg.(tuikit.InputResultMsg); ok {
			if res.Canceled || res.Value == "" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, fetchPath("move-create-prefix", "create-prefix", res.Value)
		}
		var cmd tea.Cmd
		m.input, cmd = m.input.Update(msg)
		return m, cmd

	case scrPrefixMoveConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			m.pop()
			m.pop()
			if !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrMoving)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Moving", actionsBin(), "move-plugin", m.moveKey, m.moveFrom, m.moveTo)
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrQuitConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Yes {
				m.quit = true
				return m, tea.Quit
			}
			m.pop()
			return m, nil
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrSuperfileInstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrSuperfileInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Installing superfile", actionsBin(), "ensure-superfile")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrSuperfileInstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err == nil {
				m.nav = []screen{scrMain, scrSettings}
				m.toast, _ = m.toast.SetOK("superfile installed — file picker set to Superfile")
				return m, setFilePickerAndRefetch("superfile")
			}
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.pop()
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			if m.runner.Done() {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrWizardDaw:
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.nav = []screen{scrMain}
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			if m.runner.Done() {
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrPrefixTempsRunning:
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.pop()
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			if m.runner.Done() {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrUninstalling, scrInstalling, scrMoving:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			_ = done
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.nav = []screen{scrMain}
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			if m.runner.Done() {
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd
	}
	return m, nil
}

func (m *model) requestPluginHandlerChange(target string) tea.Cmd {
	m.pendingHandlerMode = target
	next := "Hyprland-managed"
	if target == "classic" {
		next = "Classic (float + decorations)"
	}
	m.infoConfirm = tuikit.NewInfoConfirm(
		"Switch the plugin window handler to "+next+"?\n\n"+
			"This rewrites the GLOBAL Hyprland window rules for wine plugin editors. "+
			"It only affects plugin windows opened from now on, and per-plugin fixes override it.",
		"No", "Yes").SetSize(m.contentSize())
	m.push(scrPluginHandlerConfirm)
	return m.enterCmd()
}

func (m model) handleAudioSettingsChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "switch_file_picker":
		return m.cycleLoadedSetting(1)
	case "toggle_auto_fix":
		return m.cycleLoadedSetting(1)
	case "toggle_auto_gui_input":
		return m.cycleLoadedSetting(1)
	case "toggle_fix_prompt":
		return m.cycleLoadedSetting(1)
	case "adopt_plugins":
		m.loading = true
		return m, adoptPluginsCmd()
	case "rescan":
		m.scanGen++
		m.scanBusy = true
		m.scanFrame = 0
		m.picker = m.picker.SetBusyGlyph(tuikit.BusyFrames[0])
		m.toast, _ = m.toast.SetWarn("scanning for untracked plugins… (esc/h/q : cancel)")
		return m, tea.Batch(rescanCmd(m.scanGen), scanTickCmd())
	case "pick_downloads_dir":
		m.loading = true
		return m, pickFolderCmd("pick-downloads-dir", "Default plugin installation file directory", m.status.DownloadsDir)
	case "pick_default_prefix":
		m.push(scrPrefixPrefPick)
		return m, m.enterCmd()
	case "toggle_wine_runtime":
		return m.cycleLoadedSetting(1)
	case "toggle_plugin_handler":
		return m.cycleLoadedSetting(1)
	case "backup_keep":
		return m.cycleLoadedSetting(1)
	case "backup_compression":
		return m.cycleLoadedSetting(1)
	case "backup_scope":
		return m.cycleLoadedSetting(1)
	case "cleanup":
		m.confirm = tuikit.NewConfirm(
			"Clean up all plugin log/file inconsistencies?\n\nNon-destructive: missing plugins are kept in the log, untracked files on disk are registered into the log, and dangling menu entries are removed. Nothing is deleted — no real file or log entry is ever removed here.",
			"No", "Yes")
		m.push(scrCleanupConfirm)
		return m, nil
	case "empty_quarantine":
		if m.status.QuarantineEntries == 0 {
			m.toast, _ = m.toast.SetOK("Quarantine is already empty — nothing to delete")
			return m, nil
		}
		m.confirm = tuikit.NewConfirm(
			fmt.Sprintf("Permanently DELETE everything the quarantine holds?\n\n%d parked entr(y/ies) (~/.cache/vst-quarantine and ~/.cache/audio-plugin-manager-quarantine/) are gone for good — this cannot be undone. Open a file manager on either path to browse them manually first if you want to keep anything.", m.status.QuarantineEntries),
			"No, keep them", "Yes, delete all")
		m.push(scrQuarantineClearConfirm)
		return m, nil
	}
	return m, nil
}

func (m model) handleMainChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "list":
		m.push(scrPluginList)
		return m, m.enterCmd()
	case "install":
		if m.status.FilePicker == "superfile" && m.status.SuperfileInstalled {
			return m, pickFileViaSuperfileEmbedded(m.status.DownloadsDir)
		}
		return m, fetchPath("pick-file", "pick-any-plugin-file")
	case "uninstall":
		m.push(scrUninstallPick)
		return m, m.enterCmd()
	case "fixes":
		m.push(scrFixPluginPick)
		return m, m.enterCmd()
	case "standalone":
		m.push(scrStandalonePick)
		return m, m.enterCmd()
	case "vst":
		m.push(scrVstMenu)
		return m, m.enterCmd()
	case "cleanup":
		m.confirm = tuikit.NewConfirm(
			"Clean up all plugin log/file inconsistencies?\n\nNon-destructive: missing plugins are kept in the log, untracked files on disk are registered into the log, and dangling menu entries are removed. Nothing is deleted — no real file or log entry is ever removed here.",
			"No", "Yes")
		m.push(scrCleanupConfirm)
		return m, nil
	case "settings":
		m.push(scrSettings)
		return m, m.enterCmd()
	case "quit":
		m.push(scrQuitConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) handleVstMenuChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "prefixes":
		m.push(scrPrefixMovePluginPick)
		return m, m.enterCmd()
	case "launch_exe":
		m.push(scrLaunchExePick)
		return m, m.enterCmd()
	case "execs":
		m.push(scrExecsToggle)
		return m, m.enterCmd()
	case "cleanup_drive_aliases":
		cleanable := m.status.DriveAliases - m.status.DriveAliasBlocked
		if cleanable == 0 {
			if m.status.DriveAliasBlocked > 0 {
				m.toast, _ = m.toast.SetWarn(fmt.Sprintf("%d mapping(s) are held by %s — close it and retry", m.status.DriveAliasBlocked, m.status.DriveAliasBlockedNames))
			} else {
				m.toast, _ = m.toast.SetOK("wine drive letters are already clean")
			}
			return m, nil
		}
		blocked := ""
		if m.status.DriveAliasBlocked > 0 {
			blocked = fmt.Sprintf("\n\n%s is in use: its %d mapping(s) will be left for when it is closed.", m.status.DriveAliasBlockedNames, m.status.DriveAliasBlocked)
		}
		m.confirm = tuikit.NewConfirm(
			fmt.Sprintf("Remove %d redundant wine drive mapping(s)?\n\nThese are duplicate letters pointing at the same mounted disk, or letters whose target no longer exists. Raw-device aliases Wine recreates on every start are ignored. Only dosdevices symlinks are removed; c:/z: and any letter still referenced by registry state are kept. Every removal is logged to ~/.config/audio-plugin-manager/drive-aliases.log.%s", cleanable, blocked),
			"No", "Yes, clean up")
		m.push(scrDriveAliasConfirm)
		return m, nil
	case "cleanup_prefix_temps":
		m.confirm = tuikit.NewConfirm(
			"Empty the temp folders of every wine prefix APM knows about?\n\n"+
				"Only the contents of <prefix>/drive_c/windows/temp and each user's\n"+
				"AppData/Local/Temp are removed — the folders stay, and nothing outside\n"+
				"them is touched. Prefixes with a running client (DAW, installer) are\n"+
				"skipped. This is permanent: temp files are not quarantined.\n"+
				"Each prefix is logged to ~/.config/audio-plugin-manager/prefix-temp-cleanup.log.",
			"No", "Yes, empty them")
		m.push(scrPrefixTempsConfirm)
		return m, nil
	case "backup_now":
		m.backupScope = m.effectiveStatus().BackupScope
		if m.backupScope != "full" {
			m.backupScope = "plugins"
		}
		m.backupLabel = ""
		// One prefix in the state log: go straight to the label, no picker flash.
		if len(m.status.StatePrefixes) == 1 {
			m.backupPrefix = m.status.StatePrefixes[0]
			m.push(scrPrefixBackupLabel)
			return m, m.enterCmd()
		}
		m.backupPrefix = defaultPrefixFor(m.status)
		m.push(scrPrefixBackupPick)
		return m, m.enterCmd()
	case "backup_list":
		if m.status.PrefixBackupCount == 0 {
			m.toast, _ = m.toast.SetWarn("no prefix snapshot yet")
			return m, nil
		}
		m.push(scrPrefixBackups)
		return m, m.enterCmd()
	case "open_prefix":
		p := defaultPrefixFor(m.status)
		if out, err := runQuick("open-folder", p); err == nil && len(bytes.TrimSpace(out)) > 0 {
			m.toast, _ = m.toast.SetOK("opened " + baseName(p))
		} else {
			m.toast, _ = m.toast.SetErr("could not open " + p)
		}
		return m, nil
	case "toggle_hide_vst2":
		return m.cycleLoadedSetting(1)
	case "toggle_hide_32bit":
		return m.cycleLoadedSetting(1)
	}
	return m, nil
}

func wineRuntimeLabel(runtime string) string {
	if runtime == "system" {
		return "system wine-staging"
	}
	return "ableton (recommended)"
}

func knownPluginInstaller(path string) bool {
	out, err := runQuick("is-known-plugin", path)
	return err == nil && len(bytes.TrimSpace(out)) > 0
}

type recommendedPrefixMsg struct {
	prefix string
	err    error
}
