package tuikit

import (
	"time"

	"github.com/charmbracelet/x/ansi"
)

const (
	frameInterval = 100 * time.Millisecond
	marqueePause  = 3500 * time.Millisecond
)

var selectedMarqueeKey string
var selectedMarqueeStart time.Time

func MarqueeText(s string, width int, now time.Time) string {
	if width <= 0 {
		return ""
	}
	total := ansi.StringWidth(s)
	if total <= width {
		return s
	}
	travel := total + 1
	period := marqueePause + time.Duration(travel)*frameInterval
	t := now.UnixNano() % int64(period)
	pause := int64(marqueePause)

	if t < pause {
		return ansi.Truncate(s, width, "")
	}
	offset := 1 + int((t-pause)/int64(frameInterval))
	if offset > travel {
		offset = travel
	}
	strip := s + " " + s
	return ansi.Truncate(ansi.TruncateLeft(strip, offset, ""), width, "")
}

func selectedMarqueeText(key, s string, width int, now time.Time) string {
	if key != selectedMarqueeKey {
		selectedMarqueeKey, selectedMarqueeStart = key, now
	}
	if width <= 0 || ansi.StringWidth(s) <= width {
		return s
	}
	return MarqueeText(s, width, time.Unix(0, now.Sub(selectedMarqueeStart).Nanoseconds()))
}
