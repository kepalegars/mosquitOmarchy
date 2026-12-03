#!/usr/bin/env bash
# setup-ableton-wires.sh — Ableton Live 12 through the Wires runtime.
#
# This replaces the old shibco Wine module. Wires is a Wine fork: the small
# .run installer from wires.sh carries the app-specific scripts; the Wine
# runtime (~409 MB, Wayland build here) and the Ableton Windows installer are
# downloaded once and cached locally. GitHub only ships this script.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_DIR="$SCRIPT_DIR/PATCH"
VARIANT="${MOSQUITOMARCHY_WIRES_VARIANT:-wl}"
RUNTIME_ROOT="${MOSQUITOMARCHY_WIRES_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/mosquitomarchy/runtime/wires}"
WIRES_ROOT="$RUNTIME_ROOT/root"
INSTALL_JSON="https://cdn.wires.sh/install/?format=json"
RUNTIME_JSON="https://cdn.wires.sh/runtimes/?format=json"
SUITE_URL="https://cdn-downloads.ableton.com/channels/12.4.7/ableton_live_suite_12.4.7_64.zip"

YES=0 UNINSTALL=0 UPDATE=0 STATUS=0 CHECK=0 LINKS=0 PURGE=0 RUNTIME_ONLY=0
while (($#)); do
  case $1 in
    -y|--yes) YES=1 ;;
    -i|--install) : ;;
    -u|--uninstall) UNINSTALL=1 ;;
    --purge) PURGE=1 ;;
    --update) UPDATE=1 ;;
    --runtime-only) RUNTIME_ONLY=1 ;;
    --status) STATUS=1 ;;
    --check-update) CHECK=1 ;;
    --links) LINKS=1 ;;
    --variant) VARIANT="${2:-wl}"; shift ;;
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done
case $VARIANT in
  wl)  CACHE="$SCRIPT_DIR/wires" ;;
  x11) CACHE="$SCRIPT_DIR/wires-x11" ;;
  *) printf 'Unknown Wires variant: %s (wl or x11)\n' "$VARIANT" >&2; exit 2 ;;
esac
WORK="${WIRES_WORK:-Ableton-${VARIANT^^}}"
MANIFEST="$CACHE/manifest.tsv"

G=$'\033[1;32m'; Y=$'\033[1;33m'; R=$'\033[1;31m'; N=$'\033[0m'
msg(){ printf '==> %s\n' "$*"; }
ok(){ printf ' %s✓%s %s\n' "$G" "$N" "$*"; }
warn(){ printf ' %s!%s %s\n' "$Y" "$N" "$*"; }
err(){ printf ' %s✗%s %s\n' "$R" "$N" "$*"; }
have(){ command -v "$1" >/dev/null 2>&1; }

mkdir -p "$CACHE" "$WIRES_ROOT/.runtimes" "$WIRES_ROOT/Works"
[[ -f $MANIFEST ]] || : > "$MANIFEST"

manifest_get(){ awk -F'\t' -v k="$1" '$1==k {print $2; exit}' "$MANIFEST"; }
manifest_set(){
  local k="$1" v="$2" tmp
  tmp="$(mktemp)"
  awk -F'\t' -v k="$k" -v v="$v" '$1!=k' "$MANIFEST" > "$tmp"
  printf '%s\t%s\n' "$k" "$v" >> "$tmp"
  mv -f "$tmp" "$MANIFEST"
}

latest_installer(){
  curl -fsSL --max-time 25 "$INSTALL_JSON" 2>/dev/null \
    | python3 -c 'import sys,json
try: names=[x["name"] for x in json.load(sys.stdin) if x["name"].startswith("Wires.Install.Ableton.Live.12+") and x["name"].endswith(".Standalone.run")]
except Exception: names=[]
print(sorted(names)[-1] if names else "")' 2>/dev/null || true
}

latest_runtime(){
  curl -fsSL --max-time 25 "$RUNTIME_JSON" 2>/dev/null \
    | VARIANT="$VARIANT" python3 -c 'import sys,json,os
v=os.environ["VARIANT"]
try: names=[x["name"] for x in json.load(sys.stdin) if x["name"].startswith("Wires.Runtime.") and x["name"].endswith(".WL-PARA.REAL.tar.zst" if v=="wl" else "-PARA.REAL.tar.zst") and (".WL-" in x["name"]) == (v=="wl")]
except Exception: names=[]
print(sorted(names)[-1] if names else "")' 2>/dev/null || true
}

