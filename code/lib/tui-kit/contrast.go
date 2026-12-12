package tuikit

import (
	"math"
	"strconv"
	"strings"

	"github.com/charmbracelet/lipgloss"
	"github.com/lucasb-eyer/go-colorful"
)

func BestContrastOn(bg lipgloss.Color) lipgloss.Color {
	r, g, b, ok := colorRGB(bg)
	if !ok {
		return lipgloss.Color("15") // bright white
	}
	whiteContrast := contrastRatio(r, g, b, 1, 1, 1)
	blackContrast := contrastRatio(r, g, b, 0, 0, 0)
	if blackContrast > whiteContrast {
		return lipgloss.Color("0") // true black, ANSI 0
	}
	return lipgloss.Color("15")
}

func contrastRatio(r1, g1, b1, r2, g2, b2 float64) float64 {
	l1 := relativeLuminance(r1, g1, b1)
	l2 := relativeLuminance(r2, g2, b2)
	if l1 < l2 {
		l1, l2 = l2, l1
	}
	return (l1 + 0.05) / (l2 + 0.05)
}

func relativeLuminance(r, g, b float64) float64 {
	lin := func(c float64) float64 {
		if c <= 0.03928 {
			return c / 12.92
		}
		return math.Pow((c+0.055)/1.055, 2.4)
	}
	return 0.2126*lin(r) + 0.7152*lin(g) + 0.0722*lin(b)
}

func colorRGB(c lipgloss.Color) (r, g, b float64, ok bool) {
	s := strings.TrimSpace(string(c))
	if s == "" {
		return 0, 0, 0, false
	}
	if strings.HasPrefix(s, "#") {
		col, err := colorful.Hex(s)
		if err != nil {
			return 0, 0, 0, false
		}
		r, g, b = col.R, col.G, col.B
		return r, g, b, true
	}
	n, err := strconv.Atoi(s)
	if err != nil {
		return 0, 0, 0, false
	}
	cr, cg, cb, ok := ansi256RGB(n)
	return cr, cg, cb, ok
}

func ansi256RGB(n int) (r, g, b float64, ok bool) {
	base := [16][3]float64{
		{0, 0, 0}, {128, 0, 0}, {0, 128, 0}, {128, 128, 0},
		{0, 0, 128}, {128, 0, 128}, {0, 128, 128}, {192, 192, 192},
		{128, 128, 128}, {255, 0, 0}, {0, 255, 0}, {255, 255, 0},
		{0, 0, 255}, {255, 0, 255}, {0, 255, 255}, {255, 255, 255},
	}
	switch {
	case n < 0 || n > 255:
		return 0, 0, 0, false
	case n < 16:
		p := base[n]
		return p[0] / 255, p[1] / 255, p[2] / 255, true
	case n < 232:
		n -= 16
		steps := []float64{0, 95, 135, 175, 215, 255}
		return steps[n/36] / 255, steps[(n/6)%6] / 255, steps[n%6] / 255, true
	default:
		v := float64(8+(n-232)*10) / 255
		return v, v, v, true
	}
}
