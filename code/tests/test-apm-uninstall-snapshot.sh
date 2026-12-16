#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APM="$ROOT/code/modules/mosquito/audio-stack/apm"
ACTIONS="$APM/mosquito-audio-plugin-manager-actions"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/cfg" XDG_CACHE_HOME="$TMP/cache"
export XDG_STATE_HOME="$TMP/state" XDG_DATA_HOME="$TMP/data"
export VST_STATE_DIR="$TMP/apm-state" APM_WINE_PREFIX="$TMP/home/.wine-vst"
export FAKE_WINE_LOG="$TMP/wine.log" YABRIDGECTL_LOG="$TMP/yabridgectl.log"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" \
  "$XDG_DATA_HOME/applications" "$VST_STATE_DIR" "$TMP/bin" \
  "$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3"

cat > "$TMP/bin/wine" <<'EOF'
#!/bin/sh
printf 'wine %s\n' "$*" >> "$FAKE_WINE_LOG"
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

run_actions() { PATH="$TMP/bin:$PATH" bash "$ACTIONS" "$@"; }
snapshot_count() {
  find "$XDG_STATE_HOME/audio-plugin-manager/prefix-backups" -maxdepth 1 \
    -type f -name '*.tar.zst' 2>/dev/null | wc -l
}

# Settings default to Off and persist in prefs.
run_actions status-json | jq -e '.backup_before_uninstall == false' >/dev/null || {
  echo "fail: uninstall snapshots must default off" >&2; exit 1; }
if run_actions set-backup-before-uninstall maybe >/dev/null 2>&1; then
  echo "fail: invalid uninstall snapshot pref accepted" >&2; exit 1
fi
run_actions set-backup-before-uninstall yes
grep -qx 'BACKUP_BEFORE_UNINSTALL="yes"' "$XDG_CONFIG_HOME/audio-plugin-manager/prefs" || {
  echo "fail: uninstall snapshot pref not saved" >&2; exit 1; }
run_actions status-json | jq -e '.backup_before_uninstall == true' >/dev/null || {
  echo "fail: uninstall snapshot status not reported" >&2; exit 1; }
run_actions set-backup-before-uninstall no

# Off: the vendor uninstaller runs without a snapshot.
offdir="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/VendorOff"
off="$offdir/PluginOff.vst3"
mkdir -p "$offdir"; printf 'plugin\n' > "$off"; printf 'unins\n' > "$offdir/unins000.exe"
run_actions uninstall-batch "vst:vst3:$off" >/dev/null || {
  echo "fail: uninstall with snapshots off failed" >&2; exit 1; }
grep -qF "$offdir/unins000.exe" "$FAKE_WINE_LOG" || {
  echo "fail: uninstaller did not run" >&2; exit 1; }
[[ $(snapshot_count) == 0 ]] || {
  echo "fail: off setting still took a snapshot" >&2; exit 1; }

# On: snapshot before the uninstaller, named after the plugin. Two plugins of
# one suite in the same batch share a single snapshot window.
run_actions set-backup-before-uninstall yes
d1="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/VendorOne"
d2="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/VendorTwo"
p1="$d1/PluginOne.vst3"; p2="$d2/PluginTwo.vst3"
mkdir -p "$d1" "$d2"
printf 'one\n' > "$p1"; printf 'one\n' > "$d1/unins000.exe"
printf 'two\n' > "$p2"; printf 'two\n' > "$d2/unins000.exe"

run_actions uninstall-batch "vst:vst3:$p1" "vst:vst3:$p2" >/dev/null || {
  echo "fail: suite uninstall failed" >&2; exit 1; }
grep -qF "$d1/unins000.exe" "$FAKE_WINE_LOG" || {
  echo "fail: first suite uninstaller did not run" >&2; exit 1; }
grep -qF "$d2/unins000.exe" "$FAKE_WINE_LOG" || {
  echo "fail: second suite uninstaller did not run" >&2; exit 1; }
[[ $(snapshot_count) == 1 ]] || {
  echo "fail: expected one snapshot for the suite, got $(snapshot_count)" >&2; exit 1; }
archive="$(find "$XDG_STATE_HOME/audio-plugin-manager/prefix-backups" \
  -maxdepth 1 -type f -name '*.tar.zst' | head -1)"
[[ $(basename "$archive") == *before-uninstall-PluginOne.tar.zst ]] || {
  echo "fail: archive is not named after the plugin: $(basename "$archive")" >&2; exit 1; }
jq -e '.label == "before-uninstall-PluginOne"' "${archive%.tar.zst}.json" >/dev/null || {
  echo "fail: snapshot label does not name the plugin" >&2; exit 1; }

# After the skip window, another uninstall takes a fresh snapshot.
d3="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/VendorThree"
p3="$d3/PluginThree.vst3"
mkdir -p "$d3"; printf 'three\n' > "$p3"; printf 'three\n' > "$d3/unins000.exe"
APM_BEFORE_UNINSTALL_WINDOW=0 run_actions uninstall-batch "vst:vst3:$p3" >/dev/null || {
  echo "fail: post-window uninstall failed" >&2; exit 1; }
[[ $(snapshot_count) == 2 ]] || {
  echo "fail: expected a fresh snapshot after the window, got $(snapshot_count)" >&2; exit 1; }
find "$XDG_STATE_HOME/audio-plugin-manager/prefix-backups" -maxdepth 1 \
  -type f -name '*before-uninstall-PluginThree.tar.zst' | grep -q . || {
  echo "fail: second snapshot not named after its plugin" >&2; exit 1; }

echo 'ok: uninstall snapshots are off by default, named after the plugin and share a suite window'
