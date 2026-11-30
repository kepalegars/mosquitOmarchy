package aggregate

import (
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"

	"mosquitomarchy.local/mosquitomixbay-tui/patchbay"
)

// runCommand is a variable so tests exercise the engine without a live
// PipeWire daemon.
var runCommand = func(name string, args ...string) ([]byte, error) {
	return exec.Command(name, args...).Output()
}

// Available reports whether the tools the engine needs exist. Activation writes
// a PipeWire drop-in and restarts the user services, so systemctl is required too.
func Available() bool {
	_, cli := exec.LookPath("pw-cli")
	_, dump := exec.LookPath("pw-dump")
	_, systemctl := exec.LookPath("systemctl")
	return cli == nil && dump == nil && systemctl == nil
}

// Info is the one payload the TUI, the CLI, pipewire-settings and live mode
// read. No surface keeps its own copy of the state.
type Info struct {
	Available bool     `json:"available"`
	Active    string   `json:"active,omitempty"`
	Locked    bool     `json:"locked"`
	Unlocked  bool     `json:"unlocked"`
	State     string   `json:"state"`
	Rate      int      `json:"rate,omitempty"`
	Members   []Member `json:"members,omitempty"`
	Missing   []string `json:"missing,omitempty"`
	LinksOK   bool     `json:"links_ok"`
	Reason    string   `json:"reason,omitempty"`
}

func quote(s string) string { return strconv.Quote(s) }

func positions(m Member) string {
	ch := m.Channels
	if len(ch) == 0 {
		ch = []string{"FL", "FR"}
	}
	var parts []string
	for _, c := range ch {
		parts = append(parts, c)
	}
	return "[ " + strings.Join(parts, " ") + " ]"
}

// matches builds the multi-key selector for one member. node.name is kept as
// the last key: on a profile/UCM change the other keys still identify the interface.
func matches(m Member) string {
	var keys []string
	if m.Device != "" {
		keys = append(keys, "device.name = "+quote(m.Device))
	}
	if m.Card != "" {
		keys = append(keys, "api.alsa.card = "+quote(m.Card))
	}
	if m.Profile != "" {
		keys = append(keys, "device.profile.name = "+quote(m.Profile))
	}
	keys = append(keys, "node.name = "+quote(m.Node))
	return strings.Join(keys, " ")
}

func streamRule(m Member, rate int) string {
	props := []string{"audio.position = " + positions(m)}
	// A member with a shared hardware clock must not be resampled; the default
	// is PipeWire's adaptive resampler, which is what drift correction means.
	if m.Drift {
		q := m.Quality
		if q <= 0 {
			q = 4
		}
		props = append(props, fmt.Sprintf("resample.quality = %d", q))
	} else {
		props = append(props, "resample.disable = true")
	}
	if m.Latency > 0 && rate > 0 {
		props = append(props, fmt.Sprintf("node.latency = %d/%d", m.Latency, rate))
	}
	return fmt.Sprintf(`{ matches = [ { %s } ]
        actions = { create-stream = { %s } } }`, matches(m), strings.Join(props, " "))
}

// moduleArgs renders one combine-stream block's args. mode is sink or source.
func moduleArgs(p Preset, name, description, mode string, members []Member, rate int) string {
	var rules []string
	for _, m := range members {
		rules = append(rules, streamRule(m, rate))
	}
	class := "Audio/Sink"
	if mode == "source" {
		class = "Audio/Source"
	}
	return fmt.Sprintf(`{
      combine.mode = %s
      node.name = %s
      node.description = %s
      combine.latency-compensate = false
      combine.props = { media.class = %s audio.position = [ FL FR ] }
      stream.props = { stream.dont-remix = true }
      stream.rules = [ %s ]
    }`, mode, quote(name), quote(description), quote(class), strings.Join(rules, " "))
}

func graphRate() int {
	out, err := runCommand("pw-metadata", "-n", "settings", "0")
	if err != nil {
		return 0
	}
	re := regexp.MustCompile(`key:'clock.rate'\s+value:'(\d+)'`)
	m := re.FindSubmatch(out)
	if len(m) < 2 {
		return 0
	}
	n, _ := strconv.Atoi(string(m[1]))
	return n
}

// snapshotLinks remembers the links combine-stream created, so Repair can put
// back exactly those instead of guessing combine-stream's port names.
func snapshotLinks(p Preset) []patchbay.Link {
	g, err := patchbay.Snapshot()
	if err != nil {
		return nil
	}
	var links []patchbay.Link
	for _, l := range g.Links {
		if l.OutNode == p.SinkName() || l.InNode == p.SourceName() {
			links = append(links, l)
		}
	}
	return links
}

// Activate writes the combine-stream drop-in and restarts PipeWire, then waits
// for the virtual nodes. Any failure puts the previous config back: a partial
// or invalid graph is worse than no aggregate.
func Activate(p Preset, bypassLock bool) error {
	if !bypassLock {
		if err := EnsureWritable(); err != nil {
			return err
		}
	}
	if err := p.Validate(); err != nil {
		return err
	}
	if !p.Applies() {
		return fmt.Errorf("interfaces changed — reload the preset before activating it")
	}
	// One aggregate at a time. Re-applying the same recipe is allowed and
	// rewrites the drop-in, which is also how a stale file gets replaced.
	if active, _ := ActiveName(); active != "" && active != p.Name {
		return fmt.Errorf("an aggregate is already active: %s (deactivate it first)", active)
	}
	rate := p.Rate
	if rate == 0 {
		rate = graphRate()
	}
	if rate == 0 {
		rate = 48000
	}
	previous, hadPrevious := readDropin()
	if err := writeAtomic(dropinPath(), dropinContent(p, rate)); err != nil {
		return err
	}
	fail := func(err error) error {
		restoreDropin(previous, hadPrevious)
		_ = restartPipeWire()
		_ = ClearActive()
		_ = clearRuntime()
		return err
	}
	if err := SetActive(p.Name); err != nil {
		return fail(err)
	}
	if err := restartPipeWire(); err != nil {
		return fail(err)
	}
	if err := waitForNodes(p.nodeNames(), true); err != nil {
		return fail(err)
	}
	rt := runtimeState{Name: p.Name, Links: snapshotLinks(p)}
	if err := writeRuntime(rt); err != nil {
		return err
	}
	toggleGuard(true)
	return nil
}

