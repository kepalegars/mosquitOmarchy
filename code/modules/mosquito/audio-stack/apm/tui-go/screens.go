package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"unicode"

	"github.com/charmbracelet/lipgloss"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

// readmeSentinel is the picker Value for the "Readme" entry always
// appended to Plugin list — matches the bash native interface's own
// "Readme is always last" convention. Won't collide with a real
// "kind:target" value (those never contain ':' this way).
const readmeSentinel = "__readme__"

func itemsToPicker(items []Item) []tuikit.PickerItem {
	out := make([]tuikit.PickerItem, len(items))
	for i, it := range items {
		out[i] = tuikit.PickerItem{Display: it.Display, Value: it.Value}
	}
	return out
}

// settingsHelpKeys mirrors the Live Mode Manager legend for the screens whose
// Enter opens a row or toggles a value and whose Left/Right change that value.
func settingsHelpKeys() []key.Binding {
	return []key.Binding{
		key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
		key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
	}
}

func (m *model) enterCmd() tea.Cmd {
	switch m.top() {
	case scrMain:
		m.loading = true
		return fetchStatus()
	case scrSettings:
		m.picker = tuikit.NewPicker("Settings", m.settingsItemsWithPending()).
			SetSize(m.contentSize()).
			SetHelpNote(settingsHelpNote()).
			SetHelpKeys(settingsHelpKeys()...)
		return nil
	case scrVstMenu:
		m.picker = tuikit.NewPicker("Windows VST Plugins (Wine)", m.vstMenuItemsWithPending()).
			SetSize(m.contentSize()).
			SetHelpKeys(settingsHelpKeys()...)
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
		// The standard ask: default prefix first. When the installer matches a
		// plugin the tests know, ALWAYS name the recommended prefix — even when
		// it IS the default (that's the point: the user must see that this
		// installer is a known one and where it is expected to live), and say
		// whether it matches the default so the choice is explicit.
		rec := m.installRecommendedPrefix
		// The two buttons carry the whole answer, and NO "Enter = ... / y = ..."
		// legend line: it was noise, and the two implementations (this dialog
		// and the bash prompt) drifted apart until it lied about what Enter did.
		// tuikit.NewConfirm keeps [No, Yes] in that order and focuses index 0,
		// so Enter would answer "No, choose another" — the opposite of what the
		// question asks. SetFocus(1) moves the focus to "Yes" so Enter agrees
		// with the question instead of contradicting it.
		//
		// The "No" button now means "pick an existing prefix, or create one",
		// not "immediately type a new name". It used to read "No, new prefix"
		// and jumped straight to the name prompt, which forced the answer to a
		// binary when the actual question is "which prefix?": the manager has
		// other prefixes already, and re-typing a name to reach one of them was
		// both longer and the reason a re-install into a second prefix felt
		// impossible.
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
		// EXISTING prefixes only. Creating one is not offered here on purpose:
		// the install flow already creates prefixes, and this setting is about
		// choosing which existing one is the default, so a "new prefix" row
		// would let a preference be set on something that does not exist yet.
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
	case scrLaunchExePick:
		// Two ways in, because the user asked for both: browse to the file, or
		// pick from what the prefix already contains. Browse is first since it is
		// the general case (any exe anywhere on the prefix); list is the shortcut
		// when you already know it is in there.
		m.picker = tuikit.NewPicker(
			"Launch an executable in the default prefix — how do you want to pick it?",
			[]tuikit.PickerItem{
				{Display: "Browse to a file…", Value: "browse"},
				{Display: "List the executables already in the prefix", Value: "list"},
				{Display: "Back", Value: "back"},
			}).SetSize(m.contentSize())
		return nil
	case scrLaunchExeBrowse:
		// The explorer only designates the FILE. The manager stays on top and
		// runs launch-exe itself with the path that comes back.
		m.launchExePrefix = currentDefaultPrefix()
		// Honour the file-picker preference here too. It was honoured for the
		// install flow and NOT here, so a machine set to Superfile got Nautilus
		// (the portal chooser) every time this option was used -- and the
		// cancel path then left the manager stuck, because the embedded picker
		// and the bash one return different messages.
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
		// The chooser renders the SAME unified plugin list (folders + sort)
		// as Installed plugins, so it loads through the same path. The
		// applied-fix set rides along in one cheap extra call so the picker
		// can badge plugins that already carry a fix.
		m.loading = true
		m.fixPluginCache = nil
		m.fixAppliedPlugins = nil
		return tea.Batch(fetchAllPluginsFor("fixes"), fetchAppliedFixPlugins())
	case scrFixChoose:
		m.loading = true
		m.fixCache = nil
		m.fixChecked = nil
		m.fixOrig = nil
		// Cleared with the rest: a stale scope would title the page with the
		// previous plugin's name before the catalog even lands, and a stale
		// target list would let the confirmation name plugins that are no
		// longer in the selection.
		m.fixScope = ""
		m.fixVendorPlugins = nil
		m.fixAppliedBy = nil
		m.fixCandidate = nil
		// A global fix's state is read here, not from fixAppliedBy: its record
		// is the "__global__" marker, which the per-plugin list filters out on
		// purpose. Cleared with the rest so a previous scope's global state
		// cannot title this one.
		m.fixGlobalApplied = nil
		m.fixPendingApply = nil
		m.fixPendingRemove = nil
		m.fixOverride = nil
		// Drop any remembered collapse state: every category re-seeds
		// expanded on entry (see rebuildFixPicker), so the folders are
		// always visible when the screen opens.
		m.fixFolderExpanded = nil
		// A vendor run asks for the union over that folder's plugins; a
		// single-plugin run asks about that plugin. The same handler takes
		// both, so which one is in play is decided here rather than at every
		// call site.
		//
		// The global-fix state rides in the same Batch: it is one cheap extra
		// call, and the fixes screen cannot render a global row correctly
		// without it.
		if m.fixVendor != "" {
			return tea.Batch(fetchFixesForVendorCmd(m.fixVendor), fetchAppliedGlobalFixes())
		}
		return tea.Batch(fetchPluginFixes(m.fixPlugin), fetchAppliedGlobalFixes())
	}
	return nil
}

