package tuikit

import (
	"strings"

	"github.com/charmbracelet/lipgloss"
)

var mosquitoBoxArt = strings.Join([]string{
	"███╗   ███╗ ██████╗ ███████╗ ██████╗ ██╗   ██╗██╗████████╗ ██████╗ ",
	"████╗ ████║██╔═══██╗██╔════╝██╔═══██╗██║   ██║██║╚══██╔══╝██╔═══██╗",
	"██╔████╔██║██║   ██║███████╗██║   ██║██║   ██║██║   ██║   ██║   ██║",
	"██║╚██╔╝██║██║   ██║╚════██║██║▄▄ ██║██║   ██║██║   ██║   ██║   ██║",
	"██║ ╚═╝ ██║╚██████╔╝███████║╚██████╔╝╚██████╔╝██║   ██║   ╚██████╔╝",
	"╚═╝     ╚═╝ ╚═════╝ ╚══════╝ ╚══▀▀═╝  ╚═════╝ ╚═╝   ╚═╝    ╚═════╝ ",
}, "\n")

var mosquitOmarchyBoxArt = strings.Join([]string{
	`███╗   ███╗ ██████╗ ███████╗ ██████╗ ██╗   ██╗██╗████████╗ ██████╗ ███╗   ███╗ █████╗ ██████╗  ██████╗██╗  ██╗██╗   ██╗`,
	`████╗ ████║██╔═══██╗██╔════╝██╔═══██╗██║   ██║██║╚══██╔══╝██╔═══██╗████╗ ████║██╔══██╗██╔══██╗██╔════╝██║  ██║╚██╗ ██╔╝`,
	`██╔████╔██║██║   ██║███████╗██║   ██║██║   ██║██║   ██║   ██║   ██║██╔████╔██║███████║██████╔╝██║     ███████║ ╚████╔╝ `,
	`██║╚██╔╝██║██║   ██║╚════██║██║▄▄ ██║██║   ██║██║   ██║   ██║   ██║██║╚██╔╝██║██╔══██║██╔══██╗██║     ██╔══██║  ╚██╔╝  `,
	`██║ ╚═╝ ██║╚██████╔╝███████║╚██████╔╝╚██████╔╝██║   ██║   ╚██████╔╝██║ ╚═╝ ██║██║  ██║██║  ██║╚██████╗██║  ██║   ██║   `,
	`╚═╝     ╚═╝ ╚═════╝ ╚══════╝ ╚══▀▀═╝  ╚═════╝ ╚═╝   ╚═╝    ╚═════╝ ╚═╝     ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝╚═╝  ╚═╝   ╚═╝   `,
}, "\n")

