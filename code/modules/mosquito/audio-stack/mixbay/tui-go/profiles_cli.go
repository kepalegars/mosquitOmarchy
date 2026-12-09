// CLI surface for the community profile store. Kept next to cli.go so the
// dispatcher keeps one entry point (mosquito-mixbay-actions).
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

func profileContext() (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), 30*time.Second)
}

func cliProfilesIndex(args []string) int {
	fs := flag.NewFlagSet("profiles-index", flag.ContinueOnError)
	cached := fs.Bool("cached", false, "use the last downloaded index, no network")
	fs.BoolVar(cached, "offline", false, "alias for --cached")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	var ix profiles.Index
	var err error
	if *cached {
		ix, err = profiles.CachedIndex()
	} else {
		ctx, cancel := profileContext()
		defer cancel()
		ix, err = profiles.FetchIndex(ctx)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	return printJSON(ix)
}

func cliProfilesImport(args []string) int {
	fs := flag.NewFlagSet("profiles-import", flag.ContinueOnError)
	all := fs.Bool("all", false, "import every card in the index")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	ids := fs.Args()
	ctx, cancel := profileContext()
	defer cancel()
	if *all {
		ix, err := profiles.FetchIndex(ctx)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
		ids = nil
		for _, c := range ix.Cards {
			ids = append(ids, c.ID)
		}
	}
	if len(ids) == 0 {
		fmt.Fprintln(os.Stderr, "usage: profiles-import ID... [--all]")
		return 2
	}
	results, err := profiles.Import(ctx, ids)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	code := 0
	for _, r := range results {
		if r.Err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", r.ID, r.Err)
			code = 1
			continue
		}
		verb := "imported"
		if r.Updated {
			verb = "updated"
		}
		fmt.Printf("%s %s (%s)\n", verb, r.ID, r.Version)
	}
	return code
}

func cliProfilesExport(args []string) int {
	// Go's flag package stops at the first positional, but the documented
	// form is `profiles-export ID... --to DIR`. Pull --to out first.
	var ids []string
	to := ""
	for i := 0; i < len(args); i++ {
		switch {
		case args[i] == "--to" && i+1 < len(args):
			to = args[i+1]
			i++
		case strings.HasPrefix(args[i], "--to="):
			to = strings.TrimPrefix(args[i], "--to=")
		default:
			ids = append(ids, args[i])
		}
	}
	dest, err := profiles.Export(ids, to)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	fmt.Println(dest)
	return 0
}

func cliProfilesLocal() int {
	type row struct {
		profiles.Meta
		Preset string `json:"preset,omitempty"`
	}
	var out []row
	for _, m := range profiles.Installed() {
		r := row{Meta: m}
		if c, _, err := profiles.Effective(m.ID); err == nil {
			r.Preset = c.Preset()
		}
		out = append(out, r)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return printJSON(out)
}

func cliProfilesValidate(args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: profiles-validate FILE|DIR...")
		return 2
	}
	code := 0
	for _, path := range args {
		info, err := os.Stat(path)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", path, err)
			code = 1
			continue
		}
		if info.IsDir() {
			path = filepath.Join(path, "card.json")
		}
		data, err := os.ReadFile(path)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", path, err)
			code = 1
			continue
		}
		card, issues, err := profiles.Parse(data)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", path, err)
			code = 1
			continue
		}
		if len(issues) == 0 {
			fmt.Printf("%s: ok (%s)\n", path, card.Spec.ID)
			continue
		}
		for _, i := range issues {
			fmt.Fprintf(os.Stderr, "%s: %s\n", path, i)
		}
		if len(profiles.Errors(issues)) > 0 {
			code = 1
		}
	}
	return code
}

func cliProfilesRemove(args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: profiles-remove ID...")
		return 2
	}
	code := 0
	for _, id := range args {
		if err := profiles.Remove(id); err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", id, err)
			code = 1
			continue
		}
		fmt.Printf("removed %s\n", id)
	}
	return code
}

func cliProfilesIntegration(args []string) int {
	if len(args) != 1 {
		fmt.Fprintln(os.Stderr, "usage: profiles-integration NAME")
		return 2
	}
	ctx, cancel := profileContext()
	defer cancel()
	dir, err := profiles.EnsureIntegration(ctx, args[0])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	fmt.Println(dir)
	return 0
}

func cliProfilesSetURL(args []string) int {
	if len(args) != 1 {
		fmt.Fprintln(os.Stderr, "usage: profiles-set-url URL")
		return 2
	}
	url, err := profiles.SetRepoURL(args[0])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	fmt.Println(url)
	return 0
}

func cliProfilesOffer(_ []string) int {
	// Prints the connection-time offers as JSON; the TUI uses the package
	// directly, this is for scripts and debugging.
	var conns []profiles.ConnEntry
	if out, err := execConnections(); err == nil {
		conns = out
	}
	ctx, cancel := profileContext()
	defer cancel()
	offers, err := profiles.CheckUpdates(ctx, conns)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	return printJSON(profiles.SortedOffers(offers))
}

