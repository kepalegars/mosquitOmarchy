#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APM="$ROOT/code/modules/mosquito/audio-stack/apm"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/cfg" XDG_CACHE_HOME="$TMP/cache"
export XDG_STATE_HOME="$TMP/state" XDG_DATA_HOME="$TMP/data"
export VST_STATE_DIR="$TMP/apm-state"
export YABRIDGECTL_LOG="$TMP/yabridgectl.log" FAKE_WINE_LOG="$TMP/wine.log"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" \
  "$XDG_DATA_HOME/applications" "$VST_STATE_DIR" "$TMP/bin"

# External boundaries only: no real wine, no network (git), no Hyprland, no yabridge.
cat > "$TMP/bin/wineboot" <<'EOF'
#!/bin/sh
mkdir -p "$WINEPREFIX/drive_c/Program Files/Steinberg/VSTPlugins" \
  "$WINEPREFIX/drive_c/Program Files/Common Files/VST3" \
  "$WINEPREFIX/drive_c/Program Files/Common Files/CLAP"
printf 'wineboot\n' >> "$FAKE_WINE_LOG"
EOF
cat > "$TMP/bin/wine" <<'EOF'
#!/bin/sh
printf 'wine %s\n' "$*" >> "$FAKE_WINE_LOG"
p="$WINEPREFIX/drive_c/Program Files/Common Files/VST3/FakeVendor/FakePlugin.vst3/Contents/x86_64-win/FakePlugin.vst3"
mkdir -p "$(dirname "$p")"
printf 'fake vst3 payload\n' > "$p"
EOF
for cmd in hyprctl git; do
  printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/$cmd"
done
cat > "$TMP/bin/yabridgectl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$YABRIDGECTL_LOG"
EOF
cat > "$TMP/bin/wineserver" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TMP/bin/"*

installer="$TMP/FakeSetup.exe"
printf 'fake installer\n' > "$installer"
prefix="$HOME/.wine-vst"
plugin="$prefix/drive_c/Program Files/Common Files/VST3/FakeVendor/FakePlugin.vst3/Contents/x86_64-win/FakePlugin.vst3"
actions=("$APM/mosquito-audio-plugin-manager-actions")

# The abandoned install-many action must still be unknown.
if out="$(PATH="$TMP/bin:$PATH" bash "${actions[@]}" install-many "$installer" 2>&1)"; then
  echo "fail: removed install-many action still runs" >&2; exit 1
fi
grep -qF "unknown action 'install-many'" <<<"$out" || {
  echo "fail: install-many rejection unclear: $out" >&2; exit 1; }

# Normal single-file install: actions install FILE PREFIX.
out="$(PATH="$TMP/bin:$PATH" bash "${actions[@]}" install "$installer" "$prefix" 2>&1)" || {
  rc=$?
  echo "fail: actions install exited $rc" >&2
  printf '%s\n' "$out" >&2
  exit 1
}
grep -qF "installed-plugin: vst:vst3:$plugin" <<<"$out" || {
  echo "fail: install did not report the installed plugin" >&2
  printf '%s\n' "$out" >&2
  exit 1
}
[[ -f "$plugin" ]] || { echo "fail: plugin file missing after install" >&2; exit 1; }
grep -qF 'FakeSetup.exe' "$FAKE_WINE_LOG" || {
  echo "fail: installer was not passed to wine" >&2; exit 1; }
jq -e --arg prefix "$prefix" --arg file "$plugin" \
  '.plugins | length == 1 and .[keys[0]].prefix == $prefix and (.[keys[0]].files | index($file) != null)' \
  "$VST_STATE_DIR/audio-plugin-manager-state.json" >/dev/null || {
  echo "fail: plugin not tracked in the state log" >&2; exit 1; }
grep -qxF 'sync' "$YABRIDGECTL_LOG" || {
  echo "fail: post_install did not run yabridgectl sync" >&2; exit 1; }
snaps="$(find "$XDG_STATE_HOME/audio-plugin-manager/prefix-backups" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | wc -l)"
[[ $snaps == 1 ]] || { echo "fail: expected one pre-install snapshot, got $snaps" >&2; exit 1; }

echo 'ok: normal single-file install installs, tracks, syncs and snapshots once'