// Deactivate removes the drop-in and restarts PipeWire. The file is removed
// before active.json so a crash can never leave a loaded aggregate that Mixbay
// no longer knows about.
func Deactivate(bypassLock bool) error {
	if !bypassLock {
		if err := EnsureWritable(); err != nil {
			return err
		}
	}
	name, _ := ActiveName()
	previous, had := readDropin()
	if !had {
		_ = ClearActive()
		_ = clearRuntime()
		toggleGuard(false)
		return nil
	}
	if err := os.Remove(dropinPath()); err != nil {
		return err
	}
	if err := restartPipeWire(); err != nil {
		// Put the aggregate back rather than leave a half-removed graph.
		_ = writeAtomic(dropinPath(), previous)
		_ = restartPipeWire()
		return err
	}
	if name != "" {
		if p, err := Load(name); err == nil {
			_ = waitForNodes(p.nodeNames(), false)
		}
	}
	_ = clearRuntime()
	if err := ClearActive(); err != nil {
		return err
	}
	toggleGuard(false)
	return nil
}

// Restore is what the user service calls at login. It does not consult the live
// lock: the lock protects interactive changes, not session startup. The drop-in
// is regenerated from the recipe, so a deleted or edited file heals itself.
func Restore() error {
	name, err := ActiveName()
	if err != nil {
		return err
	}
	if name == "" {
		// No active recipe: a leftover drop-in would be a phantom aggregate.
		if dropinExists() {
			_ = os.Remove(dropinPath())
			return restartPipeWire()
		}
		return nil
	}
	p, err := Load(name)
	if err != nil {
		return err
	}
	rate := p.Rate
	if rate == 0 {
		rate = graphRate()
	}
	if rate == 0 {
		rate = 48000
	}
	want := dropinContent(p, rate)
	have, err := os.ReadFile(dropinPath())
	if err != nil || string(have) != string(want) {
		previous, hadPrevious := readDropin()
		if err := writeAtomic(dropinPath(), want); err != nil {
			return err
		}
		if err := restartPipeWire(); err != nil {
			restoreDropin(previous, hadPrevious)
			_ = restartPipeWire()
			return err
		}
	}
	if err := waitForNodes(p.nodeNames(), true); err != nil {
		return err
	}
	return writeRuntime(runtimeState{Name: p.Name, Links: snapshotLinks(p)})
}

// Repair re-adds links that an external graph editor removed. It never
// disconnects anything, so it cannot fight the user beyond restoring the
// aggregate the user explicitly activated.
func Repair() (int, error) {
	rt, err := readRuntime()
	if err != nil || len(rt.Links) == 0 {
		return 0, err
	}
	g, err := patchbay.Snapshot()
	if err != nil {
		return 0, err
	}
	added := 0
	for _, l := range rt.Links {
		if g.HasLink(l) {
			continue
		}
		if err := patchbay.AddLink(l); err != nil {
			return added, err
		}
		added++
	}
	return added, nil
}

// Status reports the one view of the aggregate used by every surface.
func Status() (Info, error) {
	st := Info{
		Available: Available(),
		Locked:    Locked(),
		Unlocked:  Unlocked(),
		State:     "inactive",
		LinksOK:   true,
		Rate:      graphRate(),
	}
	name, err := ActiveName()
	if err != nil {
		return st, err
	}
	if name == "" {
		st.Reason = "no aggregate active"
		return st, nil
	}
	st.Active = name
	p, err := Load(name)
	if err != nil {
		return st, err
	}
	st.Members = append(st.Members, p.Outputs...)
	st.Members = append(st.Members, p.Inputs...)
	rt, err := readRuntime()
	if err != nil {
		return st, err
	}
	g, err := patchbay.Snapshot()
	if err != nil {
		st.State = "degraded"
		st.Reason = err.Error()
		return st, nil
	}
	for _, node := range []string{p.SinkName(), p.SourceName()} {
		if node == p.SinkName() && len(p.Outputs) == 0 {
			continue
		}
		if node == p.SourceName() && len(p.Inputs) == 0 {
			continue
		}
		found := false
		for _, n := range g.Nodes {
			if n.Name == node {
				found = true
				break
			}
		}
		if !found {
			st.Missing = append(st.Missing, node)
		}
	}
	for _, l := range rt.Links {
		if !g.HasLink(l) {
			st.LinksOK = false
			break
		}
	}
	st.State = "active"
	if len(st.Missing) > 0 {
		st.State = "degraded"
		st.Reason = "virtual node missing"
	} else if !dropinExists() {
		st.State = "degraded"
		st.Reason = "config drop-in missing"
	} else if !st.LinksOK {
		st.State = "degraded"
		st.Reason = "a link was removed"
	}
	return st, nil
}
