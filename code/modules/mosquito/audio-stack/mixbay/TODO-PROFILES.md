# TODO — profile system (v1 → v2)

Deferred on purpose. Each item is a real gap, not a nice-to-have; keep the
profile format stable while closing them.

Shipped since the first pass: two-tab library with search, bulk install,
profile-owned integrations (`oscmix`, `evo-raw`) pinned by sha256, direct RME
`spec.upstream` updates, credits/info, one-shot repo check, uninstall of every
card including the seeded snapshots, duplicate detection by USB identity
(VID/PID, then card_match, then display name).

## 1. Split the EVO renderer into composable blocks

Done: `evo_tui.go` already drew the blocks as separate functions, and the
renderers now take their page list from `ui.blocks` (`ui_blocks.go`). The
preset (or the native device id) still picks the input model — EVO grid,
single control, levels only — while a declared composition chooses which of
`tabBar`, `controlsGrid`/`controlsSingle`, `mixerGrid`, `levelsColumns`,
`statusBar` and `help` are drawn. An `auto` card with a controls/mixer grid
now renders the grid (SSL 12); an `auto` card with no controls and no mixer
stays on its openers (RME). Shipped EVO 4/8, UGM192 and Move frames were
diffed byte-for-byte against the previous build and are unchanged.

## 2. Generic USB/HID interpreter + `mixbay-reverse propose` (open)

ALSA level 1 already works for imported cards (`card_match`, volumes/mutes).
Still missing:
- declarative hardware bindings in the card (ALSA control names, HID report
  ids/ranges, HTTP endpoints) instead of transport-specific Go code;
- USB/HID interpreter driven by those bindings.

`propose` shipped (2026-12-12): `mixbay-reverse propose [--dir DIR] [--out FILE]`
turns one captured card directory into a draft `card.json` through
`mosquito-mixbay-tui profiles-propose`, i.e. the Go schema validator. Roles and
caps come from the captured labels, channel counts from the highest index,
candidate counts are shown as confidence. USB bindings stay manual until the
binding schema exists.

## 3. Declarative meter bindings

Done: `hardware.meters` (`node`, `capture`, `playback`, `floor_db`) is parsed,
validated, carried into `drivers.Spec.Meters`, and drives node discovery, the
channel count, the Levels bars and the scale. A declared binding is
authoritative: a missing node means no meters, never another card's fallback.
Absent keeps the historical EVO/UGM discovery.

A composition without `levelsColumns` has no meter surface by design; the
renderer work that makes a declared composition reachable is §1, now done.
`single-pair` declares `controlsSingle` and gets the meters only when its
card adds `levelsColumns`.

## 5. Captures in the client (open, not needed yet)

Import downloads only `card.json`; captures remain in the repo. If a Mixbay
screen ever displays capture-derived data, add opt-in per-capture download with
the same sha256 + validation path.

## 6. Integration supply chain (done)

Done: `index.json.sig` (Ed25519) is verified before any card or integration is
trusted, and the client refuses an unsigned index (loopback mirrors excepted).
A replay of an older signed index is refused through the stored revision.
Integration files are re-hashed when reused, so a local edit is caught.
`mosquito-mixbay-actions profiles-trust` prints the baked-in keys. See
`docs/SECURITY.md`.

Remaining, tracked as §7: a compromised **binary** is only detectable, not
prevented from inside itself.

## 7. Binary provenance (done)

Releases are signed and verified in the update path:

- `scripts/release.sh` builds the binaries (reproducible flags), writes
  `SHA256SUMS` and signs it (`SHA256SUMS.sig`, Ed25519 `mbx-release-2026`).
- `mixbay-update` verifies that signature with the public key baked into it,
  checks the tarball against the signed list, then replaces the binaries
  atomically. An unsigned release, a bad hash, or a downgrade is refused.
- `setup-mosquitomixbay.sh --from-release` delegates to `mixbay-update`
  instead of building; local builds remain the default and the first-install
  path.
- Integrations: `mixbay-integration` (small standalone binary, same `profiles`
  package) serves `list`/`fetch`/`script`/`install`.
  `audio-foundation.sh` uses it to fetch and to resolve the script it runs,
  and keeps a fallback for installs made before it existed.

Reproducible flags (`-trimpath -buildvcs=false`) and the deployed sha256
remain the offline check. See `docs/SECURITY.md`.