// cliCardsConnected prints the interfaces connected RIGHT NOW and their
// profile state. --all also includes cards Mixbay does not support, so the
// watcher can still say a newly plugged interface is unrecognized. The card
// watcher reads it on a PipeWire event; the connection log is the wrong source
// there (it keeps cards that are gone).
func cliCardsConnected(args []string) int {
	all := false
	for _, a := range args {
		if a == "--all" {
			all = true
		}
	}
	out, err := exec.Command("pactl", "-f", "json", "list", "cards").Output()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	usb, err := usbCardsFromPactl(out)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	ctx, cancel := profileContext()
	defer cancel()
	ix, ierr := profiles.FetchIndex(ctx)
	if ierr != nil {
		// Offline is normal. A missing cache leaves ix empty; the installed
		// profiles below still cover a card Mixbay already knows.
		ix, _ = profiles.CachedIndex()
	}
	type row struct {
		// Key is the stable pactl card name. The watcher tracks it instead of
		// the profile id, so a card classified unsupported offline and
		// supported after a repo refresh is not announced twice.
		Key       string `json:"key"`
		ID        string `json:"id"`
		Display   string `json:"display"`
		Version   string `json:"version"`
		Kind      string `json:"kind"` // installed | install | update | unsupported
		Supported bool   `json:"supported"`
	}
	rows := []row{}
	// resolvedRow turns the profile a connected card matched into a row: its
	// index/embedded version when it is not installed, the on-disk version
	// otherwise, and "update" when the index is ahead.
	resolvedRow := func(key, id, display, version string) row {
		r := row{Key: key, ID: id, Display: display, Version: version, Kind: "install", Supported: true}
		if inst, _, err := profiles.Effective(id); err == nil {
			r.Version = inst.Spec.Version
			r.Kind = "installed"
			if ic, ok := ix.Card(id); ok && profiles.VersionLess(inst.Spec.Version, ic.Version) {
				r.Version = ic.Version
				r.Kind = "update"
			}
		}
		return r
	}
	for _, c := range usb {
		// USB identity first: Pactl names the card after the ALSA model
		// ("Fireface UCX II (24060185)") while the profiles say "RME Fireface
		// UCX II", so a name lookup alone reports a supported card as
		// unsupported. The wildcard product id of a family still needs the
		// name to pick the model, which usbMatch does.
		if m, found := usbMatch(c); found {
			rows = append(rows, resolvedRow(c.Key, m.Spec.ID, m.Spec.Display, m.Spec.Version))
			continue
		}
		ic, ok := profiles.MatchEntry(ix, profiles.ConnEntry{Name: c.Name, Match: c.Match})
		if !ok {
			if m, found := installedByName(c.Name + " " + c.Match); found {
				rows = append(rows, row{Key: c.Key, ID: m.ID, Display: m.Display, Version: m.Version, Kind: "installed", Supported: true})
			} else if nc, found := nativeMatch(c.Name + " " + c.Match); found {
				// A card that ships inside the binary is installable without
				// the network: offer it like a repo profile instead of calling
				// it unsupported. This is what makes the Move visible (and
				// installable) at the moment it is plugged in.
				rows = append(rows, row{Key: c.Key, ID: nc.Spec.ID, Display: nc.Spec.Display, Version: nc.Spec.Version, Kind: "install", Supported: true})
			} else if all {
				rows = append(rows, row{Key: c.Key, ID: c.Key, Display: c.Name, Kind: "unsupported"})
			}
			continue
		}
		rows = append(rows, resolvedRow(c.Key, ic.ID, ic.Display, ic.Version))
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].ID < rows[j].ID })
	return printJSON(rows)
}

// usbMatch resolves a connected card by its USB identity, then by name inside
// that family. Nil when the profile carries no ids, so the name lookups below
// still cover every older card.
func usbMatch(c scanCard) (profiles.Card, bool) {
	if c.VID == "" || c.PID == "" {
		return profiles.Card{}, false
	}
	return profiles.PickUSBCard(profiles.USBCards(c.VID, c.PID), c.Name+" "+c.Match)
}

// nativeMatch resolves a connected card against the cards embedded in the
// binary (the ones an offline install can still deploy).
func nativeMatch(name string) (profiles.Card, bool) {
	n := strings.ToLower(name)
	for _, c := range profiles.NativeCards() {
		for _, m := range c.Spec.CardMatch {
			if m != "" && strings.Contains(n, strings.ToLower(m)) {
				return c, true
			}
		}
	}
	return profiles.Card{}, false
}

// installedByName resolves a card against the local profiles, longest display
// first: the RME names nest, so "UFX" must not beat "UFX III".
func installedByName(name string) (profiles.Meta, bool) {
	n := strings.ToLower(name)
	var best profiles.Meta
	bestLen := 0
	for _, m := range profiles.Installed() {
		d := strings.ToLower(m.Display)
		if d != "" && strings.Contains(n, d) && len(d) > bestLen {
			best, bestLen = m, len(d)
		}
	}
	return best, bestLen > 0
}

func execConnections() ([]profiles.ConnEntry, error) {
	data, err := os.ReadFile(filepath.Join(profiles.ConfigDir(), "connected-interfaces.json"))
	if err != nil {
		return nil, err
	}
	var out []profiles.ConnEntry
	if err := json.Unmarshal(data, &out); err != nil {
		return nil, err
	}
	return out, nil
}