var subtitleArt = map[string]string{
	"audio plugin manager": strings.Join([]string{
		"              _ _            _           _                                          ",
		" __ _ _  _ __| (_)___   _ __| |_  _ __ _(_)_ _    _ __  __ _ _ _  __ _ __ _ ___ _ _ ",
		`/ _` + "`" + ` | || / _` + "`" + ` | / _ \ | '_ \ | || / _` + "`" + ` | | ' \  | '  \/ _` + "`" + ` | ' \/ _` + "`" + ` / _` + "`" + ` / -_) '_|`,
		`\__,_|\_,_\__,_|_\___/ | .__/_|\_,_\__, |_|_||_| |_|_|_\__,_|_||_\__,_\__, \___|_|  `,
		"                       |_|         |___/                              |___/         ",
	}, "\n"),
	"vst manager": strings.Join([]string{
		"        _                                       ",
		"__ ____| |_   _ __  __ _ _ _  __ _ __ _ ___ _ _ ",
		`\ V (_-<  _| | '  \/ _` + "`" + ` | ' \/ _` + "`" + ` / _` + "`" + ` / -_) '_|`,
		` \_//__/\__| |_|_|_\__,_|_||_\__,_\__, \___|_|  `,
		"                                  |___/         ",
	}, "\n"),
	"move manager": strings.Join([]string{
		"                                                       ",
		" _ __  _____ _____   _ __  __ _ _ _  __ _ __ _ ___ _ _ ",
		`| '  \/ _ \ V / -_) | '  \/ _` + "`" + ` | ' \/ _` + "`" + ` / _` + "`" + ` / -_) '_|`,
		"|_|_|_\\___/\\_/\\___| |_|_|_\\__,_|_||_\\__,_\\__, |\\___|_|  ",
		"                                         |___/         ",
	}, "\n"),
	"live mode manager": strings.Join([]string{
		" _ _                         _                                         ",
		"| (_)_ _____   _ __  ___  __| |___   _ __  __ _ _ _  __ _ __ _ ___ _ _ ",
		`| | \ V / -_) | '  \/ _ \/ _` + "`" + ` / -_) | '  \/ _` + "`" + ` | ' \/ _` + "`" + ` / _` + "`" + ` / -_) '_|`,
		"|_|_|\\_/\\___| |_|_|_\\___/\\__,_\\___| |_|_|_\\__,_|_||_\\__,_\\__, |\\___|_|  ",
		"                                                         |___/         ",
	}, "\n"),
	"jamjamjam": strings.Join([]string{
		"   _             _             _            ",
		"  (_)__ _ _ __  (_)__ _ _ __  (_)__ _ _ __  ",
		`  | / _` + "`" + ` | '  \ | / _` + "`" + ` | '  \ | / _` + "`" + ` | '  \ `,
		" _/ \\__,_|_|_|_|/ \\__,_|_|_|_|/ \\__,_|_|_|_|",
		"|__/          |__/          |__/             ",
	}, "\n"),
	"mixbay": strings.Join([]string{
		`       _     _               `,
		` _ __ (_)_ _| |__  __ _ _  _ `,
		`| '  \| \ \ / '_ \/ _` + "`" + ` | || |`,
		`|_|_|_|_/_\_\_.__/\__,_|\_, |`,
		`                        |__/ `,
	}, "\n"),
	"marchy": strings.Join([]string{
		"                   _        ",
		" _ __  __ _ _ _ __| |_ _  _ ",
		`| '  \/ _` + "`" + ` | '_/ _| ' \ || |`,
		"|_|_|_\\__,_|_| \\__|_||_\\_, |",
		"                       |__/ ",
	}, "\n"),
	"setup": strings.Join([]string{
		`         _             `,
		` ___ ___| |_ _  _ _ __ `,
		`(_-</ -_)  _| || | '_ \`,
		`/__/\___|\__|\_,_| .__/`,
		`                 |_|   `,
	}, "\n"),
}

// subtitleArtTiny is the last fallback when even the Small art would clip.
var subtitleArtTiny = map[string]string{
	"audio plugin manager": "a u d i o   p l u g i n   m a n a g e r",
	"vst manager":          "v s t   m a n a g e r",
	"move manager":         "m o v e   m a n a g e r",
	"live mode manager":    "l i v e   m o d e   m a n a g e r",
	"jamjamjam":            "j a m j a m j a m",
	"mixbay":               "m i x b a y",
	"marchy":               "m a r c h y",
	"setup":                "s e t u p",
}

// accentForeground is the text colour to put on top of the theme's accent fill.
// BestContrastOn ranks black and white by WCAG contrast; a luma threshold here
// used to fail for bare ANSI accents such as "212".
func accentForeground() lipgloss.Color { return BestContrastOn(ColorAccent) }

// BoxedMosquito renders the "mosquito" wordmark in the theme accent with a
// contrasting black or white label, framed by a strip top and bottom.
func BoxedMosquito() string {
	return boxedArt(mosquitoBoxArt)
}

// BoxedMosquitOmarchy renders the full wordmark for the setup TUI.
func BoxedMosquitOmarchy() string {
	return boxedArt(mosquitOmarchyBoxArt)
}

func boxedArt(wordArt string) string {
	fg := accentForeground()
	artLines := strings.Split(wordArt, "\n")
	artW := 0
	for _, l := range artLines {
		if w := lipgloss.Width(l); w > artW {
			artW = w
		}
	}
	frameW := artW + 2
	strip := strings.Repeat(" ", frameW)
	stripStyle := lipgloss.NewStyle().Bold(true).Foreground(fg).Background(ColorAccent)
	stripLine := stripStyle.Render(strip) + "\n"
	art := lipgloss.NewStyle().
		Bold(true).
		Foreground(fg).
		Background(ColorAccent).
		Padding(0, 1).
		Render(wordArt)
	// Top strip + art + bottom strip, no extra trailing blank.
	return stripLine + art + "\n" + stripLine
}

// MosquitoSubtitle renders the module subtitle below the wordmark, falling
// back to tiny art and then plain text when the panel is too narrow.
// maxW <= 0 skips the fit check.
func MosquitoSubtitle(s string, maxW int) string {
	if art, ok := subtitleArt[s]; ok && (maxW <= 0 || artWidth(art) <= maxW) {
		return lipgloss.NewStyle().
			Bold(true).
			Foreground(ColorAccent).
			Render(art)
	}
	if art, ok := subtitleArtTiny[s]; ok && (maxW <= 0 || lipgloss.Width(art) <= maxW) {
		return lipgloss.NewStyle().
			Bold(true).
			Foreground(ColorAccent).
			Render(art)
	}
	return lipgloss.NewStyle().
		Bold(true).
		Foreground(ColorAccent).
		Render(s)
}

// artWidth returns the widest visible line of the given art, used to decide
// whether a small_shadow subtitle still fits the picker's content width.
func artWidth(art string) int {
	w := 0
	for _, l := range strings.Split(art, "\n") {
		if lw := lipgloss.Width(l); lw > w {
			w = lw
		}
	}
	return w
}

// padBlockLines pads every line of an art block to `w` columns so a host
// that centers per line renders the whole block centered (art lines usually
// have unequal natural widths — a figlet word, for instance).
func padBlockLines(block string, w int) string {
	lines := strings.Split(strings.TrimSuffix(block, "\n"), "\n")
	for i, l := range lines {
		if pad := w - lipgloss.Width(l); pad > 0 {
			lines[i] = l + strings.Repeat(" ", pad)
		}
	}
	return strings.Join(lines, "\n")
}

// MosquitoStackedHeader is the stacked-header rule every mosquito TUI uses
// for a boxed SHORT label ("mosquito") plus its own subtitle: the subtitle
// is padded to its own width so the host's per-line centering centers the
// box as ONE block and the subtitle as ONE block — coherent margins at
// every window size, exactly like MosquitOmarchyTitle. No side-by-side
// variant: it could never center coherently.
func MosquitoStackedHeader(box, subText string, maxW int) string {
	sub := MosquitoSubtitle(subText, maxW)
	return box + padBlockLines(sub, artWidth(sub))
}

// MosquitOmarchyTitle renders the mosquitOmarchy banner: the boxed
// "mosquitomarchy" wordmark (ANSI Shadow, the whole word on one line) with
// the "setup" subtitle centered UNDER it. The layout is ALWAYS stacked — a
// side-by-side variant existed for very wide panels but its composed block
// could never be centered coherently (unequal line widths made the host's
// per-line centering drift), so it is gone: the wordmark + subtitle keep
// their relative layout at EVERY window size, centered with coherent
// margins.
func MosquitOmarchyTitle(maxW int) string {
	box := BoxedMosquitOmarchy()
	sub := MosquitoSubtitle("setup", maxW)
	subW := artWidth(sub)
	// Stacked: the boxed wordmark first, the subtitle centered UNDER it.
	// Each block is padded to its own width first, so the host's per-line
	// centering centers the box as ONE block and the subtitle as ONE
	// block — coherent margins, no per-row drift.
	return box + padBlockLines(sub, subW)
}
