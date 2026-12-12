// mixbay-update installs a signed Mixbay release into ~/.local/bin.
//
// It refuses any release whose SHA256SUMS is not signed by a key baked into
// this binary, and verifies the tarball before extracting it.
package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"

	"mosquitomarchy.local/mosquitomixbay-tui/release"
)

func main() {
	var opt release.Options
	check := flag.Bool("check", false, "report whether a newer release exists")
	flag.BoolVar(&opt.DryRun, "dry-run", false, "show what would be replaced, write nothing")
	flag.BoolVar(&opt.Force, "force", false, "reinstall even when the version matches")
	flag.BoolVar(&opt.AllowDowngrade, "allow-downgrade", false, "accept an older release")
	flag.StringVar(&opt.Version, "version", "", "install this version instead of the latest")
	flag.StringVar(&opt.Repo, "repo", "", "GitHub repository (default "+release.DefaultRepo+")")
	flag.StringVar(&opt.APIBase, "api", "", "GitHub API base, for tests or a mirror")
	flag.StringVar(&opt.BinDir, "bin-dir", "", "destination directory (default ~/.local/bin)")
	flag.StringVar(&opt.StateFile, "state", "", "installed-release record")
	flag.Parse()
	opt.CheckOnly = *check

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	res, err := release.Run(ctx, opt)
	if err != nil {
		fmt.Fprintln(os.Stderr, "mixbay-update:", err)
		os.Exit(1)
	}
	switch {
	case *check && !res.Available:
		fmt.Printf("mixbay %s is up to date\n", orUnknown(res.Current))
	case *check:
		fmt.Printf("mixbay %s -> %s available (%s)\n", orUnknown(res.Current), res.Version, res.Tag)
	case !res.Available:
		fmt.Printf("mixbay %s already installed\n", res.Version)
	case opt.DryRun:
		fmt.Printf("would update %s -> %s: %s\n", orUnknown(res.Current), res.Version, list(res.Changed))
	default:
		fmt.Printf("mixbay %s installed (%s): %s\n", res.Version, res.Tag, list(res.Changed))
	}
}

func orUnknown(v string) string {
	if v == "" {
		return "(not installed)"
	}
	return v
}

func list(names []string) string {
	if len(names) == 0 {
		return "no files changed"
	}
	return strings.Join(names, ", ")
}
