package profiles

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

const DefaultRepoURL = "https://raw.githubusercontent.com/kepalegars/mosquito-mixbay-profiles/main"

type IndexCard struct {
	ID       string  `json:"id"`
	Display  string  `json:"display"`
	Vendor   string  `json:"vendor"`
	Version  string  `json:"version"`
	Native   bool    `json:"native"`
	Path     string  `json:"path"`
	SHA256   string  `json:"sha256"`
	Upstream string  `json:"upstream,omitempty"`
	Credits  Credits `json:"credits,omitempty"`
}

type Index struct {
	SchemaVersion int                    `json:"schema_version"`
	Name          string                 `json:"name"`
	Revision      string                 `json:"revision"`
	Cards         []IndexCard            `json:"cards"`
	Integrations  map[string]Integration `json:"integrations,omitempty"`
}

type Integration struct {
	Version string            `json:"version"`
	Path    string            `json:"path"`
	Files   map[string]string `json:"files"`
}

func (ix Index) Card(id string) (IndexCard, bool) {
	for _, c := range ix.Cards {
		if c.ID == id {
			return c, true
		}
	}
	return IndexCard{}, false
}

func RepoURL() string {
	if v := strings.TrimSpace(os.Getenv("MIXBAY_PROFILES_URL")); v != "" {
		return normalizeRepoURL(v)
	}
	data, err := os.ReadFile(filepath.Join(ConfigDir(), "profiles.json"))
	if err == nil {
		var cfg struct {
			URL string `json:"url"`
		}
		if json.Unmarshal(data, &cfg) == nil && strings.TrimSpace(cfg.URL) != "" {
			return normalizeRepoURL(cfg.URL)
		}
	}
	return DefaultRepoURL
}

func RepoPageURL() string {
	u := RepoURL()
	if rest, ok := strings.CutPrefix(u, "https://raw.githubusercontent.com/"); ok {
		parts := strings.Split(rest, "/")
		if len(parts) >= 3 {
			return "https://github.com/" + parts[0] + "/" + parts[1]
		}
	}
	return u
}

func SetRepoURL(raw string) (string, error) {
	target := normalizeRepoURL(strings.TrimSpace(raw))
	u, err := url.Parse(target)
	if err != nil || u.Host == "" || (u.Scheme != "https" && u.Scheme != "http") {
		return "", errors.New("profile URL must be https")
	}
	if u.Scheme == "http" && !loopbackHost(u.Hostname()) {
		return "", errors.New("profile URL must use https (http is only accepted for a local mirror)")
	}
	path := filepath.Join(ConfigDir(), "profiles.json")
	data, _ := json.MarshalIndent(struct {
		URL string `json:"url"`
	}{URL: target}, "", "  ")
	if err := WriteFileAtomic(path, append(data, '\n')); err != nil {
		return "", err
	}
	_ = os.Remove(revisionFile())
	return target, nil
}