// startWizardFinish pushes the wizard's reporting screen and launches the
// backend's single wizard-finish runner, which persists the chosen plugins
// folder (default or picked), marks the wizard done, and streams a
// per-DAW line for the user to read.
func (m *model) startWizardFinish() tea.Cmd {
	m.push(scrWizardDaw)
	m.runner = tuikit.NewRunner().SetSize(m.contentSize())
	root := m.wizardRoot
	if root == "" {
		root = m.status.PluginsRoot
	}
	var cmd tea.Cmd
	m.runner, cmd = m.runner.Start("First launch — pointing your DAWs at the plugins folder",
		actionsBin(), "wizard-finish", root)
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

// currentDefaultPrefix asks the backend which prefix is the default right now.
// Resolved once when the launch entry is taken, so the file the user picks and
// the prefix it runs in cannot drift apart if the preference changes mid-flow.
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

// uninstallTreeItem is the intermediate shape used by uninstallTree to
// describe one rendered row: either a folder header (Folder = true,
// Value is the folder's uninstall target, Plugins = the child plugins
// in installation order) or a standalone plugin (Folder = false).
type uninstallTreeItem struct {
	Folder  bool
	Value   string
	Display string
	Plugins []Item
	// Subgroups are the product-line folders INSIDE a vendor folder (iZotope →
	// Neutron 5 / RX 11). A vendor with no product lines keeps its plugins in
	// Plugins and has none of these.
	Subgroups []uninstallTreeItem
	// Formats is the format list of a STANDALONE row (a plugin with no folder
	// above it). Folder children carry their own on the Item.
	Formats string
}

// vendorNode builds one vendor row: the plugins that carry no product line
// stay directly under it, and the ones that do are gathered into a subgroup
// folder each, in the order the lines first appear.
//
// The subgroup ORDER is first-seen rather than alphabetical on purpose: it
// follows the order the products appear in the vendor's own folder, which is
// the order the vendor lists them in.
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

// uninstallTree reorganises list-uninstallable's flat output into the
// tree the Uninstall screen renders: every wine-program folder first
// (the user picks the folder to uninstall the whole installer in one
// shot), then its sub-plugins indented directly below it, then the next
// folder, and finally any standalone plugins (no parent folder) at the
// end. Plugins are kept in the order list-uninstallable returned them —
// the bash side emits per-plugin rows before folder rows so the natural
// insertion order is the bundle's own discovery order, not alphabetical.
func uninstallTree(items []Item) []uninstallTreeItem {
	// Pass 1: index plugins by parent (parent == "" for standalone).
	pluginsByParent := map[string][]Item{}
	var standalone []Item
	for _, it := range items {
		if it.Kind == "folder" {
			continue // folder rows are not real plugins
		}
		if it.Parent == "" {
			standalone = append(standalone, it)
		} else {
			pluginsByParent[it.Parent] = append(pluginsByParent[it.Parent], it)
		}
	}
	// Pass 2: walk the folder rows in order, emit each as a tree node,
	// then its sub-plugins. (Folder rows are at the tail of the flat
	// list because list-uninstallable emits plugins first, then folders
	// — we walk the original list again to preserve that folder order.)
	out := []uninstallTreeItem{}
	emittedStandalone := map[string]bool{}
	for _, it := range items {
		if it.Kind != "folder" {
			continue
		}
		out = append(out, vendorNode(it, pluginsByParent[it.Value]))
	}
	// Standalone plugins last.
	for _, it := range standalone {
		_ = emittedStandalone // placeholder; kept for symmetry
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

// isFolderRow reports whether the given picker Value belongs to a folder
// row in the uninstall list (vs. an individual plugin row). Folder rows
// have Value like "win:/path/to/wine/folder" (the wine uninstaller target),
// and list-uninstallable marks them with Kind="folder". Everything else
// (Value=vst:..., native:...) is a single plugin row.
func isFolderRow(items []Item, value string) bool {
	for _, it := range items {
		if it.Value == value {
			return it.Kind == "folder"
		}
	}
	return false
}

// isSelectableFolder also knows the suite-line rows built by vendorNode:
// their "<vendor>\x00<line>" value is not a backend Item, so isFolderRow
// alone made Tab on a product line toggle a phantom key and select nothing.
func isSelectableFolder(items []Item, value string) bool {
	return strings.Contains(value, "\x00") || isFolderRow(items, value)
}

// expandFolderTarget resolves a folder row's value to the plugins it holds, so
// Enter on a folder uninstalls its contents instead of handing the backend a
// "vendor:<name>" token it does not understand.
//
// A suite line's value is "<vendor value>\x00<line>" and its plugins carry the
// vendor as their Parent and the line as their Group.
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

// toggleFolderPlugins flips the checked state of every sub-plugin that
// belongs under the given folder row's Value. The semantics match what
// the user sees in the folder row's checkbox (○ all-off, ● all-on,
// ▣ partial — Tab on the folder row always flips to the opposite extreme,
// never to "partial", so a single keystroke means "I want the whole
// installer" or "I want none of it").
func toggleFolderPlugins(items []Item, folderValue string, checked map[string]bool) {
	// A subgroup folder's value is "<vendor value>\x00<line>", which no plugin's
	// Parent can equal — the plugins' parent is still the vendor. Matching on
	// Parent alone therefore made Tab on "Neutron 5" select nothing at all,
	// silently, while the row's ●/○ count said it should work.
	vendorValue, line, isSub := strings.Cut(folderValue, "\x00")
	inFolder := func(it Item) bool {
		if !isSub {
			return it.Parent == folderValue
		}
		return it.Parent == vendorValue && it.Group == line
	}
	// Decide the new state: if at least one child is unchecked → mark
	// all checked (the user is "selecting everything in this folder").
	// If every child is already checked → uncheck all (the user is
	// "deselecting everything in this folder"). This avoids getting
	// stuck in partial state via Tab — partial can still be reached
	// row-by-row by tabbing individual children.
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

// treeItemsToPicker flattens the uninstall tree into picker rows. The same
// function backs BOTH the uninstall screen and the "Installed plugins" setup
// list, so folder grouping cannot drift between them.
// Folder rules (matching the fixes picker's folder convention exactly):
//   - a folder row is "<mark>  <name>" plus PickerItem.Fold, which the kit
//     draws IN the cursor slot (▸ collapsed / ▾ expanded) so the fold state
//     and the selection cursor are one marker, never "▶ ▸ <name>". The mark is
//     ● only
//     when every plugin in the folder is selected;
//   - sub-plugins render ONLY while the folder is expanded, indented with a
//     file-tree angle ("    ├─ " / "    └─ "), the last child using the
//     corner glyph.
//
// Every row uses the app-wide ○ (off) / ● (on) circle convention.
func treeItemsToPicker(items []uninstallTreeItem, checked map[string]bool, expanded map[string]bool) []tuikit.PickerItem {
	return treeRows(items, checked, expanded, 0)
}

// treeRows renders the tree at one nesting level and recurses into the
// subgroups, so a suite folder can be opened to reveal the product lines inside
// it and each of those opened in turn.
//
// The indent grows with the depth and every level keeps the ├─/└─ branch, so
// the depth is readable from the shape of the tree and not only from the
// horizontal offset — at depth two the offset alone is easy to miscount.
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
			// Filled fills the folder's square (▢ becomes ▣) when every
			// plugin under it is checked — selecting a whole folder SHOWS
			// on its row exactly like mosquitomarchy's Setup/Uninstall
			// folders. No ○/● on folders: circles are leaf marks, and a
			// circled folder read as just another tickable row.
			// A NESTED folder draws its own fold glyph inside the text, one
			// indent further in, because the kit paints the glyph in a single
			// badge column shared by every row: a suite line's ▣ then sat level
			// with its vendor's while its name was two columns in, so the row
			// read as belonging to the vendor rather than inside it. Top-level
			// folders keep the kit's glyph — there is nothing above them to be
			// out of line with.
			display := pad + n.Display
			folder := tuikit.PickerItem{
				Display: display,
				Value:   n.Value,
				Fold:    fold,
				Folder:  true,
				Filled:  total > 0 && marked == total,
			}
			if depth > 0 {
				// Same kit folder rendering as the root (fold glyph in the
				// cursor slot, ▢/▣ square filled on full check in the badge
				// slot): a suite line is a folder like any other, and drawing
				// it by hand with its own icon string is what left its
				// selection state invisible while root folders showed theirs.
				folder.Display = pad + n.Display
			}
			if total > 0 {
				folder.Suffix = fmt.Sprintf("  %d/%d", marked, total)
			}
			out = append(out, folder)
			if expanded[n.Value] {
				// Product lines and loose plugins share one alphabetical order,
				// via the same helper as every other mosquito TUI. The lines
				// sit at depth+1, so pad grows with depth.
				blocks := make([]tuikit.TreeBlock, 0, len(n.Subgroups)+len(n.Plugins))
				for _, sg := range n.Subgroups {
					blocks = append(blocks, tuikit.TreeBlock{Label: sg.Display, Data: sg})
				}
				for _, p := range n.Plugins {
					blocks = append(blocks, tuikit.TreeBlock{Label: p.Display, Data: p})
				}
				blocks = tuikit.MergeTreeBlocks(blocks)
				// Subfolders use mosquitomarchy's child indent: their square
				// sits after the branch at the child column, not in the badge
				// column shared with the parent category.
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
						// A loose plugin belongs to THIS folder, not to a
						// product-line folder that happens to sit above it.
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

// pluginRow renders one plugin under a folder, at the given depth.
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

// orphanFormatOrder is the fixed folder order of the untracked screen: one
// format folder each, always in the same places, shown only when it holds
// untracked plugins (a folder with nothing in it is simply absent).
var orphanFormatOrder = []string{"vst2", "vst3", "clap", "lv2"}

// orphanFolderOf maps an orphan row to its format folder: the primary
// (first) format, lowercased. Anything unrecognised lands in "other" so no
// orphan is ever homeless.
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

// orphanTree groups the flat orphan rows into one format folder each, in
// canonical order. It reuses uninstallTreeItem so the shared tree renderer
// draws it exactly like the Uninstall screen: same ○/●, same fold glyphs,
// same indents. Folder values carry an "orphan-folder:" prefix so they can
// never collide with a vendor folder in the shared folderExpanded map.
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

// orphanDisplay is the human name of one orphan value for the track
// confirm (the display name from the cache, basename fallback).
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

// toggleOrphanFolder flips every plugin in one format folder to the opposite
// extreme (any unchecked → check all; all checked → uncheck all), the same
// semantics as Tab on an Uninstall folder.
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

// rebuildOrphanPicker re-renders the untracked screen from orphanCache +
// orphanChecked. New folders default to open — the screen's whole point is
// showing what is untracked — while a folder the user folded stays folded.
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

// rebuildUninstallPicker re-renders the Uninstall picker from uninstallCache
// + uninstallChecked, same shape as rebuildPluginPicker. The cursor is
// preserved across the rebuild (Tab on a row used to jump back to the
// top of the list after every selection — universally unwanted).
func (m *model) rebuildUninstallPicker() {
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	// WithTree: same fold gesture as the Installed-plugins list, and the shared
	// m.folderExpanded, so a folder folded on one screen is folded on the other.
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

// selectedFolderValueIn and selectedFolderValue used to answer "is the cursor on
// a folder row?" and the uninstall screen keyed its Left/Right gesture off that.
// It was the wrong question: on a sub-plugin row it said no, so ← did nothing
// and closing a folder meant walking the cursor back up to its title first. The
// kit now resolves "the folder the cursor is IN" (tuikit's foldKey), so the
// lookup is gone rather than left behind as a trap for the next caller.

// runFixPlan applies the confirmed plan, one fix at a time, to exactly the
// plugins the dialog named.
//
// This is the fix for the vendor-wide override. The old rule was "a vendor-wide
// run goes to every plugin of the folder", which is right for a fix that is on
// nowhere in the suite — that is the "fix them all" gesture — and wrong for a
// fix that is already on some of them: it rewrote the whole suite, turned a ◐
// into a ●, and carried the group's other fixes along with it. Removal had no
// target at all on a vendor visit, because the plugin name is empty there.
//
// A suite-wide apply still takes the one-call vendor path when the plan really
// does cover the whole selection; that is a single round trip for what is a
// twenty-one-plugin operation.
func (m model) runFixPlan(toApply, toRemove []string) tea.Cmd {
	plan := m.fixChangePlan(toApply, toRemove)
	if len(plan) == 0 {
		return func() tea.Msg { return actionErrMsg{err: errors.New("no plugin to change")} }
	}
	// Group the plan by fix so each fix is one call with the exact plugin list.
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
			// One call for a whole-suite fix: it is the same work as the
			// per-plugin loop, done server-side in one pass.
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

// fixSideOf reports whether a fix id is on the apply or the remove side of the
// pending delta, so a plan row can be traced back to its fix id.
func (m model) fixSideOf(id string) bool {
	for _, r := range m.fixPendingRemove {
		if r == id {
			return true
		}
	}
	return false
}

// fixChangeLabels is the distinct set of plugins a plan reaches.
func (m model) fixChangeLabels(plan []fixChange) []string {
	var out []string
	for _, ch := range plan {
		out = append(out, ch.Label)
	}
	return compactLabels(out)
}

// fixAppliedNote describes where a fix currently stands.
//
// It used to be the two words "already APPLIED for this plugin", which is
// exactly wrong on a vendor visit: the fix is not applied "for this plugin",
// it is applied to SOME of the suite's plugins and not the others, and saying
// otherwise is what made a ◐ row read as a ● one.
//
// Which half gets named is decided by LENGTH, because the two lists are
// complements of each other: on a suite of nineteen, eighteen is the uninteresting
// number and one is the actionable name. So the minority side is spelled out and
// the majority is left as a count, and if even the minority is long the names are
// capped and the count carries the rest — a wall of nineteen identical-looking
// plugin names is not an answer, a count plus the odd one out is.
func (m model) fixAppliedNote(it FixItem) string {
	with := compactLabels(m.fixAppliedBy[it.ID])
	// A global fix is on or off for the whole desktop, so "applied for
	// CrispyTuner" and "applied to 12 of a suite's 21" are both wrong
	// sentences for it. It gets its own line, saying what it actually does.
	//
	// This branch has to come first: `with` is empty for a global fix even when
	// it is applied, because its record is the "__global__" marker and that is
	// filtered out of every per-plugin list. Without this, an applied global fix
	// fell through to "not applied to any of the 21 … plugins yet".
	if it.Scope == "global" {
		if m.fixGlobalApplied[it.ID] {
			return "\n\nalready applied — this is a global rule, so it applies to the whole desktop, not to plugins"
		}
		return "\n\nnot applied yet — this is a global rule, so it applies to the whole desktop, not to plugins"
	}
	if m.fixVendor == "" {
		// A single-plugin visit: the plugin is the one being looked at.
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

	// Partial. Name the MINORITY side and report the majority as a count: the
	// two lists are complements, so on a suite of nineteen the one odd plugin out
	// is the actionable name and the eighteen are just a number.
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
		// One name on each side: the sentence IS the answer, no list needed.
		fmt.Fprintf(&b, "\n\npartially applied — %s has it, %s does not.", with[0], without[0])
		return b.String()
	}
	fmt.Fprintf(&b, "\n\npartially applied — %d of the %d %s plugins.", len(with), total, m.fixScope)
	// Past a handful of names the count carries the information and the names are
	// just scroll, so the list is capped and says how much it left out.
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

// ── Planning a fix change ───────────────────────────────────────────────────
//
// A fix row on a VENDOR visit is not a single fact. The catalog is a merge over
// the suite, so a fix can be recorded on some of its plugins and not the others,
// and the two directions of "change this row" are both about a SET:
//
//	tick a half-applied fix  -> the plugins of the suite that do NOT have it
//	untick it                 -> the plugins of the suite that DO
//
// The implementation this replaces offered only the whole suite, so touching a
// half-applied row rewrote every plugin of the vendor: it went from ◐ to ● in
// one step, and the other fixes in the group were dragged along by the same
// call. Un-ticking had no target at all on a vendor visit — the plugin name is
// empty there, so the action failed with "plugin required".
//
// fixChange is one plugin a pending change reaches, and which way.

type fixChange struct {
	Label  string
	Title  string
	Remove bool
}

// fixApplyLabels is the set of plugins a pending APPLY will write.
//
// A partial fix targets exactly the ones missing it — that is what "partial"
// means, and completing it must not reach the ones already done. A fix that is
// on nowhere in the selection, or a single-plugin visit, targets the whole
// selection, which is the "fix the suite" gesture the user asked for.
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

// fixRemoveLabels is the set of plugins a pending REMOVE will strip: the ones
// carrying the fix. On a vendor visit that is known exactly, which is what makes
// un-ticking a half-applied row mean "take it off the one that has it" instead
// of "take it off everything".
func (m model) fixRemoveLabels(id string) []string {
	if have := compactLabels(m.fixAppliedBy[id]); len(have) > 0 {
		return have
	}
	if m.fixVendor == "" {
		return compactLabels([]string{pluginStemOf(m.fixPlugin)})
	}
	// Recorded nowhere in this selection: nothing to strip.
	return nil
}

// fixChangePlan is every (plugin, fix) the pending delta will touch, in a stable
// order: the selection's order for applies, the recorded order for removes.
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

// fixChangeNames groups a plan's plugins by fix, which is how a person reads it:
// "this fix, on these plugins", not "these twenty-one plugins, twenty-one
// times".
//
// Every plugin is named, INCLUDING a suite-wide fix: the whole point of the
// dialog is to say what is about to be rewritten, and "all of them" is exactly
// the answer the user cannot check. A suite of twenty-one scrolls — that is what
// the scrolling list is for — and the count is in the heading anyway.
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

// fixAlreadyHolding counts, for a set of pending applies, the plugins of the
// selection that already carry the fix and are therefore left alone. Saying so
// is what distinguishes "this completes a half-applied fix" from "this rewrites
// everything", which is the question a ◐ row raises.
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

// coversWholeSelection reports whether a label set is the entire selection, in
// which case listing it adds nothing the count does not already say.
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

// fixKindsIn counts the DISTINCT fixes on one side of a plan, and fixPluginsIn
// the distinct plugins, so the wording can talk about fixes and plugins without
// conflating a fix applied to twenty plugins with twenty fixes.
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

// fixApplyConfirm builds the confirmation shown before a fix is written.
//
// The wording is about FILES, not about checkboxes, because that is what the
// action is: rewriting a third-party binary in place, once per plugin.
//
// The list is the part that matters. "to every FabFilter plugin" leaves the size
// of the change unstated and says nothing about WHICH plugins a half-applied fix
// will reach, which is the whole question a partial row raises. So the dialog
// names the plugins each fix will be written to, and counts the ones covered by
// a suite-wide fix instead of listing them.
func (m model) fixApplyConfirm(toApply, toRemove []string) tuikit.Confirm {
	plan := m.fixChangePlan(toApply, toRemove)
	// Count DISTINCT FIXES and DISTINCT PLUGINS. Counting the plan's rows gave
	// "apply 2 fix changes" for a single fix applied to two plugins, which is
	// the kind of sentence that makes a person stop reading the rest.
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
	// For a half-applied fix, the plugins that already have it are the reason
	// the operation is narrow, and saying so is what keeps "these two" from
	// reading as "the whole suite again".
	if n := m.fixAlreadyHolding(toApply); n > 0 {
		// The verb agrees with the count: "1 plugin already carries it".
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
	// Leave room for the question, the buttons, the frame and the scroll hint.
	_, ch := m.contentSize()
	maxRows := ch - 14
	if maxRows < 3 {
		maxRows = 3
	}
	title := fmt.Sprintf("What this touches (%d plugin(s))", len(plugins))
	return tuikit.NewConfirm(msg, "Back", yes).SetList(title, rows, maxRows)
}

// fixTargetCount is the number of FILES a single-plugin visit will rewrite: one
// per fix, since each fix is a separate rewrite of the same plugin.
func fixTargetCount(m model, toApply []string) int { return len(toApply) }

func (m model) fixItemByID(id string) (FixItem, bool) {
	for _, it := range m.fixCache {
		if it.ID == id {
			return it, true
		}
	}
	return FixItem{}, false
}

// fixIsPartial reports whether a fix is on some of the plugins in view and not
// the others, from the counts the vendor merge recorded.
func (m model) fixIsPartial(id string) bool {
	n, ok := m.fixCandidate[id]
	return ok && n > 1 && len(m.fixAppliedBy[id]) > 0 && len(m.fixAppliedBy[id]) < n
}

// pluginItemsAsItems converts the unified Plugin list rows into the generic
// Item shape the uninstall tree is built from, so the setup list can call
// the exact same uninstallTree/treeItemsToPicker grouping the uninstall
// screen uses (Kind="folder" header rows included).
func pluginItemsAsItems(items []PluginItem) []Item {
	out := make([]Item, len(items))
	for i, it := range items {
		// Formats has to travel: the fixes chooser renders the SAME rows as the
		// plugin list, and a plugin shown without its formats is exactly the
		// bare name the user asked to replace.
		out[i] = Item{Display: it.Display, Value: it.Value, Kind: it.Kind, Parent: it.Parent,
			Formats: it.Formats, Group: it.Group}
	}
	return out
}

// fixCategoryValuePrefix marks the fixes picker's category-header rows. A
// category row's Value is "__fixcat__:<category>"; a real fix id can never
// look like that (ids are [a-z_]+), so toggling the header can be told apart
// from toggling a fix.
const fixCategoryValuePrefix = "__fixcat__:"

// fixCategoryOf is the display bucket for a fix: its category, or "Other"
// when the catalog left it empty.
func fixCategoryOf(it FixItem) string {
	if it.Category == "" {
		return "Other"
	}
	return it.Category
}

// fixIsPluginSpecific reports whether a fix belongs to ONE named product (its
// `plugin` field is set, e.g. "CrispyTuner", "Serum 2"). Those are the fixes
// that get their own "Plugin specific fixes" section, labelled by the plugin
// name alone. A fix with an empty plugin field is generic and stays in the
// shared categories above.
func fixIsPluginSpecific(it FixItem) bool { return it.Plugin != "" }

// The three marks a fix row can carry.
//
// ○ off · ● on · ◐ on for SOME of the plugins in view and not the others.
//
// ◐ is the one that was missing. On a vendor-wide visit a fix is reported per
// plugin and merged, and the merge used to keep only "was it on for any of
// them", so a fix recorded on CrispyTuner and on nothing else in a suite of 21
// drew a plain ●. The user read that as done for the whole suite, re-ran it,
// saw nothing change, and had no way to tell that three quarters of the suite
// was in fact untouched. The left half is filled because that is the literal
// meaning: some of the circle, not all of it.
//
// A row the user has just changed shows the plain mark, because the pending
// intent is what the ●/○ pair is about: ◐ describes the RECORDED state, and
// once you have ticked or unticked a row you have an opinion about it.
func fixMarkOf(it FixItem, checked, orig map[string]bool, override map[string]int, globalApplied map[string]bool) string {
	// The override is what the user asked for, so it is read FIRST: a row set to
	// "complete" has to draw as a filled circle, not keep reporting ◐ while the
	// plan underneath it says every plugin.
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

// fixItemsToPicker renders the "Plugin fixes" catalog as a single
// multi-select list. Generic fixes (no specific plugin) come first, grouped by
// their category as a folder: a "<mark>  <Category>" parent row (whose fold
// glyph rides in the cursor slot) followed by
// its fixes indented under it with a file-tree angle. Toggling the parent
// flips every fix in that category; individual fixes toggle on their own.
// Uses the app-wide ○/● circle convention and global fixes are tagged so it is
// obvious they are not plugin-scoped.
//
// Plugin-specific fixes (scoped to one product) are collected at the BOTTOM,
// under a horizontal separator and a "Plugin specific fixes" title, each
// product forming its own group labelled with the plugin name alone. This
// keeps the shared fixes up top and the product-specific ones clearly set
// apart, instead of interleaving categories like "CrispyTuner specific" among
// the generic ones. A product-specific fix is NEVER hidden: it stays visible
// and selectable for every plugin, since the same Wine issues can show up
// elsewhere. The folder row's chevron/child-visibility follows expanded
// exactly as treeItemsToPicker does for the other two screens.
func fixItemsToPicker(items []FixItem, checked, orig map[string]bool, override map[string]int, expanded map[string]bool, globalApplied map[string]bool) []tuikit.PickerItem {
	// Split once: generic = no specific plugin, specific = scoped to a product.
	var generic, specific []FixItem
	for _, it := range items {
		if fixIsPluginSpecific(it) {
			specific = append(specific, it)
		} else {
			generic = append(generic, it)
		}
	}

	out := []tuikit.PickerItem{}
	// The rule is sized to the widest row on the page (a fix title plus its
	// tags, at its indented child position) so it closes the section instead of
	// stopping in the middle of it. A fixed 28-column rule was narrower than
	// most fix titles, which read as a rule that had been cut short.
	sep := fixSeparator(items)
	if len(generic) > 0 {
		out = append(out, tuikit.PickerItem{Display: fixGenericTitle(), Value: fixGenericTitleValue, Accent: true, Heading: true})
	}
	out = append(out, fixCategoryGroup(generic, checked, orig, override, expanded, false, globalApplied)...)

	// The product-specific section, if any.
	if len(specific) > 0 {
		// Horizontal rule between the two sections, non-selectable.
		out = append(out, tuikit.PickerItem{Display: sep, Value: fixSeparatorValue, Disabled: true, Heading: true})
		// Section title in the theme's accent colour, and NOT selectable: the
		// cursor must step over it. It used to be a plain Accent row, so the
		// cursor parked on a heading and Enter did nothing there.
		out = append(out, tuikit.PickerItem{Display: fixSpecificTitle(), Value: fixSpecificTitleValue, Accent: true, Heading: true})
		// Grouped by PLUGIN NAME (not the catalog category), so the header
		// reads just "CrispyTuner" / "Serum 2" — the product it belongs to.
		out = append(out, fixCategoryGroup(specific, checked, orig, override, expanded, true, globalApplied)...)
	}
	return out
}

// Values for the non-selectable section rows. They can never collide with a
// fix id ([a-z_]+) nor with a category header ("__fixcat__:" prefix).
const (
	fixSeparatorValue     = "__fixsep__"
	fixSpecificTitleValue = "__fixspectitle__"
	fixGenericTitleValue  = "__fixgenerictitle__"
)

// childIndent is the prefix a fix row carries when it sits inside a category
// folder ("    └─ "). The separator is measured with it, so the rule lines up
// with the text it is meant to close.
const childIndent = "    └─ "

// fixSeparator is a horizontal rule spanning the widest fix row on the page.
// It uses the same glyph family as the file-tree angles so it reads as part of
// the list. Falls back to a short rule when the catalog is empty, so a
// degenerate screen still renders something.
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

// fixGenericTitle heads the fixes that are not scoped to one product.
//
// "Applies to any plugin" is the wording, and it is chosen over the obvious
// "Global fixes" on purpose: these fixes are still applied PER PLUGIN (you
// tick them for a plugin, and a fix that opens its editor window is written
// per plugin), so calling them global would be a different and wrong claim —
// only the cursor one is actually global, and it already says so with its
// [global] tag. The heading answers the question the two sections are split on:
// does this fix need a product, or does it work on any?
func fixGenericTitle() string { return "Applies to any plugin" }

// fixSpecificTitle is the heading for the product-specific section.
func fixSpecificTitle() string { return "Plugin specific fixes" }

// fixCategoryGroup renders a set of fix items as expandable categories
// (folder header + indented children), preserving the input order. When
// groupByPlugin is true the folder label is the fix's product (its `plugin`
// field) instead of its catalog category, so the product-specific section is
// headed by the plugin name alone. It is the shared body used for both the
// generic group and the product-specific group.
func fixCategoryGroup(items []FixItem, checked, orig map[string]bool, override map[string]int, expanded map[string]bool, groupByPlugin bool, globalApplied map[string]bool) []tuikit.PickerItem {
	// keyFor is the group a fix belongs to: the plugin name in the specific
	// section, the catalog category otherwise.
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
		// No categories in the catalog: a clean flat list, same as before.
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
			// Folder (not Badge): the row is a container, so the kit draws a
			// folder glyph instead of the ○/● checkbox and bolds the label.
			// The all-or-none mark moves to the TRAILING slot as "done/total",
			// so nothing is lost and the leading column now says only "what
			// kind of row is this".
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
		// Children render only while the category is expanded.
		if !expanded[cat] {
			continue
		}
		mark := fixMarkOf(it, checked, orig, override, globalApplied)
		// File-tree angle so the fix is visibly a child of its category. The
		// mark goes in Badge, NOT in the label: the kit already owns a fixed
		// badge column, so baking it in gave every child a different width and
		// therefore a different starting column from its category.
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

// fixRowTags is the trailing tag block on a fix row. "[global]" marks a
// desktop-wide fix; "[VST2]"/"[VST3]" mark a fix that applies to ONE plugin
// format only. An "any" fix gets NO tag on purpose: it covers the product's
// VST2 and VST3 at once, which is the normal case and needs no explaining —
// tagging every row "VST2+VST3" would be noise. A fix that narrows the format
// says so, because silently not touching the other format is exactly the kind
// of thing that looks like a bug.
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

// sortedFixItems returns the fixes catalog in the screen's current order:
// by category then title (ascending, or descending when desc), with the id
// as a stable tie-break so the rows never shuffle between rebuilds. A copy
// is returned so m.fixCache's server order is preserved.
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

// fixSortLabel is the human-readable description of the fixes list's current
// order, shown in the screen title so `s` always has visible feedback.
func fixSortLabel(desc bool) string {
	if desc {
		return "category, title (Z→A)"
	}
	return "category, title (A→Z)"
}

// toggleFixValue flips one entry of the fixes list: a category header flips
// every fix in that category to the opposite extreme (like the uninstall
// folder rows), a fix id flips only itself.
func (m *model) toggleFixValue(value string) {
	if m.fixOverride == nil {
		m.fixOverride = map[string]int{}
	}
	// A PARTIALLY applied fix cycles three ways, because two do not fit it:
	// ◐ as found -> ● everywhere the selection reaches -> ○ nowhere -> ◐.
	// The first toggle is therefore already the override — "make it complete" —
	// instead of asking for an untick and a re-tick to say the same thing.
	if m.fixIsPartial(value) {
		next := (m.fixOverride[value] + 1) % 3
		m.fixOverride[value] = next
		// Keep fixChecked in step so the row's mark and the pending delta both
		// read from one place.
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
				// A category toggle is an on/off decision, so a partial row in
				// it goes back to following the record.
				m.fixOverride[it.ID] = 0
			}
		}
		return
	}
	m.fixChecked[value] = !m.fixChecked[value]
}

// rebuildFixPicker re-renders the fixes picker from fixCache + fixChecked,
// preserving the cursor, exactly like rebuildPluginPicker. The header asks
// the question the screen actually answers; Tab and x both toggle, s cycles
// the category-then-title order, Left/Right collapse/expand a category row,
// and Enter applies the delta. Every category defaults to expanded the first
// time it is seen, so the initial list still shows every fix.
func (m *model) rebuildFixPicker() {
	if m.fixFolderExpanded == nil {
		m.fixFolderExpanded = map[string]bool{}
	}
	for _, it := range m.fixCache {
		// BOTH keys must be pre-expanded, and they are different strings:
		// fixCategoryOf(it) is the catalog category the generic groups are
		// keyed by, while a plugin-specific fix is grouped by its `Plugin`
		// name ("CrispyTuner"). Registering only the category is what left
		// the "Plugin specific fixes" section stuck COLLAPSED — its headers
		// were keys nothing had ever expanded, so the section rendered as a
		// title followed by nothing.
		for _, k := range []string{fixCategoryOf(it), it.Plugin} {
			if k == "" {
				continue
			}
			if _, ok := m.fixFolderExpanded[k]; !ok {
				m.fixFolderExpanded[k] = true
			}
		}
	}
	// The header names what the fixes are ABOUT, not the picker value: a value
	// is "vst:<type>:<full/path>" and the title used to print all of it, which
	// both overflowed the panel and repeated what the list below already says.
	//
	// m.fixScope is that noun, resolved once when the catalog lands: the plugin
	// stem for a single-plugin visit, the suite for a whole-vendor one. It used
	// to be recomputed as pluginStemOf(m.fixPlugin) here, which is EMPTY on a
	// vendor visit, so the title ended on a dangling "for ".
	// The header is empty on purpose: the screen TITLE carries the question
	// (see the view), and it used to be repeated here with the wrong noun.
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

// fixAppliedBadge marks a plugin — or a folder holding one — that already has
// at least one applied fix. A filled square (not the ○/● checkbox glyph, and
// not a star) reads cleanly next to the selection marks and matches the
// legend shown at the top of the chooser ("□ = no fixes applied · ■ = fixes
// applied"). Rendered in the theme accent as a TrailingBadge, i.e. at the END
// of the row's own label ("name  ■"), never on the leading badge slot.
const fixAppliedBadge = "■"

// rebuildFixPluginPicker renders the "Plugin fixes — which plugin?"
// chooser with the exact same tree the Installed-plugins list uses:
// uninstallTree(pluginItemsAsItems(...)) folded through the shared
// folderExpanded map into treeItemsToPicker. It is a single-select screen
// (no Tab marks), so the help keys only advertise choose/sort/folders.
//
// The applied-fix marker used to be set only on the child plugin row, which
// the shared tree starts with COLLAPSED — so the one badged row was hidden
// and the chooser showed no marker at all. Now every folder that contains a
// matching plugin is expanded on sight (so the plugin's own row and square
// are visible) and the folder row itself also carries the square (so the
// marker survives a manual collapse). pluginStemOf reduces the full
// "vst:<type>:<path>" picker value to the canonical stem the applied set
// stores, exactly like fix_plugin_canonical().
func (m *model) rebuildFixPluginPicker() {
	if m.folderExpanded == nil {
		m.folderExpanded = map[string]bool{}
	}
	// The screen says what the fixes are ABOUT. When a vendor is in play the
	// whole suite is being fixed, and a title naming a single plugin would
	// understate what Enter is about to do.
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
	// Accent ■ marker on every plugin row that already has at least one
	// applied fix, plus its parent folder header. It is a TrailingBadge, so
	// it renders at the END of the row label ("name  ■") — the leading
	// badge slot is deliberately left untouched (the user found the leading
	// square ugly). The kit reserves one trailing width for the whole
	// picker, so aligned rows stay aligned whether or not they carry the
	// square. The matching □/■ legend is rendered in the screen subtitle
	// (view.go, scrFixPluginPick).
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

// vendorOfFolder maps a folder row's value ("vendor:<name>") back to the vendor
// name, or "" when the row is not a vendor folder.
func vendorOfFolder(items []PluginItem, folderValue string) string {
	if v, ok := strings.CutPrefix(folderValue, "vendor:"); ok {
		return v
	}
	// A wine install folder ("win:/path") has no vendor name; look its children
	// up so a folder row still resolves to something the backend can act on.
	for _, it := range items {
		if it.Kind == "plugin" && it.Parent == folderValue && it.Vendor != "" {
			return it.Vendor
		}
	}
	return ""
}

// folderHoldsAppliedFix reports whether any plugin under this folder row
// already carries an applied fix.
//
// Computed from the items the picker is actually showing, because that is what
// the folder's children are: a folder is expanded or collapsed in this very
// list, and a badge that had to consult a separately-built map was one more
// thing that could disagree with what is on screen.
func folderHoldsAppliedFix(tree []uninstallTreeItem, folderValue string, applied map[string]bool) bool {
	if len(applied) == 0 {
		return false
	}
	// Read from the TREE, not from the rendered items. The point of this badge
	// is to say something about a folder whose children are NOT on screen — a
	// collapsed folder is exactly the case it exists for, and looking in the
	// rendered list can only ever find the children of an OPEN folder.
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

// pluginListHelpKeys are the extra shortcut hints shown in the picker's own
// help bar (alongside the built-in up/down/quit/?) -- never in the header,
// same convention as every other shortcut in this TUI.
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

// rebuildPluginPicker re-renders the Plugin list picker from pluginCache +
// pluginChecked -- called after every Tab toggle, every Left/Right
// folder open/collapse, and every fresh/re-sorted fetch, so the checkbox
// marks, the folder chevrons and the header's current sort label always
// match the model's in-progress state. The Readme entry is always appended,
// even when the list itself is empty, so it's never unreachable.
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
	// 📖 in the badge column lines up with the ▢/▣ selection squares; the
	// label sits in the text column, alongside the category labels.
	// Folder rows carry a two-space tree pad in Display, so the same two
	// spaces put "Readme" on their name column.
	items = append(items, tuikit.PickerItem{Display: "  Readme", Badge: "📖", BadgeSubtle: true, Bold: true, Value: readmeSentinel})
	// WithTree: ←/→ are the fold gesture here (they are not sort keys on this
	// screen any more — the sort cycle moved to `s`), resolved by the kit from
	// the folder the CURSOR IS IN.
	m.rebuildPicker(func(tuikit.Picker) tuikit.Picker {
		return tuikit.NewPicker(header, items).SetSize(m.contentSize()).
			SetHelpKeys(pluginListHelpKeys()...).WithTree(m.folderExpanded)
	})
}

// rebuildStandalonePicker renders the Launch-a-standalone list from the last
// fetched rows, filtered by F when a query is active.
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

// pluginDirty reports whether any Tab-marked checked-state differs from the
// server baseline captured on load.
func (m model) pluginDirty() bool {
	for k, v := range m.pluginChecked {
		if m.pluginOrig[k] != v {
			return true
		}
	}
	return false
}

// pluginDirtyCounts splits the dirty set into "about to be hidden" vs.
// "about to be shown again", for the save-confirm message.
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

// isSearchScreen names the plugin lists that answer F. They are the
// four the user picks a plugin from: Installed plugins, Uninstall, Launch a
// standalone plugin and the Plugin-fixes chooser.
func isSearchScreen(s screen) bool {
	switch s {
	case scrPluginList, scrUninstallPick, scrStandalonePick, scrFixPluginPick:
		return true
	}
	return false
}

// filteredLeafRows is the live-filter view, identical in shape to the
// mosquitOmarchy Setup filter: matching LEAF rows only, flattened, each
// prefixed with its vendor (and product line when there is one). Folder rows
// are not shown, so a match inside a closed vendor is never hidden. A query
// that matches a folder or a product line keeps every child of it.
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

// noMatchRows is the one inert row a filtered empty list shows, so the screen
// says why it is empty instead of looking like nothing installed.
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

// rebuildSearchScreen re-renders the filtered list after a keystroke without
// a backend round trip.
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
				// Toggle the zone; closing it restores the full list, exactly
				// like mosquitOmarchy's Setup/Uninstall filter.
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
					// Consume it: the picker's Backspace-is-back must not fire
					// while the filter zone is open.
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
				// Esc on the home screen asks the same quit-confirmation
				// as the explicit "Close" menu item — the user's standing
				// rule: esc at home must CONFIRM before closing, never
				// silently exit (and never skip the dialog either way).
				m.push(scrQuitConfirm)
				return m, m.enterCmd()
			}
			return m.handleMainChoice(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrSettings:
		if dm, ok := msg.(settingsDwellMsg); ok {
			// Dwell elapsed: apply the pending value for the row the user
			// stopped on (stale timers are dropped).
			if m.top() != scrSettings || dm.seq != m.settingsDwellSeq {
				return m, nil
			}
			return m, m.applySettingPending(dm.row)
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled && m.scanBusy {
				// Esc mid-scan cancels the sweep and STAYS in Settings:
				// bumping the generation drops the late result when it
				// lands, so nothing pops open under the user's cursor.
				m.scanGen++
				m.scanBusy = false
				m.picker = m.picker.SetBusyGlyph("")
				m.toast, _ = m.toast.SetWarn("scan cancelled")
				return m, nil
			}
			if res.Canceled || res.Value == "back" {
				// Leaving the screen commits every pending value first.
				cmd := m.applyAllPending()
				if m.top() == scrSettings {
					m.pop()
				}
				return m, tea.Batch(cmd, m.enterCmd())
			}
			// Enter acts on this row directly (its handler is the apply):
			// commit the other pending rows, drop this one's mark.
			applyCmd := m.applyAllPendingExcept(res.Value)
			mm, cmd := m.handleAudioSettingsChoice(res.Value)
			return mm, tea.Batch(applyCmd, cmd)
		}
		if _, ok := msg.(tuikit.PickerSortMsg); ok {
			// Left/Right updates the pending label only; the value is
			// applied on the dwell timer / blur / leave.
			return m.cycleLoadedSetting()
		}
		before := m.picker.SelectedValue()
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		after := m.picker.SelectedValue()
		var applyCmd tea.Cmd
		if before != "" && before != after {
			// Cursor moved to a different row: apply what was left behind.
			applyCmd = m.applySettingPending(before)
		}
		return m, tea.Batch(cmd, applyCmd)

	case scrWizardRoot:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled {
				// Skip the wizard entirely: load_prefs already picked a
				// sensible default root, nothing needs changing. The next
				// launch will offer the wizard again (wizard_done is still
				// false) — it is only finished by actually completing it.
				m.pop()
				return m, m.enterCmd()
			}
			if !res.Yes {
				// "No, choose a folder": open the default file manager
				// (superfile if installed, running inside this terminal) to
				// browse, then the native folder dialog for the real
				// choice — same picker the Settings screens use.
				m.loading = true
				if m.status.SuperfileInstalled {
					return m, wizardBrowseThenPick()
				}
				return m, pickFolderCmd("wizard-root", "Choose your plugins folder", m.status.PluginsRoot)
			}
			// "Yes, use the default".
			return m, m.startWizardFinish()
		}
		if pm, ok := msg.(pathMsg); ok && pm.kind == "wizard-browse-done" {
			// superfile just exited (browse-only — it can't pick a bare
			// folder): now the native dialog captures the actual choice.
			m.loading = true
			return m, pickFolderCmd("wizard-root", "Choose your plugins folder", m.status.PluginsRoot)
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPluginsRootConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrPluginsRootMigrating)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Moving plugins", actionsBin(), "set-plugins-root", m.pendingPluginsRoot)
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrRunnerSuccessConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				// "See log" — open the FULL run log in the universal Info
				// screen (same bounded, wrapping, scrollable, framed log view
				// mosquitomarchy uses). The runner is dropped from the stack
				// too, so a single ESC returns DIRECTLY to the main menu
				// (no "old log" frame lingering on top).
				log := m.installLog
				if log == "" {
					log = m.runner.Output()
				}
				m.info = tuikit.NewInfo(log).
					SetSize(m.contentSize())
				// SET the stack; do not pop twice.
				//
				// pop() is a no-op on a one-deep stack, and the auto-apply path
				// leaves exactly that: it rewinds to the menu and then REPLACES
				// it with the runner, so the stack is the runner alone. Two pops
				// therefore removed nothing, the success prompt stayed
				// underneath, and "See log" then Esc landed straight back on it —
				// the loop that was reported. It only worked on whichever path
				// happened to leave two screens behind.
				m.nav = []screen{scrMain, scrInfo}
				return m, nil
			}
			// "Back" -- return to the main menu.
			m.nav = []screen{scrMain}
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrVstMenu:
		if dm, ok := msg.(settingsDwellMsg); ok {
			if m.top() != scrVstMenu || dm.seq != m.settingsDwellSeq {
				return m, nil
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
		if _, ok := msg.(tuikit.PickerSortMsg); ok {
			// The two Hide filters defer like the Settings rows.
			return m.cycleLoadedSetting()
		}
		before := m.picker.SelectedValue()
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		after := m.picker.SelectedValue()
		var applyCmd tea.Cmd
		if before != "" && before != after {
			applyCmd = m.applySettingPending(before)
		}
		return m, tea.Batch(cmd, applyCmd)

	case scrPluginList:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "s" {
			// `s` cycles the sort now that Left/Right fold folder rows
			// (the old arrow-key sort binding). Intercepted here, before
			// the picker ever sees the key.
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
				// First load for this visit -- seed both maps from the
				// server's own enabled/disabled state.
				m.pluginChecked = map[string]bool{}
				m.pluginOrig = map[string]bool{}
			}
			for _, it := range pl.items {
				if it.Kind == "folder" {
					continue // folder rows derive their mark from their children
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
				// Folder row: hide/show every plugin it contains.
				toggleFolderPlugins(rows, tg.Value, m.pluginChecked)
			} else {
				m.pluginChecked[tg.Value] = !m.pluginChecked[tg.Value]
			}
			m.rebuildPluginPicker()
			return m, nil
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			// x: request the plugin window handler flip (classic ⇄
			// hyprland) from the plugin list itself — the registered
			// shortcut for the "which window layout do plugin GUIs use"
			// toggle, and the same handler the Settings row exposes. The
			// change is global, so it goes through the confirmation screen.
			// (x is deliberately kept for this; Tab is the hide/show key.)
			return m, m.requestPluginHandlerChange(togglePluginHandlerTarget(m.status.PluginWinHandler))
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			// The kit owns the gesture now: it resolved "the folder the cursor
			// is in", flipped the shared map and named the row to land on. All
			// this screen owes it is a repaint.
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
			// 'i' = what this screen is for (mosquitomarchy-style info).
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
			// `s` cycles the same vendor→name→format→date sort the
			// Installed-plugins list uses; set-sort-and-list persists it
			// and returns the freshly ordered rows.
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
			// Seed the row marks from the server's enabled state exactly like
			// Installed plugins, so the shared tree renderer looks the same.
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
			// The applied-fix set can land before or after the plugin list
			// (two round trips race); store it and rebuild either way — on an
			// empty cache the rebuild is harmless and the list fetch rebuilds
			// again with the badges once it arrives.
			if af.err != nil {
				// Never swallow this silently: a failed fetch would leave
				// every row unbadged with no explanation, which reads exactly
				// like "the applied-fix indicator doesn't show".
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
			// Same gesture as every other folder list, from the kit.
			//
			// The one thing that stays here is folderFoldedByUser: a folder the
			// user has folded by hand must not be auto-reopened by the "reveal
			// the applied fixes" rule on the next rebuild.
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
			// Single-select: a folder row folds/unfolds instead of being
			// chosen; only a plugin row moves on to the fixes list.
			if isFolderRow(pluginItemsAsItems(m.fixPluginCache), res.Value) {
				// ENTER ON A VENDOR = FIX THE WHOLE VENDOR.
				//
				// The folder row used to only fold/unfold, which made it
				// impossible to reach a fix without picking a single plugin
				// first. The user installs suites: FabFilter is nineteen
				// plugins, and the useful action is "fix them all", not "fix
				// whichever one I happen to have expanded".
				//
				// The catalog shown next is the union over the vendor, so what
				// is offered is what will actually be applied.
				if vendor := vendorOfFolder(m.fixPluginCache, res.Value); vendor != "" {
					m.fixVendor = vendor
					m.fixPlugin = ""
					m.fixChecked = map[string]bool{}
					m.fixOrig = map[string]bool{}
					// push, not a whole new stack: replacing nav put
					// scrFixPluginPick at the bottom, and pop() is a no-op at
					// depth 1, so Esc on this screen could never leave the
					// plugin-fixes page. It looked stuck. The single-plugin path
					// has always pushed, which is why only the vendor route
					// trapped you.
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
			// Choosing a plugin by hand is a per-plugin request. Clearing the
			// vendor matters: the post-install flow sets it, and without this
			// the NEXT hand-picked plugin would silently keep fixing the whole
			// suite that was installed a moment earlier.
			m.fixVendor = ""
			m.push(scrFixChoose)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrFixChoose:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "i" {
			// 'i' = info for the fix under the cursor, exactly like the
			// mosquitomarchy 'i': title + full description + scope.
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
					// Say which formats the fix covers: "any" reaches the
					// product's VST2 and VST3 together, so the user does not
					// have to apply it twice wondering why the other format
					// is missing.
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
			// `s` flips the fixes order between category-then-title A→Z
			// and Z→A. Intercepted before the picker sees the key.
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
			// The scope is the noun the page is about, and it is what the title
			// names: a single-plugin visit says the plugin, a whole-suite one
			// says the suite. It used to always print pluginStemOf(fixPlugin),
			// which for a vendor visit is the empty string, so the title ended
			// with a dangling "for ".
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
				// First load for this visit -- seed the marks from the
				// server's applied state, same diff contract as the list.
				m.fixChecked = map[string]bool{}
				m.fixOrig = map[string]bool{}
			}
			for _, it := range fm.items {
				if _, ok := m.fixChecked[it.ID]; !ok {
					// A global fix's mark comes from the SEPARATE
					// global-state call, not from it.Applied. The two
					// disagree exactly here: the per-plugin matcher returns
					// true once "__global__" is recorded (which is correct
					// for a plugin visit), but the per-plugin LIST that
					// feeds AppliedTo filters that marker out on purpose, so
					// an applied global fix arrived looking off — and every
					// screen that only asked the list reported "not applied".
					//
					// The two fetches race, so this runs on a plain
					// reconcile: whichever lands last wins, and both compute
					// the same value.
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
			// x is a second toggle key on this screen (the fixes list has
			// no other x shortcut).
			m.toggleFixValue(m.picker.SelectedValue())
			m.rebuildFixPicker()
			return m, nil
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			// LEFT/RIGHT collapse/expand the category (Right = expand,
			// Left = collapse), same gesture and chevron as the other folder
			// lists, and now resolved by the kit from the row the cursor is in
			// rather than from a value prefix. Toggling the header still
			// checks/unchecks the whole category whatever its expanded state.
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
				// A partial fix is decided by its OVERRIDE, not by the boolean
				// mark, because "on" and "off" are both wrong answers for a row
				// that is half-applied and the user has to choose a direction.
				//
				// The delta used to be `v && !orig`, which saw no change on such
				// a row: the fix was on, the mark was on, Enter answered "no
				// change" and wrote nothing. The one row whose whole reason for
				// existing is that it is unfinished was the one row that could
				// never be acted on.
				switch m.fixOverride[id] {
				case 1:
					// "Make it complete": apply to the plugins that lack it.
					toApply = append(toApply, id)
					continue
				case 2:
					// "Take it off": remove from the plugins that carry it.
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
			// Confirm BEFORE anything is written.
			//
			// This is the last moment the user can see the blast radius. On a
			// vendor visit "apply" rewrites a third-party binary once per plugin
			// in the suite, and the fixes are marked in the same ●/○ language
			// as a checkbox, which makes the action look like ticking a box
			// rather than like editing twenty-one files. The dialog names the
			// plugins, and it scrolls when there are more of them than fit.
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
				// Nothing was written. The marks stay as the user left them, so
				// they can adjust and come straight back.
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
				m.pop() // back to the still-open plugin list, nothing changed
				return m, nil
			}
			if !res.Yes {
				// Discard: revert the in-progress marks and leave.
				for k := range m.pluginChecked {
					m.pluginChecked[k] = m.pluginOrig[k]
				}
				m.pop() // leave the confirm
				m.pop() // leave the plugin list
				return m, m.enterCmd()
			}
			// One row is one PLUGIN, and the action is about the plugin: the
			// rows are per-plugin with their formats listed, so ticking
			// "FabFilter Pro-Q" has to act on its vst2, vst3 and clap copies.
			// Expanding here is what stops the list from quietly hiding one
			// format and leaving the other two in the DAW — the old behaviour
			// was a row per file, so a "plugin" was a single file by accident.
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
			m.pop() // leave the confirm -- plugin list is on top again
			m.loading = true
			return m, saveHiddenChangesCmd(toToggle)
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrInfo:
		if _, ok := msg.(tuikit.InfoCopiedMsg); ok {
			// `c` on an Info (a log, a fix description): the copy itself is
			// silent, so say whether it worked.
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
				// "add to log": keep the shared-log entry, stop nagging here.
				what := fmt.Sprintf("kept in the log: %d plugin(s)", len(m.missingKeys))
				args := append([]string{"add-missing"}, m.missingKeys...)
				return m, runFireAndForget(what, args...)
			}
			// "remove everywhere": ask a second, explicit confirmation.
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
				// "remove everywhere": both reconcile prompts are popped
				// NOW (they no longer describe reality), the keys are
				// cleared, and the remove-missing result is reported as a
				// toast — the generic actionOKMsg would pop only one screen
				// and leave the "add to log / remove everywhere" prompt on
				// screen forever even after a successful removal.
				what := fmt.Sprintf("removed everywhere: %d plugin(s)", len(m.missingKeys))
				keys := m.missingKeys
				m.missingKeys = nil
				m.pop() // leave this second confirm
				m.pop() // leave the first "add to log" prompt
				return m, removeMissingCmd(what, keys)
			}
			m.pop() // back to the first prompt ("add to log" / esc)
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
			// REPLACE the confirm, never pop back to the options list: the
			// spinner and then the result prompt happen in place.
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
		// The install-style end-of-empty prompt: "See log" opens the full
		// run + per-folder report in the universal Info screen; "OK" heads
		// back to the main menu.
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.info = tuikit.NewInfo(m.quarantineDetail).
					SetSize(m.contentSize())
				m.pop() // leave the result prompt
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
			// Whatever the outcome, the pending Settings mark is spent:
			// drop it so the row settles on the real (applied or kept)
			// value instead of re-opening the confirm on the next dwell.
			delete(m.settingsPending, "toggle_plugin_handler")
			if res.Canceled || !res.Yes {
				// Cancel/No leaves the current value untouched.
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
			// `s` cycles the sort here too (Left/Right are the folder
			// open/collapse gesture on this screen). cycleSortCmd persists
			// the mode and re-lists; the resulting pluginListMsg is
			// converted back into the uninstall cache below.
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
			// Re-sort result shared with the Installed-plugins list: the
			// same unified rows, fed through the same tree the uninstall
			// screen renders.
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
			// Tab on a folder row: toggle every sub-plugin under that
			// folder to the opposite state (all-checked → all-unchecked,
			// any-unselected → all-checked). The user gets the "pick the
			// whole installer" gesture with one keystroke, and the
			// folder's ○/● mark turns filled. Tab on a single plugin
			// row: toggle only that one, cursor stays where it is.
			if isSelectableFolder(m.uninstallCache, tg.Value) {
				toggleFolderPlugins(m.uninstallCache, tg.Value, m.uninstallChecked)
			} else {
				m.uninstallChecked[tg.Value] = !m.uninstallChecked[tg.Value]
			}
			m.rebuildUninstallPicker()
			return m, nil
		}
		if am, ok := msg.(tuikit.PickerActionMsg); ok && am.Key == "x" {
			// x opens the highlighted row's containing folder in the
			// system file manager (folder rows open the wine program
			// folder; plugin rows open the folder holding the plugin
			// file). This is the uninstall screen's only x binding, so
			// Tab stays the multi-select key here.
			return m, openFolderCmd(m.picker.SelectedValue())
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			// LEFT/RIGHT open/close the folder the cursor is in (Right = reveal
			// sub-plugins, Left = hide them again), the same gesture as the
			// Installed-plugins list.
			//
			// This screen used to look the folder up with selectedFolderValue(),
			// which matched ONLY a row that was itself a folder row. ← on a
			// sub-plugin therefore found nothing and did nothing at all, so
			// closing a folder meant putting the cursor back on its title first.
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
				// Nothing Tab-checked -- fall back to the single highlighted
				// row, preserving the old one-shot-pick convenience.
				//
				// A FOLDER row is not a plugin: its value is "vendor:<name>" or
				// "<vendor>\x00<line>" for a suite line, and uninstall-batch
				// rejects anything it does not recognise -- so Enter on iZotope,
				// or on "Neutron 5" inside it, came back "unrecognized target:
				// vendor:iZotope" and the step failed. A folder means "everything
				// it contains", which is exactly what Tab on it already checks,
				// so the fallback expands it.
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
		// A manager that is ALREADY installed should be opened from where it
		// belongs, not re-run as a fresh installer.
		//
		// The two paths are not equivalent: "Launch a standalone executable" goes
		// through the watcher that registers what the app installs, while
		// "Install a plugin from file" just runs it and leaves everything it
		// writes untracked — which is exactly how forty plugins came back as
		// untracked. Say so before the prefix question, and offer the clean
		// route.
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
				// Esc here must abort the install, not be read as the "No,
				// new prefix" button — that's a real, deliberate choice
				// with its own next screen, not a synonym for cancel.
				m.pop()
				return m, m.enterCmd()
			}
			if res.Yes {
				m.installNew = false
				return m, tea.Batch(fetchPath("default-prefix", "default-prefix"))
			}
			// "No, choose another prefix" goes to the LIST, not straight to the
			// name prompt. The list is where an existing prefix can be picked
			// and where "create a new one" is an explicit choice, so neither is
			// forced.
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
		// The prefix list for an INSTALL: existing prefixes to install into,
		// plus "create a new one" as an explicit last choice (so a new prefix is
		// never forced when others exist). Built like the move-target list but
		// without excluding one — at install there is no "source" to exclude,
		// only a default.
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
				m.pop() // back to the default-vs-other question
				return m, m.enterCmd()
			}
			if res.Value == "__new__" {
				m.installNew = true
				m.push(scrInstallPrefixName)
				return m, m.enterCmd()
			}
			// An existing prefix: not a new one, and not the default lookup.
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
				// Mark the one in force, so "what happens if I pick nothing"
				// is answerable by reading the list.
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
				// Back to the automatic rule: no risk, no prompt.
				return m, tea.Batch(
					runFireAndForget("default prefix: automatic", "set-default-prefix", "auto"),
					fetchStatus())
			}
			// A real prefix always goes through the warning first.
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
		// Hand-off to an external file manager: h cannot close it, but q is
		// still a back key (unlegend — there is no picker here).
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "q" {
			m.pop()
			return m, m.enterCmd()
		}
		// The file manager came back with a path (or nothing). It never ran
		// anything: the launch is the manager's own, in launchExeCmd.
		//
		// "pick-file" is the embedded-superfile kind: the embedded picker
		// reports the generic kind, so listening only for the bash verb's kind
		// meant the superfile choice came back and the screen just sat there,
		// still "waiting for the file manager".
		if pm, ok := msg.(pathMsg); ok && (pm.kind == "pick-exe-in-prefix" || pm.kind == "pick-file") {
			m.pop() // leave the browse screen; we launch from here
			if pm.err != nil {
				m.toast, _ = m.toast.SetErr(pm.err.Error())
				return m, m.enterCmd()
			}
			if pm.path == "" {
				// Cancelled in the file dialog: nothing to report.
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
				// The rel path is the sub-line: several .exe share a basename
				// (a plugin's own plus its bundled helpers), and the basename
				// alone would be ambiguous.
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
			m.pop() // leave the list; launch from here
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
				// A removal came back with no list: ask again.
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
				// Sent to Settings, where the row is.
				m.nav = []screen{scrMain, scrSettings}
				m.picker = tuikit.NewPicker("Settings", m.settingsItemsWithPending()).
					SetSize(m.contentSize()).
					SetHelpNote(settingsHelpNote()).
					SetHelpKeys(settingsHelpKeys()...)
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
			// Remembered at the KEYSTROKE, not at the rebuild.
			//
			// The rebuild happens after an async round trip, by which time the
			// cursor has had every chance to be somewhere else; capturing there
			// made the restored row depend on state nothing controlled. The row
			// you acted on is the row you are on, at the moment you act on it.
			m.rememberCursorHere()
			return m, toggleExecAndRefetch(res.Value)
		}
		var cmd tea.Cmd
		m.picker, cmd = m.picker.Update(msg)
		return m, cmd

	case scrInstallFixesConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			// "Back" leaves the whole flow and lands on the menu. It used to
			// fall through to the install-success prompt, whose FIRST button is
			// "See log" — so backing out of the fix question appeared to throw
			// you into the log, and from there there was no way back to the menu
			// in one press.
			if !res.Yes || res.Canceled {
				m.nav = []screen{scrMain}
				m.fixPromptPlugin, m.fixPromptName = "", ""
				return m, nil
			}
			// Yes is not the apply. It asks HOW: apply the recommended fixes
			// without showing them, or show them and decide there. Two choices,
			// because "yes, apply" and "yes, but let me look" are both reasonable
			// and collapsing them into one is what made the question feel like it
			// had already decided.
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
				// "See fixes page" is the NO button: it is the way into the page,
				// so answering it drives the ordinary fix flow for this plugin,
				// over the finished runner, so the flow returns to the menu.
				m.fixPlugin = m.fixPromptPlugin
				m.fixVendor = m.installFixVendor
				m.nav = []screen{scrMain, scrFixChoose}
				return m, m.enterCmd()
			}
			// Auto apply: apply the recommended fixes without showing the page,
			// then land on the SAME success prompt every other ending does, so
			// the last thing on screen is the install log either way. It used to
			// fall back to a toast, which meant "See log" was reachable on one
			// path and not on the others.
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
			// Tab on a format folder checks every untracked plugin under
			// it; Tab on a plugin row toggles just that one.
			if strings.HasPrefix(tg.Value, "orphan-folder:") {
				toggleOrphanFolder(m.orphanCache, tg.Value, m.orphanChecked)
			} else {
				m.orphanChecked[tg.Value] = !m.orphanChecked[tg.Value]
			}
			m.rebuildOrphanPicker()
			return m, nil
		}
		if fm, ok := msg.(tuikit.TreeFoldMsg); ok {
			// Kit-owned ←/→ fold, same as Uninstall: repaint and land.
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
			// Confirm BEFORE tracking: Enter names the batch, and
			// everything not in it stays exactly as it was.
			m.orphanTargets = targets
			// "The rest stays untracked" is only true when there IS a rest:
			// saying otherwise when the whole list is ticked reads as a bug report.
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
			// Yes leaves the untracked screen IMMEDIATELY for the main menu.
			// It used to stay on the list while the backend ran, so a batch
			// that took 15 seconds left the user walking a stale orphan list.
			m.nav = []screen{scrMain}
			// The orphan rows must not follow us to the main menu (the kit
			// renders m.picker as-is), so rebuild it for the new top.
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
			// Declined: nothing changed, so just pop — no refetch. Reusing
			// enterCmd here set loading=true on a menu whose rows were
			// already drawn, flashing one "loading…" frame with the whole
			// layout sitting lower until the status landed.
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
			// Esc: cancel the install AND pop back to settings immediately.
			if !m.runner.Done() {
				m.runner.Cancel()
			}
			m.pop()
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "enter" || km.String() == "l") {
			// Enter only continues once done.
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
			// Esc cancels the reporting run and heads to the main menu.
			// The plugins-folder decision was already persisted at the top
			// of wizard-finish, so cancelling here only skips the readout.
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
		// This runner REPLACED its confirm screen, so backing out returns to
		// the VST menu one level up — not to the main menu.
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

	case scrUninstalling, scrInstalling, scrMoving, scrPluginsRootMigrating:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			_ = done
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q") {
			// Esc: cancel AND pop back to main immediately.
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

// requestPluginHandlerChange parks a target handler mode and shows the
// global-rules confirmation instead of switching immediately. Changing the
// handler rewrites the GLOBAL Hyprland window rules for every wine plugin
// editor, it only affects plugin windows created after the reload, and a
// per-plugin fix overrides it — broad enough that it must be confirmed.
// Only a Yes applies the mode; No/Esc keeps the current value.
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

// handleAudioSettingsChoice is the Enter path for the unified Settings
// screen: it runs the exact actions the pre-pending code did, unchanged.
func (m model) handleAudioSettingsChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "switch_file_picker":
		if m.status.FilePicker == "superfile" {
			// Turning it off is always safe -- no install to undo.
			return m, setFilePickerAndRefetch("default")
		}
		if m.status.SuperfileInstalled {
			return m, setFilePickerAndRefetch("superfile")
		}
		m.push(scrSuperfileInstallConfirm)
		return m, m.enterCmd()
	case "toggle_auto_fix":
		// Each switch is written on its own and the PAIR is read back, so the
		// row shows what the file now says rather than what we asked for — the
		// two are independent settings and must not drift together.
		return m, setFixPrefCmd("AUTO_FIX", !m.status.AutoFixOn)
	case "toggle_auto_gui_input":
		// Off means NOTHING is applied automatically — including this one, which
		// is the whole point of having the switch.
		return m, setFixPrefCmd("AUTO_GUI_INPUT", !m.status.AutoGuiInput)
	case "toggle_fix_prompt":
		return m, setFixPrefCmd("FIX_PROMPT", !m.status.FixPromptOn)
	case "adopt_plugins":
		// "Track the plugins already installed" — the one-shot answer to a
		// machine that already had plugins before the manager did. It does the
		// WHOLE set in a single pass, which is the only shape a person can act
		// on: the orphan screen asked for a tick per FILE, so a suite installed
		// outside the manager came back on EVERY launch, 50 rows for 23
		// plugins. After this the log knows the machine and the sweep at
		// startup has nothing left to reconcile.
		m.loading = true
		return m, adoptPluginsCmd()
	case "rescan":
		// The sweep takes seconds (wine-prefix indexing on every backend
		// run) and used to show nothing at all while it did — a static
		// screen that read as hung. Now: the cursor turns into a spinner
		// on the row, a toast says what is happening, and Esc cancels
		// (staying right here in Settings).
		m.scanGen++
		m.scanBusy = true
		m.scanFrame = 0
		m.picker = m.picker.SetBusyGlyph(tuikit.BusyFrames[0])
		m.toast, _ = m.toast.SetWarn("scanning for untracked plugins… (esc/h/q : cancel)")
		return m, tea.Batch(rescanCmd(m.scanGen), scanTickCmd())
	case "pick_plugins_root":
		m.loading = true
		return m, pickFolderCmd("pick-plugins-root", "Plugins folder", m.status.PluginsRoot)
	case "pick_downloads_dir":
		m.loading = true
		return m, pickFolderCmd("pick-downloads-dir", "Default plugin installation file directory", m.status.DownloadsDir)
	case "pick_default_prefix":
		// Always a LIST of existing prefixes, never a folder browser: a folder
		// picker invites pointing this at any directory on disk, and a plain
		// directory is not a wine prefix. Creation is deliberately absent — the
		// install flow creates prefixes, this only selects one.
		m.push(scrPrefixPrefPick)
		return m, m.enterCmd()
	case "toggle_wine_runtime":
		rt := ""
		if o, err := runQuick("get-wine-runtime"); err == nil {
			var v struct {
				Runtime string `json:"runtime"`
			}
			_ = json.Unmarshal(bytes.TrimSpace(o), &v)
			rt = v.Runtime
		}
		next := "ableton"
		if rt == "ableton" {
			next = "system"
		}
		_, _ = runQuick("set-wine-runtime", next)
		return m, m.enterCmd()
	case "toggle_plugin_handler":
		// Flips classic ⇄ hyprland (the plugin editor window manager:
		// "classic" = floating decorated windows, the shape that actually
		// receives interaction on this compositor; "hyprland" = plain
		// toplevels). Broad/global — confirm before applying.
		return m, m.requestPluginHandlerChange(togglePluginHandlerTarget(m.status.PluginWinHandler))
	case "cleanup":
		// The row lives here too (settings screen); mirror the main-menu
		// confirm-then-run flow.
		m.confirm = tuikit.NewConfirm(
			"Clean up all plugin log/file inconsistencies?\n\nNon-destructive: missing plugins are kept in the log, untracked files on disk are registered into the log, and dangling menu entries are removed. Nothing is deleted — no real file or log entry is ever removed here.",
			"No", "Yes")
		m.push(scrCleanupConfirm)
		return m, nil
	case "empty_quarantine":
		// Permanently delete everything parked by past uninstalls — the
		// one case where the manager really deletes files, so an explicit
		// double confirmation spells out that this cannot be undone.
		// The row is normally greyed out and unreachable when the quarantine
		// is empty; this guard covers the remaining paths into it (a stale
		// status, an action chosen from a search) and answers with the
		// "nothing to delete" message instead of a confirmation that would
		// delete nothing.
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

// handleMainChoice -- Plugin list/Install/Uninstall/Launch are common to
// both plugin universes and live directly on the first menu; "install"
// auto-detects the picked file's kind (isWineInstaller in model.go) and
// routes to whichever install flow applies.
func (m model) handleMainChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "list":
		m.push(scrPluginList)
		return m, m.enterCmd()
	case "install":
		if m.status.FilePicker == "superfile" && m.status.SuperfileInstalled {
			// The transient screen here too. It was pushed only on the bash
			// picker path, so with Superfile the main menu was still the screen
			// on top while the embedded file manager ran — and the frame it drew
			// coming back was the home screen, which is the flash that survived
			// the first fix.
			return m, pickFileViaSuperfileEmbedded(m.status.DownloadsDir)
		}
		// NOTHING is pushed and nothing is marked loading.
		//
		// Both were tried and both flash. Marking the main menu as loading drew
		// one frame of the home screen with its options replaced by "loading…";
		// pushing a transient screen drew one frame of THAT instead. The main
		// menu left exactly as it was renders no flash at all, and the embedded
		// file manager suspends the renderer for its whole duration anyway.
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

// handleVstMenuChoice -- "Windows VST Plugins (Wine)" is Wine/yabridge-specific
// leftovers only: prefix management, executable visibility, and the two
// Hide filters (flat toggle items, no further settings sub-page).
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
	case "open_prefix":
		p := defaultPrefixFor(m.status)
		if out, err := runQuick("open-folder", p); err == nil && len(bytes.TrimSpace(out)) > 0 {
			m.toast, _ = m.toast.SetOK("opened " + baseName(p))
		} else {
			m.toast, _ = m.toast.SetErr("could not open " + p)
		}
		return m, nil
	case "toggle_hide_vst2":
		return m, toggleHideVst2AndRefetch()
	case "toggle_hide_32bit":
		return m, toggleHide32BitAndRefetch()
	}
	return m, nil
}

// wineRuntimeLabel resolves the current APM wine runtime choice and builds
// the Settings row: the ABLETON runtime is RECOMMENDED (its wine-d2d1-nspa
// build implements Windows DirectComposition, which stock wine-staging
// lacks — serum-style VST3 editors crash there).
func wineRuntimeLabel() string {
	out, err := runQuick("get-wine-runtime")
	if err != nil || len(bytes.TrimSpace(out)) == 0 {
		return "ableton (recommended)"
	}
	var v struct {
		Runtime string `json:"runtime"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &v); err != nil {
		return "ableton (recommended)"
	}
	if v.Runtime == "system" {
		return "system wine-staging"
	}
	return "ableton (recommended)"
}

// knownPluginInstaller reports whether the picked installer matches a plugin
// whose tests are RECORDED (the registry in PLUGIN-TESTS.md — serum 2, the
// sonible/smart chain ranges, crispy tuner…); recommended_prefix comes from
// the same table.
func knownPluginInstaller(path string) bool {
	out, err := runQuick("is-known-plugin", path)
	return err == nil && len(bytes.TrimSpace(out)) > 0
}

type recommendedPrefixMsg struct {
	prefix string
	err    error
}
