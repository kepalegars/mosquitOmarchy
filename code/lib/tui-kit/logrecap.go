package tuikit

import (
	"fmt"
	"regexp"
	"strings"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

// logErrorRe matches the ways the scripts and the tools they wrap report a
// failure: the scripts' own red ✗ (err() in common.bash), and the usual words.
// Case-insensitive because pacman says "error:", Go says "panic:" and the
// scripts say "failed".
var logErrorRe = regexp.MustCompile(`(?i)(✗|✘|\b(error|erreur|failed|failure|fatal|panic|traceback|exception)\b)`)

// logNotErrorRe filters the lines that name an error only to say there was
// none: "0 failed", "no errors", "errors: 0", "12 passed, 0 failed".
var logNotErrorRe = regexp.MustCompile(`(?i)\b(no|zero|0)\s+(errors?|failures?|failed)\b|\b(errors|failures)\s*[:=]\s*0\b|\bfailed\s*[:=]\s*0\b`)

// Bounds for the recap: a wall of repeated errors would push the recap itself
// into "scroll to find it" territory, which is the problem it exists to fix.
const (
	logRecapMaxLines = 30
	logRecapMaxRunes = 110
)

// NewLogInfo opens a captured log. When the log holds errors it appends a red
// recap at the END -- count, then each error line with its original line
// number. Chain ScrollToRecap after SetSize so "See log" lands on that recap
// instead of the top of thousands of lines; a clean log is left untouched and
// still opens at the start.
func NewLogInfo(log string) Info {
	body, errs, recapAt := withErrorRecap(log)
	i := NewInfo(body)
	if errs > 0 {
		i.recapAt = recapAt
	}
	return i
}

// ScrollToRecap jumps to the recap at the end when NewLogInfo found errors.
// No-op otherwise, so a clean log keeps opening at its start.
func (i Info) ScrollToRecap() Info {
	if i.recapAt > 0 {
		i.viewport.SetYOffset(i.recapY)
	}
	return i
}

// withErrorRecap returns the log with its recap appended, the number of error
// lines found (0 means the log was returned untouched), and the raw line index
// of the recap's rule.
func withErrorRecap(log string) (string, int, int) {
	lines := strings.Split(strings.TrimRight(log, "\n"), "\n")
	var hits []string
	total := 0
	for n, line := range lines {
		plain := strings.TrimSpace(ansi.Strip(line))
		if plain == "" || !logErrorRe.MatchString(plain) || logNotErrorRe.MatchString(plain) {
			continue
		}
		total++
		if len(hits) < logRecapMaxLines {
			hits = append(hits, fmt.Sprintf("line %d  %s", n+1, clipRunes(plain, logRecapMaxRunes)))
		}
	}
	if total == 0 {
		return log, 0, 0
	}

	red := lipgloss.NewStyle().Foreground(ColorRed)
	var b strings.Builder
	b.WriteString(strings.TrimRight(log, "\n"))
	b.WriteString("\n\n")
	recapAt := len(lines) + 1 // the blank line, then the rule
	b.WriteString(infoRuleMarker + "\n")
	b.WriteString(red.Bold(true).Render(fmt.Sprintf("%d error line%s in %d log line%s",
		total, plural(total), len(lines), plural(len(lines)))))
	b.WriteString("\n")
	for _, hit := range hits {
		b.WriteString(red.Render(hit))
		b.WriteString("\n")
	}
	if total > len(hits) {
		b.WriteString(red.Render(fmt.Sprintf("… and %d more, above", total-len(hits))))
		b.WriteString("\n")
	}
	return strings.TrimRight(b.String(), "\n"), total, recapAt
}

func plural(n int) string {
	if n == 1 {
		return ""
	}
	return "s"
}

// clipRunes shortens a recap line to roughly one screen row; the full line is
// still in the log just above it.
func clipRunes(s string, max int) string {
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	return string(r[:max-1]) + "…"
}
