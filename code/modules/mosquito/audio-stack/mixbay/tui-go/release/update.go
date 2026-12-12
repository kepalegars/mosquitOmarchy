package release

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	DefaultRepo = "kepalegars/mosquitOmarchy"
	DefaultAPI  = "https://api.github.com"

	maxDownload = 128 << 20
	maxMember   = 64 << 20
)

// installable is the whitelist of files a release tarball may replace. Anything
// else in the archive is ignored, so a bad (even signed) tarball cannot drop
// arbitrary files into ~/.local/bin.
var installable = map[string]bool{
	"mosquito-mixbay-tui": true,
	"mixbay-integration":  true,
	"mixbay-update":       true,
}

type Options struct {
	Repo           string // owner/name
	APIBase        string // GitHub API, or a loopback mirror in tests
	BinDir         string // default ~/.local/bin
	StateFile      string // default ~/.local/share/mosquitomixbay/release.json
	Version        string // requested version or tag; empty = latest
	GOOS           string
	GOARCH         string
	DryRun         bool // report what would change, write nothing
	CheckOnly      bool // stop before downloading the tarball
	Force          bool // reinstall even when the version already matches
	AllowDowngrade bool
	Client         *http.Client
}

type State struct {
	Version string `json:"version"`
	Tag     string `json:"tag"`
	Asset   string `json:"asset"`
	SHA256  string `json:"sha256"`
}

type Result struct {
	Current   string
	Version   string
	Tag       string
	Available bool
	Installed bool
	Changed   []string
}

type ghRelease struct {
	TagName    string `json:"tag_name"`
	Draft      bool   `json:"draft"`
	Prerelease bool   `json:"prerelease"`
	Assets     []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
	} `json:"assets"`
}

func (r ghRelease) assetURL(name string) (string, bool) {
	for _, a := range r.Assets {
		if a.Name == name {
			return a.URL, true
		}
	}
	return "", false
}

func (o *Options) normalize() {
	if o.Repo == "" {
		o.Repo = DefaultRepo
	}
	if o.APIBase == "" {
		o.APIBase = DefaultAPI
	}
	o.APIBase = strings.TrimSuffix(o.APIBase, "/")
	if o.GOOS == "" {
		o.GOOS = runtime.GOOS
	}
	if o.GOARCH == "" {
		o.GOARCH = runtime.GOARCH
	}
	home, _ := os.UserHomeDir()
	if o.BinDir == "" {
		o.BinDir = filepath.Join(home, ".local", "bin")
	}
	if o.StateFile == "" {
		data := os.Getenv("XDG_DATA_HOME")
		if data == "" {
			data = filepath.Join(home, ".local", "share")
		}
		o.StateFile = filepath.Join(data, "mosquitomixbay", "release.json")
	}
	if o.Client == nil {
		o.Client = &http.Client{Timeout: 60 * time.Second}
	}
}

func (o *Options) assetSuffix() string {
	return "-" + o.GOOS + "-" + o.GOARCH + ".tar.gz"
}

func platformAsset(name, osName, arch string) bool {
	return strings.HasPrefix(name, "mosquitomixbay-") &&
		strings.HasSuffix(name, "-"+osName+"-"+arch+".tar.gz")
}

