# Security model

Mixbay trusts two things: the profiles index, and the binary running on the
machine. They are handled separately.

## 1. Profile content

`index.json` is signed (`index.json.sig`, Ed25519). Mixbay verifies the
signature before reading any card or integration, and refuses an unsigned
index. That means a compromised raw host cannot swap the index together with
the card or installer it points at, even over plain HTTPS.

- Card downloads are checked against the sha256 in the signed index.
- Integration files are checked one by one against the signed index, and
  re-hashed when reused, so a local edit after install is caught.
- The last accepted revision is stored in
  `~/.config/mosquitomixbay/profiles-revision`. An older signed index is
  refused as a replay unless `MIXBAY_ALLOW_DOWNGRADE=1` is set (intended for
  deliberately switching to an older mirror).
- A loopback mirror (`http://127.0.0.1`, `http://localhost`) may be unsigned
  for development. Everything else over the network must be signed.
- `MIXBAY_PROFILES_PUBKEY` (base64 Ed25519 public key) trusts a fork or mirror
  that signs with its own key.

The public keys baked into the binary are listed by:

```bash
mosquito-mixbay-actions profiles-trust
```

## 2. The binary

A compromised binary can ignore every check above, including the signature
verification. It cannot be prevented from inside itself, only **detected**.

The build is reproducible enough to compare:

```bash
cd tui-go
go build -trimpath -buildvcs=false -o /tmp/mixbay-tui .
sha256sum /tmp/mixbay-tui
```

`setup-mosquitomixbay.sh` prints the deployed binary's sha256 with the same
flags. Rebuild from the tagged source and compare: a different hash means the
source, the toolchain or the build environment changed.

The update path should verify a release signature before replacing the binary.
Until that exists, rebuild and compare when in doubt.

### What is not covered

- A binary compromised before it is built or signed.
- A stolen signing key.
- A user who accepts a `sudo` prompt started by a compromised binary.
- `spec.upstream`: an upstream card is schema-validated but is not covered by
  the index signature, because it is fetched directly. It still cannot install
  code: integrations remain pinned by the signed index.
