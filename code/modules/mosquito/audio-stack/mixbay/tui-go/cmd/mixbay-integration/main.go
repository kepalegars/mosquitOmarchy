// mixbay-integration fetches and installs profile integrations without loading
// the full mixer TUI. audio-foundation.sh and setup-mosquitomixbay.sh use it to
// fetch from the signed index and to pick the script they may run under sudo.
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"sort"
	"time"

	"mosquitomarchy.local/mosquitomixbay-tui/profiles"
)

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	switch os.Args[1] {
	case "list":
		list(os.Args[2:])
	case "fetch", "dir":
		if len(os.Args) != 3 {
			usage()
		}
		fmt.Println(ensure(os.Args[2]))
	case "script":
		if len(os.Args) != 3 {
			usage()
		}
		ensure(os.Args[2])
		script, err := profiles.IntegrationScript(os.Args[2])
		if err != nil {
			fail(err)
		}
		fmt.Println(script)
	case "install":
		if len(os.Args) < 3 {
			usage()
		}
		name := os.Args[2]
		ensure(name)
		script, err := profiles.IntegrationScript(name)
		if err != nil {
			fail(err)
		}
		cmd := exec.Command("bash", append([]string{script}, os.Args[3:]...)...)
		cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
		if err := cmd.Run(); err != nil {
			fail(err)
		}
	default:
		usage()
	}
}

func ensure(name string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	dir, err := profiles.EnsureIntegration(ctx, name)
	if err != nil {
		fail(err)
	}
	return dir
}

func list(args []string) {
	cached, asJSON := false, false
	for _, a := range args {
		switch a {
		case "--cached", "--offline":
			cached = true
		case "--json":
			asJSON = true
		default:
			usage()
		}
	}
	var ix profiles.Index
	var err error
	if cached {
		ix, err = profiles.CachedIndex()
	} else {
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		defer cancel()
		ix, err = profiles.FetchIndex(ctx)
	}
	if err != nil {
		fail(err)
	}
	if asJSON {
		out, err := json.MarshalIndent(ix.Integrations, "", "  ")
		if err != nil {
			fail(err)
		}
		fmt.Println(string(out))
		return
	}
	names := make([]string, 0, len(ix.Integrations))
	for name := range ix.Integrations {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		fmt.Printf("%s\t%s\n", name, ix.Integrations[name].Version)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: mixbay-integration list [--cached] [--json] | fetch NAME | script NAME | install NAME [ARGS...]")
	os.Exit(2)
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "mixbay-integration:", err)
	os.Exit(1)
}
