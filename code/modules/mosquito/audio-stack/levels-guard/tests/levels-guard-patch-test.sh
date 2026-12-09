#!/usr/bin/env bash
# Self-check for the Levels Guard QML patch: it must apply cleanly to the
# installed Omarchy audio panel (the panel it clones), keep the guard markers,
# and leave the Mixbay split sinks as their own volume sink.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
patch="$here/levels-guard-plugin/patch.py"
upstream="${OMARCHY_AUDIO_PANEL:-/usr/share/omarchy/shell/plugins/panels/audio}"

if [[ ! -f $upstream/Panel.qml ]]; then
  echo "skip: Omarchy audio panel not installed at $upstream"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp -a "$upstream/." "$tmp/"

python3 "$patch" "$tmp/Panel.qml" || { echo "patch.py failed on the installed panel"; exit 1; }
grep -qF 'levels-guard guard' "$tmp/Panel.qml" || { echo "guard marker missing"; exit 1; }
grep -qF 'name.indexOf("bluez_output.") === 0' "$tmp/Panel.qml" \
  || { echo "Bluetooth hardware fast path lost"; exit 1; }
grep -qF '/^evo[0-9]_/.test(name)' "$tmp/Panel.qml" \
  || { echo "Mixbay split sink is not kept as its own volume sink"; exit 1; }
python3 "$patch" "$tmp/Panel.qml" 2>/dev/null && { echo "second patch did not refuse"; exit 1; }

echo ok
