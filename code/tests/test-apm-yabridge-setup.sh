#!/usr/bin/env bash
# The yabridge first-setup path must (a) point yabridgectl at the folders the
# manager scans instead of a config carried from another machine, and (b) drop
# the Explorer metadata an installer leaves in a vendor folder.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
mkdir -p "$HOME"
export YABRIDGE_DST="$TMP/yabridge"
export XDG_CONFIG_HOME="$TMP/cfg"
export YABRIDGE_CFG="$TMP/cfg/yabridgectl/config.toml"
mkdir -p "$(dirname "$YABRIDGE_CFG")"
cat > "$YABRIDGE_CFG" <<'EOF'
yabridge_home = "/home/someone-else/.local/share/yabridge"
plugin_dirs = [
    '/home/someone-else/Music/Audio Plugins/vst',
]
vst2_location = 'centralized'
EOF

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

if command -v yabridgectl >/dev/null 2>&1; then
  yabridge_pin_yabridgectl
  grep -qF "yabridge_home = \"$YABRIDGE_DST\"" "$YABRIDGE_CFG" || \
    grep -qF "yabridge_home = '$YABRIDGE_DST'" "$YABRIDGE_CFG" || {
    echo "fail: yabridge_home not pinned" >&2; exit 1; }
  for d in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    yabridgectl list 2>/dev/null | grep -qxF "$d" || {
      echo "fail: $d not registered" >&2; exit 1; }
  done
  if yabridgectl list 2>/dev/null | grep -qF '/home/someone-else'; then
    echo "fail: stale plugin dir kept" >&2; exit 1
  fi
fi

# A config holding nothing but a foreign yabridge_home must still be rewritten:
# grep -v exits 1 when the remainder is empty, which used to abort the write.
export XDG_CONFIG_HOME="$TMP/cfg2"
export YABRIDGE_CFG="$TMP/cfg2/yabridgectl/config.toml"
mkdir -p "$(dirname "$YABRIDGE_CFG")"
printf 'yabridge_home = "/home/someone-else/.local/share/yabridge"\n' > "$YABRIDGE_CFG"
yabridge_pin_yabridgectl
grep -qF "$YABRIDGE_DST" "$YABRIDGE_CFG" || {
  echo "fail: lone foreign yabridge_home not replaced" >&2; exit 1; }

# Windows Explorer metadata is not plugin data and is dropped on install.
mkdir -p "$VST_VST3/Arturia"
printf 'explorer metadata\n' > "$VST_VST3/Arturia/desktop.ini"
apm_clean_shared_leftovers
[[ ! -e "$VST_VST3/Arturia/desktop.ini" ]] || { echo "fail: desktop.ini kept" >&2; exit 1; }

# ISSKIN: the installer carries the string; the missing piece is the MFC42
# runtime, not a copy of ISSKINU.DLL. sonible installers are recognised by name
# too (their build compresses the string).
printf 'MZ....ISSKINU.DLL....' > "$TMP/isskin.exe"
installer_uses_isskin "$TMP/isskin.exe" || { echo "fail: ISSKIN installer not detected" >&2; exit 1; }
needs_isskin_runtime "$TMP/isskin.exe" || { echo "fail: ISSKIN runtime not required" >&2; exit 1; }
printf 'MZ....plain....' > "$TMP/plain.exe"
installer_uses_isskin "$TMP/plain.exe" && { echo "fail: false ISSKIN match" >&2; exit 1; }
needs_isskin_runtime "$TMP/plain.exe" && { echo "fail: plain installer flagged" >&2; exit 1; }
needs_isskin_runtime "$TMP/Setup smartEQ4 v1.0.1.exe" || { echo "fail: sonible installer not detected" >&2; exit 1; }

# With no override the Windows plugin folders are the wine prefix's standard
# install dirs; there is no custom store.
(
  export HOME="$TMP/home-default"
  mkdir -p "$HOME"
  unset APM_WINE_PREFIX
  # shellcheck source=/dev/null
  source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"
  [[ $VST_VST3 == "$HOME/.wine-vst/drive_c/Program Files/Common Files/VST3" ]] || {
    echo "fail: default VST3 dir is $VST_VST3, not the wine prefix's standard folder" >&2; exit 1; }
  [[ ${NATIVE_VST3_DIRS_USER[0]} == "$HOME/.vst3" ]] || {
    echo "fail: native VST3 dir is not ~/.vst3" >&2; exit 1; }
)

