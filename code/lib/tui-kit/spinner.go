package tuikit

import "time"

var LoadingFrames = []string{"■", " "}

const loadingBlinkInterval = 500 * time.Millisecond

func LoadingGlyph(frame int) string {
	n := len(LoadingFrames)
	if n == 0 {
		return ""
	}
	frame %= n
	if frame < 0 {
		frame += n
	}
	return LoadingFrames[frame]
}

func LoadingGlyphAt(now time.Time) string {
	n := len(LoadingFrames)
	if n == 0 {
		return ""
	}
	ticks := now.UnixNano() / int64(loadingBlinkInterval)
	if ticks < 0 {
		ticks = -ticks
	}
	return LoadingFrames[int(ticks%int64(n))]
}

func LoadingGlyphStyled(frame int) string {
	return StyleAccent.Render(LoadingGlyph(frame))
}
