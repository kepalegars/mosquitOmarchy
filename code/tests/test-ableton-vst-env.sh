#!/usr/bin/env bash
# All three Ableton installers share one VST/VST3 default: the APM folders
# under ~/Music/Audio Plugins, exposed to native hosts through environment.d.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/config"
mkdir -p "$HOME"

source "$ROOT/code/modules/Apps/ableton/vst-env.sh"
configure_ableton_vst

base="$HOME/Music/Audio Plugins"
[[ -d $base/vst && -d $base/vst3 ]] || { echo 'fail: VST folders missing' >&2; exit 1; }
conf="$XDG_CONFIG_HOME/environment.d/mosquitomarchy-vst-paths.conf"
grep -qF "VST_PATH=$HOME/.vst:$base/vst" "$conf" || { echo 'fail: VST_PATH wrong' >&2; exit 1; }
grep -qF "VST3_PATH=$HOME/.vst3:$base/vst3" "$conf" || { echo 'fail: VST3_PATH wrong' >&2; exit 1; }

# An explicit APM root wins, exactly like the linker and yabridge setup.
export AUDIOSTACK_VST_ROOT="$TMP/custom"
configure_ableton_vst
grep -qF "VST3_PATH=$HOME/.vst3:$TMP/custom/vst3" "$conf" || { echo 'fail: override ignored' >&2; exit 1; }

echo 'ok: Ableton installers share the VST/VST3 defaults'
