package release

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestParseSums(t *testing.T) {
	sum := sha256.Sum256([]byte("hello"))
	body := []byte(hex.EncodeToString(sum[:]) + "  file.tar.gz\n")
	got, err := ParseSums(body)
	if err != nil {
		t.Fatal(err)
	}
	if got["file.tar.gz"] != hex.EncodeToString(sum[:]) {
		t.Fatalf("unexpected entry: %v", got)
	}
	for name, body := range map[string]string{
		"traversal": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  ../evil\n",
		"missing":   "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n",
		"bad hex":   "zz  file.tar.gz\n",
		"duplicate": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  a\n" +
			"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  a\n",
		"empty": "",
	} {
		if _, err := ParseSums([]byte(body)); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestVerifySignedSums(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv(KeyEnv, base64.StdEncoding.EncodeToString(pub))
	sums := []byte("abc  file\n")
	sig, err := SignSums(sums, priv, DefaultKeyID)
	if err != nil {
		t.Fatal(err)
	}
	if err := VerifySignedSums(sums, sig); err != nil {
		t.Fatal(err)
	}
	if err := VerifySignedSums([]byte("abc  other\n"), sig); err == nil {
		t.Fatal("accepted tampered sums")
	}
	t.Setenv(KeyEnv, "")
	if err := VerifySignedSums(sums, sig); err == nil {
		t.Fatal("accepted an unknown key")
	}
}

type releaseServer struct {
	srv   *httptest.Server
	asset string
	files map[string][]byte
	sums  []byte
	sig   []byte
}

func newReleaseServer(t *testing.T, files map[string][]byte, tag, asset string) *releaseServer {
	t.Helper()
	rs := &releaseServer{asset: asset, files: map[string][]byte{}}
	for name, body := range files {
		rs.files[name] = body
	}
	tarball := makeTarball(t, files)
	sum := sha256.Sum256(tarball)
	rs.sums = []byte(hex.EncodeToString(sum[:]) + "  " + asset + "\n")
	pub, priv, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	rs.sig, err = SignSums(rs.sums, priv, DefaultKeyID)
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv(KeyEnv, base64.StdEncoding.EncodeToString(pub))

	mux := http.NewServeMux()
	rs.files[asset] = tarball
	mux.HandleFunc("/repos/acme/mixbay/releases", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("per_page") == "" {
			http.NotFound(w, r)
			return
		}
		writeJSON(t, w, []map[string]any{releaseJSON(rs.srv.URL, tag, asset)})
	})
	mux.HandleFunc("/repos/acme/mixbay/releases/tags/"+tag, func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(t, w, releaseJSON(rs.srv.URL, tag, asset))
	})
	mux.HandleFunc("/SHA256SUMS", func(w http.ResponseWriter, _ *http.Request) { w.Write(rs.sums) })
	mux.HandleFunc("/SHA256SUMS.sig", func(w http.ResponseWriter, _ *http.Request) { w.Write(rs.sig) })
	for name := range rs.files {
		name := name
		mux.HandleFunc("/"+name, func(w http.ResponseWriter, _ *http.Request) { w.Write(rs.files[name]) })
	}
	rs.srv = httptest.NewServer(mux)
	t.Cleanup(rs.srv.Close)
	return rs
}

func releaseJSON(base, tag, asset string) map[string]any {
	return map[string]any{
		"tag_name": tag,
		"assets": []map[string]string{
			{"name": SumsFile, "browser_download_url": base + "/" + SumsFile},
			{"name": SigFile, "browser_download_url": base + "/" + SigFile},
			{"name": asset, "browser_download_url": base + "/" + asset},
		},
	}
}

func writeJSON(t *testing.T, w http.ResponseWriter, v any) {
	t.Helper()
	w.Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(w).Encode(v); err != nil {
		t.Error(err)
	}
}

