package tuikit

import (
	"fmt"
	"regexp"
	"strings"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
)

var logErrorRe = regexp.MustCompile(`(?i)(✗|✘|\b(error|erreur|failed|failure|fatal|panic|traceback|exception)\b)`)

var logNotErrorRe = regexp.MustCompile(`(?i)\b(no|zero|0)\s+(errors?|failures?|failed)\b|\b(errors|failures)\s*[:=]\s*0\b|\bfailed\s*[:=]\s*0\b`)

const (
	logRecapMaxLines = 30
	logRecapMaxRunes = 110
)

func NewLogInfo(log string) Info {
	body, errs, recapAt := withErrorRecap(log)
	i := NewInfo(body)
	if errs > 0 {
		i.recapAt = recapAt
	}
	return i
}

func (i Info) ScrollToRecap() Info {
	if i.recapAt > 0 {
		i.viewport.SetYOffset(i.recapY)
	}
	return i
}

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

func clipRunes(s string, max int) string {
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	return string(r[:max-1]) + "…"
}