// Run installs the newest signed release (or the requested one). It verifies
// the SHA256SUMS signature before reading the list and the listed hash before
// extracting anything.
func Run(ctx context.Context, opt Options) (Result, error) {
	opt.normalize()
	res := Result{}
	prev, _ := readState(opt.StateFile)
	res.Current = prev.Version

	rel, err := findRelease(ctx, &opt)
	if err != nil {
		return res, err
	}
	res.Version = releaseVersion(rel.TagName)
	res.Tag = rel.TagName
	if prev.Version != "" && versionLess(res.Version, prev.Version) && !opt.AllowDowngrade {
		return res, fmt.Errorf("release %s is older than installed %s (use --allow-downgrade to override)", res.Version, prev.Version)
	}
	if prev.Version == res.Version && !opt.Force {
		return res, nil
	}
	res.Available = true
	if opt.CheckOnly {
		return res, nil
	}

	sumsURL, ok := rel.assetURL(SumsFile)
	if !ok {
		return res, fmt.Errorf("release %s has no %s", rel.TagName, SumsFile)
	}
	sigURL, ok := rel.assetURL(SigFile)
	if !ok {
		return res, fmt.Errorf("release %s has no %s (unsigned release refused)", rel.TagName, SigFile)
	}
	sumsBody, err := download(ctx, opt.Client, sumsURL, 1<<20)
	if err != nil {
		return res, err
	}
	sigBody, err := download(ctx, opt.Client, sigURL, 1<<20)
	if err != nil {
		return res, err
	}
	if err := VerifySignedSums(sumsBody, sigBody); err != nil {
		return res, err
	}
	sums, err := ParseSums(sumsBody)
	if err != nil {
		return res, err
	}

	asset, err := releaseAsset(rel, &opt)
	if err != nil {
		return res, err
	}
	want, ok := sums[asset]
	if !ok {
		return res, fmt.Errorf("%s: %s is not listed in the signed %s", rel.TagName, asset, SumsFile)
	}
	assetURL, _ := rel.assetURL(asset)
	tmp, err := os.CreateTemp("", "mixbay-release-*")
	if err != nil {
		return res, err
	}
	defer os.Remove(tmp.Name())
	defer tmp.Close()
	if err := downloadTo(ctx, opt.Client, assetURL, tmp, maxDownload); err != nil {
		return res, err
	}
	if err := tmp.Close(); err != nil {
		return res, err
	}
	if err := VerifyFile(tmp.Name(), want); err != nil {
		return res, err
	}
	files, err := extractBinaries(tmp.Name())
	if err != nil {
		return res, err
	}
	changed, err := installBinaries(opt.BinDir, files, opt.DryRun)
	if err != nil {
		return res, err
	}
	res.Changed = changed
	res.Installed = !opt.DryRun
	if opt.DryRun {
		return res, nil
	}
	if err := writeState(opt.StateFile, State{
		Version: res.Version, Tag: res.Tag, Asset: asset, SHA256: want,
	}); err != nil {
		return res, err
	}
	return res, nil
}

func findRelease(ctx context.Context, opt *Options) (ghRelease, error) {
	if opt.Version != "" {
		tag := releaseTag(opt.Version)
		var rel ghRelease
		u := fmt.Sprintf("%s/repos/%s/releases/tags/%s", opt.APIBase, opt.Repo, url.PathEscape(tag))
		if err := getJSON(ctx, opt.Client, u, &rel); err != nil {
			return rel, err
		}
		if rel.Draft {
			return rel, fmt.Errorf("%s: draft release", tag)
		}
		return rel, nil
	}
	var list []ghRelease
	u := fmt.Sprintf("%s/repos/%s/releases?per_page=30", opt.APIBase, opt.Repo)
	if err := getJSON(ctx, opt.Client, u, &list); err != nil {
		return ghRelease{}, err
	}
	for _, rel := range list {
		if rel.Draft || rel.Prerelease {
			continue
		}
		if _, ok := rel.assetURL(SumsFile); !ok {
			continue
		}
		if _, ok := rel.assetURL(SigFile); !ok {
			continue
		}
		if _, err := releaseAsset(rel, opt); err == nil {
			return rel, nil
		}
	}
	return ghRelease{}, fmt.Errorf("no signed release with a %s-%s asset found", opt.GOOS, opt.GOARCH)
}

// releaseAsset returns the platform tarball named in the release.
func releaseAsset(rel ghRelease, opt *Options) (string, error) {
	var names []string
	for _, a := range rel.Assets {
		if platformAsset(a.Name, opt.GOOS, opt.GOARCH) {
			names = append(names, a.Name)
		}
	}
	if len(names) == 0 {
		return "", fmt.Errorf("%s: no %s-%s tarball", rel.TagName, opt.GOOS, opt.GOARCH)
	}
	sort.Strings(names)
	return names[len(names)-1], nil
}

func releaseTag(v string) string {
	v = strings.TrimSpace(v)
	if strings.HasPrefix(v, "mixbay-v") || strings.HasPrefix(v, "v") {
		return v
	}
	return "mixbay-v" + v
}

func releaseVersion(tag string) string {
	tag = strings.TrimPrefix(tag, "mixbay-")
	return strings.TrimPrefix(tag, "v")
}

var versionPart = regexp.MustCompile(`^[0-9]+`)

func versionLess(a, b string) bool {
	as, bs := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < len(as) || i < len(bs); i++ {
		var av, bv int
		if i < len(as) {
			av, _ = strconv.Atoi(versionPart.FindString(as[i]))
		}
		if i < len(bs) {
			bv, _ = strconv.Atoi(versionPart.FindString(bs[i]))
		}
		if av != bv {
			return av < bv
		}
	}
	return false
}

