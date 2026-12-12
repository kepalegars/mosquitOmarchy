package tuikit

import (
	"bufio"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

var (
	ColorAccent    lipgloss.Color
	ColorMuted     lipgloss.Color
	ColorDisabled  lipgloss.Color
	ColorHeader    lipgloss.Color
	ColorOK        lipgloss.Color
	ColorWarn      lipgloss.Color
	ColorErr       lipgloss.Color
	ColorRed       lipgloss.Color
	ColorBorder    lipgloss.Color
	ColorGreen     lipgloss.Color
	ColorBlue      lipgloss.Color
	ColorCyan      lipgloss.Color
	ColorYellow    lipgloss.Color
	ColorSubtle    lipgloss.Color
	ColorOnSurface lipgloss.Color

	StyleHeader   lipgloss.Style
	StyleMuted    lipgloss.Style
	StyleDisabled lipgloss.Style
	StyleAccent   lipgloss.Style
	StyleOK       lipgloss.Style
	StyleWarn     lipgloss.Style
	StyleErr      lipgloss.Style
	StyleHelp     lipgloss.Style
	StyleSubtle   lipgloss.Style
	StyleModal    lipgloss.Style
	StyleFrame    lipgloss.Style
)

func init() {
	applyPalette(loadOmarchyPalette())
}

const omarchyThemeColorsPath = ".local/state/omarchy/current/theme/colors.toml"

var omarchyColorLine = regexp.MustCompile(`^([a-z_]+)\s*=\s*"([^"]*)"$`)

func loadOmarchyPalette() map[string]string {
	home, err := os.UserHomeDir()
	if err != nil {
		return nil
	}
	f, err := os.Open(filepath.Join(home, omarchyThemeColorsPath))
	if err != nil {
		return nil
	}
	defer f.Close()
	out := map[string]string{}
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if m := omarchyColorLine.FindStringSubmatch(line); m != nil {
			out[m[1]] = m[2]
		}
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func applyPalette(p map[string]string) {
	pick := func(key, fallback string) lipgloss.Color {
		if v, ok := p[key]; ok && v != "" {
			return lipgloss.Color(v)
		}
		return lipgloss.Color(fallback)
	}
	ColorAccent = pick("accent", "212")
	ColorMuted = pick("muted", "240")
	ColorDisabled = pick("dark_foreground", "238")
	ColorHeader = pick("bright_foreground", "99")
	ColorSubtle = pick("dark_foreground", "245")
	ColorOnSurface = pick("bright_foreground", "252")
	ColorOK = pick("green", "42")
	ColorWarn = pick("yellow", "214")
	ColorErr = pick("orange", "167")
	ColorRed = pick("red", "196")
	ColorBorder = pick("muted", "240")
	ColorGreen = pick("green", "42")
	ColorBlue = pick("blue", "33")
	ColorCyan = pick("cyan", "51")
	ColorYellow = pick("yellow", "214")

	StyleHeader = lipgloss.NewStyle().Foreground(ColorHeader).Bold(true)
	StyleMuted = lipgloss.NewStyle().Foreground(ColorMuted)
	StyleDisabled = lipgloss.NewStyle().Foreground(ColorDisabled)
	StyleAccent = lipgloss.NewStyle().Foreground(ColorAccent).Bold(true)
	StyleOK = lipgloss.NewStyle().Foreground(ColorOK)
	StyleWarn = lipgloss.NewStyle().Foreground(ColorWarn)
	StyleErr = lipgloss.NewStyle().Foreground(ColorErr)
	StyleHelp = lipgloss.NewStyle().Foreground(ColorSubtle)
	StyleSubtle = lipgloss.NewStyle().Foreground(ColorSubtle).Italic(true)
	StyleModal = lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(ColorAccent).Padding(1, 2)
	StyleFrame = lipgloss.NewStyle().Padding(1, 2)
}

type ThemeTickMsg time.Time

const themePollInterval = 2 * time.Second

var lastThemeApply time.Time

func ThemeWatchCmd() tea.Cmd {
	return tea.Tick(frameInterval, func(t time.Time) tea.Msg {
		return ThemeTickMsg(t)
	})
}

func ApplyTheme() {
	now := time.Now()
	if !lastThemeApply.IsZero() && now.Sub(lastThemeApply) < themePollInterval {
		return
	}
	lastThemeApply = now
	applyPalette(loadOmarchyPalette())
}
