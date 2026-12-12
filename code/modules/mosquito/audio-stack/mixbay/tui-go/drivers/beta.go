package drivers

import (
	"strings"

	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

type BetaDevice struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Match   string `json:"match"`
	Inputs  int    `json:"inputs,omitempty"`
	Outputs int    `json:"outputs,omitempty"`
}

func BetaDevices() []BetaDevice {
	_ = profiles.MigrateLegacyBeta()
	var out []BetaDevice
	for _, c := range profiles.LocalCards() {
		match := ""
		if len(c.Spec.CardMatch) > 0 {
			match = c.Spec.CardMatch[0]
		}
		out = append(out, BetaDevice{
			ID: c.Spec.ID, Name: c.Spec.Display, Match: match,
			Inputs: c.Spec.NumInputs, Outputs: c.Spec.NumOutPairs,
		})
	}
	return out
}

func BetaSpecs() []Spec { return localSpecs() }

func AddBetaDevice(name, match string) (BetaDevice, error) {
	if match == "" {
		match = name
	}
	id := slug(name)
	for _, b := range BetaDevices() {
		if b.ID == id || strings.EqualFold(b.Name, name) {
			return b, nil
		}
	}
	card, err := profiles.InstallLocalCard(id, name, match)
	if err != nil {
		return BetaDevice{}, err
	}
	return BetaDevice{
		ID: card.Spec.ID, Name: card.Spec.Display, Match: match,
		Inputs: card.Spec.NumInputs, Outputs: card.Spec.NumOutPairs,
	}, nil
}

func RemoveBetaDevice(id string) error {
	return profiles.Remove(id)
}

func slug(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		case r == ' ' || r == '-' || r == '_' || r == '/':
			b.WriteByte('-')
		}
	}
	out := strings.Trim(b.String(), "-")
	for strings.Contains(out, "--") {
		out = strings.ReplaceAll(out, "--", "-")
	}
	if out == "" {
		out = "beta-card"
	}
	return "beta-" + out
}
