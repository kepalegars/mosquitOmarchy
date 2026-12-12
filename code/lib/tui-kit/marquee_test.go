package tuikit

import (
	"strings"
	"testing"
	"time"
)

func TestMarqueeText(t *testing.T) {
	const text = "abcdefghij"
	const width = 5
	base := time.Unix(0, 0)
	period := marqueePause + time.Duration(len(text)+1)*frameInterval

	if got := MarqueeText("abcde", width, base); got != "abcde" {
		t.Fatalf("text that fits = %q, want unchanged", got)
	}
	if got := MarqueeText(text, 0, base); got != "" {
		t.Fatalf("zero width = %q, want empty", got)
	}

	for _, at := range []time.Duration{0, marqueePause - time.Millisecond} {
		if got := MarqueeText(text, width, base.Add(at)); got != "abcde" {
			t.Fatalf("at %v = %q, want the held start", at, got)
		}
	}

	if got := MarqueeText(text, width, base.Add(marqueePause)); got != "bcdef" {
		t.Fatalf("first scroll frame = %q, want bcdef", got)
	}
	if got := MarqueeText(text, width, base.Add(marqueePause+8*frameInterval)); got != "j abc" {
		t.Fatalf("before the last character leaves = %q, want j abc", got)
	}
	if got := MarqueeText(text, width, base.Add(marqueePause+9*frameInterval)); got != " abcd" {
		t.Fatalf("last character left = %q, want one space then the new copy", got)
	}
	if strings.Contains(MarqueeText(text, width, base.Add(marqueePause+9*frameInterval)), "j") {
		t.Fatal("the last character must be gone through the left edge")
	}
	if got := MarqueeText(text, width, base.Add(marqueePause+10*frameInterval)); got != "abcde" {
		t.Fatalf("completed re-entry = %q, want the start again", got)
	}
	if got := MarqueeText(text, width, base.Add(period)); got != "abcde" {
		t.Fatalf("loop = %q, want the start again", got)
	}
	for i := 0; i <= len(text)+1; i++ {
		got := MarqueeText(text, width, base.Add(marqueePause+time.Duration(i)*frameInterval))
		if strings.TrimSpace(got) == "" && width > 1 {
			t.Fatalf("frame %d is blank: %q", i, got)
		}
	}
}

func TestSelectedMarqueeStartsAndCompletesEachFocusCycle(t *testing.T) {
	const text = "abcdefghij"
	const width = 5
	base := time.Unix(100, 0)
	key := "selected-marquee-test"
	period := marqueePause + time.Duration(len(text)+1)*frameInterval

	if got := selectedMarqueeText(key, text, width, base); got != "abcde" {
		t.Fatalf("focus start = %q, want beginning", got)
	}
	if got := selectedMarqueeText(key, text, width, base.Add(marqueePause)); got != "bcdef" {
		t.Fatalf("scroll start = %q, want bcdef", got)
	}
	if got := selectedMarqueeText(key, text, width, base.Add(period)); got != "abcde" {
		t.Fatalf("completed cycle = %q, want beginning", got)
	}
	if got := selectedMarqueeText(key+"-next", text, width, base.Add(period+3*frameInterval)); got != "abcde" {
		t.Fatalf("new focus inherited the previous offset: %q", got)
	}
}