func loopbackHost(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func normalizeRepoURL(u string) string {
	u = strings.TrimSuffix(strings.TrimSpace(u), "/")
	u = strings.TrimSuffix(u, "/index.json")
	if strings.HasPrefix(u, "https://github.com/") {
		rest := strings.TrimPrefix(u, "https://github.com/")
		parts := strings.Split(rest, "/")
		if len(parts) == 2 {
			return "https://raw.githubusercontent.com/" + rest + "/main"
		}
		if len(parts) >= 4 && parts[2] == "tree" {
			return "https://raw.githubusercontent.com/" + parts[0] + "/" + parts[1] + "/" + strings.Join(parts[3:], "/")
		}
	}
	return u
}

var HTTPClient = &http.Client{Timeout: 15 * time.Second}

func checkFetchURL(raw string) error {
	u, err := url.Parse(raw)
	if err != nil {
		return fmt.Errorf("%s: %w", raw, err)
	}
	if u.Scheme == "https" || (u.Scheme == "http" && loopbackHost(u.Hostname())) {
		return nil
	}
	return fmt.Errorf("%s: profile URLs must be https (http only for a loopback mirror)", raw)
}

func get(ctx context.Context, raw string) ([]byte, error) {
	if err := checkFetchURL(raw); err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, raw, nil)
	if err != nil {
		return nil, err
	}
	client := *HTTPClient
	next := client.CheckRedirect
	client.CheckRedirect = func(req *http.Request, via []*http.Request) error {
		if len(via) >= 10 {
			return errors.New("stopped after 10 redirects")
		}
		if err := checkFetchURL(req.URL.String()); err != nil {
			return err
		}
		if next != nil {
			return next(req, via)
		}
		return nil
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("%s: HTTP %d", raw, resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	return body, nil
}

func ValidateIndex(ix Index) error {
	if ix.SchemaVersion != SchemaVersion {
		return fmt.Errorf("index schema_version = %d, want %d", ix.SchemaVersion, SchemaVersion)
	}
	seen := map[string]bool{}
	for _, c := range ix.Cards {
		if !ValidID(c.ID) {
			return fmt.Errorf("index: invalid card id %q", c.ID)
		}
		if seen[c.ID] {
			return fmt.Errorf("index: duplicate card id %q", c.ID)
		}
		seen[c.ID] = true
		if !strings.HasPrefix(c.Path, "cards/") || !strings.HasSuffix(c.Path, "/card.json") ||
			!safeRelPath(c.Path) {
			return fmt.Errorf("index: unsafe path %q for %s", c.Path, c.ID)
		}
		if len(c.SHA256) != 64 || strings.Trim(c.SHA256, "0123456789abcdef") != "" {
			return fmt.Errorf("index: invalid sha256 for %s", c.ID)
		}
		if c.Upstream != "" && !ValidUpstreamURL(c.Upstream) {
			return fmt.Errorf("index: unsafe upstream URL for %s", c.ID)
		}
	}
	for name, integ := range ix.Integrations {
		if !ValidID(name) {
			return fmt.Errorf("index: invalid integration name %q", name)
		}
		if integ.Path != "integrations/"+name || !safeRelPath(integ.Path) {
			return fmt.Errorf("index: unsafe integration path %q for %s", integ.Path, name)
		}
		if len(integ.Files) == 0 || len(integ.Files) > 32 {
			return fmt.Errorf("index: integration %s needs 1-32 files", name)
		}
		for file, sum := range integ.Files {
			if file == "" || file == "." || strings.HasPrefix(file, ".") || file != filepath.Base(file) || strings.Contains(file, "..") {
				return fmt.Errorf("index: unsafe integration file %q in %s", file, name)
			}
			if len(sum) != 64 || strings.Trim(sum, "0123456789abcdef") != "" {
				return fmt.Errorf("index: invalid sha256 for %s/%s", name, file)
			}
		}
	}
	return nil
}

func safeRelPath(p string) bool {
	if p == "" || strings.HasPrefix(p, "/") || strings.Contains(p, "\\") {
		return false
	}
	for _, seg := range strings.Split(p, "/") {
		if seg == "" || seg == "." || seg == ".." || strings.HasPrefix(seg, ".") {
			return false
		}
	}
	return true
}

func IntegrationDir(name string) string {
	return filepath.Join(dataHome(), "mosquitomixbay", "integrations", name)
}

func integrationFileMode(file string) os.FileMode {
	if strings.HasSuffix(file, ".sh") || strings.HasSuffix(file, ".py") || strings.HasPrefix(file, "launch-") {
		return 0o755
	}
	return 0o644
}

func EnsureIntegration(ctx context.Context, name string) (string, error) {
	if !ValidID(name) {
		return "", fmt.Errorf("invalid integration name %q", name)
	}
	dir := IntegrationDir(name)
	ix, err := FetchIndex(ctx)
	if err != nil {
		cached, cerr := CachedIndex()
		if cerr != nil {
			return "", err
		}
		ix = cached
	}
	integ, ok := ix.Integrations[name]
	if !ok {
		return "", fmt.Errorf("%w: integration %s", ErrNotFound, name)
	}
	if integrationReady(dir, integ) {
		return dir, nil
	}
	base := strings.TrimSuffix(RepoURL(), "/") + "/" + integ.Path
	bodies := make(map[string][]byte, len(integ.Files))
	for file, want := range integ.Files {
		body, err := get(ctx, base+"/"+file)
		if err != nil {
			return "", err
		}
		sum := sha256.Sum256(body)
		if got := hex.EncodeToString(sum[:]); got != want {
			return "", fmt.Errorf("%s/%s: sha256 mismatch (index %s, download %s)", name, file, want, got)
		}
		bodies[file] = body
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	manifestPath := filepath.Join(dir, ".manifest.json")
	manifest, _ := json.MarshalIndent(integ, "", "  ")
	type prevFile struct {
		path string
		data []byte
		had  bool
	}
	var written []prevFile
	restore := func() {
		for i := len(written) - 1; i >= 0; i-- {
			p := written[i]
			if p.had {
				_ = WriteFileAtomicMode(p.path, p.data, integrationFileMode(filepath.Base(p.path)))
			} else {
				_ = os.Remove(p.path)
			}
		}
	}
	writeOne := func(path string, data []byte, mode os.FileMode) error {
		old, rerr := os.ReadFile(path)
		prev := prevFile{path: path, data: old, had: rerr == nil}
		if err := WriteFileAtomicMode(path, data, mode); err != nil {
			return err
		}
		written = append(written, prev)
		return nil
	}
	for file, body := range bodies {
		if err := writeOne(filepath.Join(dir, file), body, integrationFileMode(file)); err != nil {
			restore()
			return "", err
		}
	}
	if err := writeOne(manifestPath, append(manifest, '\n'), 0o644); err != nil {
		restore()
		return "", err
	}
	return dir, nil
}

func integrationReady(dir string, integ Integration) bool {
	data, err := os.ReadFile(filepath.Join(dir, ".manifest.json"))
	if err != nil {
		return false
	}
	var got Integration
	if json.Unmarshal(data, &got) != nil || got.Version != integ.Version || len(got.Files) != len(integ.Files) {
		return false
	}
	for file, sum := range integ.Files {
		if got.Files[file] != sum {
			return false
		}
		data, err := os.ReadFile(filepath.Join(dir, file))
		if err != nil {
			return false
		}
		h := sha256.Sum256(data)
		if hex.EncodeToString(h[:]) != sum {
			return false
		}
	}
	return true
}

func FetchUpstreamCard(ctx context.Context, id, url string) (Card, error) {
	if !ValidUpstreamURL(url) {
		return Card{}, fmt.Errorf("%s: refusing upstream URL %q", id, url)
	}
	body, err := get(ctx, url)
	if err != nil {
		return Card{}, err
	}
	c, issues, err := Parse(body)
	if err != nil {
		return Card{}, err
	}
	if errs := Errors(issues); len(errs) > 0 {
		return Card{}, fmt.Errorf("%s: %s", id, errs[0])
	}
	if c.Spec.ID != id {
		return Card{}, fmt.Errorf("%s: upstream card declares id %q", id, c.Spec.ID)
	}
	return c, nil
}

func CheckUpstreams(ctx context.Context) map[string]Card {
	ix, err := FetchIndex(ctx)
	if err != nil || ix.SchemaVersion == 0 {
		ix, _ = CachedIndex()
	}
	return CheckUpstreamsWithIndex(ctx, ix)
}

func CheckUpstreamsWithIndex(ctx context.Context, ix Index) map[string]Card {
	out := map[string]Card{}
	if ix.SchemaVersion == 0 {
		ix, _ = CachedIndex()
	}
	for _, m := range Installed() {
		card, _, err := Effective(m.ID)
		if err != nil {
			continue
		}
		url := card.Spec.Upstream
		if url == "" {
			if ic, ok := ix.Card(m.ID); ok {
				url = ic.Upstream
			}
		}
		if url == "" {
			continue
		}
		up, err := FetchUpstreamCard(ctx, m.ID, url)
		if err != nil {
			continue
		}
		out[m.ID] = up
	}
	return out
}

func DeployCard(c Card) error {
	if errs := Errors(Validate(c)); len(errs) > 0 {
		return fmt.Errorf("%s: %s", c.Spec.ID, errs[0])
	}
	sum := sha256.Sum256(Encode(c))
	revision := readMeta(c.Spec.ID).Revision
	if revision == "" {
		revision = "upstream"
	}
	return deployCard(c, IndexCard{ID: c.Spec.ID, SHA256: hex.EncodeToString(sum[:])}, revision)
}

func FetchIndex(ctx context.Context) (Index, error) {
	return FetchIndexAt(ctx, RepoURL())
}

func loopbackBase(base string) bool {
	u, err := url.Parse(base)
	if err != nil {
		return false
	}
	return u.Scheme == "http" && loopbackHost(u.Hostname())
}

func FetchIndexAt(ctx context.Context, base string) (Index, error) {
	body, err := get(ctx, strings.TrimSuffix(base, "/")+"/index.json")
	if err != nil {
		return Index{}, err
	}
	sigBody, sigErr := get(ctx, strings.TrimSuffix(base, "/")+"/"+IndexSigFile)
	if sigErr != nil {
		if !loopbackBase(base) {
			return Index{}, fmt.Errorf("index.json: missing %s (unsigned repo refused)", IndexSigFile)
		}
	} else if err := VerifyIndexSignature(body, sigBody); err != nil {
		return Index{}, err
	}
	var ix Index
	if err := json.Unmarshal(body, &ix); err != nil {
		return Index{}, fmt.Errorf("index.json: %w", err)
	}
	if err := ValidateIndex(ix); err != nil {
		return Index{}, err
	}
	if err := checkRevision(ix.Revision); err != nil {
		return Index{}, err
	}
	_ = saveIndexCache(body, sigBody)
	_ = recordRevision(ix.Revision)
	return ix, nil
}

func indexCacheFile() string {
	dir := os.Getenv("XDG_CACHE_HOME")
	if dir == "" {
		home, _ := os.UserHomeDir()
		dir = filepath.Join(home, ".cache")
	}
	return filepath.Join(dir, "mosquitomixbay", "profiles-index.json")
}

func indexSigCacheFile() string { return indexCacheFile() + ".sig" }

func saveIndexCache(data, sig []byte) error {
	if err := WriteFileAtomic(indexCacheFile(), data); err != nil {
		return err
	}
	if len(sig) == 0 {
		return os.Remove(indexSigCacheFile())
	}
	return WriteFileAtomic(indexSigCacheFile(), sig)
}

func CachedIndex() (Index, error) {
	data, err := os.ReadFile(indexCacheFile())
	if err != nil {
		return Index{}, err
	}
	sig, sigErr := os.ReadFile(indexSigCacheFile())
	if sigErr != nil {
		if !loopbackBase(RepoURL()) {
			return Index{}, fmt.Errorf("cached index: missing %s", IndexSigFile)
		}
	} else if err := VerifyIndexSignature(data, sig); err != nil {
		return Index{}, err
	}
	var ix Index
	if err := json.Unmarshal(data, &ix); err != nil {
		return Index{}, err
	}
	if err := ValidateIndex(ix); err != nil {
		return Index{}, err
	}
	if err := checkRevision(ix.Revision); err != nil {
		return Index{}, err
	}
	return ix, nil
}

func revisionFile() string { return filepath.Join(ConfigDir(), "profiles-revision") }

func checkRevision(rev string) error {
	if rev == "" {
		return nil
	}
	last, err := os.ReadFile(revisionFile())
	if err != nil {
		return nil
	}
	if strings.TrimSpace(string(last)) <= rev {
		return nil
	}
	if strings.TrimSpace(os.Getenv("MIXBAY_ALLOW_DOWNGRADE")) != "" {
		return nil
	}
	return fmt.Errorf("index revision %s is older than the last accepted %s (set MIXBAY_ALLOW_DOWNGRADE=1 to override)", rev, strings.TrimSpace(string(last)))
}

func recordRevision(rev string) error {
	if rev == "" {
		return nil
	}
	last, _ := os.ReadFile(revisionFile())
	if strings.TrimSpace(string(last)) >= rev {
		return nil
	}
	return WriteFileAtomic(revisionFile(), []byte(rev+"\n"))
}

func fetchCard(ctx context.Context, base string, ic IndexCard) (Card, error) {
	body, err := get(ctx, strings.TrimSuffix(base, "/")+"/"+ic.Path)
	if err != nil {
		return Card{}, err
	}
	sum := sha256.Sum256(body)
	if got := hex.EncodeToString(sum[:]); got != ic.SHA256 {
		return Card{}, fmt.Errorf("%s: sha256 mismatch (index %s, download %s)", ic.ID, ic.SHA256, got)
	}
	c, issues, err := Parse(body)
	if err != nil {
		return Card{}, err
	}
	if errs := Errors(issues); len(errs) > 0 {
		return Card{}, fmt.Errorf("%s: %s", ic.ID, errs[0])
	}
	if c.Spec.ID != ic.ID {
		return Card{}, fmt.Errorf("%s: card declares id %q", ic.ID, c.Spec.ID)
	}
	return c, nil
}

type ImportResult struct {
	ID      string `json:"id"`
	Display string `json:"display"`
	Version string `json:"version"`
	Updated bool   `json:"updated"`
	Setup   string `json:"setup,omitempty"`
	Err     error  `json:"-"`
}

// Import downloads the selected profiles from the repo and deploys them.
// Only the card JSON is fetched; captures and raw sessions stay remote.
//
// shortcut: card.json only; add opt-in capture download when a screen uses it
// (TODO-PROFILES.md §5).
func Import(ctx context.Context, ids []string) ([]ImportResult, error) {
	var out []ImportResult
	var remote []string
	for _, id := range ids {
		if _, err := os.Stat(upstreamFile(id)); err != nil && IsNative(id) {
			c, was, err := InstallNative(id)
			if err != nil {
				out = append(out, ImportResult{ID: id, Err: err})
				continue
			}
			out = append(out, ImportResult{
				ID: id, Display: c.Spec.Display, Version: c.Spec.Version,
				Setup: c.Spec.Setup, Updated: was,
			})
			continue
		}
		remote = append(remote, id)
	}
	if len(remote) == 0 {
		return out, nil
	}
	ix, err := FetchIndex(ctx)
	if err != nil {
		return nil, err
	}
	base := RepoURL()
	for _, id := range remote {
		res := ImportResult{ID: id}
		ic, ok := ix.Card(id)
		if !ok {
			if c, was, nerr := InstallNative(id); nerr == nil {
				res.Display, res.Version = c.Spec.Display, c.Spec.Version
				res.Setup, res.Updated = c.Spec.Setup, was
				out = append(out, res)
				continue
			}
			res.Err = fmt.Errorf("%w: %s", ErrNotFound, id)
			out = append(out, res)
			continue
		}
		res.Display, res.Version = ic.Display, ic.Version
		card, err := fetchCard(ctx, base, ic)
		if err != nil {
			res.Err = err
			out = append(out, res)
			continue
		}
		res.Setup = card.Spec.Setup
		_, statErr := os.Stat(upstreamFile(id))
		res.Updated = statErr == nil
		if err := deployCard(card, ic, ix.Revision); err != nil {
			res.Err = err
			out = append(out, res)
			continue
		}
		out = append(out, res)
	}
	return out, nil
}

func restoreFile(path string, data []byte, existed bool) {
	if existed {
		_ = WriteFileAtomic(path, data)
		return
	}
	_ = os.Remove(path)
}

func deployCard(c Card, ic IndexCard, revision string) error {
	id := c.Spec.ID
	if err := os.MkdirAll(filepath.Dir(upstreamFile(id)), 0o755); err != nil {
		return err
	}
	upPath, metaPath, remPath := upstreamFile(id), metaFile(id), removedFile(id)
	oldUp, upErr := os.ReadFile(upPath)
	oldMeta, metaErr := os.ReadFile(metaPath)
	oldRem, remErr := os.ReadFile(remPath)
	if err := WriteFileAtomic(upPath, Encode(c)); err != nil {
		return err
	}
	best := readMeta(id)
	if best.InstalledAt.IsZero() {
		best.InstalledAt = time.Now().UTC()
	}
	best.ID, best.Display, best.Vendor = id, c.Spec.Display, c.Spec.Vendor
	best.Version, best.Native = c.Spec.Version, false
	best.Source, best.Revision, best.SHA256 = "repo", revision, ic.SHA256
	_ = os.Remove(remPath)
	if err := writeMeta(id, best); err != nil {
		restoreFile(upPath, oldUp, upErr == nil)
		restoreFile(metaPath, oldMeta, metaErr == nil)
		if remErr == nil {
			_ = WriteFileAtomic(remPath, oldRem)
		}
		return err
	}
	return nil
}

type Offer struct {
	ID      string    `json:"id"`
	Display string    `json:"display"`
	Version string    `json:"version"`
	Kind    string    `json:"kind"`
	Index   IndexCard `json:"-"`
}

func CheckUpdates(ctx context.Context, entries []ConnEntry) ([]Offer, error) {
	ix, err := FetchIndex(ctx)
	if err != nil {
		cached, cerr := CachedIndex()
		if cerr != nil {
			return nil, err
		}
		ix = cached
	}
	var out []Offer
	for _, e := range entries {
		ic, ok := matchEntry(ix, e)
		if !ok {
			continue
		}
		if inst, _, err := Effective(ic.ID); err == nil {
			if inst.Spec.Version == ic.Version || versionLess(ic.Version, inst.Spec.Version) {
				continue
			}
			out = append(out, Offer{ID: ic.ID, Display: ic.Display, Version: ic.Version, Kind: "update", Index: ic})
			continue
		}
		out = append(out, Offer{ID: ic.ID, Display: ic.Display, Version: ic.Version, Kind: "install", Index: ic})
	}
	return out, nil
}

type ConnEntry struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Match string `json:"match"`
}

func MatchEntry(ix Index, e ConnEntry) (IndexCard, bool) { return matchEntry(ix, e) }

func matchEntry(ix Index, e ConnEntry) (IndexCard, bool) {
	if ic, ok := ix.Card(e.ID); ok {
		return ic, true
	}
	name := strings.ToLower(strings.TrimSpace(e.Name + " " + e.Match))
	entryName := strings.ToLower(strings.TrimSpace(e.Name))
	if name == "" {
		return IndexCard{}, false
	}
	nName, nEntry := alnum(name), alnum(entryName)
	for _, ic := range ix.Cards {
		d := strings.ToLower(ic.Display)
		if d != "" && (d == name || d == entryName) {
			return ic, true
		}
	}
	best, bestLen := IndexCard{}, 0
	for _, ic := range ix.Cards {
		d := strings.ToLower(ic.Display)
		if d != "" && strings.Contains(name, d) && len(d) > bestLen {
			best, bestLen = ic, len(d)
		}
	}
	if bestLen > 0 {
		return best, true
	}
	for _, ic := range ix.Cards {
		d := alnum(strings.ToLower(ic.Display))
		if d != "" && (d == nName || d == nEntry) {
			return ic, true
		}
	}
	best, bestLen = IndexCard{}, 0
	for _, ic := range ix.Cards {
		d := alnum(strings.ToLower(ic.Display))
		if d != "" && strings.Contains(nName, d) && len(d) > bestLen {
			best, bestLen = ic, len(d)
		}
	}
	if bestLen > 0 {
		return best, true
	}
	var only IndexCard
	matches := 0
	for _, ic := range ix.Cards {
		d := alnum(strings.ToLower(ic.Display))
		if nEntry != "" && strings.Contains(d, nEntry) {
			only, matches = ic, matches+1
		}
	}
	if matches == 1 {
		return only, true
	}
	return IndexCard{}, false
}

func alnum(s string) string {
	var b strings.Builder
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func VersionLess(a, b string) bool { return versionLess(a, b) }

func versionLess(a, b string) bool {
	as, bs := strings.Split(strings.TrimPrefix(a, "v"), "."), strings.Split(strings.TrimPrefix(b, "v"), ".")
	for i := 0; i < len(as) || i < len(bs); i++ {
		var av, bv int
		if i < len(as) {
			av, _ = strconv.Atoi(as[i])
		}
		if i < len(bs) {
			bv, _ = strconv.Atoi(bs[i])
		}
		if av != bv {
			return av < bv
		}
	}
	return false
}

func SortedOffers(in []Offer) []Offer {
	out := append([]Offer(nil), in...)
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}
