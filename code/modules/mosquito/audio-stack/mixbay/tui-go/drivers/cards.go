package drivers

import (
	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

func specFromProfile(c profiles.Card) Spec {
	s := c.Spec
	spec := Spec{
		ID: s.ID, Display: s.Display, Vendor: s.Vendor,
		USBVID: s.USBVID, USBPID: s.USBPID,
		NumInputs: s.NumInputs, NumOutPairs: s.NumOutPairs,
		GainMin: s.GainMin, GainMax: s.GainMax, GainOffset: s.GainOffset,
		VolMin: s.VolMin, VolMax: s.VolMax,
		MixerInputs: s.MixerInputs, MixerOutputs: s.MixerOutputs,
		HasMonitor: s.HasMonitor, Backend: Backend(s.Backend),
		NeedsKmod: s.NeedsKmod, Description: s.Description,
		Version: s.Version, Beta: s.Beta,
		CardMatch: append([]string(nil), s.CardMatch...),
		BusNames:  append([]string(nil), s.BusNames...),
		Caps: Caps{
			Volume: s.Caps.Volume, Gain: s.Caps.Gain, Mute: s.Caps.Mute,
			Phantom: s.Caps.Phantom, Monitor: s.Caps.Monitor, Mixer: s.Caps.Mixer,
		},
		Setup: s.Setup,
	}
	if h := c.Hardware; h != nil && h.Meters != nil {
		spec.Meters = &MeterSpec{
			Node:     h.Meters.Node,
			Capture:  append([]string(nil), h.Meters.Capture...),
			Playback: append([]string(nil), h.Meters.Playback...),
			FloorDb:  h.Meters.FloorDb,
		}
	}
	return spec
}

func mustNativeSpec(id string) Spec {
	c, ok := profiles.NativeCard(id)
	if !ok {
		panic("embedded native profile missing: " + id)
	}
	if errs := profiles.Errors(profiles.Validate(c)); len(errs) > 0 {
		panic("embedded native profile invalid: " + id + ": " + errs[0].String())
	}
	return specFromProfile(c)
}

func nativeSpecs() []Spec {
	return []Spec{EVO8Spec, EVO4Spec, FirefaceSpec, UGM192Spec, SSL12Spec, MoveSpec}
}

func localSpecs() []Spec {
	cards := profiles.LocalCards()
	out := make([]Spec, 0, len(cards))
	for _, c := range cards {
		out = append(out, specFromProfile(c))
	}
	return out
}

func specByID(id string) (Spec, bool) {
	for _, s := range localSpecs() {
		if s.ID == id {
			return s, true
		}
	}
	return Spec{}, false
}

func driverFor(spec Spec) Driver {
	switch spec.Backend {
	case BackendEvoRaw:
		return newEvo(spec)
	case BackendDouze:
		return newDouze(spec)
	default:
		return newALSA(spec)
	}
}
