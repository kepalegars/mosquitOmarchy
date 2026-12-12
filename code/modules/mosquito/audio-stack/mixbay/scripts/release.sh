#!/usr/bin/env bash
# Build, checksum, sign and optionally publish a Mixbay release.
#
# The updater (mixbay-update) only installs releases whose SHA256SUMS carries a
# valid signature from a key baked into it. This script is the signing side.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUI="$ROOT/tui-go"
VERSIONS="$ROOT/../../../../../VERSIONS"
VERSION_FILE="$ROOT/../../../../../VERSION"
OUT="${MIXBAY_RELEASE_DIR:-$HOME/mixbay-releases}"
PUBLISH=0
for a in "$@"; do case "$a" in
  --publish) PUBLISH=1 ;;
  --out=*) OUT="${a#*=}" ;;
  -h|--help) echo "usage: $0 [--publish] [--out=DIR]"; exit 0 ;;
  *) echo "unknown option: $a" >&2; exit 2 ;;
esac; done

VERSION="$(awk -F= '$1=="mixbay"{print $2; exit}' "$VERSIONS" 2>/dev/null || true)"
[[ -n $VERSION ]] || VERSION="$(cat "$VERSION_FILE" 2>/dev/null || true)"
[[ -n $VERSION ]] || { echo "no mixbay version in VERSIONS or VERSION" >&2; exit 1; }

ASSET="mosquitomixbay-$VERSION-linux-amd64.tar.gz"
STAGE="$(mktemp -d)"
trap 'rm -rf -- "$STAGE"' EXIT
mkdir -p "$OUT"

msg(){ printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok(){ printf ' \033[1;32m✓\033[0m %s\n' "$*"; }

msg "building Mixbay $VERSION"
(cd "$TUI" && go build -trimpath -buildvcs=false \
  -ldflags "-X main.appVersion=$VERSION" -o "$STAGE/mosquito-mixbay-tui" .)
for cmd in mixbay-integration mixbay-update; do
  (cd "$TUI" && go build -trimpath -buildvcs=false -o "$STAGE/$cmd" "./cmd/$cmd")
done
printf 'version=%s\ncommit=%s\n' "$VERSION" "$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)" \
  > "$STAGE/VERSION"

tar -C "$STAGE" -czf "$OUT/$ASSET" .
(cd "$OUT" && sha256sum "$ASSET" > SHA256SUMS)
ok "$OUT/$ASSET"

msg "signing SHA256SUMS"
(cd "$TUI" && go run ./cmd/releasesig -sums "$OUT/SHA256SUMS" -sig "$OUT/SHA256SUMS.sig")
(cd "$TUI" && go run ./cmd/releasesig -verify -sums "$OUT/SHA256SUMS" -sig "$OUT/SHA256SUMS.sig")
ok "signature verified"

if (( PUBLISH )); then
  command -v gh >/dev/null 2>&1 || { echo "gh not found; upload manually" >&2; exit 1; }
  tag="mixbay-v$VERSION"
  msg "publishing $tag"
  gh release create "$tag" \
    "$OUT/$ASSET" "$OUT/SHA256SUMS" "$OUT/SHA256SUMS.sig" \
    --title "Mixbay $VERSION" \
    --notes "Signed Mixbay $VERSION release. Users install it with: mixbay-update"
  ok "published $tag"
else
  msg "not published; upload the three files from $OUT to a GitHub release tagged mixbay-v$VERSION"
fi
