#!/usr/bin/env bash
# Native Ableton's menu entry used to exec AbletonLive12 straight, so it
# inherited the session PATH (stock wine) and opened ~/.wine-vst with a second
# wine build. The wrapper must pin the patched runtime and the plugin prefix,
# and the menu entry must point at the wrapper -- including after --remove.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export XDG_DATA_HOME="$TMP/data"
unset WINELOADER WINESERVER MOSQUITOMARCHY_VST_PREFIX
mkdir -p "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin" "$HOME/.wine-vst/drive_c" \
         "$XDG_DATA_HOME/ableton-live-12/push3_opt/push3" "$XDG_DATA_HOME/applications"
printf '#!/bin/sh\n' > "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine"
chmod +x "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine"

# The fake Live reports the environment it was launched with.
cat > "$XDG_DATA_HOME/ableton-live-12/push3_opt/push3/AbletonLive12" <<'EOF'
#!/bin/sh
echo "PATH=$PATH" "WINEPREFIX=${WINEPREFIX:-}" "WINELOADER=${WINELOADER:-unset}"
EOF
chmod +x "$XDG_DATA_HOME/ableton-live-12/push3_opt/push3/AbletonLive12"
printf '[Desktop Entry]\nExec="%s" %%U\n' \
  "$XDG_DATA_HOME/ableton-live-12/push3_opt/push3/AbletonLive12" \
  > "$XDG_DATA_HOME/applications/ableton-live-12.desktop"

# shellcheck source=/dev/null
source "$ROOT/code/lib/wine-runtime-daw.bash"
mosquitomarchy_apply_daw_wine_runtime quiet
w="$HOME/.local/bin/ableton-live-native"

grep -qF "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin" "$w" || {
  echo "fail: native Live wrapper does not pin the patched runtime" >&2; exit 1; }
grep -q '^unset WINELOADER WINESERVER' "$w" || {
  echo "fail: wrapper does not drop an inherited WINELOADER" >&2; exit 1; }
grep -qF "Exec=\"$w\"" "$XDG_DATA_HOME/applications/ableton-live-12.desktop" || {
  echo "fail: menu entry does not exec the wrapper" >&2; exit 1; }

# A Wires-style WINELOADER in the environment must not survive to yabridge.
out="$(WINELOADER=/nope "$w")"
grep -q 'WINEPREFIX='"$HOME"'/.wine-vst' <<<"$out" || {
  echo "fail: wrapper did not pin ~/.wine-vst: $out" >&2; exit 1; }
grep -q 'WINELOADER=unset' <<<"$out" || {
  echo "fail: wrapper leaked WINELOADER: $out" >&2; exit 1; }

# Idempotent: a second run changes nothing (no error, same Exec).
mosquitomarchy_apply_daw_wine_runtime quiet
grep -qF "Exec=\"$w\"" "$XDG_DATA_HOME/applications/ableton-live-12.desktop" || {
  echo "fail: second apply rewrote the entry" >&2; exit 1; }

# --remove must hand the entry back to the real binary, not a deleted wrapper.
HOME="$HOME" bash "$ROOT/code/lib/daw-wine-runtime-install.sh" --remove >/dev/null
[[ ! -e $w ]] || { echo "fail: --remove kept the wrapper" >&2; exit 1; }
grep -qF "Exec=\"$XDG_DATA_HOME/ableton-live-12/push3_opt/push3/AbletonLive12\" %U" \
  "$XDG_DATA_HOME/applications/ableton-live-12.desktop" || {
  echo "fail: --remove left the entry pointing at the removed wrapper" >&2; exit 1; }

echo 'ok: native Live launches under the patched runtime with ~/.wine-vst pinned'
