package tuikit

import (
	"strings"
	"testing"
)

func TestErrorRecapCountsAndPointsAtLines(t *testing.T) {
	log := "ok install\n" +
		"error: target not found: foo\n" +
		"\x1b[31m ✗\x1b[0m AUR build failed\n" +
		"still fine\n" +
		"panic: broken\n"

	body, n, recapAt := withErrorRecap(log)
	if n != 3 {
		t.Fatalf("errors = %d, want 3:\n%s", n, body)
	}
	if recapAt != 6 { // 5 log lines, one blank, then the rule
		t.Errorf("recapAt = %d, want 6", recapAt)
	}
	for _, want := range []string{"3 error lines", "line 2  error: target not found: foo", "line 3  ✗ AUR build failed", "line 5  panic: broken"} {
		if !strings.Contains(body, want) {
			t.Errorf("recap misses %q:\n%s", want, body)
		}
	}
	recap := body[strings.Index(body, infoRuleMarker):]
	if strings.Contains(recap, "\x1b[") {
		t.Errorf("recap kept the log's own ANSI codes:\n%q", recap)
	}
	if !strings.HasPrefix(body, "ok install\n") {
		t.Errorf("log body was rewritten, not appended to:\n%q", body)
	}
}

func TestErrorRecapLeavesCleanLogAlone(t *testing.T) {
	for _, log := range []string{
		"all good\nfinished\n",
		"12 passed, 0 failed\nno errors detected\nerrors: 0\n",
	} {
		body, n, recapAt := withErrorRecap(log)
		if n != 0 || recapAt != 0 || body != log {
			t.Errorf("clean log changed (n=%d, recapAt=%d):\n%q", n, recapAt, body)
		}
	}
}

func TestErrorRecapCapsTheList(t *testing.T) {
	log := strings.Repeat("error: boom\n", logRecapMaxLines+5)
	body, n, _ := withErrorRecap(log)
	if n != logRecapMaxLines+5 {
		t.Fatalf("errors = %d, want %d", n, logRecapMaxLines+5)
	}
	if !strings.Contains(body, "… and 5 more") {
		t.Errorf("cap note missing:\n%s", body)
	}
}

func TestErrorRecapKeepsAnErrorThatStartsWithZero(t *testing.T) {
	body, n, _ := withErrorRecap("error: 0 files copied\n")
	if n != 1 || !strings.Contains(body, "line 1  error: 0 files copied") {
		t.Errorf("a real error mentioning 0 was filtered out (n=%d):\n%s", n, body)
	}
}

func TestNewLogInfoStartsOnTheRecap(t *testing.T) {
	var b strings.Builder
	for i := 0; i < 80; i++ {
		b.WriteString("noise line\n")
	}
	b.WriteString("error: the one that matters\n")

	i := NewLogInfo(b.String()).SetSize(80, 20).ScrollToRecap()
	if i.viewport.YOffset == 0 {
		t.Error("error log opened at the top; the recap at the end stayed hidden")
	}
	if i.viewport.YOffset > i.recapY || i.recapY-i.viewport.YOffset >= i.viewport.Height {
		t.Errorf("recap at display line %d is outside the view starting at %d (height %d)",
			i.recapY, i.viewport.YOffset, i.viewport.Height)
	}
	if !strings.Contains(i.text, "1 error line") {
		t.Errorf("recap not in the rendered body:\n%s", i.text)
	}

	clean := NewLogInfo(strings.Repeat("noise\n", 80)).SetSize(80, 20).ScrollToRecap()
	if clean.viewport.YOffset != 0 {
		t.Error("clean log should still open at the top")
	}
}