sha_for(){ # name -> sha256 from the CDN .sha256 file
  local name="$1" base="${1%.run}" url
  case $name in
    *.run) url="https://cdn.wires.sh/install/$name.sha256" ;;
    *)     url="https://cdn.wires.sh/runtimes/$name.sha256" ;;
  esac
  curl -fsSL --max-time 25 "$url" 2>/dev/null | awk '{print $1}' || true
}

download_checked(){ # url dest [expected_sha]
  local url="$1" dest="$2" expected="${3:-}" tmp
  [[ -f $dest && -z $expected ]] && return 0
  if [[ -f $dest && -n $expected ]] && [[ $(sha256sum "$dest" | cut -d' ' -f1) == "$expected" ]]; then
    return 0
  fi
  tmp="$dest.part"
  msg "Downloading $(basename "$dest")"
  curl -fL --retry 3 -o "$tmp" "$url"
  if [[ -n $expected ]] && [[ $(sha256sum "$tmp" | cut -d' ' -f1) != "$expected" ]]; then
    rm -f "$tmp"; err "SHA-256 mismatch for $(basename "$dest")"; return 1
  fi
  mv -f "$tmp" "$dest"
  ok "$(basename "$dest") cached"
}

find_live_zip(){
  local z base shared dl
  shared="$(cd "$SCRIPT_DIR/.." && pwd)"
  dl="$(command -v xdg-user-dir >/dev/null 2>&1 && xdg-user-dir DOWNLOAD 2>/dev/null || echo "$HOME/Downloads")"
  for z in "$SCRIPT_DIR"/Ableton*.zip "$SCRIPT_DIR"/ableton*.zip \
           "$shared"/Ableton*.zip "$shared"/ableton*.zip \
           "$dl"/Ableton*.zip "$dl"/ableton*.zip; do
    [[ -f $z ]] || continue
    # Bootstrap and the native helper MOVE archives into the shared folder.
    # Do the same here instead of leaving a second multi-GB copy in Downloads.
    if [[ $z == "$dl"/* ]]; then
      base="$(basename "$z")"
      [[ -f "$shared/$base" ]] || mv -n -- "$z" "$shared/$base"
      z="$shared/$base"
    fi
    unzip -Z1 "$z" 2>/dev/null | grep -qiE 'Installer.*\.exe$' || continue
    printf '%s\n' "$z"
    return 0
  done
  return 1
}

prepare_assets(){
  local ins run sha rt rsha
  for c in curl unzip python3 sha256sum tar; do
    have "$c" || { err "Missing tool: $c"; return 1; }
  done
  ins="$(latest_installer)"; rt="$(latest_runtime)"
  [[ -n $ins && -n $rt ]] || { err "Could not read the Wires CDN catalogue."; return 1; }

  run="$CACHE/$ins"
  if [[ $(manifest_get installer) != "$ins" || ! -f $run ]]; then
    download_checked "https://cdn.wires.sh/install/$ins" "$run" "$(sha_for "$ins")" >&2 || return 1
    manifest_set installer "$ins"
    rm -rf "$CACHE/installer"
  fi
  local archive="$CACHE/$rt"
  if [[ $(manifest_get runtime) != "$rt" || ! -f $archive ]]; then
    sha="$(sha_for "$rt")"
    download_checked "https://cdn.wires.sh/runtimes/$rt" "$archive" "$sha" >&2 || return 1
    manifest_set runtime "$rt"
  fi

  if [[ ! -f $CACHE/installer/entrypoint.sh || $(manifest_get patch_rev) != 6 ]]; then
    rm -rf "$CACHE/installer"
    mkdir -p "$CACHE/installer"
    ( cd "$CACHE/installer" && bash "$run" --target "$CACHE/installer" --noexec ) >/dev/null
    manifest_set patch_rev 6
  fi
  # Local overrides only: let the plug installer accept --installer/--runtime.
  # The runtime archive's own root directory names the runtime, so passing
  # --runtime below is enough; no name override is needed.
  python3 - "$CACHE/installer/install.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("WIRES_CATALOGUE=0", "WIRES_CATALOGUE=1", 1)
# mosquitomarchy always passes --installer, so "install the app or only the
# runtime?" has exactly one answer: skip that menu.
marker = "# mosquitomarchy: installer given"
if marker not in s:
    needle = '    wires_ui_select "$(wires_message core.intent.question)" install values labels \'\' \'\' off || return $?\n'
    inject = ('    ' + marker + '\n'
              '    if [ -n "${WIRES_INSTALLER_INPUT:-}" ]; then\n'
              '        WIRES_UI_SELECTED=install\n'
              '    else\n'
              '        ' + needle.strip('\n') + '\n'
              '    fi\n')
    s = s.replace(needle, inject, 1)
if marker not in s:
    sys.stderr.write("warn: could not skip the Wires intent menu (upstream changed)\n")
# -y still leaves two prompts: the Work name and the settings table. Take both
# defaults in unattended runs instead of feeding canned input to a UI prompt.
marker2 = "# mosquitomarchy: unattended"
if marker2 not in s:
    needle = ('wires_ask_work_name() {  # PROMPT DEFAULT -> WIRES_ASKED_WORK\n'
              '    local prompt="$1" default="$2" terminal="${WIRES_TERMINAL_IN:-}" input=\'\'\n'
              '    WIRES_ASKED_WORK=\'\'\n')
    inject = needle + ('    ' + marker2 + '\n'
                       '    if [ "${MOSQUITOMARCHY_NONINTERACTIVE:-0}" = 1 ]; then\n'
                       '        WIRES_ASKED_WORK="$default"; return 0\n'
                       '    fi\n')
    if needle in s:
        s = s.replace(needle, inject, 1)
    else:
        sys.stderr.write("warn: could not skip the Wires work-name prompt (upstream changed)\n")
# Skipping the settings table also skips the host-permission consent: record
# that consent ourselves so wires_host_permissions_valid still passes.
marker3 = "# mosquitomarchy: unattended permissions"
if marker3 not in s:
    needle = 'wires_choose_host_permissions() {\n'
    inject = (needle +
              '    ' + marker3 + '\n'
              '    if [ "${MOSQUITOMARCHY_NONINTERACTIVE:-0}" = 1 ]; then\n'
              '        wires_host_plan_inspect || return 1\n'
              '        WIRES_HOST_PACKAGES_PLAN_KEY="$WIRES_HOST_PACKAGES_KEY"\n'
              '        WIRES_HOST_NTSYNC_PLAN_KEY="$WIRES_HOST_NTSYNC_KEY"\n'
              '        WIRES_HOST_REALTIME_PLAN_KEY="$WIRES_HOST_REALTIME_KEY"\n'
              '        WIRES_HOST_PLAN_CONTEXT="$WIRES_HOST_CONTEXT"\n'
              '        [ "$WIRES_HOST_NTSYNC_NEEDED" != 1 ] || WIRES_NTSYNC_CHOICE=enable\n'
              '        return 0\n'
              '    fi\n')
    if needle in s:
        s = s.replace(needle, inject, 1)
    else:
        sys.stderr.write("warn: could not auto-confirm Wires host permissions (upstream changed)\n")
# Insert the skip at the START of the settings loop, whatever an older patch
# left behind: an exact-line replacement used to miss already-patched caches
# and the interactive table blocked again.
marker4 = "# mosquitomarchy: unattended settings"
s = s.replace('        [ "${MOSQUITOMARCHY_NONINTERACTIVE:-0}" != 1 ] || break\n', '')
if marker4 not in s:
    start = s.find('wires_action_configure_settings() {')
    loop = s.find('    while :; do\n', start) if start >= 0 else -1
    if loop >= 0:
        inject = ('    while :; do\n'
                  '        ' + marker4 + '\n'
                  '        if [ "${MOSQUITOMARCHY_NONINTERACTIVE:-0}" = 1 ]; then\n'
                  '            wires_choose_host_permissions || return $?\n'
                  '            break\n'
                  '        fi\n')
        s = s[:loop] + inject + s[loop + len('    while :; do\n'):]
    else:
        sys.stderr.write("warn: could not skip the Wires settings table (upstream changed)\n")
# Mixbay owns the card profiles and the realtime limits. Wires' install-time
# steps would switch every USB interface to its raw pro-audio profile (breaking
# HiFi/UCM defaults such as HiFi__Line5__sink or the SSL 12 pair split) and
# write its own limits.d file. Keep both host settings under Mixbay/Omarchy.
marker6 = "# mosquitomarchy: keep card profiles with Mixbay"
if marker6 not in s:
    needle6 = 'wires_pipewire_profile() {\n'
    if needle6 in s:
        s = s.replace(needle6, needle6 + '    ' + marker6 + '\n    return 0\n', 1)
    else:
        sys.stderr.write("warn: could not disable the Wires pro-audio step (upstream changed)\n")
marker7 = "# mosquitomarchy: keep realtime limits with Mixbay"
if marker7 not in s:
    needle7 = 'wires_configure_audio_priority() {\n'
    if needle7 in s:
        s = s.replace(needle7, needle7 + '    ' + marker7 + '\n    return 0\n', 1)
    else:
        sys.stderr.write("warn: could not disable the Wires realtime-limits step (upstream changed)\n")
# The Wine-close question is the last prompt that still waits on a terminal
# during an unattended install. Ask it with gum, mosquitomarchy's own prompt.
marker8 = "# mosquitomarchy: native wine-close prompt"
if marker8 not in s:
    needle8 = ('    wires_ui_select "$(wires_message core.question.close-wine)" n values labels \\\n'
               '        "$(wires_message core.question.close-wine-help)" || return $?\n')
    inject8 = ('    ' + marker8 + '\n'
               '    if [ "${MOSQUITOMARCHY_NONINTERACTIVE:-0}" = 1 ]; then\n'
               '        WIRES_UI_SELECTED=n\n'
               '        if command -v gum >/dev/null 2>&1 && gum confirm "$(wires_message core.question.close-wine) $(wires_message core.question.close-wine-help)" --default=false </dev/tty >/dev/tty 2>&1; then\n'
               '            WIRES_UI_SELECTED=y\n'
               '        fi\n'
               '    else\n'
               '        wires_ui_select "$(wires_message core.question.close-wine)" n values labels \\\n'
               '            "$(wires_message core.question.close-wine-help)" || return $?\n'
               '    fi\n')
    if needle8 in s:
        s = s.replace(needle8, inject8, 1)
    else:
        sys.stderr.write("warn: could not add the native wine-close prompt (upstream changed)\n")
# An orphaned wineserver whose prefix was deleted cannot answer `wineserver -k`:
# its socket lived inside the prefix. Fall back to TERM on the observed server.
marker9 = "# mosquitomarchy: stop orphaned Wine processes"
if marker9 not in s:
    needle9 = ('                if ! env WINEPREFIX="$prefix" timeout 30 "$server" -k; then\n'
               '                    wires_wine_process_unchanged "$process" && return 1\n'
               '                fi\n'
               '                if [ -x "$server" ]; then env WINEPREFIX="$prefix" timeout 30 "$server" -w || return 1; fi\n')
    inject9 = ('                ' + marker9 + '\n'
               '                if ! env WINEPREFIX="$prefix" timeout 30 "$server" -k; then\n'
               '                    if wires_wine_process_unchanged "$process"; then\n'
               '                        kill -TERM -- "${process##*/}" || return 1\n'
               '                    fi\n'
               '                fi\n'
               '                if [ -x "$server" ] && [ -d "$prefix" ]; then env WINEPREFIX="$prefix" timeout 30 "$server" -w || return 1; fi\n')
    if needle9 in s:
        s = s.replace(needle9, inject9, 1)
    else:
        sys.stderr.write("warn: could not add the orphaned-wine fallback (upstream changed)\n")
# Some Wine clients ignore TERM (ntsync wait); force them after a grace period.
marker10 = "# mosquitomarchy: force stubborn Wine processes"
if marker10 not in s:
    needle10 = ('    for ((attempt=0; attempt<300; attempt++)); do\n'
                '        wires_wine_process_unchanged "$1" || return 0\n'
                '        sleep 0.1 || return 1\n'
                '    done\n')
    inject10 = ('    ' + marker10 + '\n'
                '    for ((attempt=0; attempt<300; attempt++)); do\n'
                '        wires_wine_process_unchanged "$1" || return 0\n'
                '        [ "$attempt" -ne 100 ] || kill -KILL -- "${1##*/}" 2>/dev/null || true\n'
                '        sleep 0.1 || return 1\n'
                '    done\n')
    if needle10 in s:
        s = s.replace(needle10, inject10, 1)
    else:
        sys.stderr.write("warn: could not add the Wine KILL fallback (upstream changed)\n")
open(p, "w", encoding="utf-8").write(s)
PY

  # Wires unpacks the zip so the .exe sits next to its split .bin payload.
  local installer
  installer="$(find_live_zip || printf '%s\n' "$CACHE/suite.zip")"
  if [[ ! -f $installer ]]; then
    warn "No Ableton Suite zip found — downloading the 12.4.7 installer from Ableton." >&2
    curl -fL --retry 3 -o "$installer" "$SUITE_URL"
  fi
  printf '%s\n' "$installer"
}