func makeTarball(t *testing.T, files map[string][]byte) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	for name, body := range files {
		if err := tw.WriteHeader(&tar.Header{Name: name, Mode: 0o755, Size: int64(len(body)), Typeflag: tar.TypeReg}); err != nil {
			t.Fatal(err)
		}
		if _, err := tw.Write(body); err != nil {
			t.Fatal(err)
		}
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func testOptions(rs *releaseServer, dir string) Options {
	return Options{
		Repo: "acme/mixbay", APIBase: rs.srv.URL,
		BinDir: filepath.Join(dir, "bin"), StateFile: filepath.Join(dir, "release.json"),
		GOOS: "linux", GOARCH: "amd64",
	}
}

func TestRunInstallsSignedRelease(t *testing.T) {
	files := map[string][]byte{
		"mosquito-mixbay-tui": []byte("tui-v1"),
		"mixbay-integration":  []byte("integration-v1"),
		"mixbay-update":       []byte("update-v1"),
		"ignored.txt":         []byte("must not land in bin"),
	}
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, files, "mixbay-v1.2.0", asset)
	dir := t.TempDir()
	opt := testOptions(rs, dir)

	res, err := Run(context.Background(), opt)
	if err != nil {
		t.Fatal(err)
	}
	if !res.Installed || res.Version != "1.2.0" || len(res.Changed) != 3 {
		t.Fatalf("unexpected result: %+v", res)
	}
	for name, want := range files {
		path := filepath.Join(opt.BinDir, name)
		got, err := os.ReadFile(path)
		if name == "ignored.txt" {
			if err == nil {
				t.Fatalf("%s was installed", name)
			}
			continue
		}
		if err != nil || !bytes.Equal(got, want) {
			t.Fatalf("%s: %q, %v", name, got, err)
		}
		if info, err := os.Stat(path); err != nil || info.Mode().Perm() != 0o755 {
			t.Fatalf("%s: mode %v, %v", name, info.Mode(), err)
		}
	}
	st, err := readState(opt.StateFile)
	if err != nil || st.Version != "1.2.0" || st.SHA256 == "" {
		t.Fatalf("state: %+v, %v", st, err)
	}

	// Same version again: nothing to do.
	res, err = Run(context.Background(), opt)
	if err != nil {
		t.Fatal(err)
	}
	if res.Available || res.Installed {
		t.Fatalf("reinstalled the same release: %+v", res)
	}
}

func TestRunRefusesTamperedTarball(t *testing.T) {
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, map[string][]byte{"mosquito-mixbay-tui": []byte("tui-v1")}, "mixbay-v1.2.0", asset)
	rs.files[asset] = append([]byte{}, rs.files[asset]...)
	rs.files[asset][len(rs.files[asset])/2] ^= 0xff
	opt := testOptions(rs, t.TempDir())
	if _, err := Run(context.Background(), opt); err == nil {
		t.Fatal("accepted a tarball that does not match the signed list")
	}
	if _, err := os.Stat(filepath.Join(opt.BinDir, "mosquito-mixbay-tui")); err == nil {
		t.Fatal("installed a file after a checksum failure")
	}
}

func TestRunRefusesUnsignedAndDowngrade(t *testing.T) {
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, map[string][]byte{"mosquito-mixbay-tui": []byte("tui-v1")}, "mixbay-v1.2.0", asset)
	opt := testOptions(rs, t.TempDir())

	// A bad signature is refused before anything is read.
	rs.sig = []byte(`{"version":1,"key_id":"mbx-release-2026","sig":"AAAA"}`)
	if _, err := Run(context.Background(), opt); err == nil {
		t.Fatal("accepted a bad signature")
	}

	// Rollback protection: state says 2.0.0, release is 1.2.0.
	rs = newReleaseServer(t, map[string][]byte{"mosquito-mixbay-tui": []byte("tui-v1")}, "mixbay-v1.2.0", asset)
	opt = testOptions(rs, t.TempDir())
	if err := writeState(opt.StateFile, State{Version: "2.0.0"}); err != nil {
		t.Fatal(err)
	}
	if _, err := Run(context.Background(), opt); err == nil {
		t.Fatal("accepted a downgrade")
	}
	opt.AllowDowngrade = true
	if _, err := Run(context.Background(), opt); err != nil {
		t.Fatalf("downgrade override failed: %v", err)
	}
}