func extractBinaries(path string) (map[string][]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	gz, err := gzip.NewReader(f)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", filepath.Base(path), err)
	}
	defer gz.Close()
	tr := tar.NewReader(gz)
	out := map[string][]byte{}
	for {
		hdr, err := tr.Next()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, fmt.Errorf("%s: %w", filepath.Base(path), err)
		}
		if hdr.Typeflag != tar.TypeReg {
			continue
		}
		name := filepath.Base(hdr.Name)
		if !installable[name] {
			continue
		}
		if hdr.Size > maxMember {
			return nil, fmt.Errorf("%s: member too large", name)
		}
		data, err := io.ReadAll(io.LimitReader(tr, maxMember+1))
		if err != nil {
			return nil, err
		}
		if int64(len(data)) != hdr.Size {
			return nil, fmt.Errorf("%s: truncated member", name)
		}
		out[name] = data
	}
	if _, ok := out["mosquito-mixbay-tui"]; !ok {
		return nil, fmt.Errorf("%s: no mosquito-mixbay-tui binary", filepath.Base(path))
	}
	return out, nil
}

func installBinaries(binDir string, files map[string][]byte, dry bool) ([]string, error) {
	names := make([]string, 0, len(files))
	for name := range files {
		names = append(names, name)
	}
	sort.Strings(names)
	var changed []string
	for _, name := range names {
		dest := filepath.Join(binDir, name)
		if old, err := os.ReadFile(dest); err == nil && bytes.Equal(old, files[name]) {
			continue
		}
		changed = append(changed, name)
		if dry {
			continue
		}
		if err := os.MkdirAll(binDir, 0o755); err != nil {
			return nil, err
		}
		tmp, err := os.CreateTemp(binDir, "."+name+".new-")
		if err != nil {
			return nil, err
		}
		if _, err := tmp.Write(files[name]); err != nil {
			tmp.Close()
			os.Remove(tmp.Name())
			return nil, err
		}
		if err := tmp.Chmod(0o755); err != nil {
			tmp.Close()
			os.Remove(tmp.Name())
			return nil, err
		}
		if err := tmp.Close(); err != nil {
			os.Remove(tmp.Name())
			return nil, err
		}
		if err := os.Rename(tmp.Name(), dest); err != nil {
			os.Remove(tmp.Name())
			return nil, err
		}
	}
	return changed, nil
}

func readState(path string) (State, error) {
	var st State
	data, err := os.ReadFile(path)
	if err != nil {
		return st, err
	}
	err = json.Unmarshal(data, &st)
	return st, err
}

func writeState(path string, st State) error {
	data, err := json.MarshalIndent(st, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".release.json.new-")
	if err != nil {
		return err
	}
	name := tmp.Name()
	if _, err := tmp.Write(append(data, '\n')); err != nil {
		tmp.Close()
		os.Remove(name)
		return err
	}
	if err := tmp.Close(); err != nil {
		os.Remove(name)
		return err
	}
	return os.Rename(name, path)
}

func getJSON(ctx context.Context, c *http.Client, raw string, dst any) error {
	body, err := download(ctx, c, raw, 4<<20)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(body, dst); err != nil {
		return fmt.Errorf("%s: %w", raw, err)
	}
	return nil
}

func download(ctx context.Context, c *http.Client, raw string, limit int64) ([]byte, error) {
	var buf bytes.Buffer
	if err := downloadTo(ctx, c, raw, &buf, limit); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func downloadTo(ctx context.Context, c *http.Client, raw string, w io.Writer, limit int64) error {
	if err := checkURL(raw); err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, raw, nil)
	if err != nil {
		return err
	}
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s: HTTP %d", raw, resp.StatusCode)
	}
	n, err := io.Copy(w, io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return err
	}
	if n > limit {
		return fmt.Errorf("%s: response too large", raw)
	}
	return nil
}

func checkURL(raw string) error {
	u, err := url.Parse(raw)
	if err != nil {
		return fmt.Errorf("%s: %w", raw, err)
	}
	if u.Scheme == "https" {
		return nil
	}
	if u.Scheme == "http" && loopback(u.Hostname()) {
		return nil
	}
	return fmt.Errorf("%s: release URLs must be https (http only for a loopback mirror)", raw)
}

func loopback(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}