# A plugin is not self-contained: it loads its vendor's support data from a path
# inside its OWN prefix (Kilohearts -> ProgramData/Kilohearts/HeartCore.core_64,
# iZotope -> Program Files/iZotope + HKLM\Software\iZotope CorePath). Live runs
# in the Wires prefix, so that prefix needs the copy the vendor installer wrote
# into the plugin prefix. Otherwise the plugin reports its own data missing.
vendor_data_usable(){
  case "$2" in
    ProgramData/Kilohearts) [[ -f $1/HeartCore.core_64 ]] ;;
    *iZotope) compgen -G "$1/*/Cores/*.dll" >/dev/null ;;
    ProgramData/Arturia) compgen -G "$1/*/resources/*.xml" >/dev/null ;;
    *) [[ -n $(ls -A "$1" 2>/dev/null | head -1) ]] ;;
  esac
}

prefix_busy(){
  local pid
  for pid in $(pgrep -x wineserver 2>/dev/null); do
    tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -qx "WINEPREFIX=$1" && return 0
  done
  return 1
}

link_vendor_registry(){
  # iZotope does not look for its CorePath on disk: it reads the registry. A
  # prefix without those keys reports "one of the files this plug-in needs
  # cannot be found" even when Program Files/iZotope is linked.
  local src="$HOME/.wine-vst" dst="$WIRES_ROOT/Works/$WORK/environment"
  local srcwine=/usr/bin/wine dstwine='' helper c reg key
  [[ -d $src/drive_c && -d $dst/drive_c ]] || return 0
  helper="$SCRIPT_DIR/../../../../lib/wine-runtime-daw.bash"
  if [[ -f $helper ]]; then
    # shellcheck source=/dev/null
    source "$helper"
    c="$(mosquitomarchy_nspa_wine_dir)"
    if [[ -n $c ]]; then srcwine="$c/wine"; fi
  fi
  for c in "$WIRES_ROOT"/.runtimes/*/bin/wine; do
    [[ -x $c ]] && { dstwine="$c"; break; }
  done
  [[ -x $srcwine && -x $dstwine ]] || return 0
  local busy=0
  if prefix_busy "$dst"; then busy=1; fi
  reg="$(mktemp)" || return 0
  for key in 'HKLM\Software\iZotope' 'HKLM\Software\Arturia' 'HKCU\Software\Arturia'; do
    WINEPREFIX="$src" "$srcwine" reg export "$key" "$reg" /y >/dev/null 2>&1 || continue
    [[ -s $reg ]] || continue
    # Same build as the running server: the import lands in its live registry.
    WINEPREFIX="$dst" "$dstwine" reg import "$reg" >/dev/null 2>&1 \
      && ok "Windows Live registry: $key" \
      || warn "could not share $key with the Live prefix"
  done
  rm -f "$reg"
  # Leave the source server alone: it may be a yabridge host serving a DAW.
  # Never stop a server Live is using; it persists the import when it exits.
  (( busy )) || WINEPREFIX="$dst" "${dstwine%/*}/wineserver" -k >/dev/null 2>&1 || true
}

do_links(){
  # Windows Live can only load Windows DLLs, and it looks in its OWN prefix.
  # Point that prefix's standard VST folders at the plugin prefix's folders so
  # the same Windows plugins are visible to both. Nothing custom: these are the
  # same three install paths a Windows DAW scans by default.
  local src="$HOME/.wine-vst/drive_c"
  local dst="$WIRES_ROOT/Works/$WORK/environment/drive_c"
  [[ -d $dst ]] || { warn "Wires prefix not found — plugin folders left untouched."; return 0; }
  local rel s d bak
  for rel in "Program Files/Common Files/VST3" \
             "Program Files/Common Files/CLAP" \
             "Program Files/Steinberg/VSTPlugins"; do
    s="$src/$rel"
    d="$dst/$rel"
    [[ -d $s ]] || continue
    mkdir -p "$(dirname "$d")"
    [[ -L $d ]] && rm -f "$d"
    if [[ -d $d ]]; then
      # A real folder with its own plugins: leave it alone.
      [[ -z "$(ls -A "$d" 2>/dev/null)" ]] && rmdir "$d"
    fi
    [[ -e $d ]] || { ln -s "$s" "$d" && ok "Windows Live plugin folder: $rel -> $s"; }
  done
  for rel in "ProgramData/Kilohearts" \
             "ProgramData/Valhalla DSP, LLC" \
             "ProgramData/Arturia" \
             "Program Files/iZotope" \
             "Program Files (x86)/iZotope" \
             "Program Files/Arturia" \
             "Program Files (x86)/Arturia" \
             "Program Files/Common Files/sonible"; do
    s="$src/$rel"
    d="$dst/$rel"
    [[ -d $s ]] || continue
    [[ -L $d && "$(readlink -f "$d")" == "$(readlink -f "$s")" ]] && continue
    if [[ -d $d && ! -L $d ]] && vendor_data_usable "$d" "$rel"; then
      ok "Windows Live keeps its own support data: $rel"
      continue
    fi
    if [[ -e $d || -L $d ]]; then
      bak="$d.orig-$(date +%s)"
      mv -- "$d" "$bak" || { warn "could not set aside $d"; continue; }
      warn "incomplete support data moved to $(basename "$bak")"
    fi
    mkdir -p "$(dirname "$d")"
    ln -s "$s" "$d" && ok "Windows Live support data: $rel -> $s"
  done
  link_vendor_registry
  fix_launch_env
}

fix_launch_env(){
  # Wires 11.16 has no WINED3D_DCOMP_FORCE_FULL_REDRAW, and forcing Live onto
  # the offscreen class path makes its client areas black on map/expose
  # because Wires lacks the patch that restores offscreen content. The
  # runtime's own log names the fix for dropped dirty rectangles: raise
  # WIRES_REDRAW_BUFFER. Always delivering composed frames stops a region
  # whose host pixels were lost from staying black.
  local f line
  for f in "$WIRES_ROOT"/Plugs/ableton-live-12/*.launch; do
    [[ -f $f && ! -L $f ]] || continue
    grep -qx "WIRES_WORK=$WORK" "$f" || continue
    sed -i -E \
      -e '/^export WINED3D_DCOMP_FORCE_FULL_REDRAW=/d' \
      -e 's/^export WINE_X11_FORCE_OFFSCREEN_CLASS=.*/export WINE_X11_FORCE_OFFSCREEN_CLASS=off/' \
      "$f"
    for line in 'export WIRES_REDRAW_BUFFER=256' 'export WINE_DCOMP_SKIP_UNCHANGED=0'; do
      grep -qx "$line" "$f" || printf '%s\n' "$line" >> "$f"
    done
  done
}

