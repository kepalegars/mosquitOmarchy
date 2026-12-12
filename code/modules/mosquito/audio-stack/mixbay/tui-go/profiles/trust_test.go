package profiles

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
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

func testSigningKey(t *testing.T) (ed25519.PrivateKey, string) {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	id := "test-" + t.Name()
	old, had := trustedIndexKeys[id]
	trustedIndexKeys[id] = base64.StdEncoding.EncodeToString(pub)
	t.Cleanup(func() {
		if had {
			trustedIndexKeys[id] = old
		} else {
			delete(trustedIndexKeys, id)
		}
	})
	return priv, id
}

func signIndex(priv ed25519.PrivateKey, id string, body []byte) []byte {
	sig := IndexSignature{Version: 1, KeyID: id, Sig: base64.StdEncoding.EncodeToString(ed25519.Sign(priv, body))}
	out, err := json.Marshal(sig)
	if err != nil {
		panic(err)
	}
	return out
}

func TestVerifyIndexSignature(t *testing.T) {
	priv, id := testSigningKey(t)
	body := []byte(`{"schema_version":1,"revision":"2026-12-12"}`)
	sig := signIndex(priv, id, body)
	if err := VerifyIndexSignature(body, sig); err != nil {
		t.Fatalf("valid signature refused: %v", err)
	}
	if err := VerifyIndexSignature([]byte(`{"schema_version":1,"revision":"2026-12-13"}`), sig); err == nil {
		t.Fatal("tampered body accepted")
	}
	if err := VerifyIndexSignature(body, []byte(`{"version":1,"key_id":"nope","sig":"AAAA"}`)); err == nil {
		t.Fatal("unknown key accepted")
	}
	if err := VerifyIndexSignature(body, []byte(`not json`)); err == nil {
		t.Fatal("garbage signature file accepted")
	}
}

func TestVerifyIndexSignatureEnvKey(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("MIXBAY_PROFILES_PUBKEY", base64.StdEncoding.EncodeToString(pub))
	body := []byte(`{"schema_version":1}`)
	sig := base64.StdEncoding.EncodeToString(ed25519.Sign(priv, body))
	file := []byte(`{"version":1,"key_id":"fork","sig":"` + sig + `"}`)
	if err := VerifyIndexSignature(body, file); err != nil {
		t.Fatalf("env key refused: %v", err)
	}
}

func TestFetchIndexSignedAndDowngrade(t *testing.T) {
	testHome(t)
	priv, id := testSigningKey(t)
	rev := "2026-12-12"
	mux := http.NewServeMux()
	mux.HandleFunc("/index.json", func(w http.ResponseWriter, r *http.Request) {
		body, _ := json.Marshal(Index{SchemaVersion: SchemaVersion, Revision: rev})
		_, _ = w.Write(body)
	})
	mux.HandleFunc("/"+IndexSigFile, func(w http.ResponseWriter, r *http.Request) {
		body, _ := json.Marshal(Index{SchemaVersion: SchemaVersion, Revision: rev})
		_, _ = w.Write(signIndex(priv, id, body))
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()

	ix, err := FetchIndexAt(context.Background(), srv.URL)
	if err != nil {
		t.Fatalf("signed index refused: %v", err)
	}
	if ix.Revision != rev {
		t.Fatalf("revision = %q", ix.Revision)
	}
	rev = "2026-12-01"
	if _, err := FetchIndexAt(context.Background(), srv.URL); err == nil {
		t.Fatal("downgrade accepted")
	}
	t.Setenv("MIXBAY_ALLOW_DOWNGRADE", "1")
	if _, err := FetchIndexAt(context.Background(), srv.URL); err != nil {
		t.Fatalf("explicit downgrade refused: %v", err)
	}
}

func TestUnsignedHTTPSIsRefused(t *testing.T) {
	if loopbackBase("https://raw.githubusercontent.com/x/y/main") {
		t.Fatal("raw github treated as loopback")
	}
	if !loopbackBase("http://127.0.0.1:8080") || !loopbackBase("http://localhost:8080") {
		t.Fatal("loopback not detected")
	}
}

func TestCachedIndexRejectsTampering(t *testing.T) {
	testHome(t)
	priv, id := testSigningKey(t)
	body := []byte(`{"schema_version":1,"revision":"2026-12-12"}`)
	sig := signIndex(priv, id, body)
	if err := saveIndexCache(body, sig); err != nil {
		t.Fatal(err)
	}
	if _, err := CachedIndex(); err != nil {
		t.Fatalf("valid cache refused: %v", err)
	}
	if err := os.WriteFile(indexCacheFile(), []byte(`{"schema_version":1,"revision":"2026-12-12","cards":[]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := CachedIndex(); err == nil {
		t.Fatal("tampered cache accepted")
	}
}

func TestEnsureIntegrationRehashesLocalFiles(t *testing.T) {
	testHome(t)
	script := []byte("#!/usr/bin/env bash\necho ok\n")
	sum := sha256.Sum256(script)
	digest := hex.EncodeToString(sum[:])
	ix := Index{SchemaVersion: SchemaVersion, Integrations: map[string]Integration{
		"oscmix": {Version: "1", Path: "integrations/oscmix", Files: map[string]string{"setup-oscmix.sh": digest}},
	}}
	mux := http.NewServeMux()
	mux.HandleFunc("/index.json", func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(ix)
	})
	requests := 0
	mux.HandleFunc("/integrations/oscmix/setup-oscmix.sh", func(w http.ResponseWriter, r *http.Request) {
		requests++
		_, _ = w.Write(script)
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	t.Setenv("MIXBAY_PROFILES_URL", srv.URL)

	dir, err := EnsureIntegration(context.Background(), "oscmix")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "setup-oscmix.sh"), []byte("#!/usr/bin/env bash\necho pwned\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	if _, err := EnsureIntegration(context.Background(), "oscmix"); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(filepath.Join(dir, "setup-oscmix.sh"))
	if err != nil || !strings.Contains(string(got), "echo ok") {
		t.Fatalf("edited integration was not restored: %q %v", got, err)
	}
	if requests != 2 {
		t.Fatalf("file requests = %d, want 2", requests)
	}
}
