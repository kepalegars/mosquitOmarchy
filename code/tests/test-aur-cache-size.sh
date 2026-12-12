#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ACTIONS="$ROOT/code/main tui/mosquitomarchy-actions"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_CACHE_HOME="$TMP/cache"
mkdir -p "$HOME"

eval "$(sed -n '/^_size_text_kb(){/,/^}/p' "$ACTIONS")"
eval "$(sed -n '/^_aur_cache_file(){/,/^}/p' "$ACTIONS")"
eval "$(sed -n '/^_aur_cache_kb(){/,/^}/p' "$ACTIONS")"

[[ $(_size_text_kb 'Installed Size  : 2.00 MiB') == 2048 ]]
[[ $(_size_text_kb 'Installed Size  : 512.00 KiB') == 512 ]]
! _size_text_kb ''
! _size_text_kb 'Name            : foo'

make_pkg(){ # <file> <version> <bytes>
  rm -rf "$TMP/pkg"
  mkdir -p "$TMP/pkg"
  cat > "$TMP/pkg/.PKGINFO" <<EOF
pkgname = foobar
pkgbase = foobar
pkgver = $2
pkgdesc = test
url = https://example.invalid
builddate = 0
packager = test
size = $3
arch = any
license = MIT
EOF
  bsdtar --zstd -cf "$1" -C "$TMP/pkg" .PKGINFO
}

d="$XDG_CACHE_HOME/yay/foobar"
mkdir -p "$d"
make_pkg "$d/foobar-1.0-1-any.pkg.tar.zst" 1.0-1 2048000
touch -d '2020-01-01' "$d/foobar-1.0-1-any.pkg.tar.zst"
make_pkg "$d/foobar-2.0-1-any.pkg.tar.zst" 2.0-1 4096000
make_pkg "$d/foobar-debug-3.0-1-any.pkg.tar.zst" 3.0-1 8192000

[[ $(_aur_cache_file foobar) == "$d/foobar-2.0-1-any.pkg.tar.zst" ]]
[[ $(_aur_cache_kb foobar) == 4000 ]]
! _aur_cache_file nosuchpkg
! _aur_cache_kb nosuchpkg

echo 'ok: AUR install size comes from the cached built package'