rename_shortcut(){
  # The icon already shows the edition; keep the name short and variant-scoped.
  local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications" f
  for f in "$apps"/wires-ableton-live-12-"$WORK"-*.desktop; do
    [[ -f $f ]] || continue
    sed -i -E "s/^Name=.*/Name=Ableton Live 12 (${VARIANT^^})/" "$f"
  done
  command -v update-desktop-database >/dev/null && update-desktop-database "$apps" >/dev/null 2>&1 || true
}

do_install(){
  local exe
  exe="$(prepare_assets)" || return 1
  msg "Installing Ableton Live 12 with Wires ($VARIANT) into $WIRES_ROOT/Works/$WORK"
  MOSQUITOMARCHY_NONINTERACTIVE=1 bash "$CACHE/installer/entrypoint.sh" install \
    --installer "$exe" --runtime "$CACHE/$(manifest_get runtime)" \
    --work "$WORK" --root "$WIRES_ROOT" --language en
  local rc=$?
  ((rc)) && return "$rc"
  rename_shortcut
  do_links
  # The R2R patch is never part of an install: it is an explicit opt-in via
  # the P shortcut on the Setup row, which runs patch-ableton-wires.sh.
  # TUI runs this module directly, so no dispatcher clears the stale state.
  rm -rf -- "${XDG_CACHE_HOME:-$HOME/.cache}/mosquitomarchy/query-cache" 2>/dev/null || true
  ok "Wires installation finished"
}

