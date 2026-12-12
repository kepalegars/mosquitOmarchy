// Package release verifies and installs signed Mixbay release artifacts.
//
// The release checksum list is signed like the profiles index: a detached
// Ed25519 signature over the exact SHA256SUMS bytes. The public key is baked
// into mixbay-update, so a compromised download host cannot swap the binary.
package release

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
)

const (
	SumsFile = "SHA256SUMS"
	SigFile  = "SHA256SUMS.sig"

	// DefaultKeyID is the release key used when the signer does not name one.
	DefaultKeyID = "mbx-release-2026"

	// KeyEnv overrides the baked public key (forks and tests only).
	KeyEnv = "MIXBAY_RELEASE_PUBKEY"
)

type Signature struct {
	Version int    `json:"version"`
	KeyID   string `json:"key_id"`
	Sig     string `json:"sig"`
}

// trustedKeys is the release trust root. Keep exactly one id per key: a key id
// must never be reused for a different key.
var trustedKeys = map[string]string{
	"mbx-release-2026": "utXQMq0yDnTwzhV5dRsTGjGX4ihZvgn5KLJWPp6QCus=",
}

// VerifySignedSums checks the detached signature on a SHA256SUMS file.
func VerifySignedSums(sums, sigBody []byte) error {
	var sig Signature
	if err := json.Unmarshal(sigBody, &sig); err != nil {
		return fmt.Errorf("%s: %w", SigFile, err)
	}
	if sig.Version != 1 {
		return fmt.Errorf("%s: unsupported version %d", SigFile, sig.Version)
	}
	raw, err := base64.StdEncoding.DecodeString(sig.Sig)
	if err != nil || len(raw) != ed25519.SignatureSize {
		return fmt.Errorf("%s: invalid signature encoding", SigFile)
	}
	if pub, ok := trustedKeys[sig.KeyID]; ok {
		if verifyWithKey(pub, sums, raw) == nil {
			return nil
		}
	}
	if env := strings.TrimSpace(os.Getenv(KeyEnv)); env != "" {
		if verifyWithKey(env, sums, raw) == nil {
			return nil
		}
		return fmt.Errorf("%s: signature does not match %s", SigFile, KeyEnv)
	}
	return fmt.Errorf("%s: unknown key %q or bad signature", SigFile, sig.KeyID)
}

func verifyWithKey(pubB64 string, msg, sig []byte) error {
	pub, err := base64.StdEncoding.DecodeString(pubB64)
	if err != nil || len(pub) != ed25519.PublicKeySize {
		return errors.New("bad public key")
	}
	if !ed25519.Verify(ed25519.PublicKey(pub), msg, sig) {
		return errors.New("bad signature")
	}
	return nil
}

// SignSums creates the detached signature file content for sums.
func SignSums(sums []byte, priv ed25519.PrivateKey, keyID string) ([]byte, error) {
	if len(priv) != ed25519.PrivateKeySize {
		return nil, errors.New("release: bad private key")
	}
	sig := Signature{
		Version: 1,
		KeyID:   keyID,
		Sig:     base64.StdEncoding.EncodeToString(ed25519.Sign(priv, sums)),
	}
	out, err := json.MarshalIndent(sig, "", "  ")
	if err != nil {
		return nil, err
	}
	return append(out, '\n'), nil
}
