package profiles

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strings"
)

const IndexSigFile = "index.json.sig"

type IndexSignature struct {
	Version int    `json:"version"`
	KeyID   string `json:"key_id"`
	Sig     string `json:"sig"`
}

var trustedIndexKeys = map[string]string{
	"mbx-profiles-2026": "cBRXg9bXkWK9mnE0Qx2q988zoilsem96Tc3pw3aEJB4=",
}

func VerifyIndexSignature(indexBody, sigBody []byte) error {
	var sig IndexSignature
	if err := json.Unmarshal(sigBody, &sig); err != nil {
		return fmt.Errorf("%s: %w", IndexSigFile, err)
	}
	if sig.Version != 1 {
		return fmt.Errorf("%s: unsupported version %d", IndexSigFile, sig.Version)
	}
	raw, err := base64.StdEncoding.DecodeString(sig.Sig)
	if err != nil || len(raw) != ed25519.SignatureSize {
		return fmt.Errorf("%s: invalid signature encoding", IndexSigFile)
	}
	if pub, ok := trustedIndexKeys[sig.KeyID]; ok {
		if verifyWithKey(pub, indexBody, raw) == nil {
			return nil
		}
	}
	env := strings.TrimSpace(os.Getenv("MIXBAY_PROFILES_PUBKEY"))
	if env != "" {
		if verifyWithKey(env, indexBody, raw) == nil {
			return nil
		}
		return fmt.Errorf("%s: signature does not match MIXBAY_PROFILES_PUBKEY", IndexSigFile)
	}
	return fmt.Errorf("%s: unknown key %q or bad signature", IndexSigFile, sig.KeyID)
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

func SigningKeys() []string {
	ids := make([]string, 0, len(trustedIndexKeys))
	for id := range trustedIndexKeys {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

func KeyFingerprint(keyID string) string {
	pubB64, ok := trustedIndexKeys[keyID]
	if !ok {
		return ""
	}
	pub, err := base64.StdEncoding.DecodeString(pubB64)
	if err != nil {
		return ""
	}
	sum := sha256.Sum256(pub)
	return hex.EncodeToString(sum[:])[:16]
}

func SigningKeySummary() string {
	ids := SigningKeys()
	if len(ids) == 0 {
		return ""
	}
	parts := make([]string, 0, len(ids))
	for _, id := range ids {
		if fp := KeyFingerprint(id); fp != "" {
			parts = append(parts, id+" "+fp)
		} else {
			parts = append(parts, id)
		}
	}
	return strings.Join(parts, ", ")
}
