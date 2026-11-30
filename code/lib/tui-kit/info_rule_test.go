package tuikit

import (
	"strings"
	"testing"
)

func TestInfoRuleFillsViewportAndFollowsResize(t *testing.T) {
	in := NewInfo("body\n{{RULE}}\ntail")

	small := in.SetSize(40, 12).text
	if !strings.Contains(small, strings.Repeat("─", 34)) || strings.Contains(small, "{{RULE}}") {
		t.Fatalf("rule not stretched to the 34-col viewport: %q", small)
	}

	wide := in.SetSize(60, 12).text
	if !strings.Contains(wide, strings.Repeat("─", 54)) {
		t.Fatalf("rule not re-stretched after resize: %q", wide)
	}
}
