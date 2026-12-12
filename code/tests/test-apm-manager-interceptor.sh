#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/cfg"
export XDG_CACHE_HOME="$TMP/cache" XDG_DOWNLOAD_DIR="$TMP/downloads"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DOWNLOAD_DIR/Vendor"

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

declare -a installed=()
install_plugin(){ installed+=("$1 $2"); : > "$1"; }

printf 'old\n' > "$XDG_DOWNLOAD_DIR/Vendor/Old.exe"
apm_seed_manager_installers
apm_intercept_new_installer "$HOME/.wine-vst"
apm_intercept_new_installer "$HOME/.wine-vst"
((${#installed[@]} == 0)) || { echo "fail: pre-existing installer was run" >&2; exit 1; }

printf 'new installer\n' > "$XDG_DOWNLOAD_DIR/Vendor/New Setup (x64).msi"
apm_intercept_new_installer "$HOME/.wine-vst"
((${#installed[@]} == 0)) || { echo "fail: incomplete download was run" >&2; exit 1; }
apm_intercept_new_installer "$HOME/.wine-vst"
((${#installed[@]} == 1)) || { echo "fail: new installer was not intercepted" >&2; exit 1; }
[[ ${installed[0]} == *"New Setup (x64).msi $HOME/.wine-vst" ]] || {
  echo "fail: wrong installer or prefix: ${installed[0]}" >&2; exit 1; }
[[ ! -e "$XDG_DOWNLOAD_DIR/Vendor/New Setup (x64).msi" ]] || {
  echo "fail: installer still in the manager's download folder" >&2; exit 1; }
