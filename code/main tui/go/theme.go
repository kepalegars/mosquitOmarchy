package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	key "github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"

	tuikit "mosquitomarchy.local/tui-kit"
)

type ThemeRec struct {
	Name    string `json:"name"`
	Current bool   `json:"current"`
	Stock   bool   `json:"stock"` // true for stock symlinks
}

type ThemeImageRec struct {
	File     string `json:"file"`     // "Rarity.jpg"
	Name     string `json:"name"`     // "Rarity"  (file name, no extension)
	Proposed string `json:"proposed"` // "Rarity"  (default theme name offered)
}

type themeImagesMsg struct {
	dir  string
	rows []ThemeImageRec
	err  error
}

type themeCreateMsg struct {
	name string
	log  string
	err  error
}

func fetchThemeImagesCmd(dir string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("theme-images", dir)
		if err != nil {
			return themeImagesMsg{dir: dir, err: err}
		}
		var rows []ThemeImageRec
		for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
			if strings.TrimSpace(line) == "" {
				continue
			}
			var r ThemeImageRec
			if err := json.Unmarshal([]byte(line), &r); err != nil {
				continue
			}
			rows = append(rows, r)
		}
		return themeImagesMsg{dir: dir, rows: rows}
	}
}

func themeCreateCmd(dir, image, name string, apply bool) tea.Cmd {
	return func() tea.Msg {
		args := []string{"theme-create", dir, image, name}
		if apply {
			args = append(args, "apply")
		}
		if _, err := runQuick(args...); err != nil {
			return themeCreateMsg{name: name, log: defaultThemeLog(), err: err}
		}
		return themeCreateMsg{name: name, log: defaultThemeLog()}
	}
}

func (m model) themeImagesArrived(msg themeImagesMsg) model {
	m.themeImagesFetched = true
	if msg.err != nil {
		m.themeImages = nil
		m.toast, _ = m.toast.SetWarn("could not read the folder: " + msg.err.Error())
	} else {
		m.themeImages = msg.rows
	}
	m.themeImagePicker = m.rebuildThemeImagePicker()
	return m
}

func themeApplyCmd(name string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("theme-apply", name); err != nil {
			return themeCreateMsg{name: name, err: err}
		}
		return themeCreateMsg{name: name}
	}
}

func defaultThemeLog() string {
	return filepath.Join(os.Getenv("HOME"), ".local/state/mosquitomarchy/theme-create.log")
}