do_update(){ do_install; }

do_uninstall(){
  local w="$WIRES_ROOT/Works/$WORK" apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  [[ -d $w ]] || { warn "No Wires Work at $w"; return 0; }
  msg "Removing the Wires Ableton Work: $w"
  local f exe data="${XDG_DATA_HOME:-$HOME/.local/share}" bin="${XDG_BIN_HOME:-$HOME/.local/bin}"
  local -a launchers=()
  for f in "$apps"/wires-ableton-live-12-"$WORK"-*.desktop; do
    [[ -f $f ]] || continue
    # The launcher is product-wide on the first Work and Work-suffixed later.
    exe="$(sed -n 's/^Exec=.*sh "\([^"]*\)" %.*/\1/p' "$f" | head -1)"
    [[ -n $exe ]] && launchers+=("$exe")
    rm -f -- "$f"
  done
  (( ${#launchers[@]} )) && rm -f -- "${launchers[@]}"
  rm -f -- "$data"/icons/hicolor/*/apps/wires-ableton-live-12-"$WORK"-* \
          "$data"/mime/packages/wires-ableton-live-12-"$WORK"-* \
          "$bin"/wires-ableton-live-12-"$WORK"
  # Stop Wine processes while the prefix still exists: a later install cannot
  # `wineserver -k` an orphan whose prefix directory was already deleted.
  local ws
  for ws in "$WIRES_ROOT"/.runtimes/*/bin/wineserver; do
    [[ -x $ws ]] || continue
    env WINEPREFIX="$w/environment" timeout 30 "$ws" -k >/dev/null 2>&1 || true
  done
  rm -rf -- "$w"
  command -v update-desktop-database >/dev/null && update-desktop-database "$apps" >/dev/null 2>&1 || true
  command -v update-mime-database >/dev/null && update-mime-database "$data/mime" >/dev/null 2>&1 || true
  (( PURGE )) && rm -rf -- "$CACHE"
  # TUI runs this module directly, so no dispatcher clears the stale state.
  rm -rf -- "${XDG_CACHE_HOME:-$HOME/.cache}/mosquitomarchy/query-cache" 2>/dev/null || true
  ok "Wires Ableton removed"
}

state(){
  local w="$WIRES_ROOT/Works/$WORK"
  [[ -f "$w/PLUGS.WIRES" ]] && grep -qx 'ableton-live-12' "$w/PLUGS.WIRES" \
    && [[ -d "$w/environment/drive_c" ]] && echo installed || echo missing
}

if (( CHECK )); then
  ins="$(latest_installer)"; rt="$(latest_runtime)"
  [[ $(manifest_get installer) == "$ins" && -f "$CACHE/$ins" ]] && echo 'installer:up-to-date' || echo 'installer:update'
  [[ $(manifest_get runtime) == "$rt" && -f "$CACHE/$rt" ]] && echo 'runtime:up-to-date' || echo 'runtime:update'
  exit 0
fi
if (( STATUS )); then
  s="$(state)"
  [[ $s == installed ]] && ok "Ableton Live 12 (Wires) installed in $WIRES_ROOT/Works/$WORK" \
                        || warn "Ableton Live 12 (Wires) not installed"
  exit 0
fi
if (( UNINSTALL )); then do_uninstall; exit 0; fi
if (( LINKS )); then do_links; exit 0; fi
if (( UPDATE )); then
  [[ $(state) == installed ]] || { warn "Nothing installed to update."; exit 0; }
  do_update; exit $?
fi
do_install
