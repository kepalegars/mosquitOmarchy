#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
mkdir -p "$HOME"
export XDG_CONFIG_HOME="$TMP/cfg"

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

mkdir -p "$HOME/.vst3/Serum2.vst3/Contents/x86_64-win"
printf 'MZ binary\n' > "$HOME/.vst3/Serum2.vst3/Contents/x86_64-win/Serum2.vst3"
mkdir -p "$HOME/.vst3/Native.vst3/Contents/x86_64-linux"
cp /bin/true "$HOME/.vst3/Native.vst3/Contents/x86_64-linux/Native.so"

out="$(scan_native_plugins)"
grep -qF "$HOME/.vst3/Native.vst3" <<< "$out" || { echo "fail: native VST3 bundle not scanned" >&2; exit 1; }
if grep -qF "$HOME/.vst3/Serum2.vst3" <<< "$out"; then
  echo "fail: bridged Windows bundle counted as native" >&2; exit 1
fi