func defaultThemeDir() string {
	if p := storedThemeDefaultDir(); p != "" {
		if st, err := os.Stat(p); err == nil && st.IsDir() {
			return p
		}
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Pictures/Wallpapers")
}

func storedThemeDefaultDir() string {
	out, err := runQuick("theme-default-dir", "get")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func ensureDefaultThemeDir() string {
	def := defaultThemeDir()
	if _, err := os.Stat(def); err != nil {
		_ = os.MkdirAll(def, 0o755)
	}
	return def
}

func ellipsizeMiddle(s string, w int) string {
	if w <= 0 {
		return ""
	}
	if lipgloss.Width(s) <= w {
		return s
	}
	keep := w - 1 // the ellipsis itself
	if keep < 3 {
		return "…"
	}
	head := keep/2 + keep%2 // one extra column on the head: paths are read left-to-right
	tail := keep - head
	r := []rune(s)
	var headPart, tailPart strings.Builder
	used := 0
	for _, c := range r {
		cw := lipgloss.Width(string(c))
		if used+cw > head {
			break
		}
		headPart.WriteRune(c)
		used += cw
	}
	used = 0
	for i := len(r) - 1; i >= 0; i-- {
		cw := lipgloss.Width(string(r[i]))
		if used+cw > tail {
			break
		}
		tailPart.WriteRune(r[i])
		used += cw
	}
	tailRunes := []rune(tailPart.String())
	for i, j := 0, len(tailRunes)-1; i < j; i, j = i+1, j-1 {
		tailRunes[i], tailRunes[j] = tailRunes[j], tailRunes[i]
	}
	return headPart.String() + "…" + string(tailRunes)
}

func (m model) rebuildThemeFolderPicker() navPicker {
	def := defaultThemeDir()
	items := []tuikit.PickerItem{
		{Display: "Select image", Value: "__pick__"},
	}
	if m.themeDir != "" {
		if st, err := os.Stat(m.themeDir); err == nil && st.IsDir() {
			items = append(items, tuikit.PickerItem{
				Display: "Make this the default folder: " + baseName2(m.themeDir),
				Value:   "__setdefault__",
				Sub:     "this session looks in " + ellipsizeMiddle(m.themeDir, m.contentWidth()-10),
			})
		}
	}
	items = append(items,
		tuikit.PickerItem{Display: "Back", Value: "back"},
	)
	h := "Create a theme from an image"
	if def != "" {
		h += " (looks in " + baseName2(def) + ")"
	}
	return newNavPicker(h, items).SetSize(m.contentSize()).carrySearch(m.themeFolderPicker)
}

func baseName2(p string) string {
	if i := strings.LastIndexByte(p, '/'); i >= 0 && i+1 < len(p) {
		return p[i+1:]
	}
	return p
}

func (m model) rebuildThemeImagePicker() navPicker {
	if len(m.themeImages) == 0 && m.themeImagesFetched {
		return newNavPicker(
			fmt.Sprintf("No .png/.jpg/.jpeg/.webp in %s — pick another folder", m.themeDir),
			[]tuikit.PickerItem{
				{Display: "Choose another folder", Value: "__refolder__"},
				{Display: "Back", Value: "back"},
			}).SetSize(m.contentSize()).carrySearch(m.themeImagePicker)
	}
	items := []tuikit.PickerItem{}
	for _, r := range m.themeImages {
		items = append(items, tuikit.PickerItem{Display: r.File, Value: r.File, Sub: "theme name: " + r.Proposed})
	}
	items = append(items, tuikit.PickerItem{Display: "Choose another folder", Value: "__refolder__"})
	return newNavPicker(
		fmt.Sprintf("Create a theme — which image? (%d in %s)", len(m.themeImages), m.themeDir),
		items).SetSize(m.contentSize()).carrySearch(m.themeImagePicker)
}

func (m model) rebuildThemeDone() navPicker {
	title := fmt.Sprintf("Theme '%s' created — not applied", m.themeCreated)
	if !m.workStart.IsZero() {
		title = fmt.Sprintf("Theme '%s' created in %s — not applied", m.themeCreated, formatElapsed(m.workElapsed()))
	}
	return newNavPicker(
		title,
		[]tuikit.PickerItem{
			{Display: "See log", Value: "log", Sub: "what the generator did"},
			{Display: "Back", Value: "ok", Sub: "back to the menu"},
			{Display: "Apply theme", Value: "apply", Sub: "repaints the desktop: wallpaper, bar, icons, terminal, GTK…"},
		}).SetSize(m.contentSize()).carrySearch(m.themeDonePicker)
}

func (m *model) themeAskName(proposed, fallback string) tea.Cmd {
	if proposed == "" {
		proposed = fallback
	}
	if proposed == "" {
		proposed = "my-theme"
	}
	m.themeInput = tuikit.NewTextInput("Theme name:", proposed)
	m.themeInputStep = 1
	m.push(scrThemeName)
	return m.themeInput.Init()
}

func (m model) themePicked(from screen, res tuikit.PickerResultMsg) (model, tea.Cmd) {
	switch res.Value {
	case "back":
		m.pop()
		return m, nil
	case "__type__":
		m.themeInput = tuikit.NewTextInput("Folder to look for images in:", "")
		m.themeInputStep = 0
		m.push(scrThemeInput)
		return m, m.themeInput.Init()
	case "__refolder__":
		m.pop() // back out of the image list…
		m.themeDir = ""
		m.themeImages = nil
		m.themeImagesFetched = false
		m.themeFolderPicker = m.rebuildThemeFolderPicker()
		return m, nil
	case "__pick__":
		return m, pickThemeImageCmd()
	case "__setdefault__":
		if m.themeDir != "" {
			if st, err := os.Stat(m.themeDir); err == nil && st.IsDir() {
				return m, setThemeDefaultDirCmd(m.themeDir)
			}
		}
		m.toast, _ = m.toast.SetWarn("choose a folder first, then set it as the default")
		return m, nil
	case "create":
		m.pendingAction = "theme-create"
		m.pendingMsg = fmt.Sprintf(
			"Create the theme '%s' from %s?\n\nFolder: %s",
			m.themePendingName, m.themeImage, m.themeDir)
		m.pendingNo = "Cancel"
		m.pendingYes = "Create"
		m.push(scrConfirm)
		m.confirm = tuikit.NewConfirm(m.pendingMsg, m.pendingNo, m.pendingYes)
		return m, nil
	case "log":
		body, err := os.ReadFile(m.themeLog)
		if err != nil {
			m.toast, _ = m.toast.SetWarn("could not read the log: " + err.Error())
			return m, nil
		}
		if len(body) == 0 {
			body = []byte("(the log is empty)")
		}
		m.info = tuikit.NewLogInfo(string(body)).SetSize(m.contentSize()).ScrollToRecap()
		m.nav = []screen{scrMain, scrInfo}
		return m, nil
	case "ok":
		m.resetThemeFlow()
		m.pop()
		return m, nil
	case "apply":
		name := m.themeCreated
		m.resetThemeFlow()
		m.nav = []screen{scrMain}
		m.themeApplyName = name
		return m.startWorking("Applying the theme",
			workingArgs("theme-apply", []string{name})...)
	}

	if from == scrThemeImage && res.Value != "" {
		for _, r := range m.themeImages {
			if r.File == res.Value {
				m.themeImage = r.File
				cmd := m.themeAskName(r.Proposed, r.Name)
				return m, cmd
			}
		}
	}
	return m, nil
}

func (m model) themeInputDone(v string) (model, tea.Cmd) {
	raw := strings.TrimSpace(v)
	m.pop()
	if raw == "" {
		m.toast, _ = m.toast.SetWarn("no folder given")
		return m, nil
	}
	path := strings.Trim(raw, `"'`)
	if strings.HasPrefix(path, "~/") {
		path = filepath.Join(os.Getenv("HOME"), path[2:])
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		m.toast, _ = m.toast.SetWarn(err.Error())
		return m, nil
	}
	if st, err := os.Stat(abs); err != nil || !st.IsDir() {
		m.toast, _ = m.toast.SetWarn(fmt.Sprintf("not a folder: %s", abs))
		return m, nil
	}
	return m.startThemeImages(abs)
}

func (m model) startThemeImages(dir string) (model, tea.Cmd) {
	m.themeDir = dir
	m.themeImages = nil
	m.themeImagesFetched = false
	m.themeImagePicker = newNavPicker("Reading folder…",
		[]tuikit.PickerItem{{Display: "reading…", Value: "", Disabled: true}}).SetSize(m.contentSize())
	m.push(scrThemeImage)
	return m, fetchThemeImagesCmd(dir)
}

func (m *model) resetThemeFlow() {
	m.themeDir = ""
	m.themeImages = nil
	m.themeImagesFetched = false
	m.themeImage = ""
	m.themeCreated = ""
	m.themeLog = ""
	m.themeInput = tuikit.TextInput{}
}

var errNoImage = errors.New("no image selected")

func pickThemeImageCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("theme-pick", "file")
		if err != nil {
			return themePickErrMsg{err: err}
		}
		p := strings.TrimSpace(string(out))
		if p == "" {
			return themeImagePickedMsg{} // cancelled
		}
		abs, aerr := filepath.Abs(p)
		if aerr != nil {
			abs = p
		}
		return themeImagePickedMsg{path: abs, dir: filepath.Dir(abs)}
	}
}

func pickThemeFolderCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("theme-pick", "folder")
		if err != nil {
			return themePickErrMsg{err: err}
		}
		p := strings.TrimSpace(string(out))
		if p == "" {
			return themeFolderPickedMsg{}
		}
		abs, aerr := filepath.Abs(p)
		if aerr != nil {
			abs = p
		}
		return themeFolderPickedMsg{path: abs}
	}
}

type themeImagePickedMsg struct {
	path string
	dir  string
}

type themeFolderPickedMsg struct{ path string }

func setThemeDefaultDirCmd(dir string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("theme-default-dir", "set", dir); err != nil {
			return themePickErrMsg{err: err}
		}
		return toastThemeMsg{text: "default folder set: " + dir}
	}
}

type themePickErrMsg struct{ err error }

type toastThemeMsg struct{ text string }

func stripImageExt(s string) string {
	if i := strings.LastIndexByte(s, '.'); i > 0 {
		return s[:i]
	}
	return s
}

type themeListMsg struct {
	themes []ThemeRec
	err    error
}

type themeStockMsg struct {
	present map[string]bool
	err     error
}

func fetchThemeList() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("theme-list")
		if err != nil {
			return themeListMsg{err: err}
		}
		rows, err := decodeJSONLines[ThemeRec](out)
		return themeListMsg{themes: rows, err: err}
	}
}