func TestRunCheckAndDryRunWriteNothing(t *testing.T) {
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, map[string][]byte{"mosquito-mixbay-tui": []byte("tui-v1")}, "mixbay-v1.2.0", asset)
	for name, prep := range map[string]func(*Options){
		"check":   func(o *Options) { o.CheckOnly = true },
		"dry-run": func(o *Options) { o.DryRun = true },
	} {
		dir := t.TempDir()
		opt := testOptions(rs, dir)
		prep(&opt)
		res, err := Run(context.Background(), opt)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if !res.Available {
			t.Fatalf("%s: update not reported", name)
		}
		if _, err := os.Stat(opt.BinDir); err == nil {
			t.Fatalf("%s: wrote to the bin dir", name)
		}
	}
}

func TestRedirectPolicyRefusesPlainHTTP(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://example.com/escaped", http.StatusFound)
	}))
	defer srv.Close()
	opt := Options{
		Repo: "acme/mixbay", APIBase: srv.URL,
		Client: &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return nil }},
	}
	opt.normalize()
	if _, err := download(context.Background(), opt.Client, srv.URL+"/start", 1024); err == nil || !strings.Contains(err.Error(), "https") {
		t.Fatalf("redirect to plain HTTP was not refused: %v", err)
	}
}

func TestExplicitPrereleaseRefused(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(t, w, map[string]any{"tag_name": "mixbay-v1.2.3", "prerelease": true})
	}))
	defer srv.Close()
	dir := t.TempDir()
	_, err := Run(context.Background(), Options{
		Repo: "acme/mixbay", APIBase: srv.URL, Version: "1.2.3",
		BinDir: filepath.Join(dir, "bin"), StateFile: filepath.Join(dir, "release.json"),
		GOOS: "linux", GOARCH: "amd64",
	})
	if err == nil || !strings.Contains(err.Error(), "prerelease") {
		t.Fatalf("explicit prerelease was not refused: %v", err)
	}
}

func TestInstallRollsBackWhenStateWriteFails(t *testing.T) {
	files := map[string][]byte{
		"mosquito-mixbay-tui": []byte("tui-v2"),
		"mixbay-update":       []byte("update-v2"),
	}
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, files, "mixbay-v1.2.0", asset)
	dir := t.TempDir()
	opt := testOptions(rs, dir)
	if err := os.MkdirAll(opt.BinDir, 0o755); err != nil {
		t.Fatal(err)
	}
	for name, old := range map[string]string{"mosquito-mixbay-tui": "tui-v1", "mixbay-update": "update-v1"} {
		if err := os.WriteFile(filepath.Join(opt.BinDir, name), []byte(old), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	blocker := filepath.Join(dir, "blocker")
	if err := os.WriteFile(blocker, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	opt.StateFile = filepath.Join(blocker, "release.json")
	if _, err := Run(context.Background(), opt); err == nil {
		t.Fatal("install succeeded though state could not be written")
	}
	for name, old := range map[string]string{"mosquito-mixbay-tui": "tui-v1", "mixbay-update": "update-v1"} {
		got, err := os.ReadFile(filepath.Join(opt.BinDir, name))
		if err != nil || string(got) != old {
			t.Fatalf("%s not rolled back: %q, %v", name, got, err)
		}
	}
}

func TestInstallRefusesNonRegularDestinationBeforeWriting(t *testing.T) {
	files := map[string][]byte{
		"mosquito-mixbay-tui": []byte("tui-v2"),
		"mixbay-update":       []byte("update-v2"),
	}
	asset := "mosquitomixbay-1.2.0-linux-amd64.tar.gz"
	rs := newReleaseServer(t, files, "mixbay-v1.2.0", asset)
	dir := t.TempDir()
	opt := testOptions(rs, dir)
	if err := os.MkdirAll(filepath.Join(opt.BinDir, "mixbay-update"), 0o755); err != nil {
		t.Fatal(err)
	}
	if _, err := Run(context.Background(), opt); err == nil {
		t.Fatal("replaced a directory named like a release binary")
	}
	if _, err := os.Stat(filepath.Join(opt.BinDir, "mosquito-mixbay-tui")); !os.IsNotExist(err) {
		t.Fatalf("partial install left a binary behind: %v", err)
	}
}
