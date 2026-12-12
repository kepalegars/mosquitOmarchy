// releasesig signs or verifies a Mixbay release SHA256SUMS file.
//
//	go run ./cmd/releasesig -verify                 # check against the baked key
//	go run ./cmd/releasesig                         # sign with the local key
//	go run ./cmd/releasesig -gen /path/to/new.key   # make a key pair
package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"mosquitomarchy.local/mosquitomixbay-tui/release"
)

func main() {
	verify := flag.Bool("verify", false, "verify the signature instead of signing")
	gen := flag.String("gen", "", "generate a new private key at this path and print the public key")
	sumsPath := flag.String("sums", release.SumsFile, "checksum list")
	sigPath := flag.String("sig", release.SigFile, "detached signature")
	keyPath := flag.String("key", "", "private key file (base64); default: the local signing key")
	keyID := flag.String("id", envOr("MIXBAY_RELEASE_KEY_ID", release.DefaultKeyID), "key id written into the signature")
	flag.Parse()

	if *gen != "" {
		pub, priv, err := ed25519.GenerateKey(nil)
		if err != nil {
			fail(err)
		}
		if err := os.WriteFile(*gen, []byte(base64.StdEncoding.EncodeToString(priv)+"\n"), 0o600); err != nil {
			fail(err)
		}
		fmt.Println(base64.StdEncoding.EncodeToString(pub))
		return
	}

	sums, err := os.ReadFile(*sumsPath)
	if err != nil {
		fail(err)
	}

	if *verify {
		sig, err := os.ReadFile(*sigPath)
		if err != nil {
			fail(err)
		}
		if err := release.VerifySignedSums(sums, sig); err != nil {
			fail(err)
		}
		fmt.Println("release signature ok")
		return
	}

	if *keyPath == "" {
		*keyPath = envOr("MIXBAY_RELEASE_KEY", defaultPrivateKey())
	}
	priv := readKey(*keyPath)
	sig, err := release.SignSums(sums, priv, *keyID)
	if err != nil {
		fail(err)
	}
	if err := os.WriteFile(*sigPath, sig, 0o644); err != nil {
		fail(err)
	}
	fmt.Printf("signed %s as %s\n", *sumsPath, *keyID)
}

func envOr(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func defaultPrivateKey() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Join(home, ".config", "mosquitomixbay", "keys", release.DefaultKeyID+".key")
}

func readKey(path string) ed25519.PrivateKey {
	data, err := os.ReadFile(path)
	if err != nil {
		fail(err)
	}
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(data)))
	if err != nil || len(raw) != ed25519.PrivateKeySize {
		fail(fmt.Errorf("%s: expected a base64 %d-byte key", path, ed25519.PrivateKeySize))
	}
	return ed25519.PrivateKey(raw)
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "releasesig:", err)
	os.Exit(1)
}