func fetchThemeListAny() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("theme-list-any")
		if err != nil {
			return themeListMsg{err: err}
		}
		rows, err := decodeJSONLines[ThemeRec](out)
		return themeListMsg{themes: rows, err: err}
	}
}

func (m model) rebuildThemeUninstall() navPicker {
	items := make([]tuikit.PickerItem, 0, len(m.themeList)+1)
	for _, t := range m.themeList {
		mark := "○"
		if m.themeChecked[t.Name] {
			mark = "●"
		}
		if t.Stock {
			mark = "⧉" // distinct marker for stock symlinks
		}
		items = append(items, tuikit.PickerItem{Display: mark + " " + t.Name, Value: t.Name})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	stockCount := 0
	for _, t := range m.themeList {
		if t.Stock {
			stockCount++
		}
	}
	h := "Uninstall which themes? (Tab ticks, Enter/l removes the ticked ones)"
	if len(m.themeList) == 0 {
		h = "No themes to uninstall"
	} else if stockCount > 0 {
		h += fmt.Sprintf("  — %d stock theme(s) included (⧉)", stockCount)
	}
	return newNavPicker(h, items).SetSize(m.contentSize()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "toggle")),
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "remove")),
		).
		carrySearch(m.themeUninstallPicker)
}

func (m model) rebuildThemeRestore() navPicker {
	names := make([]string, 0, len(m.themeStock))
	for n := range m.themeStock {
		names = append(names, n)
	}
	sort.Strings(names)
	items := make([]tuikit.PickerItem, 0, len(names)+1)
	missing := 0
	for _, n := range names {
		mark := "✓"
		if !m.themeStock[n] {
			mark = "○"
			missing++
		}
		items = append(items, tuikit.PickerItem{Display: mark + " " + n, Value: n})
	}
	items = append(items, tuikit.PickerItem{Display: "Back", Value: "back"})
	h := fmt.Sprintf("Stock Omarchy themes — ✓ means already on this machine (%d missing)", missing)
	return newNavPicker(h, items).SetSize(m.contentSize()).carrySearch(m.themeRestorePicker)
}

type themeRemoveDoneMsg struct{ n int }

func (m *model) toggleThemeTick(name string) {
	if m.themeChecked == nil {
		m.themeChecked = map[string]bool{}
	}
	for _, t := range m.themeList {
		if t.Name == name && t.Current {
			m.toast, _ = m.toast.SetWarn("'" + name + "' is the applied theme — switch to another one first")
			return
		}
	}
	if m.themeChecked[name] {
		delete(m.themeChecked, name)
	} else {
		m.themeChecked[name] = true
	}
}
