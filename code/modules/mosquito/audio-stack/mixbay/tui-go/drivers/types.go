package drivers

import (
	"errors"
	"fmt"
)

var ErrOffline = errors.New("device offline")

const (
	DevEVO8       = "evo8"
	DevEVO4       = "evo4"
	DevFireface   = "fireface-ucx2"
	DevUGM192     = "ugm192"
	DevMove       = "move"
	DevQuantumES4 = "quantum-es4"
	DevSSL12      = "ssl12"
)

type Backend string

const (
	BackendEvoRaw Backend = "evo-raw" // /dev/evo* ioctl (kmod)
	BackendALSA   Backend = "alsa"
	BackendDouze  Backend = "douze"
	BackendDemo   Backend = "demo"
)

type Caps struct {
	Volume  bool `json:"volume"`
	Gain    bool `json:"gain"`
	Mute    bool `json:"mute"`
	Phantom bool `json:"phantom_48v"`
	Monitor bool `json:"monitor_blend"`
	Mixer   bool `json:"mixer"`
}

const MaxMeterChannels = 8

type MeterSpec struct {
	Node     string   `json:"node"`
	Capture  []string `json:"capture,omitempty"`
	Playback []string `json:"playback,omitempty"`
	FloorDb  float64  `json:"floor_db,omitempty"`
}

type Spec struct {
	ID           string     `json:"id"`
	Display      string     `json:"display"`
	Vendor       string     `json:"vendor"`
	USBVID       string     `json:"usb_vid"`
	USBPID       string     `json:"usb_pid"`
	NumInputs    int        `json:"num_inputs"`
	NumOutPairs  int        `json:"num_output_pairs"`
	GainMin      float64    `json:"gain_min_db"`
	GainMax      float64    `json:"gain_max_db"`
	GainOffset   float64    `json:"gain_offset_db"`
	VolMin       float64    `json:"vol_min_db"`
	VolMax       float64    `json:"vol_max_db"`
	MixerInputs  int        `json:"mixer_inputs"`
	MixerOutputs int        `json:"mixer_outputs"`
	HasMonitor   bool       `json:"has_monitor"`
	Backend      Backend    `json:"backend"`
	NeedsKmod    bool       `json:"needs_kmod"`
	Description  string     `json:"description"`
	Version      string     `json:"version"`
	Beta         bool       `json:"beta"`
	CardMatch    []string   `json:"card_match,omitempty"`
	BusNames     []string   `json:"bus_names,omitempty"`
	Caps         Caps       `json:"caps"`
	Setup        string     `json:"setup,omitempty"`
	Meters       *MeterSpec `json:"meters,omitempty"`
}

type InputState struct {
	Name    string  `json:"name"`
	GainDb  float64 `json:"gain_db"`
	Muted   bool    `json:"muted"`
	Phantom bool    `json:"phantom_48v"`
}

type OutputState struct {
	Name     string  `json:"name"`
	VolumeDb float64 `json:"volume_db"`
	Muted    bool    `json:"muted"`
}

type MixerCell struct {
	VolumeDb float64 `json:"volume_db"`
	Pan      float64 `json:"pan"`
	PanL     float64 `json:"pan_l,omitempty"`
	PanR     float64 `json:"pan_r,omitempty"`
	Muted    bool    `json:"muted,omitempty"`
}

type Status struct {
	Spec           Spec                 `json:"spec"`
	Online         bool                 `json:"online"`
	Backend        Backend              `json:"backend_in_use"`
	Inputs         []InputState         `json:"inputs"`
	Outputs        []OutputState        `json:"outputs"`
	OutputChannels []OutputState        `json:"output_channels,omitempty"`
	Monitor        *int                 `json:"monitor,omitempty"`
	Mixer          map[string]MixerCell `json:"mixer"`
	Note           string               `json:"note,omitempty"`
}

type Driver interface {
	Spec() Spec
	Probe() bool
	Status() (Status, error)
	SetVolume(pair int, db float64) error
	SetGain(input int, db float64) error
	SetMute(target string, muted bool) error
	SetPhantom(input int, on bool) error
	SetMonitor(v int) error
	SetMixerInput(input int, volDb, pan float64, mixOut int) error
	SetMixerOutput(srcPair int, volDb, panL, panR float64, mixOut int) error
	Save() error
	Load() error
}

type OutputChannelDriver interface {
	SetOutputChannel(ch int, db float64) error
	SetOutputChannelMute(ch int, muted bool) error
}

type MixerMuteDriver interface {
	SetMixerMute(source string, muted bool, mixOut int) error
}

type LiveReader interface {
	Read() (Status, error)
}

type PresetDriver interface {
	SaveTo(string) error
	LoadFrom(string) error
}

type ResetDriver interface {
	ResetToDefaults() error
}

type MixerBusResetDriver interface {
	ResetMixerBus(int) error
}

type ControlsResetDriver interface {
	ResetControls() error
}

func Registry() []Spec {
	return localSpecs()
}

func Open(id string) (Driver, error) {
	spec, ok := specByID(id)
	if !ok {
		return nil, fmt.Errorf("unknown device %q", id)
	}
	return driverFor(spec), nil
}

func OpenLive(id string) (Driver, error) {
	d, err := Open(id)
	if err != nil {
		return nil, err
	}
	switch v := d.(type) {
	case *evoDriver:
		v.allowDemo = false
	case *alsaDriver:
		v.allowDemo = false
	case *douzeDriver:
		v.allowDemo = false
	}
	if !d.Probe() {
		return nil, ErrOffline
	}
	return d, nil
}

func MixerKey(src string, bus int) string {
	if bus <= 0 {
		return src
	}
	return fmt.Sprintf("%s@%d", src, bus)
}

func MixBuses(spec Spec) int {
	if n := spec.MixerOutputs / 2; n >= 1 {
		return n
	}
	return 1
}

func BusLabel(bus int) string {
	return fmt.Sprintf("MIX %d|%d", bus*2+1, bus*2+2)
}

func BusLabelFor(spec Spec, bus int) string {
	if bus >= 0 && bus < len(spec.BusNames) && spec.BusNames[bus] != "" {
		return spec.BusNames[bus]
	}
	return BusLabel(bus)
}

func MixerSources(spec Spec, bus int) []string {
	var out []string
	for i := 0; i < spec.NumInputs; i++ {
		out = append(out, MixerKey(fmt.Sprintf("input%d", i+1), bus))
	}
	for i := 0; i < (spec.MixerInputs-spec.NumInputs)/2; i++ {
		out = append(out, MixerKey(fmt.Sprintf("output%d_%d", i*2+1, i*2+2), bus))
	}
	return out
}