# XLN's installer records the VST3 folder as a Windows path; under yabridge the
# plugin is handed the canonical Z: path and aborts ("Wrong binary location").
# The install repair must rewrite only that line, keep a backup, and be a no-op
# on the next run.
xln_vendor="$VST_VST3/XLN Audio"
mkdir -p "$xln_vendor"
xln_cfg="$HOME/.wine-vst/drive_c/ProgramData/XLN Audio/XLN Online Installer/App/config.txt"
mkdir -p "$(dirname "$xln_cfg")"
cat > "$xln_cfg" <<'EOF'
vst,"C:\ProgramData\XLN Audio\VST64\"
vst3,"C:\Program Files\Common Files\VST3\XLN Audio\"
aax,"C:\Program Files\Common Files\Avid\Audio\Plug-Ins\XLN Audio\"
EOF
xln_want="Z:$(cd "$xln_vendor" && pwd -P)/"
xln_want="${xln_want//\//\\}"
apm_fix_xln_vst3_path
grep -qxF "vst3,\"$xln_want\"" "$xln_cfg" || {
  echo "fail: XLN vst3 path not rewritten to the Z: path" >&2; exit 1; }
grep -qxF 'vst,"C:\ProgramData\XLN Audio\VST64\"' "$xln_cfg" || {
  echo "fail: XLN vst entry changed" >&2; exit 1; }
grep -qxF 'aax,"C:\Program Files\Common Files\Avid\Audio\Plug-Ins\XLN Audio\"' "$xln_cfg" || {
  echo "fail: XLN aax entry changed" >&2; exit 1; }
[[ -f "$xln_cfg.mosquito.bak" ]] || { echo "fail: no XLN config backup written" >&2; exit 1; }
xln_before="$(cat "$xln_cfg")"
apm_fix_xln_vst3_path
[[ "$(cat "$xln_cfg")" == "$xln_before" ]] || {
  echo "fail: XLN config rewrite is not idempotent" >&2; exit 1; }
# No XLN vendor folder in the shared VST3 root -> leave any config alone.
rm -rf "$xln_vendor"
xln_other="$HOME/.wine-noxln/drive_c/ProgramData/XLN Audio/XLN Online Installer/App/config.txt"
mkdir -p "$(dirname "$xln_other")"
printf 'vst3,"C:\\Program Files\\Common Files\\VST3\\XLN Audio\\"\n' > "$xln_other"
apm_fix_xln_vst3_path
grep -qxF 'vst3,"C:\Program Files\Common Files\VST3\XLN Audio\"' "$xln_other" || {
  echo "fail: XLN config rewritten without an installed vendor folder" >&2; exit 1; }

# Wine's builtin msvcp140_atomic_wait.dll exports the __std_atomic_* names and
# then aborts when one is called. Checking only the exports called it a real
# runtime, so the fix reported "already present" and installed nothing -- and
# the first smart:comp3 call took the DAW down. The builtin marker must reject.
stub_pfx="$TMP/stub-pfx"
mkdir -p "$stub_pfx/drive_c/windows/system32"
printf 'MZ....Wine builtin DLL....__std_atomic_wait_get_deadline\n' \
  > "$stub_pfx/drive_c/windows/system32/msvcp140_atomic_wait.dll"
apm_has_real_msvc_atomic_wait "$stub_pfx" && {
  echo "fail: Wine builtin msvcp140_atomic_wait treated as the real runtime" >&2; exit 1; }

# A wrapper generated before the plugin prefix existed pins an EMPTY prefix. The
# DAW then falls back to ~/.wine, and grepping only for "WINEPREFIX=" called the
# wrapper pinned, so it was never rewritten.
# shellcheck source=/dev/null
source "$ROOT/code/lib/wine-runtime-daw.bash"
printf 'VST_PREFIX=""\n' > "$TMP/w-empty"
wrapper_pins_prefix "$TMP/w-empty" && {
  echo "fail: wrapper with an empty prefix treated as pinned" >&2; exit 1; }
printf 'VST_PREFIX="/home/u/.wine-vst"\n' > "$TMP/w-full"
wrapper_pins_prefix "$TMP/w-full" || {
  echo "fail: wrapper with a real prefix not recognised as pinned" >&2; exit 1; }

echo 'ok: yabridgectl points at the scanned folders; Explorer leftovers are cleaned; ISSKIN, XLN and standard-path rules hold'
