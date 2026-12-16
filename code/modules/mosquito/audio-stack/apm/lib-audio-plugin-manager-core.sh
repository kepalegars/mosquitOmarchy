#!/usr/bin/env bash
set -euo pipefail

export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILE_PICKER_MODE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/file-picker"
PREFS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/prefs"
FIXES_STATE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fixes.json"

APM_WINE_PREFIX="${APM_WINE_PREFIX:-$HOME/.wine-vst}"
VST_VST2="$APM_WINE_PREFIX/drive_c/Program Files/Steinberg/VSTPlugins"
VST_VST3="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3"
VST_CLAP="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/CLAP"
BIN_DIR="$HOME/.local/bin"
APPS_DIR="$HOME/.local/share/applications"
DESKTOP_SLUG="vst-standalone"

if [[ -n "${VST_STATE_DIR:-}" ]]; then
  STATE_DIR="$VST_STATE_DIR"
elif [[ -f "$SCRIPT_DIR/setup-audio-plugin-manager.sh" ]]; then
  STATE_DIR="$SCRIPT_DIR"
else
  STATE_DIR="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm"
fi
STATE_FILE="$STATE_DIR/audio-plugin-manager-state.json"
MACHINE_ID="$(cat /etc/machine-id 2>/dev/null || hostname)"

APM_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager"

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*" >&2; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }

_mq_wm_lib="$SCRIPT_DIR/../../../../lib/wine-menu.bash"
[[ -f $_mq_wm_lib ]] || _mq_wm_lib="$HOME/mosquitOmarchy/code/lib/wine-menu.bash"
if [[ -f $_mq_wm_lib ]]; then
  # shellcheck source=/dev/null
  source "$_mq_wm_lib"
else
  warn "wine-menu.bash not found ($_mq_wm_lib) — Wine menu shortcuts will not be cleaned up."
fi
unset _mq_wm_lib

_mq_elevate="$SCRIPT_DIR/../../../../lib/elevate.bash"
[[ -f $_mq_elevate ]] || _mq_elevate="$HOME/mosquitOmarchy/code/lib/elevate.bash"
if [[ -f $_mq_elevate ]]; then
  # shellcheck source=/dev/null
  source "$_mq_elevate"
fi
unset _mq_elevate

is_tty() { [[ -t 0 ]] && [[ -n ${TERM:-} && ${TERM:-} != dumb ]]; }

if [[ -n ${MOSQUITO_AUDIO_PLUGIN_MANAGER_NATIVE_UI:-} ]]; then

ui_confirm() {
  local msg="$1" no_label="${2:-No}" yes_label="${3:-Yes}"
  if is_tty; then
    local ans
    read -r -p "$msg [Y/N] " ans || return 1
    [[ $ans =~ ^[yYoO]$ ]]
    return
  fi
  if command -v omarchy-shell >/dev/null 2>&1; then
    local mel done s _mq_i
    mel=$(mktemp); done=$(mktemp); rm -f "$done"
    s=$(jq -cn --arg message "$msg" --arg sel "$mel" --arg donef "$done" \
      --arg noLabel "$no_label" --arg yesLabel "$yes_label" \
      '{message:$message,selectionFile:$sel,doneFile:$donef,noLabel:$noLabel,yesLabel:$yesLabel}')
    omarchy-shell shell summon mosquito.audio-plugin-manager "$s" >/dev/null 2>&1 || true
    for _mq_i in {1..600}; do [[ -e $done ]] && break; sleep 0.05; done   # 30 s max
    if [[ ! -e $done ]]; then
      warn "UI overlay did not answer — continuing without it"
      rm -f "$mel" "$done"
      return 1
    fi
    local ret=1
    [[ $(cat "$mel" 2>/dev/null) == yes ]] && ret=0
    rm -f "$mel" "$done"
    return $ret
  fi
  if command -v zenity >/dev/null 2>&1; then
    zenity --question --title="mosquito Audio Plugin Manager" --text="$msg" 2>/dev/null || return 1
    return 0
  fi
  warn "No GUI to ask — continuing as 'no'."
  return 1
}

ui_info() {
  if is_tty; then
    printf '%s\n' "$1"
    read -rp "Press Enter to continue… " || true
    return 0
  fi
  if command -v omarchy-shell >/dev/null 2>&1; then
    local mel done _mq_i
    mel=$(mktemp); done=$(mktemp); rm -f "$done"
    omarchy-shell shell summon mosquito.audio-plugin-manager "$(jq -cn --arg message "$1" --arg sel "$mel" --arg donef "$done" \
      '{message:$message,selectionFile:$sel,doneFile:$donef,okOnly:true}')" >/dev/null 2>&1 || true
    for _mq_i in {1..600}; do [[ -e $done ]] && break; sleep 0.05; done   # 30 s max
    if [[ ! -e $done ]]; then
      warn "UI overlay did not answer — continuing without it"
      rm -f "$mel" "$done"
      return 1
    fi
    rm -f "$mel" "$done"
    return 0
  fi
  if command -v zenity >/dev/null 2>&1; then
    zenity --info --title="$1" --text="$1" 2>/dev/null || true
    return 0
  fi
  printf '%s\n' "$1"
  return 0
}

ui_input() {
  if is_tty; then
    printf '%s\n> ' "$1" >&2
    local ans
    read -r ans || return 1
    printf '%s\n' "$ans"
    return 0
  fi
  if command -v omarchy-menu-input >/dev/null 2>&1; then
    local out
    out=$(omarchy-menu-input "$1" --width 560 2>/dev/null || true)
    printf '%s\n' "$out"
    return 0
  fi
  if command -v zenity >/dev/null 2>&1; then
    zenity --entry --title="$1" --text="$1" --entry-text="${2:-}" 2>/dev/null || return 1
    return 0
  fi
  warn "No GUI input available — using default."
  printf '%s\n' "${2:-}"
}

ui_select() {
  local plain=false
  if [[ ${1:-} == --plain ]]; then plain=true; shift; fi
  local prompt="$1"; shift
  local -a displays=() values=() native_opts=()
  local opt d v i
  for opt in "$@"; do
    d="${opt%%$'\t'*}"
    if [[ $opt == *$'\t'* ]]; then v="${opt#*$'\t'}"; else v="$d"; fi
    displays+=("$d"); values+=("$v")
    if $plain; then native_opts+=($'\t'"$d"); else native_opts+=($'\t'"$d"$'\t'"$v"); fi
  done

  if is_tty; then
    echo "$prompt" >&2
    for i in "${!displays[@]}"; do echo "  $((i+1)). ${displays[$i]}" >&2; done
    local n
    read -rp "> " n || return 2
    if [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#displays[@]} )); then
      printf '%s\n' "${values[$((n-1))]}"
      return 0
    fi
    return 1
  fi

  if command -v omarchy-menu-select >/dev/null 2>&1; then
    local out label
    out=$(omarchy-menu-select "$prompt" "${native_opts[@]}" -- --width 720 --maxheight 520 2>/dev/null || true)
    if [[ -n $out ]]; then
      label="${out%%$'\t'*}"
      for i in "${!displays[@]}"; do
        if [[ ${displays[$i]} == "$label" ]]; then
          printf '%s\n' "${values[$i]}"
          return 0
        fi
      done
      printf '%s\n' "${out#*$'\t'}"
      return 0
    fi
  fi

  if command -v zenity >/dev/null 2>&1; then
    local args=() chosen
    for i in "${!displays[@]}"; do args+=("FALSE" "${displays[$i]}"); done
    chosen=$(zenity --list --title="$prompt" --column="Choice" --radiolist "${args[@]}" 2>/dev/null || true)
    if [[ -n $chosen ]]; then
      for i in "${!displays[@]}"; do
        [[ ${displays[$i]} == "$chosen" ]] && { printf '%s\n' "${values[$i]}"; return 0; }
      done
    fi
    return 1
  fi
  return 1
}

ui_ready_or_die() {
  is_tty && return 0
  command -v omarchy-menu-select >/dev/null 2>&1 && return 0
  command -v zenity >/dev/null 2>&1 && return 0
  err "no interactive UI available (not a tty, no Omarchy menu, no zenity)."
  exit 1
}

fi

state_compatible() {
  [[ -f $STATE_FILE ]] || return 1
  _state_machine_id="${_state_machine_id:-$(jq -r .machine "$STATE_FILE" 2>/dev/null)}"
  [[ $_state_machine_id == "$MACHINE_ID" ]]
}

declare -gA _state_keys_all=()
declare -gA _state_files_all=()
_state_bulk_loaded=

state_bulk_load() {
  [[ -n $_state_bulk_loaded ]] && return 0
  _state_bulk_loaded=1
  state_compatible || return 0
  local k f
  while IFS=$'\t' read -r k f; do
    [[ -n $k ]] || continue
    _state_keys_all["$k"]=1
    _state_files_all["$k"]+="${f}"$'\n'
  done < <(jq -r '.plugins | to_entries[] | .key as $k | .value.files[]? | [$k, .] | @tsv' \
             "$STATE_FILE" 2>/dev/null)

  local _rk
  while IFS= read -r _rk; do
    [[ -n $_rk ]] || continue
    local _rf
    _rf="$(plugin_path_for_key "$_rk" 2>/dev/null || true)"
    [[ -n $_rf ]] || continue
    jq -S --arg k "$_rk" --arg f "$_rf" '.plugins[$k].files = [$f]' "$STATE_FILE" > "$STATE_FILE.tmp.$$" \
      && mv "$STATE_FILE.tmp.$$" "$STATE_FILE"
    _state_keys_all["$_rk"]=1
    _state_files_all["$_rk"]+="${_rf}"$'\n'
  done < <(jq -r '.plugins | to_entries[] | select((.value.files // []) | length == 0) | .key' \
             "$STATE_FILE" 2>/dev/null)
  return 0
}

plugin_path_for_key(){
  local want="$1" f
  while IFS=$'\t' read -r f _t; do
    [[ -n $f ]] || continue
    [[ "$(plugin_key "$f")" == "$want" ]] || continue
    [[ -e $f ]] || continue
    printf '%s\n' "$f"
    return 0
  done < <(scan_plugins)
  local e
  while IFS=$'\t' read -r e _fmt _loc _en; do
    [[ -n $e ]] || continue
    if [[ "$want" == "native/$(native_plugin_label "$e")" ]]; then
      printf 'native:%s\n' "$e"
      return 0
    fi
  done < <(scan_native_plugins)
  return 1
}

state_bulk_has() { state_bulk_load; [[ -n ${_state_keys_all["$1"]:-} ]]; }

state_init() {
  if [[ ! -d $STATE_DIR ]]; then
    mkdir -p "$STATE_DIR"
  fi
  if ! state_compatible; then
    if [[ -f $STATE_FILE ]]; then
      warn "state log belongs to another machine — starting fresh ($STATE_FILE)"
    fi
    printf '{"machine":%s,"plugins":{},"history":[]}\n' \
      "$(jq -cn --arg m "$MACHINE_ID" '$m')" > "$STATE_FILE"
  fi
}

state_plugin_prefix() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].prefix // empty' "$STATE_FILE" 2>/dev/null
}

state_plugin_files() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].files[]?' "$STATE_FILE" 2>/dev/null
}

state_plugin_standalones() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_list_keys() {
  state_compatible || return 0
  jq -r '.plugins | keys[]' "$STATE_FILE" 2>/dev/null
}

state_list_standalones() {
  state_compatible || return 0
  jq -r '.plugins[].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_has() {
  local key="$1"
  state_compatible || return 1
  jq -e --arg k "$key" '.plugins | has($k)' "$STATE_FILE" >/dev/null 2>&1
}

state_set_prefix() {
  local key="$1" prefix="$2" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg p "$prefix" \
    '.plugins[$k].prefix = $p' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_add_history() {
  local key="$1" from="$2" to="$3" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg f "$from" --arg t "$to" --arg at "$(date '+%Y-%m-%d %H:%M')" \
    '.history += [{"plugin":$k,"from":$f,"to":$t,"at":$at}]' "$STATE_FILE" > "$tmp" \
    && mv "$tmp" "$STATE_FILE"
}

state_history_text() {

  state_compatible || return 0
  jq -r '.history[] | "\(.plugin)  :  \(.from) → \(.to)"' "$STATE_FILE" 2>/dev/null
}

state_register_install() {
  local key="$1" prefix="$2" tmp
  local -a files=() all=()
  local item f seen=""
  shift 2
  for item in "$@"; do files+=("${item%%$'\t'*}"); done
  if state_compatible; then
    while IFS= read -r f; do [[ -n $f ]] && all+=("$f"); done <<< "$(state_plugin_files "$key")"
  fi
  all+=("${files[@]}")
  tmp=$(mktemp)
  jq -S --arg k "$key" --arg p "$prefix" \
    --argjson files "$(printf '%s\n' "${all[@]}" | grep -v '^$' | jq -R . | jq -s 'unique')" \
    '.plugins[$k] = {prefix:$p, files:$files}' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_register_batch(){
  (($#)) || return 0
  local tmp payload
  state_compatible || state_init
  payload="$(printf '%s\n' "$@" \
    | jq -R 'split("\t") | {key:.[0], prefix:.[1], file:.[2]}' \
    | jq -sc .)" || return 1
  tmp="$(mktemp)"
  if ! jq -S --argjson entries "$payload" '
    reduce $entries[] as $e (.;
      .plugins[$e.key] = {
        prefix: $e.prefix,
        files: (((.plugins[$e.key].files // []) + [$e.file]) | unique)
      })' "$STATE_FILE" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$STATE_FILE"
}

state_register_standalone() {
  local key="$1" exe="$2" tmp
  local -a cur=() all=()
  local f seen=""
  if state_compatible; then
    while IFS= read -r f; do [[ -n $f ]] && all+=("$f"); done <<< "$(state_plugin_standalones "$key")"
  fi
  all+=("$exe")
  tmp=$(mktemp)
  jq -S --arg k "$key" \
    --argjson list "$(printf '%s\n' "${all[@]}" | grep -v '^$' | jq -R . | jq -s 'unique')" \
    '.plugins[$k].standalones = $list' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_forget_standalone(){
  local base="${1##*/}" stem="${1##*/}" tmp
  stem="${stem%.exe}"
  state_init
  [[ -f $STATE_FILE ]] || return 0
  tmp=$(mktemp)
  jq -S --arg k "$stem" 'if .plugins[$k] then (.plugins[$k].standalones // []) as $all
      | (.plugins[$k].standalones) = [$all[] | select((split("/") | last | sub("\\.exe$"; "")) != $k)]
      | (if ((.plugins[$k].standalones // []) | length) == 0 then .plugins[$k] |= del(.standalones) else . end)
    else . end' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_remove() {
  local key="$1" tmp
  state_compatible || return 0
  tmp=$(mktemp)
  jq --arg k "$key" 'del(.plugins[$k])' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_clear_files() {
  local key="$1" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" '.plugins[$k].files = []' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

purge_missing_keys() {
  local k base f slug
  for k in "$@"; do
    while IFS=$'\t' read -r base f; do
      [[ -n $f ]] || continue
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      rm -f "$slug"
    done <<< "$(state_plugin_standalones "$k" 2>/dev/null)"
    state_remove "$k" >/dev/null 2>&1 || true
  done
}

keep_missing_keys() {
  local k
  for k in "$@"; do
    state_clear_files "$k"
  done
}

scan_prefixes() {
  local p
  for p in "$HOME"/.wine*; do
    [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
  done
  for p in "$HOME"/.local/share/mosquitomarchy/runtime/wires/root/Works/*/environment; do
    [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
  done
}

WINE_PREFIXES=()
while IFS= read -r p; do
  [[ -n $p ]] && WINE_PREFIXES+=("$p")
done < <(scan_prefixes | sort -u)

# Prefixes APM actually tracks: those named in the state log (the "current log"
# the menu talks about). Falls back to the default prefix when nothing is
# tracked yet, so a fresh install still has somewhere to go. Prefixes found on
# disk that no plugin references (e.g. a ~/.wine-foo for an unrelated app or a
# wires environment) are deliberately left out of the wine menu.
apm_state_prefixes() {
  local k p
  local -A seen=()
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    p="$(state_plugin_prefix "$k")"
    p="${p%/}"
    [[ -n $p && -d $p/drive_c && -z ${seen[$p]:-} ]] || continue
    seen[$p]=1
    printf '%s\n' "$p"
  done <<< "$(state_list_keys)"
  if ((${#seen[@]} == 0)); then
    p="$(default_prefix)"
    p="${p%/}"
    [[ -n $p && -d $p/drive_c ]] && printf '%s\n' "$p"
  fi
}

default_prefix() {
  if [[ -n ${DEFAULT_PREFIX:-} && -d ${DEFAULT_PREFIX:-} ]]; then
    printf '%s\n' "$DEFAULT_PREFIX"; return 0
  fi
  local k p
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    p="$(state_plugin_prefix "$k")"
    if [[ -n $p ]]; then printf '%s\n' "$p"; return 0; fi
  done <<< "$(state_list_keys)"
  printf '%s\n' "$HOME/.wine-vst"
}

is_uninstaller() {
  local b="${1,,}"
  [[ $b == unins* || $b == uninstall* || $b == *unins000* || $b == uninstaller* ]]
}

standalone_slug(){
  local base="${1##*/}" stem
  stem="$(printf '%s' "$base" | sed 's/\.[eE][xX][eE]$//')"
  printf '%s/%s-%s.desktop' "$APPS_DIR" "$DESKTOP_SLUG" \
    "$(printf '%s' "$stem" | tr ' ' '-' | tr -cd '[:alnum:]-')"
}

standalone_icon_warm(){ standalone_icon_for "$1" >/dev/null; }

toggle_executable_menu(){
  local exe="$1" base stem slug icon
  if is_plugin_manager_exe "$exe"; then
    warn "plugin managers are opened from \"Launch a standalone executable\", where what they install is tracked — no menu entry"
    return 1
  fi
  base="${exe##*/}"
  stem="$(printf '%s' "$base" | sed 's/\.[eE][xX][eE]$//')"
  mkdir -p "$APPS_DIR"
  slug="$(standalone_slug "$exe")"
  if [[ -f $slug ]]; then
    rm -f "$slug"
    printf 'hidden: %s\n' "$stem"
    return 0
  fi
  icon="$(standalone_icon_for "$exe")"
  cat > "$slug" <<EOF
[Desktop Entry]
Name=$stem
Comment=VST standalone (managed by mosquito Audio Plugin Manager)
Exec=uwsm app -- mosquito-audio-plugin-manager launch "$exe"
Icon=$icon
Terminal=false
Type=Application
Categories=AudioVideo;Audio;
StartupNotify=false
EOF
  printf 'shown in menu: %s\n' "$stem"
}

standalone_icon_for() {
  local exe="$1" name stem out cache src
  name="$(basename "$exe")"; stem="${name%.exe}"
  cache="$HOME/.local/share/icons/audio-plugin-manager"
  mkdir -p "$cache" 2>/dev/null || true
  out="$cache/${stem// /-}.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi

  src=""
  local cand exe_dir vendor
  exe_dir="$(dirname "$exe")"
  vendor="$(basename "$(dirname "$exe_dir")")"
  for cand in \
      "$exe_dir/PlugIn.ico" "$exe_dir/Plugin.ico" "$exe_dir"/*.ico \
      "$(dirname "$exe_dir")/PlugIn.ico" "$(dirname "$exe_dir")"/*.ico \
      "$VST_VST3/$vendor/PlugIn.ico" "$VST_VST3/$vendor/Plugin.ico" \
      "$VST_VST2/$vendor/PlugIn.ico" \
      "$VST_CLAP/$vendor/PlugIn.ico" "$VST_VST3/$vendor"/*.ico; do
    [[ -f $cand ]] || continue
    src="$cand"; break
  done
  if [[ -n $src && -f $src ]] && command -v convert >/dev/null 2>&1; then
    if convert "$src[0]" -resize 128x128 "$out" 2>/dev/null && [[ -s $out ]]; then
      cp -f "$out" "$cache/${stem// /-}-64.png" 2>/dev/null || true
      printf '%s' "$out"
      return 0
    fi
  fi
  fallback_music_note
}

fallback_music_note() {
  local cache="$HOME/.local/share/icons/audio-plugin-manager"
  local out="$cache/audio-plugin-manager-placeholder.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi
  mkdir -p "$cache" 2>/dev/null || true
  if command -v convert >/dev/null 2>&1; then
    local font=""
    font="$(convert -list font 2>/dev/null | sed -n 's/^  Font: //p' | head -1)"
    if [[ -z $font ]]; then
      font="$(fc-match monospace --format '%{family[0]}' 2>/dev/null || true)"
    fi
    if [[ -n $font ]]; then
      convert -size 128x128 xc:none \
        -fill '#c678dd' -font "$font" -pointsize 104 \
        -gravity center -annotate +0-6 $'\u266b' "$out" 2>/dev/null || true
      if [[ -s $out ]]; then
        cp -f "$out" "$cache/audio-plugin-manager-placeholder-64.png" 2>/dev/null || true
        printf '%s' "$out"
        return 0
      fi
    fi
  fi
  printf '%s' "audio-headphones"
}

sort_mode_for_page(){
  local page="${1:-plugins}" f line
  f="$PREFS_FILE.sort"
  [[ -r $f ]] || { printf '%s\n' "vendor"; return 0; }
  while IFS= read -r line; do
    [[ $line == "$page|"* ]] || continue
    printf '%s\n' "${line#*|}"
    return 0
  done < "$f"
  printf '%s\n' "vendor"
}

save_sort_for_page(){
  local page="${1:-plugins}" mode="${2:-vendor}" f line
  f="$PREFS_FILE.sort"
  mkdir -p "$(dirname "$f")" 2>/dev/null || true
  local tmp="$f.tmp.$$"
  : > "$tmp"
  if [[ -r $f ]]; then
    while IFS= read -r line; do
      [[ -n $line ]] || continue
      [[ $line == "$page|"* ]] && continue
      printf '%s\n' "$line" >> "$tmp"
    done < "$f"
  fi
  printf '%s|%s\n' "$page" "$mode" >> "$tmp"
  mv -f "$tmp" "$f"
  PLUGIN_SORT_MODE="$mode"
}

apply_page_sort(){
  PLUGIN_SORT_MODE="$(sort_mode_for_page "${1:-plugins}")"
}

is_native_win_app() {
  local b="${1,,}" stem
  b="$(basename "$b")"
  stem="${b%.exe}"
  case "$stem" in
    iexplore|iexplorer|wmplayer|wordpad|write|notepad|mspaint|calc|magnify|osk|cmd|powershell|pwsh|regedit|explorer|rundll32|taskmgr|control|cmd.exe|\
    *witch*|*edge*|*webview2*|*copilot*|*guitarpro*|guitar*pro*|gp[0-9]*|crashpad*|unins[0-9]*|\
    *" plugin scanner"*|*"plugin scanner"*|*pluginscanner*|*plugin_scanner*|*_helper.exe|*" helper.exe")
      return 0 ;;
  esac
  return 1
}

is_runtime_dep_dll() {
  local low
  low="${1##*/}"
  low="${low,,}"
  case "$low" in
    sonible_*.dll|iz*.dll|*onnx*.dll|*openxr*.dll|*openal32.dll|*msvcp*.dll|*vcruntime*.dll|\
    *vc_redist*.dll|*api-ms-win-*.dll|*ucrtbase.dll|*crashpad*.dll|*libmmd.dll|\
    *mfc*.dll|*concrt*.dll|*vcomp*.dll|*firewall*.dll) return 0 ;;
  esac
  return 1
}

scan_plugins() {
  local f ext base
  find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( \
    -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \
    -o -iname '*.dll.hidden' -o -iname '*.vst3.hidden' -o -iname '*.clap.hidden' \
    \) 2>/dev/null | while IFS= read -r f; do
    is_runtime_dep_dll "$f" && continue
    base="${f%.hidden}"
    ext="${base##*.}"; ext="${ext,,}"
    case "$ext" in
      dll)   printf '%s\tvst2\n' "$f" ;;
      vst3|clap)
        file -b "$base" 2>/dev/null | grep -q '^ELF ' && continue
        printf '%s\t%s\n' "$f" "$ext" ;;
    esac  done
  return 0
}

scan_wine_programs() {
  local p d
  for p in "${WINE_PREFIXES[@]}"; do
    for d in "$p/drive_c/Program Files"/* "$p/drive_c/Program Files (x86)"/*; do
      [[ -d "$d" ]] || continue
      find "$d" -maxdepth 1 -type f \( -iname 'unins*.exe' -o -iname 'uninstall*.exe' \) \
        2>/dev/null | grep -q . || continue
      wine_program_folder_dead "$d" && continue
      printf '%s\n' "$d"
    done
  done
}

wine_program_folder_dead() {
  local f base
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    base="$(basename "$f")"
    case "$base" in
      unins*.exe|unins*.dat|uninst*.exe|uninst*.dat|*.log|desktop.ini) continue ;;
    esac
    return 1 # still holds real payload
  done < <(find "$1" -type f 2>/dev/null)
  return 0
}

plugin_rel() {
  local f="$1" d
  for d in "vst:$VST_VST2" "vst3:$VST_VST3" "clap:$VST_CLAP" \
           "vst:$HOME/.vst" "vst3:$HOME/.vst3" "clap:$HOME/.clap" "lv2:$HOME/.lv2"; do
    case "$f" in
      "${d#*:}"/*) printf '%s/%s\n' "${d%%:*}" "${f#"${d#*:}"/}"; return 0 ;;
    esac
  done
  printf '%s\n' "$f"
}

plugin_is_managed() {
  case "$1" in
    "$VST_VST2"/*|"$VST_VST3"/*|"$VST_CLAP"/*) return 0 ;;
  esac
  return 1
}

plugin_label() {
  local rel
  rel="$(plugin_rel "$1")"
  printf '%s\n' "${rel%/*}"
}

plugin_group_label() {
  local f="$1" rel
  rel="$(plugin_label "$f")"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  printf '%s\n' "${rel:-/}"
}

plugin_key() {
  local f="$1" rel base
  f="${f%.hidden}"
  if ! plugin_is_managed "$f"; then
    base="$(basename "$f")"; base="${base%.*}"
    printf 'native/%s\n' "$base"
    return 0
  fi
  rel="$(plugin_rel "$f")"
  case "$rel" in
    *.vst3/*) rel="${rel%%.vst3/*}.vst3" ;;
    *.clap/*)  rel="${rel%%.clap/*}.clap" ;;
  esac
  base="$(basename "$rel")"; base="${base%.*}"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  case "$rel" in
    */*) printf '%s\n' "${rel%/*}/$base" ;;
    *)   printf '%s\n' "$base" ;;
  esac
}


APM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

apm_resolve_known_plugins_file() {
  local c
  for c in "${APM_KNOWN_PLUGINS_FILE:-}" "$APM_DIR/known-plugins.tsv" \
           "$HOME/.local/bin/known-plugins.tsv" \
           "$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/known-plugins.tsv"; do
    [[ -n $c && -r $c ]] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}
KNOWN_PLUGINS_FILE="$(apm_resolve_known_plugins_file || true)"
KNOWN_PLUGINS_TABLE_MISSING=false
[[ -n $KNOWN_PLUGINS_FILE ]] || KNOWN_PLUGINS_TABLE_MISSING=true

recommended_prefix_for_plugins() {
  if [[ $KNOWN_PLUGINS_TABLE_MISSING == true ]]; then
    printf 'audio-plugin-manager: known-plugins.tsv not found next to %s nor in the checkout; no plugin will be recognised\n' "$APM_DIR" >&2
    return 0
  fi
  [[ -r $KNOWN_PLUGINS_FILE ]] || return 0
  local line
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    case "$line" in '#'*) continue ;; esac
    printf '%s\n' "$line"
  done < "$KNOWN_PLUGINS_FILE"
}

apm_clean_shared_leftovers() {
  local root f
  for root in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r -d '' f; do
      rm -f -- "$f" && ok "Windows folder metadata removed: $(plugin_rel "$f")"
    done < <(find "$root" -mindepth 2 -maxdepth 2 -type f \
      \( -iname 'desktop.ini' -o -iname 'PlugIn.ico' \) -print0 2>/dev/null)
  done
  return 0
}

is_redistributable_runtime(){
  case "${1,,}" in
    mfc*|msvcr*.dll|msvcp*.dll|vcruntime*.dll|ucrtbase.dll|msvcp*.dll|api-ms-win-*|    concrt*.dll|d3dcompiler_*.dll|dxil.dll|directx*.dll|*.ocx|comdlg32.dll|    gdi*.dll|ole*.dll|comctl*.dll|msvcp*.dll) return 0 ;;
  esac
  return 1
}

dll_exports_plugin_entry() {
  local f="$1"
  [[ -f $f ]] || return 1
  command -v objdump >/dev/null 2>&1 || return 0
  objdump -p "$f" 2>/dev/null \
    | grep -qE '(VSTPluginMain|GetPluginFactory|GetEffectProcessorFactory)'
}

known_plugin_record() {
  local f="$1" low row pat
  low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  while IFS='|' read -r pat _; do
    [[ -n $pat ]] || continue
    case "$low" in
      *"$pat"*)
        recommended_prefix_for_plugins |
        awk -F'|' -v want="$pat" '$1==want{print; exit}'
        return 0 ;;
    esac
  done < <(recommended_prefix_for_plugins)
  return 1
}

known_plugin_field() {
  local rec="$1" n="$2"
  [[ -n $rec && -n $n ]] || return 1
  printf '%s' "$rec" | awk -F'|' -v n="$n" '{ print $n; exit }'
}

recommended_runtime_for() {
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  known_plugin_field "$rec" 3
}

known_plugin_needs32() {
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  known_plugin_field "$rec" 4
}

recommended_prefix_for() {
  local rec pfx
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  pfx="$(known_plugin_field "$rec" 2)"
  [[ -n $pfx ]] || return 1
  case "$pfx" in
    /*) printf '%s\n' "$pfx" ;;
    *)  printf '%s/%s\n' "$HOME" "$pfx" ;;
  esac
}

is_known_plugin() {
  recommended_prefix_for "$1" >/dev/null 2>&1 && return 0
  is_sonible_installer "$1" && return 0
  return 1
}

list_shared_plugin_files() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    is_runtime_dep_dll "$f" && continue
    printf '%s\n' "$f"
  done < <(find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
    -printf '%p\n' 2>/dev/null | sort)
}

list_prefix_plugin_files() {
  local prefix="$1" base link
  [[ -d $prefix/drive_c ]] || return 0
  {
    find "$prefix/drive_c" \
      -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
      -printf '%p\n' 2>/dev/null
    for base in "$prefix/drive_c/ProgramData" \
                "$prefix/drive_c/Program Files" \
                "$prefix/drive_c/Program Files (x86)"; do
      [[ -d $base ]] || continue
      while IFS= read -r -d '' link; do
        local target
        target="$(readlink -f "$link" 2>/dev/null || true)"
        [[ -n $target && $target != / && $target != "$prefix/drive_c" ]] || continue
        find -L "$link" -maxdepth 12 -type f \
          \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
          -printf '%p\n' 2>/dev/null
      done < <(find "$base" -mindepth 1 -maxdepth 1 -type l -print0 2>/dev/null)
    done
  } | sort -u
}

apm_drive_alias_log() { printf '%s/drive-aliases.log' "$APM_CONFIG_DIR"; }

apm_drive_mount_source() {
  local target="$1" real src
  real="$(readlink -f "$target" 2>/dev/null || true)"
  [[ -n $real ]] || real="$target"
  command -v findmnt >/dev/null 2>&1 || return 0
  src="$(findmnt -n -o SOURCE --target "$real" 2>/dev/null | head -1)"
  printf '%s\n' "${src%%[*}"
}

apm_letter_referenced() {
  local prefix="$1" letter="$2" f
  local -a files=("$prefix/system.reg" "$prefix/user.reg" "$STATE_FILE")
  for f in "${files[@]}"; do
    [[ -f $f ]] || continue
    grep -qiE "(^|[^[:alnum:]])${letter}:\\\\" "$f" 2>/dev/null && return 0
  done
  return 1
}

apm_drive_alias_rows() {
  local prefix="$1" dd
  dd="$prefix/dosdevices"
  [[ -d $dd ]] || return 0
  local -A group=() remove=()
  local p l t real dev keeper best rank other
  local -a letters
  for p in "$dd"/[a-z]:; do
    [[ -L $p ]] || continue
    l="${p##*/}"; l="${l%:}"
    case "$l" in c|z) continue ;; esac
    if [[ ! -e $p ]]; then
      remove["$p"]="target is missing"
      continue
    fi
    real="$(readlink -f "$p" 2>/dev/null || true)"
    [[ -n $real ]] || { remove["$p"]="target is missing"; continue; }
    group["$real"]+=" $l"
  done
  for t in "${!group[@]}"; do
    read -r -a letters <<< "${group[$t]}"
    ((${#letters[@]} > 1)) || continue
    dev="$(apm_drive_mount_source "$t")"
    keeper=""; best=99
    for l in "${letters[@]}"; do
      rank=3
      [[ -L "$dd/$l::" && -e "$dd/$l::" ]] && rank=2
      if [[ -n $dev && -L "$dd/$l::" && -e "$dd/$l::" && \
            "$(readlink -f "$dd/$l::" 2>/dev/null)" == "$dev" ]]; then
        rank=1
      fi
      apm_letter_referenced "$prefix" "$l" && rank=0
      if (( rank < best )) || { (( rank == best )) && [[ $l < $keeper ]]; }; then
        best=$rank; keeper=$l
      fi
    done
    for l in "${letters[@]}"; do
      [[ $l == "$keeper" ]] && continue
      apm_letter_referenced "$prefix" "$l" && continue
      remove["$dd/$l:"]="duplicate of ${keeper^^}:"
      [[ -L "$dd/$l::" ]] && remove["$dd/$l::"]="duplicate of ${keeper^^}:"
    done
  done
  for p in "${!remove[@]}"; do
    printf '%s|%s\n' "$p" "${remove[$p]}"
  done | sort
}

apm_prefix_busy() {
  local prefix="$1" pid
  command -v pgrep >/dev/null 2>&1 || return 1
  for pid in $(pgrep -x wineserver 2>/dev/null); do
    [[ -r /proc/$pid/environ ]] || continue
    cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -qx "WINEPREFIX=$prefix" && return 0
  done
  return 1
}

apm_prefix_clients() {
  local prefix="$1" pid comm envfile
  while IFS= read -r envfile; do
    [[ -n $envfile ]] || continue
    pid="${envfile#/proc/}"; pid="${pid%/environ}"
    [[ $pid == "$$" ]] && continue
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
    case "${comm,,}" in
      wineserver|services.exe|winedevice.exe|plugplay.exe|svchost.exe|rpcss.exe|explorer.exe|conhost.exe|wineboot.exe) continue ;;
    esac
    printf '%s\n' "$pid"
  done < <(grep -laF "WINEPREFIX=$prefix" /proc/[0-9]*/environ 2>/dev/null)
}

apm_prefix_blocked() { [[ -n "$(apm_prefix_clients "$1")" ]]; }

apm_prefix_release_idle() {
  local prefix="$1" pid n=0
  apm_prefix_blocked "$prefix" && return 1
  for pid in $(pgrep -x wineserver 2>/dev/null); do
    [[ -r /proc/$pid/environ ]] || continue
    if cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -qx "WINEPREFIX=$prefix"; then
      kill -TERM "$pid" 2>/dev/null || true
      n=$((n + 1))
    fi
  done
  (( n )) || return 0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    apm_prefix_busy "$prefix" || return 0
    sleep 0.2
  done
  return 1
}

# ── Wine prefix snapshots ────────────────────────────────────────────────
# Filtered by default: the plugin payload APM recorded, presets, registry and
# vendor ProgramData; Wine's own files and unrelated apps stay out. Scope `full`
# archives the whole prefix. shortcut: no incremental/dedup — retention bounds
# the cost.

prefix_backup_dir() {
  printf '%s\n' "${APM_PREFIX_BACKUP_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/audio-plugin-manager/prefix-backups}"
}

prefix_backup_sidecar() { printf '%s.json\n' "${1%.tar.zst}"; }

prefix_backup_count() {
  local dir; dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || { echo 0; return 0; }
  find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | wc -l
}

prefix_backup_label_slug() {
  printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-' | sed 's/-\{2,\}/-/g; s/^-//; s/-$//'
}

prefix_backup_zstd() {
  case "${BACKUP_COMPRESSION:-fastest}" in
    fast|fastest) printf '%s' "zstd -3 -T0" ;;
    *)            printf '%s' "zstd -10 --long=27 -T0" ;;
  esac
}

prefix_backup_plugin_roots() {
  printf '%s\n' \
    "drive_c/Program Files/Steinberg/VSTPlugins" \
    "drive_c/Program Files (x86)/Steinberg/VSTPlugins" \
    "drive_c/Program Files/Common Files/VST3" \
    "drive_c/Program Files/Common Files/CLAP" \
    "drive_c/Program Files/Common Files/VST2"
}

# rel path of a plugin file -> the vendor/bundle directory that owns it
prefix_backup_bundle_rel() {
  local rel="$1" root
  while IFS= read -r root; do
    if [[ $rel == "$root"/* ]]; then
      rel="${rel#"$root"/}"
      printf '%s/%s\n' "$root" "${rel%%/*}"
      return 0
    fi
  done < <(prefix_backup_plugin_roots)
  dirname -- "$rel"
}

# <prefix> -> relative Program Files directories holding standalone apps,
# tracked or not, one per line, plugin format roots excluded.
prefix_backup_standalone_apps() {
  local prefix="${1%/}" p rel root skip
  while IFS= read -r p; do
    [[ -n $p ]] || continue
    is_uninstaller "$(basename "$p")" && continue
    is_native_win_app "$(basename "$p")" && continue
    rel="${p#"$prefix"/}"
    skip=false
    while IFS= read -r root; do
      [[ $rel == "$root"/* ]] && { skip=true; break; }
    done < <(prefix_backup_plugin_roots)
    $skip && continue
    dirname -- "$rel"
  done < <(find "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)" \
             -type f -iname '*.exe' 2>/dev/null) | sort -u
}

# <prefix> -> JSON [{key,vendor,name,formats:[...]}] for every plugin inside the
# prefix plus the host-native plugins, formats merged per plugin.
prefix_backup_plugin_inventory() {
  local prefix="${1%/}" root p rel fmt
  {
    while IFS= read -r root; do
      [[ -d $prefix/$root ]] || continue
      case "$root" in
        *VST3) fmt=vst3 ;;
        *CLAP) fmt=clap ;;
        *)     fmt=vst2 ;;
      esac
      find "$prefix/$root" -maxdepth 2 \( -name '*.vst3' -o -name '*.clap' -o -name '*.dll' \) -print0 2>/dev/null |
        while IFS= read -r -d '' p; do
          is_runtime_dep_dll "$p" && continue
          rel="${p#"$prefix/$root/"}"
          printf '%s\t%s\n' "${rel%.*}" "$fmt"
        done
    done < <(prefix_backup_plugin_roots)
    while IFS=$'\t' read -r p fmt _loc _enabled; do
      [[ -n $p ]] || continue
      printf 'Native/%s\t%s\n' "$(native_plugin_label "$p")" "$fmt"
    done < <(scan_native_plugins 2>/dev/null || true)
  } | sort -u |
    awk -F'\t' '
      { f[$1] = f[$1] " " $2 }
      END {
        for (k in f) {
          n = split(k, a, "/"); name = a[n]; vendor = ""
          for (i = 1; i < n; i++) vendor = vendor (i > 1 ? "/" : "") a[i]
          printf "%s\t%s\t%s\t%s\n", vendor, name, k, f[k]
        }
      }' | sort -t$'\t' -k1,1 -k2,2 |
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
      | {key: .[2], vendor: .[0], name: .[1],
         formats: (.[3] | split(" ") | map(select(length > 0)) | unique
           | sort_by(if . == "vst2" then 0 elif . == "vst3" then 1 elif . == "clap" then 2 else 3 end))})'
}

# <prefix> [scope] -> manifest JSON on stdout
prefix_backup_manifest() {
  local prefix="${1%/}" scope="${2:-plugins}"
  local prefix_bytes selected_bytes plugins standalone_apps standalone_json
  prefix_bytes="$(du -sb -- "$prefix" 2>/dev/null | cut -f1)"
  prefix_bytes="${prefix_bytes:-0}"
  plugins="$(prefix_backup_plugin_inventory "$prefix")"
  standalone_apps="$(prefix_backup_standalone_apps "$prefix")"
  standalone_json="$(printf '%s\n' "$standalone_apps" | jq -R -s 'split("\n") | map(select(length > 0))')"
  if [[ $scope == full ]]; then
    jq -nc --arg prefix "$prefix" --arg scope "$scope" --arg created "$(date -Iseconds)" \
      --argjson prefix_bytes "$prefix_bytes" --argjson plugins "$plugins" \
      --argjson standalone_apps "$standalone_json" \
      '{schema:2,kind:"prefix-backup",created:$created,prefix:$prefix,scope:$scope,
        entries:[{path:".",bytes:$prefix_bytes}],selected_bytes:$prefix_bytes,
        prefix_bytes:$prefix_bytes,excluded_bytes:0,plugins:$plugins,
        standalone_apps:$standalone_apps}'
    return 0
  fi

  local vendors rel p b listf
  vendors="$(jq -r '.plugins | keys[]' "$STATE_FILE" 2>/dev/null | cut -d/ -f1 | sort -u || true)"
  listf="$(mktemp)"
  {
    # every plugin format root (covers tracked and hand-copied plugins)
    prefix_backup_plugin_roots
    # tracked files/standalones living outside those roots
    if [[ -f $STATE_FILE ]]; then
      while IFS= read -r p; do
        [[ $p == "$prefix"/* ]] || continue
        prefix_backup_bundle_rel "${p#"$prefix"/}"
      done < <(jq -r '.plugins[] | (.files[]?, .standalones[]?)' "$STATE_FILE" 2>/dev/null || true)
    fi
    # every standalone app executable in Program Files (tracked or not)
    [[ -n $standalone_apps ]] && printf '%s\n' "$standalone_apps"
    # presets / plugin state (globs must resolve against the prefix)
    for b in "$prefix"/drive_c/users/*; do
      [[ -d $b ]] || continue
      for rel in AppData/Roaming AppData/Local Documents; do
        [[ -d $b/$rel ]] && printf 'drive_c/users/%s/%s\n' "$(basename "$b")" "$rel"
      done
    done
    # registry
    printf '%s\n' system.reg user.reg userdef.reg
    # vendor data (licences included: iLok / PACE)
    for rel in "drive_c/ProgramData/iLok" "drive_c/ProgramData/PACE Anti-Piracy"; do
      printf '%s\n' "$rel"
    done
    for b in "$prefix"/drive_c/ProgramData/*; do
      [[ -d $b ]] || continue
      b="$(basename "$b")"
      while IFS= read -r rel; do
        [[ -n $rel ]] || continue
        if [[ ${b,,} == *"${rel,,}"* || ${rel,,} == *"${b,,}"* ]]; then
          printf 'drive_c/ProgramData/%s\n' "$b"
          break
        fi
      done <<< "$vendors"
    done
  } | awk '
    { if (seen[$0]++) next; cand[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        skip = 0
        for (j = 1; j < i; j++) if (index(cand[i], cand[j] "/") == 1) { skip = 1; break }
        if (!skip) print cand[i]
      }
    }' > "$listf"
  local -a rels=()
  while IFS= read -r rel; do
    rel="${rel%/}"
    [[ -n $rel && -e "$prefix/$rel" ]] && rels+=("$rel")
  done < "$listf"
  rm -f "$listf"

  local -a rows=()
  for rel in "${rels[@]}"; do
    b="$(du -sb -- "$prefix/$rel" 2>/dev/null | cut -f1)"
    rows+=("$(printf '%s\t%s' "$rel" "${b:-0}")")
  done
  selected_bytes=0
  if ((${#rows[@]})); then
    selected_bytes="$(printf '%s\n' "${rows[@]}" | cut -f2 | awk '{s+=$1} END {print s+0}')"
  fi
  printf '%s\n' "${rows[@]:-}" | jq -R -s \
    --arg prefix "$prefix" --arg scope "$scope" --arg created "$(date -Iseconds)" \
    --argjson prefix_bytes "$prefix_bytes" --argjson selected "$selected_bytes" \
    --argjson plugins "$plugins" --argjson standalone_apps "$standalone_json" '
    split("\n") | map(select(length > 0)) | map(split("\t") | {path:.[0], bytes:(.[1]|tonumber)}) as $e |
    {schema:2, kind:"prefix-backup", created:$created, prefix:$prefix, scope:$scope,
     entries:$e, selected_bytes:$selected, prefix_bytes:$prefix_bytes,
     excluded_bytes: (($prefix_bytes - $selected) | if . < 0 then 0 else . end),
     plugins:$plugins, standalone_apps:$standalone_apps}'
}

prefix_backup_human() { # bytes -> "1.2 GB", same units as the TUI recap
  awk -v b="${1:-0}" 'BEGIN { split("B KB MB GB TB", u, " "); i=1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s\n" : "%.1f %s\n"), b, u[i] }'
}

prefix_backup_scope_label() {
  case "${1:-plugins}" in
    full) printf 'the whole prefix' ;;
    *) printf 'the plugins and user data' ;;
  esac
}

prefix_backup_log_text() { # <manifest json> [note] [archive bytes]
  local manifest="$1" note="${2:-}" archive_bytes="${3:-}" created name scope when
  local win_rows native_rows standalone_rows rows key label disp
  IFS=$'\t' read -r created name scope < <(
    jq -r '[.created, (.prefix | split("/") | last | ltrimstr(".")), .scope] | @tsv' <<<"$manifest")
  when="$(date -d "$created" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$created")"
  printf '# Wine prefix snapshot — %s\n\n' "$name"
  printf -- '- Created: %s\n' "$when"
  printf -- '- Scope: %s\n' "$(prefix_backup_scope_label "$scope")"
  printf -- '- Entries: %s\n' "$(jq -r '.plugins | length' <<<"$manifest")"
  if [[ $archive_bytes =~ ^[0-9]+$ ]]; then
    printf -- '- Compressed: %s\n' "$(prefix_backup_human "$archive_bytes")"
  fi

  # One row per Windows plugin, formats merged, vendor groups directly under
  # the header (no "Plugins" heading). Plugins with no vendor come last, and
  # vendor groups sit directly under one another with no blank line between.
  if jq -e '.plugins | type == "array"' <<<"$manifest" >/dev/null 2>&1; then
    win_rows="$(jq -r '
      .plugins
      | map(select(((.vendor // "") != "Native") and (((.key // "") | startswith("Native/")) | not)))
      | sort_by(.name)
      | group_by(.vendor // "")
      | sort_by((.[0].vendor // "") == "", (.[0].vendor // ""))[]
      | (if (.[0].vendor // "") != "" then "### \(.[0].vendor)" else empty end),
        (.[] | "- \(.name) [\([.formats[] |
          if . == "vst3" then "v3" elif . == "vst2" then "v2" else . end] | join(" "))]")' <<<"$manifest")"
    if [[ -n $win_rows ]]; then
      printf '\n%s\n' "$win_rows"
    fi
    native_rows="$(jq -r '
      .plugins
      | map(select(((.vendor // "") == "Native") or ((.key // "") | startswith("Native/"))))
      | sort_by(.name)
      | .[] | "- \(.name) [\([.formats[] |
          if . == "vst3" then "v3" elif . == "vst2" then "v2" else . end] | join(" "))]"' <<<"$manifest")"
    if [[ -n $native_rows ]]; then
      printf '\n## Native plugins\n%s\n' "$native_rows"
    fi
  fi

  if [[ $scope == full ]]; then
    # The full snapshot keeps the whole prefix: show the same standalone apps
    # section as a filtered snapshot, then one short sentence for the rest.
    standalone_rows="$(jq -r '
      def short:
        if startswith("drive_c/Program Files (x86)/") then sub("^drive_c/Program Files \\(x86\\)/"; "(x86)/")
        elif startswith("drive_c/Program Files/") then sub("^drive_c/Program Files/"; "")
        elif startswith("drive_c/") then sub("^drive_c/"; "")
        else . end;
      ((.standalone_apps // []) | map(short) | unique | sort)[]
      | "- \(.)"' <<<"$manifest")"
    if [[ -n $standalone_rows ]]; then
      printf '\n## Standalone apps\n%s\n' "$standalone_rows"
    fi
    printf '\nAll presets and user data, licences and registry present in this prefix are kept in this snapshot, along with every other entry it contains.\n'
  else
    rows="$(jq -r '
      def in_plugin_root:
        startswith("drive_c/Program Files/Steinberg/VSTPlugins")
        or startswith("drive_c/Program Files (x86)/Steinberg/VSTPlugins")
        or startswith("drive_c/Program Files/Common Files/VST3")
        or startswith("drive_c/Program Files/Common Files/CLAP")
        or startswith("drive_c/Program Files/Common Files/VST2");
      def group:
        if in_plugin_root then empty
        elif startswith("drive_c/Program Files/")
          or startswith("drive_c/Program Files (x86)/") then ["1", "Standalone apps"]
        elif startswith("drive_c/ProgramData/iLok")
          or startswith("drive_c/ProgramData/PACE Anti-Piracy") then ["3", "Licences"]
        elif startswith("drive_c/ProgramData/")
          or startswith("drive_c/users/") then ["2", "Presets and user data"]
        elif test("\\.reg$") then ["4", "Registry"]
        else ["5", "Other files in the prefix"] end;
      def short:
        if startswith("drive_c/Program Files (x86)/") then sub("^drive_c/Program Files \\(x86\\)/"; "(x86)/")
        elif startswith("drive_c/Program Files/") then sub("^drive_c/Program Files/"; "")
        elif startswith("drive_c/ProgramData/") then sub("^drive_c/ProgramData/"; "")
        elif startswith("drive_c/users/") then sub("^drive_c/users/"; "")
        elif startswith("drive_c/") then sub("^drive_c/"; "")
        else . end;
      (.entries // [])[] | (.path | group) as $g
        | [$g[0], $g[1], (.path | short)] | @tsv' <<<"$manifest")"
    while IFS= read -r key; do
      [[ -n $key ]] || continue
      label="$(printf '%s\n' "$rows" | awk -F'\t' -v k="$key" '$1 == k { print $2; exit }')"
      printf '\n## %s\n' "$label"
      while IFS=$'\t' read -r _ _ disp; do
        [[ -n $disp ]] || continue
        printf -- '- %s\n' "$disp"
      done < <(printf '%s\n' "$rows" | awk -F'\t' -v k="$key" '$1 == k' | sort -t$'\t' -k3,3)
    done < <(printf '%s\n' "$rows" | awk -F'\t' 'NF && !seen[$1]++ { print $1 }' | sort)
  fi
  if [[ -n $note ]]; then
    printf '\n_%s_\n' "$note"
  fi
  return 0
}

prefix_backup_prune() { # <archive just written>
  local keep_path="${1:-}" keep="${BACKUP_KEEP:-3}" cap_gb="${BACKUP_CAP_GB:-20}"
  local dir a i=0 used cap_kb
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 0
  cap_kb=$((cap_gb * 1024 * 1024))
  local -a all=()
  mapfile -t all < <(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort -r)
  for a in "${all[@]:-}"; do
    [[ -n $a ]] || continue
    i=$((i + 1))
    ((i > keep)) || continue
    [[ $a == "$keep_path" ]] && continue
    prefix_backup_delete "$a" >/dev/null 2>&1 &&
      msg "retention: removed old snapshot $(basename "$a")" >&2
  done
  while :; do
    used="$(du -sk "$dir" 2>/dev/null | cut -f1)"
    [[ -n $used ]] || break
    ((used > cap_kb)) || break
    a="$(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort | head -1)"
    [[ -n $a ]] || break
    [[ $a == "$keep_path" ]] && break
    prefix_backup_delete "$a" >/dev/null 2>&1 || break
    msg "retention: folder over ${cap_gb} GB, removed $(basename "$a")" >&2
  done
}

prefix_backup_estimate() { # <prefix> [scope]
  prefix_backup_manifest "${1%/}" "${2:-plugins}" |
    jq '{entries:((.plugins // []) | length), selected_bytes, prefix_bytes, excluded_bytes, scope}'
}

prefix_backup_label_taken() { # <prefix> <label>
  local prefix="${1%/}" label="${2:-}" dir sidecar p l
  label="${label#"${label%%[![:space:]]*}"}"
  label="${label%"${label##*[![:space:]]}"}"
  [[ -n $label ]] || return 1
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 1
  while IFS= read -r sidecar; do
    p="$(jq -r '.prefix // ""' "$sidecar" 2>/dev/null || true)"
    [[ "${p%/}" == "$prefix" ]] || continue
    l="$(jq -r '.label // ""' "$sidecar" 2>/dev/null || true)"
    [[ $l == "$label" ]] && return 0
  done < <(find "$dir" -maxdepth 1 -type f -name '*.json' 2>/dev/null | sort)
  return 1
}

prefix_backup_create() { # <prefix> [label] [scope] -> prints the archive path
  local prefix="${1%/}" label="${2:-}" scope="${3:-${BACKUP_SCOPE:-plugins}}"
  [[ -d $prefix ]] || { warn "prefix not found: $prefix"; return 1; }
  if prefix_backup_label_taken "$prefix" "$label"; then
    warn "a snapshot named '$label' already exists for $(basename "$prefix") — choose another name"
    return 1
  fi
  command -v tar >/dev/null 2>&1 || { warn "tar not found"; return 1; }
  command -v zstd >/dev/null 2>&1 || { warn "zstd not found (needed for tar -I zstd)"; return 1; }
  apm_prefix_blocked "$prefix" && {
    warn "$(basename "$prefix") is in use by a DAW or a yabridge host — close it first"
    return 1
  }
  local manifest selected prefix_bytes free_kb warn_bytes
  manifest="$(prefix_backup_manifest "$prefix" "$scope")" || {
    warn "cannot build the snapshot manifest for $prefix"
    return 1
  }
  selected="$(jq -r '.selected_bytes' <<<"$manifest")"
  prefix_bytes="$(jq -r '.prefix_bytes' <<<"$manifest")"
  warn_bytes=$(( ${BACKUP_WARN_GB:-8} * 1000000000 ))
  if ((selected > warn_bytes)) && [[ ${APM_BACKUP_FORCE:-0} != 1 ]]; then
    warn "snapshot payload is $(prefix_backup_human "$selected") (warning threshold $(prefix_backup_human "$warn_bytes"))"
    warn "confirm it in Mixbay, or set APM_BACKUP_FORCE=1 to bypass this guard"
    return 3
  fi
  local dir
  dir="$(prefix_backup_dir)"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  free_kb="$(df -Pk "$dir" | awk 'NR==2 {print $4}')"
  if [[ -n $free_kb ]] && ((free_kb * 1024 < selected)); then
    warn "not enough space in $dir: need ~$(prefix_backup_human "$selected"), have $(prefix_backup_human $((free_kb * 1024)))"
    return 1
  fi

  local slug archive tmp stage list pname
  slug="$(prefix_backup_label_slug "$label")"
  pname="$(basename "$prefix")"
  pname="${pname#.}"
  archive="$dir/${pname:-prefix}-$(date +%Y%m%d-%H%M%S)${slug:+-$slug}.tar.zst"
  tmp="$archive.part"
  stage="$(mktemp -d)" || return 1
  list="$stage/paths"
  printf '%s\n' "$manifest" > "$stage/manifest.json"
  jq -r '.entries[].path' <<<"$manifest" > "$list" 2>/dev/null || true
  prefix_backup_log_text "$manifest" "compression: ${BACKUP_COMPRESSION:-fastest}" > "$stage/snapshot.log"

  msg "Snapshotting $(basename "$prefix") — $(prefix_backup_human "$selected") selected, $(jq -r '.plugins | length' <<<"$manifest") plugins, ${BACKUP_COMPRESSION:-fastest}…" >&2
  local ok_tar=1
  if [[ $scope == full ]]; then
    tar -I "$(prefix_backup_zstd)" -cf "$tmp" -C "$(dirname "$prefix")" "$(basename "$prefix")" || ok_tar=0
  else
    tar -I "$(prefix_backup_zstd)" -cf "$tmp" -C "$stage" manifest.json snapshot.log \
      -C "$prefix" --verbatim-files-from --files-from "$list" || ok_tar=0
  fi
  rm -rf "$stage"
  if ((!ok_tar)); then
    rm -f "$tmp"
    warn "snapshot failed for $prefix — nothing was kept"
    return 1
  fi
  chmod 600 "$tmp"
  mv -f "$tmp" "$archive" || return 1
  jq -c --arg archive "$archive" --arg label "$label" \
    --argjson bytes "$(stat -c %s "$archive" 2>/dev/null || echo 0)" \
    '. + {archive:$archive, label:$label, bytes:$bytes}' <<<"$manifest" > "$(prefix_backup_sidecar "$archive")"
  chmod 600 "$(prefix_backup_sidecar "$archive")"
  prefix_backup_prune "$archive"
  ok "prefix snapshot created: $archive ($(prefix_backup_human "$(stat -c %s "$archive" 2>/dev/null || echo 0)"), from $(prefix_backup_human "$prefix_bytes"))" >&2
  printf '%s\n' "$archive"
}

prefix_backup_uninstall_plugin_name() { # <pick> -> plugin name used in the label
  local pick="$1" kind="${1%%:*}" target="${1#*:}" name
  if [[ $kind == win ]]; then
    name="$(basename "$target")"
  else
    name="$(basename "${target%.hidden}")"
    name="${name%.*}"
  fi
  printf '%s\n' "${name:-plugin}"
}

prefix_backup_uninstall_stamp_file() {
  printf '%s\n' "$(dirname "$(prefix_backup_dir)")/before-uninstall.stamp"
}

# A multi-plugin suite runs several targets back to back: one snapshot protects
# the whole prefix until the short window expires.
prefix_backup_recent_uninstall() { # <prefix> -> 0 when a recent snapshot covers it
  local prefix="${1%/}" window="${APM_BEFORE_UNINSTALL_WINDOW:-15}" stamp last_ts last_prefix now
  case "$window" in ''|*[!0-9]*) window=15 ;; esac
  (( window > 0 )) || return 1
  stamp="$(prefix_backup_uninstall_stamp_file)"
  [[ -f $stamp ]] || return 1
  IFS=$'\t' read -r last_ts last_prefix < "$stamp" || return 1
  [[ ${last_prefix%/} == "$prefix" && $last_ts =~ ^[0-9]+$ ]] || return 1
  now="$(date +%s)"
  (( now >= last_ts && now - last_ts < window ))
}

prefix_backup_before_uninstall() { # <prefix> <plugin name>
  local prefix="${1%/}" plugin="${2:-plugin}" label base n=2 archive stamp
  prefix_backup_recent_uninstall "$prefix" && return 0
  label="before-uninstall-$plugin"
  base="$label"
  while prefix_backup_label_taken "$prefix" "$label"; do
    label="$base-$n"
    n=$((n + 1))
  done
  msg "Snapshotting $(basename "$prefix") before uninstalling $plugin…" >&2
  if archive="$(APM_BACKUP_FORCE=1 prefix_backup_create "$prefix" "$label")"; then
    msg "snapshot kept: $(basename "$archive")" >&2
    stamp="$(prefix_backup_uninstall_stamp_file)"
    mkdir -p "$(dirname "$stamp")" && printf '%s\t%s\n' "$(date +%s)" "$prefix" > "$stamp"
  else
    warn "could not snapshot the prefix before uninstalling $plugin — continuing" >&2
  fi
}

prefix_backup_entries() { # JSON per backup, newest first
  local dir archive sidecar
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 0
  while IFS= read -r archive; do
    sidecar="$(prefix_backup_sidecar "$archive")"
    if [[ -f $sidecar ]] && jq -e . "$sidecar" >/dev/null 2>&1; then
      jq -c --arg archive "$archive" \
        '{archive:$archive, prefix:(.prefix // ""), label:(.label // ""),
          date:(.date // .created // ""), scope:(.scope // "full"),
          bytes:(.bytes // 0), entries:((.plugins // .entries // []) | length)}' "$sidecar"
      continue
    fi
    jq -nc --arg archive "$archive" --arg date "$(date -Iseconds -r "$archive" 2>/dev/null || true)" \
      --argjson bytes "$(stat -c %s "$archive" 2>/dev/null || echo 0)" \
      '{archive:$archive, prefix:"", label:"", date:$date, scope:"full", bytes:$bytes, entries:0}'
  done < <(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort -r)
}

prefix_backup_safe_rel() { # rel path -> 0 when it cannot escape the prefix
  local rel="$1"
  [[ -n $rel && $rel != /* ]] || return 1
  case "/$rel/" in */../*) return 1 ;; esac
  return 0
}

prefix_backup_restore() { # <archive>
  local archive dir sidecar prefix manifest
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* ]] || { warn "not a Mixbay prefix snapshot: $archive"; return 1; }
  [[ -f $archive ]] || { warn "snapshot not found: $archive"; return 1; }
  sidecar="$(prefix_backup_sidecar "$archive")"
  prefix="$(jq -r '.prefix // empty' "$sidecar" 2>/dev/null || true)"
  [[ -n $prefix ]] || { warn "snapshot has no prefix record: $sidecar"; return 1; }
  prefix="${prefix%/}"
  [[ -d $prefix/drive_c ]] || { warn "prefix no longer exists: $prefix"; return 1; }
  apm_prefix_blocked "$prefix" && {
    warn "$(basename "$prefix") is in use by a DAW or a yabridge host — close it first"
    return 1
  }
  manifest="$(tar --zstd -xOf "$archive" manifest.json 2>/dev/null || true)"
  local scope="full"
  [[ -n $manifest ]] && scope="$(jq -r '.scope // "full"' <<<"$manifest" 2>/dev/null || echo full)"
  local -a members=()
  mapfile -t members < <(tar --zstd -tf "$archive" 2>/dev/null || true)
  ((${#members[@]})) || { warn "cannot read $archive"; return 1; }
  local member
  for member in "${members[@]}"; do
    case $member in manifest.json|snapshot.log) continue ;; esac
    prefix_backup_safe_rel "$member" || { warn "refusing to restore: unsafe member '$member'"; return 1; }
  done
  if [[ $scope != plugins || -z $manifest ]]; then
    prefix_backup_restore_full "$archive" "$prefix"
    return $?
  fi
  local -a entries=()
  mapfile -t entries < <(jq -r '.entries[].path' <<<"$manifest" | while IFS= read -r member; do
    [[ $member == "." ]] && continue
    printf '%s\n' "$member"
  done)
  for member in "${entries[@]}"; do
    prefix_backup_safe_rel "$member" || { warn "refusing to restore: unsafe entry '$member'"; return 1; }
  done
  local extract ts rel
  extract="$(mktemp -d "$(dirname "$prefix")/.mixbay-restore.XXXXXX")" || return 1
  if ! tar --zstd -xf "$archive" -C "$extract" --exclude=manifest.json --exclude=snapshot.log 2>/dev/null; then
    rm -rf "$extract"
    warn "extraction failed — the current prefix was not touched"
    return 1
  fi
  ts="$(date +%Y%m%d-%H%M%S)"
  for rel in "${entries[@]}"; do
    [[ -e "$prefix/$rel" ]] || continue
    mkdir -p "$(dirname "$prefix/$rel")"
    mv "$prefix/$rel" "$prefix/$rel.before-restore-$ts" || {
      rm -rf "$extract"
      warn "cannot move $rel aside — restore stopped, nothing else was touched"
      return 1
    }
  done
  for rel in "${entries[@]}"; do
    [[ -e "$extract/$rel" ]] || continue
    mkdir -p "$(dirname "$prefix/$rel")"
    mv "$extract/$rel" "$prefix/$rel" || {
      rm -rf "$extract"
      warn "restore stopped at $rel — earlier entries are in place, older ones kept as .before-restore-$ts"
      return 1
    }
  done
  rm -rf "$extract"
  ok "prefix restored. Previous entries kept as *.before-restore-$ts"
}

prefix_backup_restore_full() { # <archive> <prefix>
  local archive="$1" prefix="${2%/}" base extract tmp
  base="$(basename "$prefix")"
  extract="$(mktemp -d "$(dirname "$prefix")/.mixbay-restore.XXXXXX")" || return 1
  if ! tar --zstd -xf "$archive" -C "$extract"; then
    rm -rf "$extract"
    warn "extraction failed — the current prefix was not touched"
    return 1
  fi
  [[ -d $extract/$base ]] || { rm -rf "$extract"; warn "archive does not hold $base"; return 1; }
  tmp="$prefix.before-restore-$(date +%Y%m%d-%H%M%S)"
  mv "$prefix" "$tmp" || { rm -rf "$extract"; warn "cannot move the current prefix aside"; return 1; }
  if ! mv "$extract/$base" "$prefix"; then
    mv "$tmp" "$prefix"
    rm -rf "$extract"
    warn "restore failed — the current prefix is back in place"
    return 1
  fi
  rm -rf "$extract"
  ok "prefix restored. Previous state kept at: $tmp"
}

prefix_backup_delete() { # <archive> permanent; retention prune only
  local archive dir
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not a Mixbay prefix snapshot: $archive"; return 1; }
  rm -f "$archive" "$(prefix_backup_sidecar "$archive")"
  ok "backup deleted: $archive"
}

# The TUI's delete key parks a snapshot in the quarantine instead of destroying
# it: archive and sidecar move together, nothing is removed until the user
# empties the quarantine.
prefix_backup_quarantine() { # <archive>
  local archive dir side qbase qdir
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not a Mixbay prefix snapshot: $archive"; return 1; }
  qbase="$HOME/.cache/audio-plugin-manager-quarantine"
  mkdir -p "$qbase" || return 1
  qdir="$(mktemp -d "$qbase/$(date +%Y%m%d-%H%M%S)-prefix-snapshot.XXXXXX")" || return 1
  side="$(prefix_backup_sidecar "$archive")"
  if ! mv "$archive" "$qdir/"; then
    rmdir "$qdir" 2>/dev/null
    warn "could not quarantine $archive"
    return 1
  fi
  [[ -f $side ]] && mv "$side" "$qdir/" || true
  ok "snapshot moved to quarantine: $archive -> $qdir (nothing is destroyed; empty the quarantine to reclaim the space)"
}

prefix_backup_log() { # <archive>
  local archive dir manifest sidecar
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not a Mixbay prefix snapshot: $archive"; return 1; }
  # The sidecar holds the same manifest: no need to open the archive.
  sidecar="$(prefix_backup_sidecar "$archive")"
  local bytes; bytes="$(stat -c %s "$archive" 2>/dev/null || echo 0)"
  if [[ -f $sidecar ]] && jq -e '.entries | type == "array"' "$sidecar" >/dev/null 2>&1; then
    prefix_backup_log_text "$(cat "$sidecar")" "" "$bytes"
    return 0
  fi
  if manifest="$(tar --zstd -xOf "$archive" manifest.json 2>/dev/null)" && [[ -n $manifest ]]; then
    prefix_backup_log_text "$manifest" "" "$bytes"
    return 0
  fi
  tar --zstd -xOf "$archive" snapshot.log 2>/dev/null && return 0
  echo "This snapshot has no log (taken before snapshots embedded one)."
  printf 'Archive: %s\nSize: %s\n' "$archive" "$(prefix_backup_human "$(stat -c %s "$archive" 2>/dev/null || echo 0)")"
}
apm_prune_drive_aliases() {
  local prefix="$1" apply="${2:-}" p reason n=0
  [[ -d $prefix/dosdevices ]] || return 0
  if apm_prefix_busy "$prefix"; then
    if apm_prefix_release_idle "$prefix"; then
      ok "$(basename "$prefix"): stale wineserver closed before cleanup"
    else
      warn "$(basename "$prefix") is in use — drive-letter cleanup skipped."
      return 0
    fi
  fi
  while IFS='|' read -r p reason; do
    [[ -n $p ]] || continue
    if [[ $apply != apply ]]; then
      n=$((n + 1))
      continue
    fi
    local target; target="$(readlink "$p" 2>/dev/null || true)"
    if ! rm -f -- "$p"; then
      warn "could not remove $p"
      continue
    fi
    n=$((n + 1))
    ok "removed redundant drive mapping ${p##*/} (${reason})"
    mkdir -p "$(dirname "$(apm_drive_alias_log)")" 2>/dev/null || true
    printf '%s\t%s\t%s -> %s\n' "$(date '+%Y-%m-%d %H:%M')" \
      "$(basename "$prefix")" "${p##*/}" "$target" \
      >> "$(apm_drive_alias_log)" 2>/dev/null || true
  done < <(apm_drive_alias_rows "$prefix")
  [[ $apply == apply && $n -gt 0 ]] && \
    msg "$(basename "$prefix"): $n redundant drive mapping(s) removed (log: $(apm_drive_alias_log))"
  return 0
}

apm_drive_aliases_total() {
  local pf n total=0
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done < <(apm_state_prefixes)
  printf '%s\n' "$total"
}

apm_drive_aliases_blocked_total() {
  local pf n total=0
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done < <(apm_state_prefixes)
  printf '%s\n' "$total"
}

apm_drive_aliases_blocked_names() {
  local pf n out=""
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    (( n > 0 )) || continue
    out="${out}${out:+, }$(basename "$pf")"
  done < <(apm_state_prefixes)
  printf '%s\n' "$out"
}

apm_cleanup_drive_aliases_json() {
  local pf p reason n=0 pending removed="" skipped="" fragment target
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    if apm_prefix_busy "$pf" && ! apm_prefix_release_idle "$pf"; then
      pending="$(apm_drive_alias_rows "$pf" | wc -l)"
      if (( pending > 0 )); then
        fragment="$(printf '{"prefix":"%s","pending":%d,"reason":"in use"}' "$(basename "$pf")" "$pending")"
        skipped="${skipped}${skipped:+,}$fragment"
        warn "$(basename "$pf") is in use — $pending drive mapping(s) left for later."
      fi
      continue
    fi
    while IFS='|' read -r p reason; do
      [[ -n $p ]] || continue
      [[ -e $p || -L $p ]] || continue
      target="$(readlink "$p" 2>/dev/null || true)"
      if ! rm -f -- "$p"; then
        warn "could not remove $p"
        continue
      fi
      n=$((n + 1))
      fragment="$(printf '{"prefix":"%s","link":"%s","target":"%s","reason":"%s"}' \
        "$(basename "$pf")" "${p##*/}" \
        "$(printf '%s' "$target" | sed 's/\\/\\\\/g; s/"/\\"/g')" \
        "$reason")"
      removed="${removed}${removed:+,}$fragment"
      mkdir -p "$(dirname "$(apm_drive_alias_log)")" 2>/dev/null || true
      printf '%s\t%s\t%s -> %s\n' "$(date '+%Y-%m-%d %H:%M')" \
        "$(basename "$pf")" "${p##*/}" "$target" \
        >> "$(apm_drive_alias_log)" 2>/dev/null || true
    done < <(apm_drive_alias_rows "$pf")
  done < <(apm_state_prefixes)
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$n" "$skipped"
}

apm_temp_cleanup_log() { printf '%s/prefix-temp-cleanup.log' "$APM_CONFIG_DIR"; }
apm_cleanup_prefix_temps_json() {
  local pf d u p count total=0 removed="" skipped="" fragment
  while IFS= read -r pf; do
    [[ -d $pf/drive_c ]] || continue
    if apm_prefix_busy "$pf" && ! apm_prefix_release_idle "$pf"; then
      fragment="$(printf '{"prefix":"%s","reason":"in use"}' "$(basename "$pf")")"
      skipped="${skipped}${skipped:+,}$fragment"
      warn "$(basename "$pf") is in use — its temp was left alone."
      continue
    fi
    count=0
    local -a dirs=("$pf/drive_c/windows/temp")
    while IFS= read -r u; do
      dirs+=("$u/AppData/Local/Temp")
    done < <(find "$pf/drive_c/users" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null)
    for d in "${dirs[@]}"; do
      [[ -d $d ]] || continue
      while IFS= read -r -d '' p; do
        rm -rf -- "$p" 2>/dev/null && count=$((count + 1)) || warn "could not remove $p"
      done < <(find "$d" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    done
    ((count == 0)) && continue
    total=$((total + count))
    fragment="$(printf '{"prefix":"%s","count":%d}' "$(basename "$pf")" "$count")"
    removed="${removed}${removed:+,}$fragment"
    mkdir -p "$(dirname "$(apm_temp_cleanup_log)")" 2>/dev/null || true
    printf '%s\t%s\t%d entries removed\n' "$(date '+%Y-%m-%d %H:%M')" "$(basename "$pf")" "$count" \
      >> "$(apm_temp_cleanup_log)" 2>/dev/null || true
  done < <(apm_state_prefixes)
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$total" "$skipped"
}

is_manager_installer() {
  local f="${1,,}"
  case "$f" in
    *kilohearts*|*kilo*hearts*|*collectivemusic*)
      return 0 ;;
  esac
  return 1
}

state_mark_manager(){
  local stem="$1" tmp
  state_init
  tmp=$(mktemp)
  jq -S --arg s "$stem" '.managers = ((.managers // {}) | .[$s] = true)' "$STATE_FILE" > "$tmp" \
    && mv "$tmp" "$STATE_FILE"
}

is_manager_exe(){
  local f="${1:-}" base stem
  [[ -n $f ]] || return 1
  state_compatible || return 1
  base="${f##*/}"; stem="${base%.*}"
  jq -e --arg s "$stem" '.managers[$s] // empty' "$STATE_FILE" >/dev/null 2>&1
}

is_plugin_manager_exe(){
  is_manager_exe "${1:-}" && return 0
  local low="${1##*/}"; low="${low,,}"
  case "$low" in
    *mercurial*|*software*center*|*kilohearts*|*collectivemusic*) return 0 ;;
  esac
  return 1
}

apm_ensure_webview2(){
  local prefix="$1" exe="${2:-}" low src pfx ver dst win
  low="${exe,,}"
  case "$low" in
    *mercurial*|*software*center*) ;;
    *) return 0 ;;
  esac
  local -a candidates=(
    "$prefix/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/"*
    "$prefix/drive_c/Program Files/Microsoft/EdgeWebView/Application/"*
  )
  for pfx in "$HOME"/.wine*/drive_c; do
    candidates+=("$pfx/Program Files (x86)/Microsoft/EdgeWebView/Application/"* \
                 "$pfx/Program Files/Microsoft/EdgeWebView/Application/"*)
  done
  for src in "${candidates[@]}"; do
    [[ -f $src/msedgewebview2.exe ]] || continue
    if [[ $src != "$prefix/drive_c/"* ]]; then
      ver="${src##*/}"
      dst="$prefix/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/$ver"
      mkdir -p "$(dirname "$dst")"
      [[ -e $dst || -L $dst ]] || ln -s "$src" "$dst" || true
      src="$dst"
    fi
    win="C:\\${src#"$prefix/drive_c/"}"
    export WEBVIEW2_BROWSER_EXECUTABLE_FOLDER="${win//\//\\}"
    msg "WebView2 runtime ready for $(basename "$exe") in $(basename "$prefix")"
    return 0
  done
  warn "no WebView2 runtime in any wine prefix — $(basename "$exe") will report it missing"
}

is_sonible_installer() {
  local f="$1" low
  low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  case "$low" in
    *sonible*|*smartchain*|*smart\ chain*|*smarteq*|*smart:eq*|*smart_eq*) return 0 ;;
  esac
  return 1
}

installer_uses_isskin() {
  local f="$1"
  [[ -f $f ]] || return 1
  grep -a -i -q -m1 'isskin' -- "$f" 2>/dev/null
}

needs_isskin_runtime() {
  is_sonible_installer "$1" && return 0
  installer_uses_isskin "$1"
}

ensure_mfc42() {
  local prefix="$1"
  if ls "$prefix"/drive_c/windows/syswow64/mfc42u.dll \
        "$prefix"/drive_c/windows/system32/mfc42u.dll >/dev/null 2>&1; then
    ok "MFC42u already present in $prefix"
    return 0
  fi
  command -v winetricks >/dev/null 2>&1 || {
    warn "winetricks is not installed — cannot add the ISSKIN runtime (MFC42). Install it (pacman -S winetricks) and retry."
    return 1
  }
  msg "Pre-installation patch: installing the ISSKIN runtime (winetricks mfc42) into $prefix"
  if WINEPREFIX="$prefix" winetricks -q mfc42 >/dev/null 2>&1 \
     || WINEPREFIX="$prefix" winetricks mfc42; then
    ok "ISSKIN runtime applied (MFC42/MFC42u present in $prefix)"
  else
    warn "winetricks mfc42 failed — the installer may still hit the ISSKINU.DLL error."
  fi
}

match_installed_plugin() {
  local installer="$1" dir base tok
  base="$(basename -- "$installer")"; base="${base%.*}"
  dir="$(basename -- "$(dirname -- "$installer")")"
  local -a toks=()
  _mt_add_tokens() {
    local raw="$1" t
    raw="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | tr -c '[:alnum:]' ' ')"
    for t in $raw; do
      case "$t" in
        install|installer|setup|win|windows|win64|win32|x64|x86|amd64|no|password|exe|v|version|r2r|rls|mac|linux|dmg|zip|audio|plugins?|vst|vst3|vst2|clap) continue ;;
      esac
      [[ "$t" =~ ^[0-9]+([.][0-9]+)*$ ]] && continue
      (( ${#t} >= 4 )) && toks+=("$t")
    done
  }
  _mt_add_tokens "$base"
  _mt_add_tokens "$dir"
  ((${#toks[@]})) || return 0
  local -a sorted
  mapfile -t sorted < <(printf '%s\n' "${toks[@]}" | awk '{print length, $0}' | sort -rn | cut -d' ' -f2- | awk '!seen[$0]++')
  local f low best=0
  local -a hits=()
  while IFS= read -r f; do
    low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    for tok in "${sorted[@]}"; do
      (( ${#tok} > best )) || continue
      if [[ $low == *"$tok"* ]]; then
        hits+=("$f")
        [[ ${#tok} -gt best ]] && best=${#tok}
        break
      fi
    done
  done < <(list_shared_plugin_files)
  for f in "${hits[@]:-}"; do
    [[ -n $f ]] || continue
    low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    for tok in "${sorted[@]}"; do
      [[ ${#tok} == "$best" ]] || continue
      [[ $low == *"$tok"* ]] && { printf '%s\n' "$f"; break; }
    done
  done | sort -u
}

fix_sonible_runtime_deps() {
  local prefix="$1" src p dir other
  [[ -d $prefix/drive_c ]] || return 0
  local -a runtimes=()
  while IFS= read -r src; do
    [[ -n $src ]] && runtimes+=("$src")
  done < <(find "$prefix/drive_c/windows/system32" "$prefix/drive_c/windows/syswow64" \
             -maxdepth 1 -iname 'sonible_*.dll' -printf '%p\n' 2>/dev/null | sort -u)
  ((${#runtimes[@]})) || return 0
  local -a targets=()
  while IFS= read -r p; do
    [[ -n $p ]] && targets+=("$p")
  done < <(list_shared_plugin_files | grep -i sonible | sort -u)
  for p in "${targets[@]:-}"; do
    [[ -n $p ]] || continue
    dir="$(dirname "$p")"
    [[ -d $dir ]] || continue
    for src in "${runtimes[@]}"; do
      if [[ ! -e "$dir/$(basename "$src")" ]]; then
        cp -f -- "$src" "$dir/" && ok "sonible runtime → $dir/$(basename "$src")"
      fi
    done
  done
  while IFS= read -r other; do
    [[ -n $other && -d $other/drive_c/windows/system32 ]] || continue
    for src in "${runtimes[@]}"; do
      [[ -e "$other/drive_c/windows/system32/$(basename "$src")" ]] && continue
      cp -f -- "$src" "$other/drive_c/windows/system32/" && \
        ok "sonible runtime → $other/drive_c/windows/system32/"
    done
  done < <(
    {
      printf '%s\n' "$HOME/.wine" "$HOME/.wine-ableton"
      for p in "${WINE_PREFIXES[@]:-}"; do printf '%s\n' "$p"; done
      default_prefix 2>/dev/null || true
    } | grep -vxF -- "$prefix" | sort -u
  )
}

apm_wine_runtime_file() { printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/wine-runtime"; }

apm_wine_runtime() {
  local v
  v="$(cat "$(apm_wine_runtime_file)" 2>/dev/null || true)"
  case "$v" in system|ableton) printf '%s\n' "$v" ;; *) printf 'ableton\n' ;; esac
}

apm_set_wine_runtime() {
  local v="${1:-ableton}"
  case "$v" in system|ableton) ;; *) return 1 ;; esac
  mkdir -p "$(dirname "$(apm_wine_runtime_file)")"
  printf '%s\n' "$v" > "$(apm_wine_runtime_file)"
  ok "Wine runtime for wine plugins: $v"
}

apm_nspa_wine() {
  local p
  for p in "$HOME"/.local/opt/wine-d2d1-nspa-*/bin/wine; do
    [[ -x $p ]] && printf '%s\n' "$p"
  done | sort -V | tail -1
}

apm_wine() {
  local rt bin prefix="${1:-}"
  rt="$(apm_wine_runtime)"
  [[ $rt == system && $prefix == "$HOME/.wine-vst" ]] && rt=ableton
  if [[ $rt == ableton ]]; then
    bin="$(apm_nspa_wine)"
    [[ -n $bin ]] && { printf '%s\n' "$bin"; return 0; }
  fi
  printf '%s\n' "wine"
}

declare -gA _apm_seen_installers=() _apm_installer_sizes=()
apm_seed_manager_installers(){
  local dir="${XDG_DOWNLOAD_DIR:-$HOME/Downloads}" f
  _apm_seen_installers=(); _apm_installer_sizes=()
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -n $f ]] && _apm_seen_installers["$f"]=2
  done < <(find "$dir" -maxdepth 4 -type f \( -iname '*.exe' -o -iname '*.msi' \) -print 2>/dev/null)
}
apm_intercept_new_installer(){
  local prefix="$1" dir="${XDG_DOWNLOAD_DIR:-$HOME/Downloads}" f base size stage
  local staging="${XDG_CACHE_HOME:-$HOME/.cache}/audio-plugin-manager/manager-installers"
  local -a ready=()
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    local state="${_apm_seen_installers["$f"]:-}"
    [[ $state == 2 ]] && continue
    size="$(stat -c %s "$f" 2>/dev/null || echo 0)"
    if [[ -z $state ]]; then
      _apm_seen_installers["$f"]=1
      _apm_installer_sizes["$f"]="$size"
      continue
    fi
    [[ ${_apm_installer_sizes["$f"]:-} == "$size" ]] || { _apm_installer_sizes["$f"]="$size"; continue; }
    ready+=("$f")
  done < <(find "$dir" -maxdepth 4 -type f \( -iname '*.exe' -o -iname '*.msi' \) -print 2>/dev/null)
  for f in "${ready[@]}"; do
    base="$(basename "$f")"
    mkdir -p "$staging"
    stage="$staging/$base"
    [[ -e $stage ]] && stage="$staging/$$-$base"
    mv "$f" "$stage" || continue
    msg "intercepted installer: $base — installing it through the manager"
    install_plugin "$stage" "$prefix" || warn "installer failed: $base"
    rm -f "$stage"
  done
}

watch_for_plugins(){
  local exe="$1" prefix="$2" _p_secs=2 pid before after shortcuts_before shortcuts_after
  apm_ensure_webview2 "$prefix" "$exe"
  before="$(plugin_group_rows 2>/dev/null | cut -f9 | sort -u)"
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_seed_manager_installers
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  WINEPREFIX="$prefix" "$(apm_wine "$prefix")" "$exe" &
  pid=$!
  local -a _tree=("$pid")
  local _t
  for _t in "${_tree[@]}"; do
    local _kids
    _kids="$(pgrep -P "$_t" 2>/dev/null || true)"
    [[ -n $_kids ]] && _tree+=($_kids)
  done
  local _w alive
  if kill -0 "${_tree[0]}" 2>/dev/null; then
    msg "manager still running (pid ${_tree[0]}) — watching its downloads and plugin folder"
  fi
  while :; do
    alive=0
    for _w in "${_tree[@]}"; do
      if kill -0 "$_w" 2>/dev/null; then alive=1; break; fi
    done
    ((alive)) || break
    apm_intercept_new_installer "$prefix" || true
    sleep 1
  done
  after="$(plugin_group_rows 2>/dev/null | cut -f9 | sort -u)"
  local added
  added="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep -c . || true)"
  msg "manager closed — registering what it installed"
  adopt_plugins_silent "$prefix" || true
  ok "registered $added plugin(s) from the manager"
  shortcuts_after="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$prefix" "$shortcuts_before" "$shortcuts_after"
  return 0
}

adopt_plugins_silent(){
  local -a out=()
  mapfile -t out < <(adopt_plugin_rows "${1:-}")
  ((${#out[@]})) || return 0
  printf '%s\n' "${out[@]}"
  apm_yabridge_sync
  return 0
}

adopt_plugin_rows(){
  local pfx_override="${1:-}"
  local _f key pfx first variants k
  local -A known=()
  local -a pending=() names=()
  local _tmp="${TMPDIR:-/tmp}/apm-adopt.$$"
  plugin_group_rows > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; return 0; }

  pfx="${pfx_override:-$(default_prefix)}"
  while IFS= read -r k; do [[ -n $k ]] && known["$k"]=1; done < <(state_list_keys)

  while IFS=$'\t' read -r _sk _gk _label grp _formats _enabled value variants key; do
    [[ -n $key ]] || continue
    [[ -n ${known[$key]:-} ]] && continue
    known["$key"]=1
    local rowpfx="$pfx"
    case "$value" in native:*) rowpfx="" ;; esac
    first=""
    while IFS= read -r _f; do
      [[ -n $_f ]] || continue
      bare="$_f"
      case "$_f" in vst:*:*) bare="${_f#vst:*:}" ;; native:*) bare="${_f#native:}" ;; esac
      [[ -n $first ]] || first="$bare"
      k="$(plugin_group_key_for "$_f" "$bare")"
      pending+=("$(printf '%s\t%s\t%s' "$k" "$rowpfx" "$bare")")
    done <<< "$(printf '%s' "$variants" | tr ';' '\n')"
    names+=("${first##*/}")
  done < "$_tmp"
  rm -f "$_tmp"

  if ((${#pending[@]})); then state_register_batch "${pending[@]}"; fi
  for k in "${names[@]}"; do ok "registered from the manager: $k"; done
  return 0
}

is_wine_version_mismatch(){
  [[ "$1" == *"version mismatch"* ]] && return 0
  return 1
}

other_wine_runtime(){
  local here other
  here="$(apm_wine)"
  other="$(command -v wine 2>/dev/null || true)"
  [[ -n $other && $other != "$here" ]] && { printf '%s\n' "$other"; return 0; }
  local alt; alt="$(apm_nspa_wine)"
  [[ -n $alt && -x $alt && $alt != "$here" ]] && { printf '%s\n' "$alt"; return 0; }
  printf '%s\n' "$here"
}

fingerprint_of(){
  local f="$1"
  printf '%s:%s:%s' "$(stat -c '%Y:%s' -- "$f" 2>/dev/null || echo 0)" \
    "$(md5sum -- "$f" 2>/dev/null | cut -d' ' -f1)"
}


apm_installer_bg_watch_start(){
  local helper="$HOME/.local/bin/mosquito-wine-installer-bg"
  [[ -x $helper ]] || return 0
  _apm_bg_stop="$(mktemp 2>/dev/null)" || return 0
  rm -f "$_apm_bg_stop"
  setsid "$helper" "$_apm_bg_stop" >/dev/null 2>&1 &
  _apm_bg_pid=$!
}
apm_installer_bg_watch_stop(){
  [[ -n ${_apm_bg_stop:-} ]] && { : > "$_apm_bg_stop" 2>/dev/null || true; rm -f "$_apm_bg_stop" 2>/dev/null || true; }
  [[ -n ${_apm_bg_pid:-} ]] && kill "$_apm_bg_pid" 2>/dev/null || true
  _apm_bg_pid=""; _apm_bg_stop=""
}

install_manager_app(){
  local file="$1" prefix="$2" exe name stem slug cand icon
  msg "This installer ships a manager, not a plugin — installing the manager."

  local src="$file" base="${file##*/}" stem dst_dir dst vendor
  stem="$(basename "$base" .exe)"
  vendor="${stem% Installer}"
  [[ $vendor == "$stem" ]] && vendor="$stem"
  dst_dir="$prefix/drive_c/ProgramData/$vendor"
  mkdir -p "$dst_dir" 2>/dev/null || true
  dst="$dst_dir/$base"
  if cp -a "$src" "$dst" 2>/dev/null; then
    ok "installer copied into the prefix: ${dst#"$prefix"/}"
  else
    warn "could not copy the installer into the prefix — using it where it is."
    dst="$src"
  fi
  file="$dst"

  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$prefix"
  fi

  local shortcuts_before shortcuts_after
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"

  msg "Wait for it to open, install what you want, then close it. Nothing is touched before that."
  local -a _pids=()
  apm_installer_bg_watch_start
  WINEPREFIX="$prefix" "$(apm_wine "$prefix")" "$file" &
  local _pid=$!
  _pids+=("$_pid")
  local _tail
  _tail="$(pgrep -P "$_pid" 2>/dev/null || true)"
  [[ -n $_tail ]] && _pids+=($_tail)
  local _p
  for _p in "${_pids[@]}"; do
    wait "$_p" 2>/dev/null || true
  done
  apm_installer_bg_watch_stop
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  local _p _desc
  for _p in "${_pids[@]}"; do
    [[ -n $_p ]] || continue
    if kill -0 "$_p" 2>/dev/null; then
      _desc="installer (pid $_p)"
      msg "$_desc is still running — waiting for it to close."
      while kill -0 "$_p" 2>/dev/null; do sleep 1; done
    fi
  done
  msg "the installer closed — looking at what it brought."
  shortcuts_after="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$prefix" "$shortcuts_before" "$shortcuts_after"
  adopt_plugins_silent "$prefix" || true
  exe=""
  local _before_exes _after_exes
  _before_exes="$(mktemp)"; _after_exes="$(mktemp)"
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_before_exes"
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_after_exes"
  local _cand_all="$_after_exes"
  if [[ -f "${_prefix_before_exes:-}" ]]; then
    _cand_all="$(comm -13 "$_prefix_before_exes" "$_after_exes")"
  fi
  local _mgr_in_prefix
  _mgr_in_prefix="$(find "$prefix/drive_c/ProgramData" -maxdepth 3 -type f -iname '*.exe' 2>/dev/null \
    | grep -iE 'kilohearts|collective' | head -1)"
  if [[ -n $_mgr_in_prefix ]]; then
    exe="$_mgr_in_prefix"
  fi
  while IFS= read -r cand; do
    [[ -n $cand ]] || continue
    is_uninstaller "$(basename "$cand")" && continue
    is_native_win_app "$(basename "$cand")" && continue
    if [[ ${cand,,} == *kilohearts* || ${cand,,} == *collective* ]]; then exe="$cand"; break; fi
    [[ -n $exe ]] || exe="$cand"
  done < <(printf '%s\n' "$_cand_all")
  rm -f "$_before_exes" "$_after_exes"
  if [[ -z $exe ]]; then
    warn "No manager executable could be identified in the prefix — open it from there by hand."
    printf 'manager-note: nothing was registered, so nothing is listed under "Launch a standalone executable".\n'
    return 0
  fi
  name="$(basename "$exe")"; stem="${name%.exe}"
  state_register_standalone "$stem" "$exe"
  state_mark_manager "$stem"
  ok "manager installed into the prefix and tracked: $stem"
  printf 'installed-manager: %s\n' "$exe"
  printf 'manager-exe: %s\n' "$exe"
  printf 'manager-note: %s is a plugin MANAGER, not a plugin.\n' "$stem"
  printf 'manager-note: It is listed under "Launch a standalone executable" and is opened from there.\n'
  printf 'manager-note: Opening it from here keeps the plugins folder watched, so every\n'
  printf 'manager-note: vst2/vst3 it installs is registered as it appears.\n'
  printf 'manager-note: There is deliberately no Omarchy menu entry for it: launching it\n'
  printf 'manager-note: from the menu would drop the watcher.\n'
  return 0
}

apm_kinetic_scroll_suspend() {
  command -v hyprctl >/dev/null 2>&1 || return 0
  hyprctl plugin list 2>/dev/null | grep -q 'hypr-kinetic-scroll' || return 0
  hyprctl eval 'hl.plugin.kinetic_scroll.disable_default()' >/dev/null 2>&1 || return 0
  APM_KINETIC_SUSPENDED=1
  trap 'apm_kinetic_scroll_resume' EXIT
}
apm_kinetic_scroll_resume() {
  [[ ${APM_KINETIC_SUSPENDED:-0} == 1 ]] || return 0
  hyprctl eval 'hl.plugin.kinetic_scroll.enable_default()' >/dev/null 2>&1 || true
  APM_KINETIC_SUSPENDED=0
  trap - EXIT
}

install_plugin() {
  local file="$1" wine_prefix="${2:-$(default_prefix)}" f dst base snap
  apm_ensure_webview2 "$wine_prefix" "$file"

  # Only wine installers reach this function; native plugins never do.
  # shortcut: the snapshot is taken before the installer window opens, and a
  # failed snapshot never blocks the install.
  if [[ ${BACKUP_BEFORE_INSTALL:-yes} == yes && -d $wine_prefix/drive_c ]]; then
    msg "Snapshotting $(basename "$wine_prefix") before the install…" >&2
    if snap="$(APM_BACKUP_FORCE=1 prefix_backup_create "$wine_prefix" "before-install")"; then
      msg "snapshot kept: $(basename "$snap")" >&2
    else
      warn "could not snapshot the prefix before the install — continuing" >&2
    fi
  fi

  if is_manager_installer "$file"; then
    local _mrc=0
    _prefix_before_exes="$(mktemp)" || _prefix_before_exes=/dev/null
    find "$wine_prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_prefix_before_exes" || true
    apm_kinetic_scroll_suspend
    if install_manager_app "$file" "$wine_prefix"; then
      _mrc=0
    else
      _mrc=1
    fi
    apm_kinetic_scroll_resume
    rm -f "${_prefix_before_exes:-}" || true
    unset _prefix_before_exes || true
    return "$_mrc"
  fi


  local before after before_pfx after_pfx before_state="" shortcuts_before shortcuts_after
  before="$(mktemp)"; after="$(mktemp)"
  before_pfx="$(mktemp)"; after_pfx="$(mktemp)"
  list_shared_plugin_files > "$before" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$before_pfx" 2>/dev/null || true
  shortcuts_before="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"

  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$wine_prefix"
  fi

  msg "Running $file through wine (prefix: $wine_prefix — the installer shows its own window)…"
  apm_kinetic_scroll_suspend
  local wine_rc=0 wine_out=""
  apm_installer_bg_watch_start
  wine_out="$(WINEPREFIX="$wine_prefix" "$(apm_wine "$wine_prefix")" "$file" 2>&1)" || wine_rc=$?
  apm_installer_bg_watch_stop
  apm_kinetic_scroll_resume
  [[ -n $wine_out ]] && printf '%s\n' "$wine_out" >&2
  if ((wine_rc != 0)); then
    warn "wine exited with code $wine_rc — the installer did not run, so nothing was installed."
    if is_wine_version_mismatch "$wine_out"; then
      local other other_ver
      other="$(other_wine_runtime)"
      other_ver="$("$other" --version 2>/dev/null | head -1)"
      msg "wine version mismatch — the other build is $(basename "$other") ($other_ver)."
      msg "Retrying the same installer with it, just for this run (your setting is unchanged)."
      if WINEPREFIX="$wine_prefix" "$other" "$file"; then
        wine_rc=0
      else
        warn "it also failed with $(basename "$other") — this prefix is held by a third build."
        [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx"
        return 1
      fi
    else
      [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx"
      return 1
    fi
  fi

  list_shared_plugin_files > "$after" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$after_pfx" 2>/dev/null || true
  shortcuts_after="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$wine_prefix" "$shortcuts_before" "$shortcuts_after"

  local -a auxfiles=()
  while IFS= read -r f; do [[ -n $f ]] && auxfiles+=("$f"); done < <(
    {
      comm -13 "$before" "$after"
      comm -13 "$before_pfx" "$after_pfx"
    } 2>/dev/null | grep -i '\.aux$' | sort -u
  )
  if ((${#auxfiles[@]})); then
    msg "Detected ${#auxfiles[@]} new .aux file(s)"
    for f in "${auxfiles[@]}"; do rm -f "$f" && ok "deleted $(basename "$f")"; done
  fi

  local -a newfiles=()
  while IFS= read -r f; do [[ -n $f ]] && newfiles+=("$f"); done < <(
    comm -13 "$before" "$after" 2>/dev/null | grep -iE '\.(dll|vst3|clap)$' | sort -u
  )

  if ((${#newfiles[@]} == 0)); then
    local -a cand=() f_pkg b size
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      case "$f" in
        *"/Temp/"*|*"/temp/"*|*"is-"*.tmp*|*"IS-"*.tmp*) continue;;
        *"/drive_c/windows/"*|*"/drive_c/Windows/"*) continue;;
        *"/drive_c/ProgramData/"*"/Temp/"*) continue;;
        *"/drive_c/users/"*"/Temp/"*) continue;;
      esac
      b="$(basename -- "$f")"
      case "${b,,}" in
        ntdll.dll|kernel32.dll|user32.dll|gdi32.dll|advapi32.dll|shell32.dll|ole32.dll|oleaut32.dll|combase32.dll|comdlg32.dll|version.dll|setupapi.dll|wininet.dll|ws2_32.dll|winmmbase.dll|winmm.dll|msvcrt.dll|msvcp140.dll|msvcp100.dll|msvcp120.dll|msvcp71.dll|msvcrt90.dll|api-ms-win-*|ucrtbase.dll|vcruntime140*.dll) continue;;
      esac
      if [[ $f == *"/drive_c/ProgramData/"* && ${b,,} == *.dll ]] && \
         ! dll_exports_plugin_entry "$f"; then
        continue
      fi
      if [[ -d $f ]]; then
        cand+=("$f")
        continue
      fi
      size=$(stat -c '%s' -- "$f" 2>/dev/null || echo 0)
      (( size > 450000 )) || continue
      cand+=("$f")
    done < <(comm -13 "$before_pfx" "$after_pfx" 2>/dev/null | grep -iE '\.(dll|vst3|clap)$' | sort -u)

    if ((${#cand[@]} > 0)); then
      msg "Detected ${#cand[@]} new plugin file(s) inside the prefix (outside the shared folders):"
      printf '    %s\n' "${cand[@]}" >&2
      local -a deps=()
      for f_pkg in "${cand[@]}"; do
        base="$(basename "$f_pkg")"
        case "${f_pkg##*.}" in
          vst3|VST3) dst="$VST_VST3";;
          clap|CLAP) dst="$VST_CLAP";;
          dll|DLL)
            if dll_exports_plugin_entry "$f_pkg"; then
              dst="$VST_VST2"
            else
              if is_redistributable_runtime "$base"; then
                deps+=("$base")
              else
                mkdir -p "$VST_VST3"
                cp -a "$f_pkg" "$VST_VST3/" 2>/dev/null || true
                ok "$base (suite companion, needed beside the plugin) → $VST_VST3/"
              fi
              continue
            fi ;;
          *) dst="$VST_VST2";;
        esac
        mkdir -p "$dst"
        cp -a "$f_pkg" "$dst/" 2>/dev/null || true
        ok "$base recovered from the prefix → $dst/"
        newfiles+=("$dst/$base")
      done
      if ((${#deps[@]} > 0)); then
        warn "not registering ${#deps[@]} runtime dependenc(y/ies) as plugins: ${deps[*]}"
        msg "  (they are libraries the plugin loads, not plugins -- left in the prefix on purpose)"
      fi
    fi
  fi

  [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx"


  local -a rewritten=()
  while IFS= read -r _af; do
    [[ -n $_af ]] || continue
    local _old
    _old="$(awk -F'\t' -v k="$_af" '$1==k {print $2"\t"$3; exit}' "$before_state" 2>/dev/null)"
    [[ -n $_old ]] || continue
    [[ "$_old" == "$(fingerprint_of "$_af")" ]] && continue
    rewritten+=("$_af")
  done < <(cat "$after" "$after_pfx" 2>/dev/null | sort -u)
  if ((${#newfiles[@]} == 0)) && ((${#rewritten[@]})); then
    msg "The installer rewrote ${#rewritten[@]} existing plugin file(s) — treating this as an upgrade:"
    local _rw
    for _rw in "${rewritten[@]}"; do
      ok "updated: ${_rw##*/}"
      newfiles+=("$_rw")
    done
  fi

  if ((${#newfiles[@]} == 0)); then
    if ((wine_rc == 0)); then
      local -a _same=()
      while IFS= read -r f; do [[ -n $f ]] && _same+=("$f"); done < <(match_installed_plugin "$file")
      if ((${#_same[@]})); then
        msg "The installer replaced the existing files in place — same build, nothing to merge."
        for f in "${_same[@]}"; do
          ok "reinstalled: ${f##*/}"
          newfiles+=("$f")
        done
      fi
    fi
  fi
  if ((${#newfiles[@]} == 0)); then
    local -a matched=()
    while IFS= read -r f; do [[ -n $f ]] && matched+=("$f"); done < <(match_installed_plugin "$file")
    if ((${#matched[@]})); then
      warn "The installer wrote into files that were ALREADY there — nothing new was installed."
      for f in "${matched[@]}"; do
        warn "  already present: $(basename "$f")"
      done
      warn "If you are RE-INSTALLING an existing version, that is expected — but it is reported as"
      warn "a failure on purpose: an install that adds no file has not installed this plugin."
      register_standalones_from_prefix "$wine_prefix"
      return 1
    fi
  fi

  if ((${#newfiles[@]} == 0)); then
    warn "No new VST file detected in $VST_VST2, $VST_VST3 or $VST_CLAP — the install likely did not complete (or was cancelled)."
    register_standalones_from_prefix "$wine_prefix"
    return 1
  fi
  for f in "${newfiles[@]}"; do
    base="$(basename "$f")"
    case "${f##*.}" in vst3|VST3) dst="$VST_VST3";; clap|CLAP) dst="$VST_CLAP";; *) dst="$VST_VST2";; esac
    rel="${f#$dst/}"; rel="${rel%/*}"
    if [[ $rel == "$f" ]]; then
      rel=""
      mkdir -p "$dst"
      if [[ -d "$f" ]]; then cp -a "$f" "$dst/"; else cp -n "$f" "$dst/"; fi
      ok "$base → $dst/"
    else
      ok "$base → $dst/$rel (already in the shared folder)"
    fi
  done
  local -a _pending=()
  for _f in "${newfiles[@]}"; do
    _pending+=("$(printf '%s\t%s\t%s' "$(plugin_key "$_f")" "$wine_prefix" "$_f")")
  done
  unset _f
  state_register_batch "${_pending[@]}"
  register_standalones_from_prefix "$wine_prefix"
  apm_ensure_rx_external_editors "$wine_prefix"
  post_install
  for f in "${newfiles[@]}"; do
    if apm_plugin_needs_msvc_atomic_wait "$f"; then
      fix_install_msvc_runtime "$wine_prefix"
      break
    fi
  done
  hide_wine_menu_entries "$wine_prefix"
  apm_prefix_release_idle "$wine_prefix" || true
  local fix_rec
  fix_rec="$(known_plugin_record "$file" 2>/dev/null || true)"
  if [[ -z $fix_rec ]]; then
    msg "$(basename "$file") is not in the plugin knowledge base -- no fix offered"
  else
    msg "no fix applied automatically: the fixes page is offered instead"
  fi
  ensure_daw_runtime_for_known_plugin "$fix_rec"
  local installed_value
  case "${newfiles[0]}" in
    "$VST_VST3"/*) installed_value="vst:vst3:${newfiles[0]}" ;;
    "$VST_CLAP"/*) installed_value="vst:clap:${newfiles[0]}" ;;
    *)             installed_value="vst:vst2:${newfiles[0]}" ;;
  esac
  printf 'installed-plugin: %s\n' "$installed_value"
  propose_fixes_after_install "$installed_value"
}

ensure_daw_runtime_for_known_plugin() {
  local rec="$1" token want active
  [[ -n $rec ]] || return 0
  token="$(known_plugin_field "$rec" 1)"
  want="$(known_plugin_field "$rec" 3)"
  [[ $want == ableton ]] || return 0

  local helper="$HOME/mosquitOmarchy/code/lib/wine-runtime-daw.bash"
  if [[ ! -f $helper ]]; then
    helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/wine-runtime-daw.bash"
  fi
  if [[ ! -f $helper ]]; then
    warn "$token: its editor needs the ableton wine runtime, but the shared runtime helper is missing — REAPER/Bitwig/native Live will keep the system wine and the editor may crash on open."
    return 0
  fi

  msg "$token: its editor is a DirectComposition surface and needs the ableton wine runtime."
  active="$(apm_wine_runtime 2>/dev/null || echo system)"
  if [[ $active == system ]]; then
    warn "the plugin manager's runtime is 'system' (no DComp) — switching it to 'ableton' so installs and scans use the same wine the editor needs."
    apm_set_wine_runtime ableton || warn "could not write the runtime choice; change it in Settings."
  fi

  # shellcheck source=../../lib/wine-runtime-daw.bash
  if source "$helper" && mosquitomarchy_apply_daw_wine_runtime; then
    ok "REAPER + Bitwig + native Live launchers now use the patched runtime — the $token editor will open."
  else
    warn "no wine-d2d1-nspa runtime under ~/.local/opt: REAPER/Bitwig/native Live keep the system wine and the $token editor will crash on open. Run the Ableton setup, or code/lib/daw-wine-runtime-install.sh."
  fi
}

register_standalones_from_prefix() {
  local prefix="$1"
  [[ -d "$prefix/drive_c" ]] || return 0
  local f e key
  for f in "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)"; do
    [[ -d "$f" ]] || continue
    while IFS= read -r e; do
      [[ -n $e ]] || continue
      is_uninstaller "$(basename "$e")" && continue
      is_native_win_app "$(basename "$e")" && continue
      key="$(basename "$e")"; key="${key%.exe}"
      state_register_standalone "$key" "$e"
    done < <(find "$f" -maxdepth 6 -type f -iname '*.exe' 2>/dev/null)
  done
}

apm_ensure_rx_external_editors() {
  local prefix="$1" e f low ver target pfx_q exe_q
  [[ -d $prefix/drive_c ]] || return 0
  local -a found=()
  for e in "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)"; do
    [[ -d $e ]] || continue
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      low="${f,,}"
      [[ $low =~ rx[[:space:]]+([0-9]+)[[:space:]]+audio[[:space:]]+editor\.exe$ ]] || continue
      found+=("$f")
    done < <(find "$e" -maxdepth 6 -type f -iname '*Audio Editor.exe' 2>/dev/null)
  done
  ((${#found[@]})) || return 0
  WINEPREFIX="$prefix" WINEDEBUG=-all wine reg add 'HKCU\Software\Wine\Drivers' \
    /v Audio /t REG_SZ /d alsa /f >/dev/null 2>&1 || true
  mkdir -p "$BIN_DIR" 2>/dev/null || return 0
  local exe
  for exe in "${found[@]}"; do
    low="${exe,,}"
    [[ $low =~ rx[[:space:]]+([0-9]+)[[:space:]]+audio[[:space:]]+editor\.exe$ ]] || continue
    ver="${BASH_REMATCH[1]}"
    target="$BIN_DIR/rx${ver}-external-editor"
    printf -v pfx_q '%q' "$prefix"
    printf -v exe_q '%q' "$exe"
    cat > "$target" <<EOF
#!/usr/bin/env bash
# Generated by mosquito Audio Plugin Manager — REAPER external editor for RX ${ver}.
# REAPER appends the temporary audio file path as the last argument.
set -euo pipefail
pfx=$pfx_q
exe=$exe_q
args=()
for f in "\$@"; do
  if [[ -e \$f ]]; then
    w="\$(WINEPREFIX="\$pfx" WINEDEBUG=-all winepath -w "\$f" 2>/dev/null)" || w="\$f"
    args+=("\$w")
  else
    args+=("\$f")
  fi
done
cd "\$(dirname "\$exe")"
exec env WINEPREFIX="\$pfx" WINEDEBUG=-all wine "\$exe" "\${args[@]}"
EOF
    chmod 755 "$target"
    ok "REAPER external editor: $target"
  done
}

YABRIDGE_SRC="${YABRIDGE_SRC:-$HOME/.local/opt/yabridge-master}"
YABRIDGE_DST="${YABRIDGE_DST:-$HOME/.local/share/yabridge}"
YABRIDGE_URL="${YABRIDGE_URL:-https://github.com/robbert-vdh/yabridge}"
YABRIDGE_STATE="$STATE_DIR/yabridge-driver.json"
YABRIDGE_LOCK="$STATE_DIR/yabridge-driver.lock"
YABRIDGE_LOG="$STATE_DIR/yabridge-build.log"
YABRIDGE_STATEVERSION=1
YABRIDGE_POLL="${YABRIDGE_POLL:-21600}"
# Local patches applied on top of the upstream master checkout after every
# `git reset --hard` (see yabridge-apply-patches). Kept in the repo so a
# deployed copy of this lib still finds them.
YABRIDGE_PATCH_DIR="${YABRIDGE_PATCH_DIR:-$SCRIPT_DIR/patches}"
[[ -d $YABRIDGE_PATCH_DIR ]] || \
  YABRIDGE_PATCH_DIR="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/patches"

yabridge_artifacts() {
  printf '%s\n' \
    libyabridge-chainloader-vst2.so libyabridge-chainloader-vst3.so \
    libyabridge-chainloader-clap.so libyabridge-vst2.so libyabridge-vst3.so \
    libyabridge-clap.so yabridge-host.exe yabridge-host.exe.so
}

yabridge_commit() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.commit // ""' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_built_date() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.date // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_checked() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.checked // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }

yabridge_installed() {
  [[ -f "$YABRIDGE_DST/libyabridge-chainloader-vst2.so" ]] || return 1
  local a
  for a in $(yabridge_artifacts); do
    [[ -e "$YABRIDGE_DST/$a" ]] || return 1
  done
  return 0
}

yabridge_patch_files() {
  [[ -d $YABRIDGE_PATCH_DIR ]] || return 0
  find "$YABRIDGE_PATCH_DIR" -maxdepth 1 -type f -name '*.patch' | sort
}

yabridge_patch_id() {
  local f list=()
  while IFS= read -r f; do list+=("$f"); done < <(yabridge_patch_files)
  ((${#list[@]})) || { printf 'none'; return 0; }
  sha256sum "${list[@]}" 2>/dev/null | sha256sum | awk '{print $1}'
}

yabridge_patch_state() {
  [[ -f $YABRIDGE_STATE ]] || { printf 'none'; return 0; }
  jq -r '.patch // "none"' "$YABRIDGE_STATE" 2>/dev/null || printf 'none'
}

# Applies every patch on top of the freshly reset checkout. A patch that no
# longer applies (upstream refactor or the fix got merged) is skipped with a
# warning instead of failing the build; the state still records the current
# patch id so yabridge_ensure doesn't rebuild in a loop. Update or drop the
# patch file when that happens.
yabridge_apply_patches() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    if ! git -C "$YABRIDGE_SRC" apply --check "$f" 2>/dev/null; then
      warn "yabridge: $(basename "$f") no longer applies — building upstream without it"
      continue
    fi
    if git -C "$YABRIDGE_SRC" apply "$f"; then
      ok "yabridge: applied $(basename "$f")"
    else
      warn "yabridge: could not apply $(basename "$f") — building upstream without it"
    fi
  done < <(yabridge_patch_files)
  return 0
}

yabridge_distro_shadowing() {
  [[ -e /usr/bin/yabridge-host.exe || -e /usr/lib/libyabridge-vst2.so ]]
}

yabridge_pin_yabridgectl() {
  local cfg="${YABRIDGE_CFG:-$HOME/.config/yabridgectl/config.toml}"
  mkdir -p "$(dirname "$cfg")" 2>/dev/null || return 0
  [[ -f $cfg ]] || : > "$cfg"
  if ! grep -qF "yabridge_home = \"$YABRIDGE_DST\"" "$cfg" 2>/dev/null && \
     ! grep -qF "yabridge_home = '$YABRIDGE_DST'" "$cfg" 2>/dev/null; then
    local quoted
    quoted="$(printf '%s' "$YABRIDGE_DST" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    {
      printf 'yabridge_home = "%s"\n' "$quoted"
      grep -v "^yabridge_home" "$cfg" || true
    } > "$cfg.tmp" && mv "$cfg.tmp" "$cfg"
  fi
  command -v yabridgectl >/dev/null 2>&1 || return 0
  local d
  while IFS= read -r d; do
    [[ -n $d && ! -d $d ]] || continue
    yabridgectl rm "$d" >/dev/null 2>&1 || true
  done < <(yabridgectl list 2>/dev/null)
  for d in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    mkdir -p "$d"
    yabridgectl list 2>/dev/null | grep -qxF "$d" && continue
    yabridgectl add "$d" >/dev/null 2>&1 || true
  done
}

apm_yabridge_sync() {
  yabridge_pin_yabridgectl
  command -v yabridgectl >/dev/null 2>&1 || return 0
  if yabridgectl sync >/dev/null 2>&1; then
    ok "yabridgectl sync OK"
  else
    warn "yabridgectl sync failed — see $YABRIDGE_LOG"
  fi
}

yabridge_write_state() {
  local commit="$1" checked="${2:-$(date +%s)}" built="${3:-}" patch="${4:-$(yabridge_patch_id)}"
  [[ -n $built ]] || built="$(date +%s)"
  jq -nc --arg commit "$commit" --argjson date "$built" \
    --argjson checked "$checked" --argjson version "$YABRIDGE_STATEVERSION" \
    --arg src "$YABRIDGE_SRC" --arg dst "$YABRIDGE_DST" --arg patch "$patch" \
    '{version:$version, commit:$commit, date:$date, checked:$checked, src:$src, dst:$dst, patch:$patch}' \
    > "$YABRIDGE_STATE"
}

yabridge_touch_check() {
  [[ -f $YABRIDGE_STATE ]] || return 0
  jq --argjson checked "$(date +%s)" '.checked = $checked' "$YABRIDGE_STATE" > "$YABRIDGE_STATE.tmp" \
    && mv "$YABRIDGE_STATE.tmp" "$YABRIDGE_STATE"
}

yabridge_build() {
  local ok=1
  local build_prefix="${YABRIDGE_BUILD_PREFIX:-${XDG_CACHE_HOME:-$HOME/.cache}/mosquito-audio-plugin-manager/yabridge-build-prefix}"
  exec 9>"$YABRIDGE_LOCK"
  if ! flock -w 10 9; then
    if ! pgrep -x meson >/dev/null 2>&1 && ! pgrep -x ninja >/dev/null 2>&1; then
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      flock -w 10 9 || { warn "yabridge: build lock is held — skipping."; return 1; }
    else
      warn "yabridge: another build is running — skipping."
      return 1
    fi
  fi

  msg "yabridge: syncing master ($YABRIDGE_URL)"
  if [[ ! -d "$YABRIDGE_SRC/.git" ]]; then
    mkdir -p "$(dirname "$YABRIDGE_SRC")"
    git clone --depth 1 --branch master "$YABRIDGE_URL" "$YABRIDGE_SRC" >>"$YABRIDGE_LOG" 2>&1 || {
      err "yabridge: could not clone the repository"; ok=0; }
  else
    git -C "$YABRIDGE_SRC" fetch origin master --depth 1 >>"$YABRIDGE_LOG" 2>&1 && \
      git -C "$YABRIDGE_SRC" reset --hard FETCH_HEAD >>"$YABRIDGE_LOG" 2>&1 || {
      warn "yabridge: could not refresh the clone — building what we have"; }
  fi

  local commit patch_id
  commit="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
  patch_id="$(yabridge_patch_id)"
  if [[ $ok == 1 && $(yabridge_commit) == "$commit" && $(yabridge_patch_state) == "$patch_id" ]] && yabridge_installed; then
    ok "yabridge: already built at $commit"
    yabridge_write_state "$commit" "$(date +%s)" "" "$patch_id"
    return 0
  fi

  [[ $ok == 1 ]] && yabridge_apply_patches

  if [[ $ok == 1 ]]; then
    msg "yabridge: building master ($commit) — this takes a couple of minutes the first time"
    if ! command -v meson >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1; then
      msg "yabridge: installing the build tools (meson, ninja)"
      if declare -F mq_sudo >/dev/null 2>&1 && \
         mq_sudo pacman -S --needed --noconfirm meson ninja >>"$YABRIDGE_LOG" 2>&1; then
        ok "yabridge: build tools installed"
      else
        err "yabridge: meson and ninja are required to build yabridge (sudo pacman -S meson ninja)"
        return 1
      fi
    fi
    mkdir -p "$YABRIDGE_DST"
    rm -rf "$YABRIDGE_SRC/build"
    if ( cd "$YABRIDGE_SRC" && \
         WINEPREFIX="$build_prefix" WINEDLLOVERRIDES='mscoree,mshtml=' \
         meson setup build --buildtype=release --cross-file=cross-wine.conf \
           --unity=on --unity-size=1000 >>"$YABRIDGE_LOG" 2>&1 && \
         WINEPREFIX="$build_prefix" WINEDLLOVERRIDES='mscoree,mshtml=' \
         ninja -C build >>"$YABRIDGE_LOG" 2>&1 ); then
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      ok "yabridge: build finished"
    else
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      err "yabridge: build failed — see $YABRIDGE_LOG"
      return 1
    fi
  fi

  msg "yabridge: installing into $YABRIDGE_DST"
  local a
  for a in $(yabridge_artifacts); do
    cp -af "$YABRIDGE_SRC/build/$a" "$YABRIDGE_DST/" 2>/dev/null || { err "yabridge: missing artifact $a"; ok=0; }
  done
  chmod 755 "$YABRIDGE_DST"/libyabridge-*.so "$YABRIDGE_DST"/*.exe "$YABRIDGE_DST"/*.exe.so 2>/dev/null
  if [[ $ok == 1 ]]; then
    yabridge_pin_yabridgectl
    ok "yabridge: installed master revision ${commit:0:8}"
    yabridge_write_state "$commit" "$(date +%s)" "" "$patch_id"
    return 0
  fi
  return 1
}

yabridge_ensure() {
  local force="${1:-}"
  if yabridge_distro_shadowing; then
    warn "yabridge: the distro package shadows the fixed build at $YABRIDGE_DST"
    warn "  remove it: sudo pacman -R yabridge   (yabridgectl can stay)"
  fi
  [[ -n $STATE_DIR && -d $STATE_DIR ]] || return 0
  command -v git >/dev/null 2>&1 || { warn "yabridge: git is required to track master"; return 0; }

  yabridge_pin_yabridgectl

  if [[ $force != force ]]; then
    local now; now="$(date +%s)"
    local last; last="$(yabridge_checked)"
    if (( now - last < YABRIDGE_POLL )); then
      if yabridge_installed && [[ $(yabridge_patch_state) == "$(yabridge_patch_id)" ]]; then return 0; fi
    fi
  fi

  local head
  head="$(git ls-remote "$YABRIDGE_URL" refs/heads/master 2>/dev/null | awk '{print $1}')"
  if [[ -z $head ]]; then
    if yabridge_installed && [[ $(yabridge_patch_state) == "$(yabridge_patch_id)" ]]; then return 0; fi
    warn "yabridge: could not reach GitHub — rebuilding from the local clone"
    head="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
    [[ $head == unknown || $(yabridge_commit) != "$head" || $(yabridge_patch_state) != "$(yabridge_patch_id)" ]] || return 0
  fi
  if [[ $(yabridge_commit) == "$head" && $(yabridge_patch_state) == "$(yabridge_patch_id)" ]] && yabridge_installed; then
    yabridge_touch_check
    ok "yabridge: master is current ($(printf '%s' "${head:0:8}"))"
    return 0
  fi

  yabridge_build || return 1
  yabridge_pin_yabridgectl
  return 0
}

yabridge_state_json() {
  local commit built_date distro="no"
  commit="$(yabridge_commit)"
  built_date="$(yabridge_built_date)"
  yabridge_distro_shadowing && distro="yes"
  jq -nc --arg dir "$YABRIDGE_DST" --arg commit "$commit" --arg built "$built_date" \
    --arg installed "$(yabridge_installed && echo yes || echo no)" --arg distro "$distro" \
    '{dir:$dir, commit:$commit, built:$built, installed:$installed, distro:$distro}'
}

purge_aax() {
  local pf root n=0
  local -A seen=()
  local -a prefixes=("${WINE_PREFIXES[@]:-}" "$(default_prefix)" \
    "$HOME/.wine" "$HOME/.wine-ableton" "$HOME/.wine-vst")
  for pf in "${prefixes[@]}"; do
    [[ -n $pf && -z ${seen[$pf]:-} ]] || continue
    seen[$pf]=1
    [[ -d $pf/drive_c ]] || continue
    for root in "$pf/drive_c/Program Files/Common Files/Avid/Audio/Plug-Ins" \
                "$pf/drive_c/Program Files (x86)/Common Files/Avid/Audio/Plug-Ins"; do
      [[ -d $root ]] || continue
      if rm -rf "$root" 2>/dev/null; then
        n=$((n + 1))
        rmdir "$(dirname "$root")" "$(dirname "$(dirname "$root")")" 2>/dev/null || true
      else
        warn "could not remove AAX folder: $root"
      fi
    done
  done
  if ((n)); then ok "AAX components removed (no Pro Tools)"; fi
  return 0
}

post_install() {
  local defer_sync="${1:-${APM_DEFER_SYNC:-}}"
  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    purge_aax
    apm_clean_shared_leftovers
    apm_fix_xln_vst3_path
    if ! yabridge_ensure force; then
      warn "yabridge: runtime not installed — the plugin is in the shared folder but no DAW will load it until this is fixed (see $YABRIDGE_LOG)"
    fi
    local pf
    for pf in "${WINE_PREFIXES[@]:-}"; do
      fix_sonible_runtime_deps "$pf"
    done
    fix_sonible_runtime_deps "$(default_prefix)"
  fi

  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    apm_yabridge_sync
  fi
  return 0
}

apm_shortcuts_snapshot() {
  local prefix="$1" d
  {
    for d in "$prefix"/drive_c/users/*/Desktop "$HOME/Desktop"; do
      [[ -d $d ]] || continue
      find -L "$d" -maxdepth 1 -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
    for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
             "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
      [[ -d $d ]] || continue
      find -L "$d" -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
  } | sort -u
}

apm_remove_new_shortcuts() {
  local prefix="$1" before="$2" after="$3" f d
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    if rm -f -- "$f"; then
      ok "installer shortcut removed: $(basename "$f")"
    else
      warn "could not remove installer shortcut: $f"
    fi
  done < <(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") 2>/dev/null)
  for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
           "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
    [[ -d $d ]] || continue
    find "$d" -mindepth 2 -type d -empty -delete 2>/dev/null || true
  done
}

hide_wine_menu_entries() {
  local pfx="${1:-}" line n=0
  [[ -n $pfx ]] || return 0
  declare -F mosquitomarchy_wine_menu_remove_for_prefix >/dev/null || return 0
  while IFS= read -r line; do
    n=$((n + 1)); ok "hid launcher entry: ${line#removed }"
  done < <(mosquitomarchy_wine_menu_remove_for_prefix "$pfx")
  mosquitomarchy_wine_menu_sweep
  return 0
}

wine_source_of() {
  local base="${1##*/}" lower="${1##*/}"
  lower="${lower,,}"
  _wine_source_index
  local hit="${_WINE_SOURCE_INDEX[$lower]:-}"
  [[ -n $hit ]] && { printf '%s\n' "$hit"; return 0; }
  return 1
}

wine_owner_prefix_of(){
  local src="$1" prefix real
  [[ -n $src ]] || return 1
  prefix="${src%%/drive_c/*}"
  [[ $prefix != "$src" ]] || return 1
  real="$(readlink -f "$src" 2>/dev/null || printf '%s' "$src")"
  [[ $real == "$prefix/drive_c/"* ]] || return 1
  printf '%s\n' "$prefix"
}

declare -A _WINE_SOURCE_INDEX=()
_WINE_SOURCE_INDEX_READY=""
_wine_source_index(){
  [[ -n $_WINE_SOURCE_INDEX_READY ]] && return 0
  _WINE_SOURCE_INDEX_READY=1
  local p f base lower
  for p in "${WINE_PREFIXES[@]}"; do
    [[ -d $p ]] || continue
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      base="${f##*/}"
      [[ $base == *.orig ]] && continue
      case "${base,,}" in
        *.dll|*.vst3|*.clap|*.so) ;;
        *) continue ;;
      esac
      lower="${base,,}"
      [[ -n ${_WINE_SOURCE_INDEX[$lower]:-} ]] && continue
      _WINE_SOURCE_INDEX[$lower]="$f"
    done < <(find -L "$p/drive_c/Program Files" "$p/drive_c/Program Files (x86)" \
      -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' -o -iname '*.so' \) \
      2>/dev/null)
  done
  return 0
}

_WINE_PROGRAM_FOLDERS_CACHED=""
WINE_PROGRAM_FOLDERS=()
wine_program_folders() {
  if [[ -z $_WINE_PROGRAM_FOLDERS_CACHED ]]; then
    WINE_PROGRAM_FOLDERS=()
    local d
    while IFS= read -r d; do [[ -n $d ]] && WINE_PROGRAM_FOLDERS+=("$d"); done < <(scan_wine_programs)
    _WINE_PROGRAM_FOLDERS_CACHED=1
  fi
  if ((${#WINE_PROGRAM_FOLDERS[@]})); then
    printf '%s\n' "${WINE_PROGRAM_FOLDERS[@]}"
  fi
  return 0
}

wine_parent_map() {
  _wine_source_index
  local value src parent plug_stem plug_mtime fm diff plug_vendor plug_vendor_lc wf_base
  local -a folders=()
  local wf
  while IFS= read -r wf; do [[ -n $wf ]] && folders+=("$wf"); done < <(wine_program_folders)
  local -A dat_text=() folder_mtime=()
  for wf in "${folders[@]}"; do
    dat_text["$wf"]="$(tr -d '\0' < "$wf/unins000.dat" 2>/dev/null || true)"
    folder_mtime["$wf"]="$(stat -c %Y "$wf/unins000.exe" 2>/dev/null || stat -c %Y "$wf" 2>/dev/null || echo 0)"
  done

  while IFS= read -r value; do
    [[ -n $value ]] || continue
    local key="${value##*/}"; key="${key,,}"
    src="${_WINE_SOURCE_INDEX[$key]:-}"
    parent=""
    if [[ -n $src ]]; then
      for wf in "${folders[@]}"; do
        case "$src" in "$wf"/*) parent="win:$wf"; break ;; esac
      done
    fi
    if [[ -z $parent && -n $src ]]; then
      plug_stem="${src##*/}"; plug_stem="${plug_stem%%.*}"
      plug_mtime="$(stat -c %Y "$src" 2>/dev/null || echo 0)"
      for wf in "${folders[@]}"; do
        [[ -n $plug_stem && ${dat_text[$wf]} == *"${plug_stem}"* ]] && { parent="win:$wf"; break; }
        fm="${folder_mtime[$wf]}"
        diff=$(( plug_mtime > fm ? plug_mtime - fm : fm - plug_mtime ))
        (( plug_mtime > 0 && fm > 0 && diff < 3600 )) && { parent="win:$wf"; break; }
      done
    fi
    if [[ -z $parent && -n $src ]]; then
      plug_vendor="${src%/*}"; plug_vendor="${plug_vendor##*/}"; plug_vendor="${plug_vendor,,}"
      for wf in "${folders[@]}"; do
        wf_base="${wf##*/}"; wf_base="${wf_base,,}"
        [[ -n $plug_vendor && $wf_base == "$plug_vendor"* ]] && { parent="win:$wf"; break; }
      done
    fi
    printf '%s\t%s\n' "$value" "$parent"
  done
}

wine_program_parent_of() {
  local src wf dat plug_stem plug_mtime fm diff plug_vendor plug_vendor_lc wf_base key
  _wine_source_index
  key="${1##*/}"; key="${key,,}"
  src="${_WINE_SOURCE_INDEX[$key]:-}"
  [[ -n $src ]] || return 0
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    case "$src" in "$wf"/*) printf 'win:%s\n' "$wf"; return 0 ;; esac
  done < <(wine_program_folders)
  plug_stem="$(basename "$src")"; plug_stem="${plug_stem%%.*}"
  plug_mtime="$(stat -c %Y "$src" 2>/dev/null || echo 0)"
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    dat="$wf/unins000.dat"
    if [[ -f $dat ]] && tr -d '\0' < "$dat" 2>/dev/null | grep -qiF "${plug_stem}"; then
      printf 'win:%s\n' "$wf"; return 0
    fi
    fm="$(stat -c %Y "$wf/unins000.exe" 2>/dev/null || stat -c %Y "$wf" 2>/dev/null || echo 0)"
    diff=$(( plug_mtime > fm ? plug_mtime - fm : fm - plug_mtime ))
    if (( plug_mtime > 0 && fm > 0 && diff < 3600 )); then
      printf 'win:%s\n' "$wf"; return 0
    fi
  done < <(wine_program_folders)
  plug_vendor="$(basename "$(dirname "$src")")"
  plug_vendor_lc="${plug_vendor,,}"
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    wf_base="$(basename "$wf")"
    if [[ "${wf_base,,}" == "$plug_vendor_lc" ]]; then
      printf 'win:%s\n' "$wf"; return 0
    fi
  done < <(wine_program_folders)
  return 0
}

wine_program_rows_json() {
  local wf
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    jq -nc --arg display "$(basename "$wf")" --arg value "win:$wf" \
      '{display:$display,value:$value,kind:"folder",parent:""}'
  done < <(wine_program_folders)
}

open_folder_path() {
  local dir="$1"
  if [[ ! -d $dir ]]; then
    dir="$(dirname "$dir")"
  fi
  [[ -n $dir ]] || return 1
  local mode
  mode="$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/file-picker" 2>/dev/null || echo default)"
  if [[ $mode == superfile ]] && command -v spf >/dev/null 2>&1 && command -v xdg-terminal-exec >/dev/null 2>&1; then
    setsid nohup xdg-terminal-exec spf "$dir" >/dev/null 2>&1 < /dev/null &
    disown 2>/dev/null || true
    return 0
  fi
  local opener=""
  if command -v nautilus >/dev/null 2>&1; then opener="nautilus --new-window"
  elif command -v dolphin >/dev/null 2>&1; then opener="dolphin"
  elif command -v thunar >/dev/null 2>&1; then opener="thunar"
  else opener="xdg-open"
  fi
  [[ -n $opener ]] || return 1
  setsid nohup $opener "$dir" >/dev/null 2>&1 < /dev/null &
  disown 2>/dev/null || true
  return 0
}

reaper_real_daw_running() {
  local pid exe
  while IFS= read -r pid; do
    [[ -n $pid ]] || continue
    exe="$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)"
    [[ -n $exe ]] || continue
    [[ "$(basename "$(dirname "$exe")")" == "REAPER" ]] && return 0
  done < <(pgrep -x reaper 2>/dev/null || true)
  return 1
}

reaper_cache_names_for() {
  local p="$1" base stem
  base="$(basename -- "${p%/}")"
  base="${base%.hidden}"
  base="${base%.disabled}"
  printf '%s\n' "$base" "${base// /_}"
  case "${base,,}" in
    *.dll)
      stem="${base%.*}"
      printf '%s\n' "$stem.so" "${stem// /_}.so"
      ;;
  esac
}

reaper_filter_cache_file() { # <vst|clap> <file> <names> -> "changed removed"
  local kind="$1" file="$2" names="$3" tmp mode before after
  tmp="$(mktemp "${file}.tmp.XXXXXX")" || { printf '0 0\n'; return 0; }
  if [[ $kind == clap ]]; then
    REAPER_NAMES="$names" awk '
      BEGIN {
        n = split(ENVIRON["REAPER_NAMES"], arr, "\n")
        for (i = 1; i <= n; i++) if (arr[i] != "") want[tolower(arr[i])] = 1
      }
      function target(line,   s) {
        s = line
        if (s !~ /^\[/) return 0
        sub(/^\[/, "", s)
        sub(/\].*$/, "", s)
        return (tolower(s) in want)
      }
      /^\[/ { skip = target($0); if (!skip) print; next }
      { if (!skip) print }
    ' "$file" > "$tmp" || { rm -f "$tmp"; printf '0 0\n'; return 0; }
  else
    REAPER_NAMES="$names" awk '
      BEGIN {
        n = split(ENVIRON["REAPER_NAMES"], arr, "\n")
        for (i = 1; i <= n; i++) if (arr[i] != "") want[tolower(arr[i])] = 1
      }
      {
        line = $0
        if (line ~ /^[[:space:]]*$/ || line ~ /^\[/) { print; next }
        key = line
        sub(/=.*/, "", key)
        sub(/<.*/, "", key)
        if (!(tolower(key) in want)) print
      }
    ' "$file" > "$tmp" || { rm -f "$tmp"; printf '0 0\n'; return 0; }
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    printf '0 0\n'
    return 0
  fi
  before="$(wc -l < "$file" 2>/dev/null || echo 0)"
  after="$(wc -l < "$tmp" 2>/dev/null || echo 0)"
  mode="$(stat -c %a "$file" 2>/dev/null || echo 644)"
  if ! chmod "$mode" "$tmp" || ! mv -f "$tmp" "$file"; then
    rm -f "$tmp"
    printf '0 0\n'
    return 0
  fi
  printf '1 %s\n' "$((before - after))"
}

reaper_forget_json() { # <plugin path>... -> JSON summary
  local p names="" res file files_json='[]' cfg="$HOME/.config/REAPER"
  local changed=0 removed=0
  local -a files=()
  for p in "$@"; do
    [[ -n $p ]] || continue
    names+="$(reaper_cache_names_for "$p")"$'\n'
  done
  if reaper_real_daw_running; then
    jq -nc --arg message "press F5 in the FX browser" \
      '{running:true,changed:0,removed:0,files:[],message:$message}'
    return 0
  fi
  for file in "$cfg/reaper-vstplugins64.ini" "$cfg/reaper-clap-linux-x86_64.ini"; do
    [[ -f $file ]] || continue
    case "$file" in
      *reaper-clap-*) res="$(reaper_filter_cache_file clap "$file" "$names")" ;;
      *)              res="$(reaper_filter_cache_file vst "$file" "$names")" ;;
    esac
    removed=$((removed + ${res##* }))
    if [[ ${res%% *} == 1 ]]; then
      changed=$((changed + 1))
      files+=("$file")
    fi
  done
  if ((${#files[@]})); then
    files_json="$(printf '%s\n' "${files[@]}" | jq -R . | jq -sc .)"
  fi
  jq -nc --argjson changed "$changed" --argjson removed "$removed" \
    --argjson files "$files_json" --arg message "" \
    '{running:false,changed:$changed,removed:$removed,files:$files,message:$message}'
}

uninstall_plugin() {
  local -a options=()
  local line f label key st=0

  while IFS= read -r line; do
    f="${line#*:}"; label="${line%%$'\t'*}"
    label="$(plugin_group_label "$f")"
    options+=("[$label]  ${f##*/}"$'\t'"${line#*$'\t'}")
  done < <(
    while IFS=$'\t' read -r f type; do
      [[ -n $f ]] || continue
      label="$(plugin_group_label "$f")"
      printf '%s\t%s:%s\n' "$label" "$type" "$f"
    done <<< "$(scan_plugins)" | sort -t $'\t' -k1,1 -k2,2
  )
  local wine_folder line_parts
  while IFS= read -r wine_folder; do
    [[ -n $wine_folder ]] || continue
    options+=("$(basename "$wine_folder")  (windows folder)"$'\t'"win:$wine_folder")
  done <<< "$(scan_wine_programs)"
  if ((${#options[@]} == 0)); then ui_info "No plugin to uninstall — nothing installed yet."; return 0; fi
  local pick
  pick=$(ui_select --plain "Uninstall which plugin?" "${options[@]}") || return 0
  ui_confirm "Remove '$(basename "${pick#*:}")'? (files go to ~/.cache/vst-quarantine, nothing is destroyed)" || { ok "kept"; return 0; }
  uninstall_target "$pick"
}

quarantine_vst_file() {
  local abs="$1" qdir="$2" rel
  rel="$(plugin_rel "$abs")"
  if [[ -e $abs ]]; then
    mkdir -p "$qdir/VST/$(dirname "$rel")"
    if cp -a "$abs" "$qdir/VST/$rel" 2>/dev/null; then
      rm -f "$abs" 2>/dev/null
      ok "quarantined: $rel"
    else
      warn "could NOT quarantine $rel — keeping it in place"
    fi
  fi
}

uninstall_target() {
  local pick="$1"
  local kind="${pick%%:*}"
  local target="${pick#*:}"

  local qdir="${APM_QUARANTINE_DIR:-$HOME/.cache/vst-quarantine/$(date +%Y%m%d-%H%M%S)-uninstall}"
  mkdir -p "$qdir"
  export APM_QUARANTINE_DIR="$qdir"

  local -a had_source=()
  local f t
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    if wine_source_of "$f" >/dev/null 2>&1; then had_source+=("$f"); fi
  done <<< "$(scan_plugins)"

  local winedir=""
  if [[ $kind == win ]]; then
    winedir="$target"
  else
    local src
    src="$(wine_source_of "$target")" 2>/dev/null || true
    [[ -n $src ]] && winedir="$(dirname "$src")"
  fi
  local unins=""
  if [[ -n ${winedir:-} ]]; then
    unins="$(find "$winedir" -maxdepth 1 -type f \( -iname 'unins*.exe' -o -iname 'uninstall*.exe' \) 2>/dev/null | head -1 || true)"
  fi
  if [[ -n $unins ]]; then
    if [[ -z ${APM_SEEN_UNINSTALLERS:-} || $APM_SEEN_UNINSTALLERS != *"|$unins|"* ]]; then
      if [[ ${BACKUP_BEFORE_UNINSTALL:-no} == yes && -n $winedir ]]; then
        local wine_prefix="" p
        for p in "${WINE_PREFIXES[@]:-}"; do
          [[ -n $p && $winedir == "$p"/drive_c/* ]] && { wine_prefix="$p"; break; }
        done
        [[ -n $wine_prefix ]] || wine_prefix="$(wine_owner_prefix_of "$winedir" 2>/dev/null || true)"
        if [[ -n $wine_prefix && -d $wine_prefix/drive_c ]]; then
          prefix_backup_before_uninstall "$wine_prefix" "$(prefix_backup_uninstall_plugin_name "$pick")"
        fi
      fi
      msg "Running uninstaller: $(basename "$unins")"
      wine "$unins" /VERYSILENT /NORESTART >/dev/null 2>&1 || warn "(uninstaller exit code ignored)"
      APM_SEEN_UNINSTALLERS="${APM_SEEN_UNINSTALLERS:-}|$unins|"
      export APM_SEEN_UNINSTALLERS
      sleep 1
    fi
  fi

  if [[ -n $winedir && -d $winedir ]]; then
    if [[ -z ${APM_SEEN_FOLDERS:-} || $APM_SEEN_FOLDERS != *"|$winedir|"* ]]; then
      if cp -a "$winedir" "$qdir/" 2>/dev/null; then
        ok "windows folder → quarantine"
        APM_SEEN_FOLDERS="${APM_SEEN_FOLDERS:-}|$winedir|"
        export APM_SEEN_FOLDERS
      fi
    fi
  fi

  local f rel vendor orphan src
  declare -A done_file=()
  vendor="$(basename "$target")"
  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    rel="$(plugin_rel "$f")"
    orphan=no
    for i in "${had_source[@]}"; do
      [[ $i == "$f" ]] || continue
      src="$(wine_source_of "$f")" 2>/dev/null || true
      [[ -z $src ]] && orphan=yes
      break
    done
    if [[ $rel == *"$vendor"* || $orphan == yes ]]; then
      local dir stem
      dir="$(dirname "$f")"
      stem="$(basename "$f")"; stem="${stem%.*}"
      local s base ext
      while IFS= read -r s; do
        [[ -n $s ]] || continue
        [[ -n ${done_file[$s]:-} ]] && continue
        done_file[$s]=1
        base="$(basename "$s")"
        ext="${base##*.}"; ext="${ext,,}"
        if [[ $ext == aux || $base == "$stem".* ]]; then
          quarantine_vst_file "$s" "$qdir"
        fi
      done < <(find "$dir" -maxdepth 1 -type f 2>/dev/null)
    fi
  done <<< "$(scan_plugins)"

  local de
  [[ -d "$HOME/.local/share/applications" ]] &&
  find "$HOME/.local/share/applications" -path '*wine*' -iname '*.desktop' 2>/dev/null |
    while IFS= read -r de; do
      if grep -qi "$(basename "$target")" "$de" 2>/dev/null; then
        mkdir -p "$qdir/desktop"; cp "$de" "$qdir/desktop/"
        rm -f "$de"
        ok "hidden menu entry: $(basename "$de")"
      fi
    done || true
  if [[ -n ${winedir:-} ]]; then
    local wprefix=""
    for wprefix in "${WINE_PREFIXES[@]:-}"; do
      [[ -n $winedir && $winedir == "$wprefix"/drive_c/* ]] && break
      wprefix=""
    done
    [[ -n $wprefix ]] && hide_wine_menu_entries "$wprefix"
  fi

  local k
  for k in $(state_list_keys); do
    if [[ $k == *"$vendor"* || $k == *"$(basename "${target%.*}")"* ]]; then
      state_remove "$k"
      ok "state log: removed '$k'"
    fi
  done
  if [[ $kind == vst2 ]]; then state_remove "$(basename "${target%.*}")"; fi
  if [[ $kind == vst3 ]]; then
    local k3; k3="$(plugin_rel "$target")"; k3="${k3%.*}"
    state_remove "$(plugin_rel "$target")" 2>/dev/null || true
    state_remove "$(dirname "$k3")/$(basename "$k3")" 2>/dev/null || true
  fi

  remove_vst_dir "$target"
  reaper_forget_json "$target" >/dev/null 2>&1 || true
  post_install "${APM_DEFER_SYNC:-}"
  if [[ -n ${APM_SEEN_FOLDERS:-} && $APM_SEEN_FOLDERS == *"|$winedir|"* ]]; then
    ok "Done"
  else
    ok "Done — see $qdir"
  fi

  if [[ -n ${winedir:-} && -d $winedir ]] && wine_program_folder_dead "$winedir"; then
    rm -rf "$winedir"
    ok "windows folder removed (kept in quarantine): $(basename "$winedir")"
  fi
}

toggle_vst_plugin_hidden() {
  local entry="$1" new
  plugin_is_managed "$entry" || { err "not a Windows plugin in the wine prefix: $entry"; return 1; }
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  if [[ $entry == *.hidden ]]; then
    new="${entry%.hidden}"
    mv "$entry" "$new" || { err "could not show $entry"; return 1; }
    ok "shown: $(basename "$new")"
  else
    new="$entry.hidden"
    mv "$entry" "$new" || { err "could not hide $entry"; return 1; }
    ok "hidden: $(basename "$entry")"
  fi
  reaper_forget_json "$entry" >/dev/null 2>&1 || true
  post_install
  printf '%s\n' "$new"
}

remove_vst_dir() {
  local d
  for d in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    while IFS= read -r sub; do
      [[ "$(basename "$sub")" == *"$(basename "$1")"* ]] || continue
      if [[ -z "$(find "$sub" -type f 2>/dev/null)" ]]; then rmdir "$sub" 2>/dev/null || true; fi
    done < <(find "$d" -maxdepth 1 -mindepth 1 -type d 2>/dev/null)
  done
}

plugin_prefix_label() {
  local k="$1"
  printf '%s\n' "${k##*/}"
}

manage_prefixes() {
  state_init
  local -a keys=() options=() pick target
  local k prefix label
  while IFS= read -r k; do
    [[ -n $k ]] && keys+=("$k")
  done <<< "$(state_list_keys)"

  if ((${#keys[@]} == 0)); then
    while IFS= read -r wd; do
      [[ -n $wd ]] || continue
      keys+=("win:$(basename "$wd")")
    done <<< "$(scan_wine_programs)"
    if ((${#keys[@]} == 0)); then
      if ((${#WINE_PREFIXES[@]} == 0)); then
        ui_info "No prefix to manage — nothing installed yet."
      else
        ui_info "No plugin to manage — nothing installed yet."
      fi
      return 0
    fi
  fi

  for k in "${keys[@]}"; do
    if [[ $k == win:* ]]; then
      options+=("$(plugin_prefix_label "${k#win:}")  (windows folder)"$'\t'"$k")
    else
      prefix="$(state_plugin_prefix "$k")"
      label="$(plugin_prefix_label "$k")"
      options+=("$label   →  $(basename "$prefix")"$'\t'"$k")
    fi
  done
  options+=("🕘  Management history"$'\t'"history")

  while :; do
    pick=$(ui_select --plain "Manage prefixes — move a plugin to another prefix:" "${options[@]}") || return 0
    if [[ $pick == history ]]; then
      local h
      h="$(state_history_text)"
      if [[ -z $h ]]; then ui_info "No previous moves — management history is empty."
      else msg "Prefix management history:"; printf '%s\n' "$h"; fi
      [[ -t 0 ]] && read -rp "Press Enter to return…" || sleep 1
      continue
    fi

    local cur="${prefix:-}"
    if [[ $pick == win:* ]]; then
      warn "This is a Windows program folder (not tracked in the state log) — moving not supported. Track it by installing via the manager."
      continue
    fi
    local cur_prefix
    cur_prefix="$(state_plugin_prefix "$pick")"
    [[ -n $cur_prefix ]] || { warn "No prefix known for '$pick' — reinstall it to track it."; continue; }

    local -a targets=()
    local tp t
    while IFS= read -r tp; do
      [[ $tp != "$cur_prefix" ]] || continue
      targets+=("$(basename "$tp")"$'\t'"$tp")
    done < <(apm_state_prefixes)
    targets+=("New prefix"$'\t'"new")
    target=$(ui_select --plain "Move '$(plugin_prefix_label "$pick")' to which prefix? (currently $(basename "$cur_prefix"))" "${targets[@]}") || continue
    if [[ $target == new ]]; then
      local newname newp
      newname=$(ui_input "Name of the new prefix (e.g. 'early' → ~/.wine-early):" "") || continue
      [[ -n $newname ]] || { warn "Empty name — cancelled."; continue; }
      newname="$(printf '%s' "$newname" | tr ' ' '-' | tr -cd '[:alnum:]-' | tr '[:upper:]' '[:lower:]')"
      newp="$HOME/.wine-$newname"
      if [[ ! -d "$newp/drive_c" ]]; then
        msg "Creating wine prefix: $newp"
        WINEPREFIX="$newp" wineboot -u >/dev/null 2>&1 || warn "(wineboot returned a non-zero code — continuing)"
      fi
      WINE_PREFIXES+=("$newp")
      target="$newp"
    fi
    if [[ $target == "$cur_prefix" ]]; then ok "same prefix — nothing to do."; continue; fi
    ui_confirm "Move '$(plugin_prefix_label "$pick")' from $(basename "$cur_prefix") to $(basename "$target")?" || { ok "kept in $(basename "$cur_prefix")"; continue; }
    move_plugin "$pick" "$cur_prefix" "$target"
    if [[ $pick != win:* ]]; then
      prefix="$(state_plugin_prefix "$pick")"
    fi
  done
}

move_plugin() {
  local k="$1" from="$2" to="$3"
  local f src dstdir moved=no
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    src="$(wine_source_of "$f")" 2>/dev/null || true
    [[ -z $src || $src != "$from"* ]] && continue
    if [[ -d "$to/drive_c/Program Files" ]]; then dstdir="$to/drive_c/Program Files"; else dstdir="$to/drive_c/Program Files (x86)"; fi
    local wfolder
    wfolder="$(dirname "$src")"
    if [[ -d $wfolder ]]; then
      cp -a "$wfolder" "$dstdir/" 2>/dev/null && moved=yes
    fi
  done <<< "$(state_plugin_files "$k")"
  state_set_prefix "$k" "$to"
  state_add_history "$k" "$from" "$to"
  ok "$(plugin_prefix_label "$k") moved: $(basename "$from") → $(basename "$to")${moved:+ (windows folder copied)}"
}

executable_list() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    [[ -e $f ]] || continue
    is_uninstaller "$(basename "$f")" && continue
    is_native_win_app "$(basename "$f")" && continue
    printf '%s\t%s\n' "$(basename "$f")" "$f"
  done <<< "$(state_list_standalones | sort -u)"
}

launch_standalone() {
  local list pick
  list="$(executable_list)"
  if [[ -z $list ]]; then ui_info "No standalone executable registered yet — install a plugin via the manager first."; return 0; fi
  pick=$(ui_select --plain "Launch a standalone executable (via wine)?" "$list") || { ui_info "No standalone picked."; return 0; }
  local pfx
  pfx="$(default_prefix)"
  case "$pick" in */drive_c/*) pfx="${pick%%/drive_c/*}" ;; esac
  if is_manager_exe "$pick"; then
    msg "Opening the plugin manager — what it installs is tracked when it closes."
    watch_for_plugins "$pick" "$pfx"
    return 0
  fi
  msg "Launching wine $pick"
  setsid wine start /unix "$pick" >/dev/null 2>&1 &
  ok "launched (standalone window may open)"
}

manage_executables() {
  local pick
  while :; do
    local -a entries=()
    local f base slug shown
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      is_plugin_manager_exe "$f" && continue
      base="$(basename "$f")"
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      shown=hide
      [[ -f $slug ]] && shown=show
      entries+=("$([ $shown = show ] && echo '✓' || echo '○')  $base"$'\t'"$f")
    done <<< "$(executable_list)"
    local -a regen=()
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      local rbase="${f##*/}" rstem
      rstem="$(printf '%s' "$rbase" | sed 's/\.[eE][xX][eE]$//')"
      local rslug="$APPS_DIR/$DESKTOP_SLUG-$(printf '%s' "$rstem" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      [[ -f $rslug ]] || continue
      if grep -qE '^Name=.*\.[eE][xX][eE]$' "$rslug" || ! grep -q '^Icon=' "$rslug"; then
        regen+=("$f")
      fi
    done <<< "$(executable_list)"
    local f
    for f in ${regen[@]+"${regen[@]}"}; do
      local rbase="${f##*/}" rstem
      rstem="$(printf '%s' "$rbase" | sed 's/\.[eE][xX][eE]$//')"
      local rslug="$APPS_DIR/$DESKTOP_SLUG-$(printf '%s' "$rstem" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      [[ -f $rslug ]] || continue
      local ricon
      ricon="$(standalone_icon_for "$f")"
      sed -i "s@^Name=.*@Name=$rstem@" "$rslug"
      if ! grep -q '^Icon=' "$rslug"; then
        sed -i "s@^StartupNotify=@Icon=$ricon\nStartupNotify=@" "$rslug"
      fi
      ok "repaired the menu entry: $rstem"
    done

    if ((${#entries[@]} == 0)); then ui_info "No standalone executable registered yet — install a plugin via the manager first."; return 0; fi
    pick=$(ui_select --plain "Toggle which executables appear in the menu — keep picking to toggle several, Escape to finish:" "${entries[@]}") || return 0

    mkdir -p "$APPS_DIR"
    slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${pick%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
    if [[ -f $slug ]]; then
      rm -f "$slug"
      ok "hidden: $(basename "$pick")"
    else
      icon="$(standalone_icon_for "$pick")"
      cat > "$slug" <<EOF
[Desktop Entry]
Name=$(basename "${pick%.exe}")
Comment=VST standalone (managed by mosquito Audio Plugin Manager)
Exec=uwsm app -- mosquito-audio-plugin-manager launch "$pick"
Icon=$icon
Terminal=false
Type=Application
Categories=AudioVideo;Audio;
StartupNotify=false
EOF
      ok "shown in menu: $(basename "${pick%.exe}")"
    fi
  done
}

status_report() {
  local plist line f type label verdict acc
  yabridge_ensure || true
  plist=$(scan_plugins)
  if [[ -z $plist ]]; then
    warn "No plugin found in the wine prefix's VST2/VST3/CLAP folders or ~/.vst"
    if state_compatible && jq -e '.plugins | length > 0' "$STATE_FILE" >/dev/null 2>&1; then
      msg "State log ($STATE_FILE) still lists:"
      printf '  %s\n' "$(state_list_keys)"
    fi
    return 0
  fi
  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    label="$(plugin_label "$f")"
    verdict="✓ installed"
    [[ $type == so ]] && verdict="✓ (native .so)"
    printf '%-14s %-28s %-22s %s\n' "[$type]" "$label" "$(basename "$f")" "$verdict"
  done <<< "$plist"
}

plugin_list() {
  local -a rows=()
  local f type key prefix pfx grp label sortkey name
  while IFS=$'\t' read -r sortkey grp name val; do
    rows+=("[$grp]  $name"$'\t'"$val")
  done < <(
    while IFS=$'\t' read -r f type; do
      [[ -n $f ]] || continue
      [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
      if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
        file -b "$f" 2>/dev/null | grep -q '^PE32 executable' && continue
      fi
      key="$(plugin_key "$f")"
      label="$(plugin_label "$f")"
grp="${key%/*}"; [[ $key == "$grp" ]] && grp="${label#vst/}"; grp="${grp#vst3/}"; grp="${grp#clap/}"
      grp="$(basename "$grp")"
      prefix="$(state_plugin_prefix "$key")"
      if [[ -n $prefix ]]; then pfx=" - $(basename "$prefix")"; else pfx=""; fi
      name="${key##*/}${pfx}"
      case "$PLUGIN_SORT_MODE" in
        name)   sortkey="$name" ;;
        format) sortkey="$type" ;;
        date)   sortkey="$(printf '%020d' "$(stat -c %Y "$f" 2>/dev/null || echo 0)")" ;;
        *)      sortkey="$grp" ;;   # vendor (default)
      esac
      printf '%s\t%s\t%s\t%s:%s\n' "$sortkey" "$grp" "$name" "$type" "$f"
    done <<< "$(scan_plugins)" | sort -t $'\t' -k1,1 -k3,3
  )

  local readme pick
  readme=$'📖  Readme\treadme'
  local prompt="Installed plugins (grouped) — Readme is last:"
  if ((${#rows[@]} == 0)); then
    prompt="No plugin found in the wine prefix's VST2/VST3/CLAP folders or ~/.vst — the Readme below explains where DAWs must point:"
  fi
  while :; do
    pick=$(ui_select --plain "$prompt" "${rows[@]}" "$readme") || return 0
    if [[ $pick == readme ]]; then
      ui_info $'Where to point your DAW plugin folders:\n\n  vst\t→ '$VST_VST2$'\n  vst3\t→ '$VST_VST3$'\n  clap\t→ '$VST_CLAP$'\n'
      continue
    fi
    local kind="${pick%%:*}" target="${pick#*:}"
    ui_info "$(basename "$target")  (${kind})"$'\n\n'"$target"
    continue
  done
}

NATIVE_LV2_DIRS_USER=("$HOME/.lv2")
NATIVE_LV2_DIRS_SYSTEM=("/usr/lib/lv2" "/usr/local/lib/lv2")
NATIVE_CLAP_DIRS_USER=("$HOME/.clap")
NATIVE_CLAP_DIRS_SYSTEM=("/usr/lib/clap" "/usr/local/lib/clap")
NATIVE_VST3_DIRS_USER=("$HOME/.vst3")
NATIVE_VST3_DIRS_SYSTEM=("/usr/lib/vst3" "/usr/local/lib/vst3")
NATIVE_VST2_DIRS_USER=("$HOME/.vst")
NATIVE_VST2_DIRS_SYSTEM=("/usr/lib/vst" "/usr/local/lib/vst")

is_lv2_plugin_bundle() {
  local manifest="$1/manifest.ttl" body
  [[ -f $manifest ]] || return 1
  body="$(<"$manifest")" 2>/dev/null || return 1
  [[ $body == *"lv2:"*"Plugin"* ]]
}

is_native_vst3_bundle() {
  local entry="$1" so
  [[ -d $entry ]] || return 1
  for so in "$entry"/Contents/*/*.so; do
    [[ -f $so ]] || continue
    file -b "$so" 2>/dev/null | grep -q '^ELF ' && return 0
  done
  return 1
}

scan_native_plugins() {
  local dir entry base fmt loc enabled name

  _scan_one() {
    local dir="$1" fmt="$2" loc="$3" pattern="$4"
    [[ -d $dir ]] || return 0
    local entry
    for entry in "$dir"/$pattern "$dir"/$pattern.disabled; do
      [[ -e $entry ]] || continue
      [[ -L $entry ]] && continue
      base="$(basename "$entry")"
      enabled=true
      [[ $base == *.disabled ]] && enabled=false
      if [[ $fmt == lv2 ]]; then
        is_lv2_plugin_bundle "$entry" || continue
      fi
      if [[ $fmt == vst3 ]]; then
        is_native_vst3_bundle "$entry" || continue
      fi
      if [[ $fmt == clap ]]; then
        file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
      fi
      if [[ $fmt == so ]]; then
        case "$entry" in "$HOME/.vst/yabridge"/*) continue ;; esac
        file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
      fi
      printf '%s\t%s\t%s\t%s\n' "$entry" "$fmt" "$loc" "$enabled"
    done
  }

  for dir in "${NATIVE_LV2_DIRS_USER[@]}"; do _scan_one "$dir" lv2 user "*.lv2"; done
  for dir in "${NATIVE_LV2_DIRS_SYSTEM[@]}"; do _scan_one "$dir" lv2 system "*.lv2"; done
  for dir in "${NATIVE_CLAP_DIRS_USER[@]}"; do _scan_one "$dir" clap user "*.clap"; done
  for dir in "${NATIVE_CLAP_DIRS_SYSTEM[@]}"; do _scan_one "$dir" clap system "*.clap"; done
  for dir in "${NATIVE_VST3_DIRS_USER[@]}"; do _scan_one "$dir" vst3 user "*.vst3"; done
  for dir in "${NATIVE_VST3_DIRS_SYSTEM[@]}"; do _scan_one "$dir" vst3 system "*.vst3"; done
  for dir in "${NATIVE_VST2_DIRS_USER[@]}"; do _scan_one "$dir" so user "*.so"; done
  for dir in "${NATIVE_VST2_DIRS_SYSTEM[@]}"; do _scan_one "$dir" so system "*.so"; done
  return 0
}

native_plugin_label() {
  local entry="$1" base
  base="$(basename "$entry")"
  base="${base%.disabled}"
  base="${base%.lv2}"; base="${base%.clap}"; base="${base%.vst3}"; base="${base%.so}"
  printf '%s\n' "$base"
}

plugin_group_key_for(){
  local value="$1" path="$2"
  case "$value" in
    native:*) printf 'native/%s\n' "$(native_plugin_label "$path")" ;;
    vst:so:*) printf 'native/%s\n' "$(basename "$path" .so)" ;;
    *)        plugin_key "$path" ;;
  esac
}

native_plugin_list_rows() {
  local entry fmt loc enabled label sortkey
  while IFS=$'\t' read -r entry fmt loc enabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    case "$PLUGIN_SORT_MODE" in
      format) sortkey="$fmt" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "$entry" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$label" ;;   # "vendor" has no real meaning here (no wine prefix) -- falls back to name, same as "name" mode
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$sortkey" "$label" "$fmt" "$loc" "$enabled" "$entry"
  done < <(scan_native_plugins) | sort -t $'\t' -k1,1 -k2,2
}

all_plugin_list_rows() {
  local f type key prefix pfx grp label sortkey name enabled

  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
    if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
      file -b "${f%.hidden}" 2>/dev/null | grep -q '^PE32 executable' && continue
    fi
    key="$(plugin_key "$f")"
    label="$(plugin_label "$f")"
    grp="${key%/*}"; [[ $key == "$grp" ]] && grp="${label#VST2/}"; grp="${grp#VST3/}"; grp="${grp#CLAP/}"
    grp="$(basename "$grp")"
    prefix="$(state_plugin_prefix "$key")"
    if [[ -n $prefix ]]; then pfx=" - $(basename "$prefix")"; else pfx=""; fi
    name="${key##*/}${pfx}"
    enabled=true
    [[ $f == *.hidden ]] && enabled=false
    case "$PLUGIN_SORT_MODE" in
      name)   sortkey="$name" ;;
      format) sortkey="$type" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "${f%.hidden}" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$grp" ;;
    esac
    printf '%s\t%s\tvst\t%s\t%s\tvst:%s:%s\n' "$sortkey" "$name" "$type" "$enabled" "$type" "$f"
  done <<< "$(scan_plugins)"

  local entry fmt loc nenabled
  while IFS=$'\t' read -r entry fmt loc nenabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    case "$PLUGIN_SORT_MODE" in
      format) sortkey="$fmt" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "$entry" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$label" ;;
    esac
    printf '%s\t%s\tnative\t%s\t%s\tnative:%s\n' "$sortkey" "$label" "$fmt" "$nenabled" "$entry"
  done < <(scan_native_plugins)
}

all_plugin_list_rows_sorted() {
  all_plugin_list_rows | sort -t $'\t' -k1,1 -k2,2
}

install_native_plugin_from_file() {
  local src="$1" work="" cleanup_work="" archive=false

  case "${src,,}" in
    *.zip|*.tar.gz|*.tgz|*.tar|*.run) archive=true ;;
  esac

  if $archive; then
    work="$(mktemp -d)"; cleanup_work="$work"
    case "${src,,}" in
      *.zip) unzip -oq "$src" -d "$work" 2>/dev/null || { err "could not extract $src"; rm -rf "$work"; return 1; } ;;
      *.run)
        local skip
        skip="$(grep -a -m1 -o 'skip="[0-9]*"' "$src" 2>/dev/null | tr -dc '0-9')"
        [[ -n $skip ]] || { err "not a Makeself archive: $src"; rm -rf "$work"; return 1; }
        tail -n "+$((skip + 1))" "$src" | tar -xzf - -C "$work" 2>/dev/null \
          || { err "could not extract Makeself payload: $src"; rm -rf "$work"; return 1; }
        ;;
      *)     tar -xf "$src" -C "$work" 2>/dev/null || { err "could not extract $src"; rm -rf "$work"; return 1; } ;;
    esac
    local installer
    installer="$(find "$work" -type f \( -iname '*.exe' -o -iname '*.msi' \) -print -quit 2>/dev/null)"
    if [[ -n $installer ]]; then
      err "archive contains a Windows installer ($(basename "$installer")) — extract it and install the plugin manually"
      rm -rf "$work"
      return 1
    fi
  fi

  if ! $archive; then
    local climb="$src"
    while [[ $climb != / && $climb != . && -n $climb ]]; do
      case "${climb,,}" in
        *.lv2|*.clap|*.vst3) src="$climb"; break ;;
      esac
      [[ $climb == */* ]] || break
      climb="${climb%/*}"
    done
  fi

  local -a found=()
  if $archive; then
    mapfile -t found < <(find "$work" -maxdepth 4 \
      \( -iname '*.lv2' -o -iname '*.clap' -o -iname '*.vst3' -o -iname '*.so' \) \
      -print 2>/dev/null | sort)
  else
    found=("$src")
  fi
  if (( ${#found[@]} == 0 )); then
    err "no .lv2/.clap/.vst3 bundle or Linux VST .so found in $src"
    [[ -n $cleanup_work ]] && rm -rf "$cleanup_work"
    return 1
  fi

  local entry lower dest_dir dest kind key installed=0 failed=0
  local res stem label="" vst2_dest=""
  local -a pending=()
  for entry in "${found[@]}"; do
    lower="${entry,,}"
    case "$lower" in
      *.vst3/*|*.clap/*|*.lv2/*) [[ $lower == *.so ]] && continue ;;
    esac
    if [[ $lower == *.vst3 ]]; then
      [[ -d $entry ]] || continue
      [[ -n $(find "$entry" -maxdepth 2 -mindepth 1 -type d -iname '*-linux' -print -quit 2>/dev/null) ]] || continue
    fi
    if [[ $lower == *.clap ]]; then
      [[ -f $entry ]] || continue
      file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
    fi
    case "$lower" in
      *.lv2)  dest_dir="${NATIVE_LV2_DIRS_USER[0]:-$HOME/.lv2}";  kind=LV2  ;;
      *.clap) dest_dir="${NATIVE_CLAP_DIRS_USER[0]:-$HOME/.clap}"; kind=CLAP ;;
      *.vst3) dest_dir="${NATIVE_VST3_DIRS_USER[0]:-$HOME/.vst3}"; kind=VST3 ;;
      *.so)
        [[ -f $entry ]] || continue
        grep -aqE 'VSTPluginMain|GetPluginFactory' "$entry" 2>/dev/null || continue
        dest_dir="${NATIVE_VST2_DIRS_USER[0]:-$HOME/.vst}"; kind=VST2
        ;;
      *) continue ;;
    esac
    if [[ $kind == CLAP || $kind == VST2 ]]; then
      [[ -f $entry ]] || continue
    else
      [[ -d $entry ]] || continue
    fi
    mkdir -p "$dest_dir"
    dest="$dest_dir/$(basename "$entry")"
    if [[ -e $dest ]]; then
      warn "$kind plugin already installed: $dest (uninstall it first to replace)"
      failed=$(( failed + 1 ))
      continue
    fi
    if ! cp -a "$entry" "$dest"; then
      warn "copy failed: $entry -> $dest"
      failed=$(( failed + 1 ))
      continue
    fi
    if [[ $kind == VST2 ]]; then
      stem="$(basename "$dest" .so)"
      while IFS= read -r res; do
        [[ -n $res ]] || continue
        cp -a "$res" "$dest_dir/" 2>/dev/null \
          && ok "resources installed: $(basename "$res") -> $dest_dir" \
          || warn "could not copy resources: $res"
      done < <(find "$(dirname "$entry")" -maxdepth 1 -mindepth 1 -type d \
                -iname "${stem}.*" -print 2>/dev/null | sort)
      if command -v patchelf >/dev/null 2>&1; then
        patchelf --clear-execstack "$dest" >/dev/null 2>&1 \
          || warn "could not clear the executable stack on $dest"
      fi
      vst2_dest="$dest"
    fi
    [[ -n $label ]] || label="$(basename "$dest")"
    label="${label%.*}"
    ok "$kind plugin installed: $(basename "$dest") -> $dest_dir"
    if [[ $kind == VST2 ]]; then key="$(plugin_group_key_for "vst:so:$dest" "$dest")"; else key="$(plugin_group_key_for "native:$dest" "$dest")"; fi
    pending+=("$(printf '%s\t%s\t%s' "$key" "" "$dest")")
    printf '%s\n' "$dest"
    installed=$(( installed + 1 ))
  done

  if (( installed > 0 )) && $archive; then
    local -a presets=()
    mapfile -t presets < <(find "$work" -maxdepth 3 -type d -iname '*preset*' -print 2>/dev/null | sort)
    if ((${#presets[@]})); then
      local preset_home="${XDG_DATA_HOME:-$HOME/.local/share}/${label:-plugin}/presets"
      mkdir -p "$preset_home"
      for res in "${presets[@]}"; do
        cp -a "$res" "$preset_home/" 2>/dev/null \
          && ok "presets installed: $(basename "$res") -> $preset_home" \
          || warn "could not copy presets: $res"
      done
      if [[ -n $vst2_dest ]]; then
        local link="${NATIVE_VST2_DIRS_USER[0]:-$HOME/.vst}/${label}_Presets"
        [[ -e $link || -L $link ]] || ln -s "$preset_home" "$link" 2>/dev/null || true
      fi
    fi
  fi

  [[ -n $cleanup_work ]] && rm -rf "$cleanup_work"
  if (( installed == 0 )); then
    err "no plugin installed from $src ($failed already present or unsupported)"
    return 1
  fi
  state_register_batch "${pending[@]}"
  return 0
}

uninstall_native_plugin() {
  local entry="$1" d owned=1
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_USER[@]}" \
           "${NATIVE_VST3_DIRS_USER[@]}" "${NATIVE_VST2_DIRS_USER[@]}"; do
    [[ $entry == "$d"/* ]] && { owned=0; break; }
  done
  if (( owned != 0 )); then
    err "not a user-installed plugin (installed via pacman -- use your package manager): $entry"
    return 1
  fi
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  local qdir="$HOME/.cache/audio-plugin-manager-quarantine/$(date +%Y%m%d-%H%M%S)-uninstall"
  mkdir -p "$qdir"
  mv "$entry" "$qdir/" || { err "could not quarantine $entry"; return 1; }
  reaper_forget_json "$entry" >/dev/null 2>&1 || true
  ok "quarantined: $(basename "$entry") -> $qdir (files go to ~/.cache/audio-plugin-manager-quarantine, nothing is destroyed)"
}

toggle_native_plugin_enabled() {
  local entry="$1" new
  case "$entry" in
    "$HOME"/.lv2/*|"$HOME"/.clap/*|"$HOME"/.vst3/*|"$HOME"/.vst/*) ;;
    *) err "not a user-installed plugin (installed via pacman -- use your package manager): $entry"; return 1 ;;
  esac
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  if [[ $entry == *.disabled ]]; then
    new="${entry%.disabled}"
    mv "$entry" "$new" || { err "could not enable $entry"; return 1; }
    ok "enabled: $(basename "$new")"
    printf '%s\n' "$new"
  else
    new="$entry.disabled"
    mv "$entry" "$new" || { err "could not disable $entry"; return 1; }
    reaper_forget_json "$entry" >/dev/null 2>&1 || true
    ok "disabled: $(basename "$entry")"
    printf '%s\n' "$new"
  fi
}

reconcile() {
  local -a missing=() missing_keys=()
  local k f there
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local -a files=()
    while IFS= read -r f; do [[ -n $f ]] && files+=("$f"); done <<< "$(state_plugin_files "$k")"
    ((${#files[@]})) || continue
    there=0
    for f in "${files[@]}"; do [[ -e $f ]] && there=1 && break; done
    ((there)) || { missing_keys+=("$k"); missing+=("$(plugin_prefix_label "$k")  ($k)"); }
  done <<< "$(state_list_keys)"
if ((${#missing[@]})); then
    local choice
    choice=$(ui_select --plain $'Listed in the log but NOT on this computer:\n'"$(printf '  • %s\n' "${missing[@]}")"$'\nWhat do you want to do?' $'add to log'$'\t''keep these in the shared log (stop nagging)' $'remove everywhere'$'\t''remove them from the log and this computer') || { ui_info "kept in the log (nothing changed)."; choice=""; }
    if [[ $choice == "add to log" ]]; then
      keep_missing_keys "${missing_keys[@]}"
      ui_info "kept in the log: ${#missing[@]} plugin(s) will stop being flagged here."
    elif [[ $choice == "remove everywhere" ]]; then
      if ui_confirm "Really remove ${#missing[@]} plugin(s) from the log EVERYWHERE? Their files are already gone on this computer. This also clears their generated menu entries." 2; then
        purge_missing_keys "${missing_keys[@]}"
        ui_info "removed everywhere: ${#missing[@]} plugin(s)."
      else
        ui_info "kept in the log (nothing changed)."
      fi
    else
      ui_info $'kept in the log (nothing changed):\n'"$(printf '  • %s\n' "$choice")"
    fi
  fi

  local -a orphans=()
  local f t
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    state_has "$(plugin_key "$f")" && continue
    orphans+=("$f")
  done <<< "$(scan_plugins)"
  ((${#orphans[@]})) && reconcile_tick_to_add "${orphans[@]}"
}

reconcile_tick_to_add() {
  local -a candidates=("$@") chosen=()
  local pick f shown
  while :; do
    local -a rows=()
    for f in "${candidates[@]}"; do
      shown=○
      for i in "${chosen[@]}"; do [[ $i == "$f" ]] && shown=✓ && break; done
      rows+=("$shown  $(basename "$f")  ($(plugin_group_label "$f"))"$'\t'"$f")
    done
    pick=$(ui_select --plain "Found on disk but not tracked — tick the ones to add (Escape to finish):" "${rows[@]}") || break
    if [[ " ${chosen[*]} " == *" $pick "* ]]; then
      local -a tmp=()
      for i in "${chosen[@]}"; do [[ $i != "$pick" ]] && tmp+=("$i"); done
      chosen=("${tmp[@]}")
    else
      chosen+=("$pick")
    fi
  done

  local f src prefix owner
  for f in "${chosen[@]}"; do
    prefix="$(default_prefix)"
    src="$(wine_source_of "$f" 2>/dev/null)" || src=""
    owner="$(wine_owner_prefix_of "$src" 2>/dev/null)" || owner=""
    [[ -n $owner ]] && prefix="$owner"
    state_register_install "$(plugin_key "$f")" "$prefix" "$f"
    ok "added to the manager: $(basename "$f")"
  done
}

apm_fix_xln_vst3_path(){
  local vendor="$VST_VST3/XLN Audio" p cfg zpfx
  [[ -d $vendor ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  zpfx="Z:$(cd "$vendor" && pwd -P)/"
  zpfx="${zpfx//\//\\}"
  while IFS= read -r p; do
    [[ -n $p ]] || continue
    cfg="$p/drive_c/ProgramData/XLN Audio/XLN Online Installer/App/config.txt"
    [[ -f $cfg ]] || continue
    if python3 - "$cfg" "$zpfx" >/dev/null 2>&1 <<'PY'
import shutil
import sys

cfg, want = sys.argv[1], sys.argv[2]
with open(cfg, encoding="utf-8") as f:
    lines = f.read().splitlines()

line = 'vst3,"%s"' % want
out = [line if l.startswith("vst3,") else l for l in lines]
if out == lines:
    sys.exit(3)

shutil.copy2(cfg, cfg + ".mosquito.bak")
with open(cfg, "w", encoding="utf-8") as f:
    f.write("\n".join(out) + "\n")
PY
    then ok "XLN VST3 path → $zpfx"; fi
  done < <(scan_prefixes | sort -u)
}

cleanup() {
  local -a kept=() registered=() desktops=() deduped=()

  local -a missing=()
  local k
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local -a files=()
    local f there=0
    while IFS= read -r f; do [[ -n $f ]] && files+=("$f"); done <<< "$(state_plugin_files "$k")"
    ((${#files[@]})) || continue
    for f in "${files[@]}"; do [[ -e $f ]] && there=1 && break; done
    ((there)) || missing+=("$k")
  done <<< "$(state_list_keys)"
  if ((${#missing[@]})); then
    local mk
    for mk in "${missing[@]}"; do kept+=("$(plugin_prefix_label "$mk")  ($mk)"); done
    keep_missing_keys "${missing[@]}"
    ok "Cleanup: kept ${#kept[@]} missing plugin(s) in the log (stop nagging — nothing deleted)"
  fi

  local -a orphans=()
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    state_has "$(plugin_key "$f")" && continue
    orphans+=("$f")
  done <<< "$(scan_plugins)"
  if ((${#orphans[@]})); then
    local pf prefix src owner
    for pf in "${orphans[@]}"; do
      prefix="$(default_prefix)"
      src="$(wine_source_of "$pf" 2>/dev/null)" || src=""
      owner="$(wine_owner_prefix_of "$src" 2>/dev/null)" || owner=""
      [[ -n $owner ]] && prefix="$owner"
      state_register_install "$(plugin_key "$pf")" "$prefix" "$pf"
      registered+=("$(basename "$pf")  ($(plugin_group_label "$pf"))")
    done
    ok "Cleanup: registered ${#registered[@]} untracked plugin(s) into the log (files kept)"
  fi
  if ((${#registered[@]})); then apm_yabridge_sync; fi

  if state_compatible; then
    local tmp_dup
    tmp_dup=$(mktemp)
    if jq -S '
        . as $root |
        (.plugins | to_entries | [.[].value.files[]? | select(. != null)]) as $all |
        (reduce $all[] as $fp ({}; .[$fp // ""] = ((.[$fp // ""]) + 1))) as $counts |
        .plugins |= with_entries(
          .key as $k |
          .value.files |= [ .[] | select(. != null)
            | . as $fp |
            if ($counts[$fp // ""] // 0) <= 1 then $fp
            else
              (($root.plugins | to_entries | sort_by(.key) | map(select((.value.files // []) | index($fp))) | .[0].key)) as $owner |
              if $k == $owner then $fp else empty end
            end
          ]
        )
      ' "$STATE_FILE" > "$tmp_dup" 2>/dev/null; then
      if ! cmp -s "$tmp_dup" "$STATE_FILE"; then
        mv "$tmp_dup" "$STATE_FILE"
        deduped+=("cross-key duplicate file reference")
        ok "Cleanup: deduplicated a file tracked under several keys (log only)"
      else
        rm -f "$tmp_dup"
      fi
    else
      rm -f "$tmp_dup"
    fi
  fi

  mkdir -p "$APPS_DIR" 2>/dev/null || true
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local base f slug
    while IFS=$'\t' read -r base f; do
      [[ -n $base ]] || continue
      [[ -e $base ]] && continue
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      if [[ -f $slug ]]; then
        rm -f "$slug"
        desktops+=("$(basename "$slug")")
      fi
    done <<< "$(state_plugin_standalones "$k" 2>/dev/null)"
  done <<< "$(state_list_keys)"
  ((${#desktops[@]})) && ok "Cleanup: removed ${#desktops[@]} dangling menu entr(y/ies) (exe gone)"

  if ((${#kept[@]} == 0 && ${#registered[@]} == 0 && ${#deduped[@]} == 0 && ${#desktops[@]} == 0)); then
    ok "Cleanup: everything already consistent"
  fi

  if [[ ! -t 1 ]]; then
    jq -nc \
      --argjson kept "$(printf '%s\n' "${kept[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson registered "$(printf '%s\n' "${registered[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson desktops "$(printf '%s\n' "${desktops[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson deduped "$(printf '%s\n' "${deduped[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      '{kept:$kept,registered:$registered,desktops:$desktops,deduped:$deduped}'
  fi
}

empty_quarantine() {
  local -a dirs=( "$HOME/.cache/vst-quarantine" "$HOME/.cache/audio-plugin-manager-quarantine" )
  local -a reports=()
  local d remains bytes
  for d in "${dirs[@]}"; do
    [[ -d $d ]] || continue
    remains="$(find "$d" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)"
    bytes="$(du -sb -- "$d" 2>/dev/null | awk '{print $1}')" || bytes=0
    if (( remains == 0 )); then
      ok "already empty: $d"
      reports+=("$(jq -nc --arg dir "$d" --argjson removed 0 --argjson bytes "${bytes:-0}" '{dir:$dir,removed:0,bytes:$bytes}')")
      continue
    fi
    rm -rf "$d"/* 2>/dev/null
    rm -rf "$d"/.[!.]* "$d"/..?* 2>/dev/null
    local word=entries; (( remains == 1 )) && word=entry
    ok "quarantine emptied: $d ($remains $word permanently deleted, ${bytes:-0} bytes)"
    reports+=("$(jq -nc --arg dir "$d" --argjson removed "$remains" --argjson bytes "${bytes:-0}" '{dir:$dir,removed:'"$remains"',bytes:'"${bytes:-0}"'}')")
  done
  if [[ ! -t 1 ]]; then
    if ((${#reports[@]} == 0)); then
      jq -nc '{dirs:[]}'
    else
      printf '{"dirs":[%s]}\n' "$(IFS=,; echo "${reports[*]}")"
    fi
  fi
}

suppress_launch_osd() {
  command -v omarchy-shell >/dev/null 2>&1 || return 0
  ( for _ in 1 2 3 4; do sleep 1; omarchy-shell -q osd close >/dev/null 2>&1; done ) &
}

APM_CRASH_COUNTS_LOADED=0
declare -A APM_CRASH_COUNTS=()

crash_log_path() {
  printf '%s\n' "$HOME/.local/state/audio-plugin-manager/yabridge.log"
}

crash_watch_counts_json() {
  local log="$1" limit=8388608 size=0
  if [[ ! -f $log ]]; then
    printf '{}\n'
    return 0
  fi
  size="$(stat -c %s -- "$log" 2>/dev/null || echo 0)"
  {
    if (( size > limit )); then
      tail -c "$limit" -- "$log" | tail -n +2
    else
      cat -- "$log"
    fi
  } | LC_ALL=C awk '
    index($0, "The Wine host process has exited unexpectedly") == 0 { next }
    {
      name = "unknown plugin"
      if (match($0, /^([^[:space:]]*[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^[:space:]]*[[:space:]]+)?\[[^]]+\]/)) {
        tag = substr($0, RSTART, RLENGTH)
        sub(/^[^[]*\[/, "", tag)
        sub(/\].*$/, "", tag)
        pos = 0
        for (i = 1; i <= length(tag); i++) {
          if (substr(tag, i, 1) == "-") pos = i
        }
        if (pos > 0) {
          candidate = substr(tag, 1, pos - 1)
          if (candidate != "") name = candidate
        }
      }
      counts[name]++
    }
    END {
      for (n in counts) printf "%d\t%s\n", counts[n], n
    }
  ' | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {key: .[1], value: (.[0] | tonumber)}) | from_entries'
}

crash_watch_status_json() {
  local log size=0 crashes='{}' total=0 enabled=false
  log="$(crash_log_path)"
  if [[ ${CRASH_LOG:-on} != off ]]; then
    enabled=true
  fi
  if [[ -f $log ]]; then
    size="$(stat -c %s -- "$log" 2>/dev/null || echo 0)"
    crashes="$(crash_watch_counts_json "$log")"
    total="$(printf '%s\n' "$crashes" | jq '[.[]] | add // 0' 2>/dev/null || echo 0)"
  fi
  jq -nc --argjson enabled "$enabled" --arg log_file "$log" \
    --argjson log_size "$size" --argjson total "$total" --argjson crashes "$crashes" \
    '{enabled:$enabled, log_file:$log_file, log_size:$log_size, total:$total, crashes:$crashes}'
}

crash_watch_load_counts() {
  if [[ ${APM_CRASH_COUNTS_LOADED:-0} == 1 ]]; then
    return 0
  fi
  APM_CRASH_COUNTS_LOADED=1
  APM_CRASH_COUNTS=()
  local k v
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    APM_CRASH_COUNTS["$k"]="$v"
    APM_CRASH_COUNTS["${k,,}"]="$v"
  done < <(crash_watch_counts_json "$(crash_log_path)" | jq -r 'to_entries[] | "\(.key)\t\(.value)"')
}

crash_count_for_name() {
  local name="$1" c=""
  [[ -n $name ]] || { printf '0\n'; return 0; }
  crash_watch_load_counts
  c="${APM_CRASH_COUNTS[$name]:-}"
  [[ -n $c ]] || c="${APM_CRASH_COUNTS[${name,,}]:-}"
  printf '%s\n' "${c:-0}"
}

crash_clear_log() {
  local log
  log="$(crash_log_path)"
  rm -f -- "$log"
  APM_CRASH_COUNTS_LOADED=0
  APM_CRASH_COUNTS=()
  jq -nc --arg log_file "$log" '{cleared:true, log_file:$log_file}'
}

crash_plugin_name_from_value() {
  local base stem
  base="$(basename "$1")"
  stem="$base"
  case "$stem" in
    *.hidden) stem="${stem%.hidden}" ;;
  esac
  case "$stem" in
    *.dll|*.vst3|*.clap|*.so|*.lv2) stem="${stem%.*}" ;;
  esac
  printf '%s\n' "$stem"
}

load_prefs() {
  HIDE_VST2="false"
  HIDE_32BIT="false"
  PLUGIN_SORT_MODE="vendor"   # vendor (default) | name | format | date
  PLUGIN_WIN_HANDLER="hyprland"  # hyprland | classic
  DOWNLOADS_DIR="$HOME/Downloads"   # default plugin installation file directory
  DEFAULT_PREFIX=""
  BACKUP_KEEP=3   # snapshots kept before the oldest is pruned
  BACKUP_COMPRESSION="fastest"   # fastest | smallest
  BACKUP_SCOPE="plugins"   # plugins (filtered) | full (whole prefix)
  BACKUP_BEFORE_INSTALL="yes"   # yes | no — snapshot the prefix before a wine install
  BACKUP_BEFORE_UNINSTALL="no"   # yes | no — snapshot the prefix before a wine uninstall
  CRASH_LOG="on"   # on | off — yabridge debug log for the DAW launchers
  WIZARD_DONE=0   # 1 once the first-launch wizard has run (actions wizard-set-root)
  [[ -f $PREFS_FILE ]] && source "$PREFS_FILE" || true
  [[ ${WIZARD_DONE:-0} == 1 ]] && WIZARD_DONE=1 || WIZARD_DONE=0
  case "${PLUGIN_WIN_HANDLER:-}" in hyprland|classic) ;; *) PLUGIN_WIN_HANDLER="hyprland" ;; esac
  case "${BACKUP_KEEP:-}" in ''|*[!0-9]*) BACKUP_KEEP=3 ;; esac
  (( BACKUP_KEEP >= 1 && BACKUP_KEEP <= 10 )) || BACKUP_KEEP=3
  case "${BACKUP_COMPRESSION:-}" in
    fast|fastest) BACKUP_COMPRESSION="fastest" ;;
    balanced|smallest) BACKUP_COMPRESSION="smallest" ;;
    *) BACKUP_COMPRESSION="fastest" ;;
  esac
  case "${BACKUP_SCOPE:-}" in plugins|full) ;; *) BACKUP_SCOPE="plugins" ;; esac
  case "${BACKUP_BEFORE_INSTALL:-}" in yes|no) ;; *) BACKUP_BEFORE_INSTALL="yes" ;; esac
  case "${BACKUP_BEFORE_UNINSTALL:-}" in yes|no) ;; *) BACKUP_BEFORE_UNINSTALL="no" ;; esac
  case "${CRASH_LOG:-on}" in off) CRASH_LOG="off" ;; *) CRASH_LOG="on" ;; esac
  if [[ -n ${DEFAULT_PREFIX:-} && ! -d ${DEFAULT_PREFIX:-} ]]; then
    DEFAULT_PREFIX=""
    save_prefs
  fi
}

sanitize_path_pref() {
  printf '%s' "$1" | sed -e 's|\x1b\][^\x07]*\x07||g' -e 's|\x1b[^a-zA-Z]*[a-zA-Z]||g' -e 's|\x1b\[[- !"#$%&'"'"'()*+,.0-9:;<=>?]*||g' -e 's|\x1b.||g' -e 's|\x1b||g' | tr -d '\000-\012\014-\037\177'
}

save_prefs() {
  mkdir -p "$(dirname "$PREFS_FILE")"
  DOWNLOADS_DIR="$(sanitize_path_pref "$DOWNLOADS_DIR")"
  DEFAULT_PREFIX="$(sanitize_path_pref "$DEFAULT_PREFIX")"
  cat > "$PREFS_FILE" <<EOF
HIDE_VST2="$HIDE_VST2"
HIDE_32BIT="$HIDE_32BIT"
PLUGIN_SORT_MODE="$PLUGIN_SORT_MODE"
DOWNLOADS_DIR="$DOWNLOADS_DIR"
PLUGIN_WIN_HANDLER="$PLUGIN_WIN_HANDLER"
DEFAULT_PREFIX="$DEFAULT_PREFIX"
BACKUP_KEEP="$BACKUP_KEEP"
BACKUP_COMPRESSION="$BACKUP_COMPRESSION"
BACKUP_SCOPE="$BACKUP_SCOPE"
BACKUP_BEFORE_INSTALL="$BACKUP_BEFORE_INSTALL"
BACKUP_BEFORE_UNINSTALL="$BACKUP_BEFORE_UNINSTALL"
CRASH_LOG="$CRASH_LOG"
WIZARD_DONE="$WIZARD_DONE"
EOF
  write_dir_readme
}

apply_plugin_handler() {
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — plugin-handler rules skipped"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  if ! python3 - "$lua" <<'PYLUA'
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    original = f.read()
lines = original.split("\n")
drop = (
    "-- >>> mosquito_plugin_handler",
    "-- <<< mosquito_plugin_handler",
    "-- yabridged wine plugin GUIs",
    "-- their own UIs are interactable",
    "-- Covers yabridge editor toplevels",
    "-- NOTE: the pattern is a Lua string",
    '-- "\\\\.',
    "-- `hyprctl reload` fail parse",
    'o.window({ class = "^(yabridge-',
)
keep = [ln for ln in lines if not ln.strip().startswith(drop)]
data = "\n".join(keep).rstrip("\n") + "\n"
def has_preamble(s):
    return "default.hypr.omarchy" in s or "require(" in s
if not data.strip() or (has_preamble(original) and not has_preamble(data)):
    sys.stderr.write("refusing to write a gutted hyprland.lua\n")
    sys.exit(3)
with open(path, "w", encoding="utf-8") as f:
    f.write(data)
PYLUA
  then
    rm -f "$_before"
    warn "hyprland.lua looks gutted — plugin-handler block left untouched"
    return 0
  fi
  if [[ $PLUGIN_WIN_HANDLER == classic ]]; then
    cat >> "$lua" <<'LUABLOCK'
-- >>> mosquito_plugin_handler
-- yabridged wine plugin GUIs float as classic decorated windows so
-- their own UIs are interactable (Hyprland tiling leaves them inert).
-- Covers yabridge editor toplevels and bare wine .exe windows.
-- NOTE: the pattern is a Lua string, so the regex dot MUST be written
-- "\\." — a bare "\." is an invalid Lua escape sequence and makes
-- `hyprctl reload` fail parse the whole file.
o.window({ class = "^(yabridge-.*|.*\\.exe|wine.*)$" }, { float = true })
-- <<< mosquito_plugin_handler
LUABLOCK
  fi
  if cmp -s "$_before" "$lua"; then
    rm -f "$_before"
    return 0
  fi
  rm -f "$_before"
  hyprctl reload >/dev/null 2>&1 || true
}

set_plugin_handler() {
  case "${1,,}" in
    classic|hyprland) ;;
    *) echo "unknown handler: $1 (use classic|hyprland)" >&2; return 1 ;;
  esac
  PLUGIN_WIN_HANDLER="${1,,}"
  save_prefs
  apply_plugin_handler
  msg "plugin window handler: $PLUGIN_WIN_HANDLER"
}

fixes_state_init() {
  mkdir -p "$(dirname "$FIXES_STATE")" 2>/dev/null || true
  [[ -f $FIXES_STATE ]] || printf '%s\n' '{"applied":{}}' > "$FIXES_STATE"
}

fixes_catalog() {
  cat <<'FIXCAT'
wine_gui_input|Wine plugin GUI input (Hyprland/XWayland)|plugin|Plugin editor windows float, unblurred and receive XWayland input even when the plugin asks not to (fixes inert / non-clickable GUIs such as CrispyTuner in Bitwig or REAPER). Applied per plugin, matched on the window title because these editors usually have an empty class. The rule is written per plugin you tick it on, so it belongs to ANY plugin — CrispyTuner is the case it was found on, not the only one it helps.|Plugin windows||yes|any
wine_tooltip|Ableton/Wine hover tooltips|plugin|Keeps the hover tooltips Wine plugins (e.g. CrispyTuner) create inside Ableton floating, unblurred, animation-free and never focused, so hovering them stops stealing input from the plugin. Applied once, independently of the chosen plugin.|CrispyTuner specific|CrispyTuner|yes|any
msvc_runtime|Install the Microsoft C++ runtime in the DAW prefixes|plugin|Some plugins need a Microsoft DLL that Wine only stubs. smart:gate is the case: its only import that smartEQ4 does not have is MSVCP140_ATOMIC_WAIT.dll, and Wine ships a stub for that name in every runtime, so the plugin fails to map its image and the host reports error 299 (STATUS_PARTIAL_COPY) for both its VST2 and its VST3, which is how a scan crash with a perfectly intact plugin looks. The prefixes are detected rather than assumed: the one Ableton is installed in, and the one the plugins were installed in. Recorded per plugin; the effect is per prefix.|Plugin data||yes|any
cursor_no_warp|Stop the cursor recentering|global|Hyprland 0.56.2 has no per-window warp rule: this is a GLOBAL cursor option (cursor:no_warps + cursor:persistent_warps). Affects the whole desktop, not just Wine — only enable after confirming the recentering is Hyprland focus-warp and not Wine's own pointer handling.|Cursor||no|any
FIXCAT
}

fix_id_valid() { fixes_catalog | cut -d'|' -f1 | grep -qx -- "$1"; }
fix_scope_of() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $3}'; }
fix_title_for() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $2}'; }
yabridge_check_json() {
  local host64="" host32="" wine32="" wine64="" pkg="" missing=() howto=()
  if command -v yabridgectl >/dev/null 2>&1; then
    host64="$(command -v yabridge-host.exe 2>/dev/null || true)"
    [[ -z $host64 ]] && host64="$(ls /usr/bin/yabridge-host.exe 2>/dev/null || true)"
    [[ -z $host64 ]] && host64="$(ls "$YABRIDGE_DST/yabridge-host.exe" 2>/dev/null || true)"
    local line
    line="$(yabridgectl status 2>/dev/null | grep 'yabridge-host-32.exe:' || true)"
    if [[ -n $line && $line != *"<not found>"* ]]; then
      host32="$(printf '%s' "$line" | sed 's/.*: //' | tr -d "'\" ")"
    fi
  fi
  if command -v yabridge >/dev/null 2>&1; then
    pkg="$(pacman -Q yabridge 2>/dev/null || true)"
  fi

  local rt seen64=" "
  for rt in "$HOME/.local/opt/wine-d2d1-nspa-"*/lib/wine /usr/lib/wine; do
    [[ -d $rt ]] || continue
    if [[ -d $rt/i386-unix ]]; then
      wine32="$rt"
    else
      case "$seen64" in
        *" $rt "*) continue ;;
      esac
      seen64="$seen64$rt "
      wine64="${wine64:+$wine64, }$rt"
    fi
  done

  [[ -n $host64 ]] || missing+=("yabridge-host.exe (64-bit) is not installed")
  if [[ -z $host32 ]]; then
    missing+=("yabridge-host-32.exe is missing: the Arch yabridge package ships only the 64-bit host and there is no lib32-yabridge in the repositories")
  fi
  if [[ -z $wine32 ]]; then
    missing+=("no 32-bit Wine (no i386-unix in any available runtime), so a 32-bit host could not run even if it were installed")
  fi

  if [[ -z $host32 || -z $wine32 ]]; then
    howto+=("32-bit VST support needs both pieces; neither alone is enough")
    howto+=("the host: build yabridge-host-32.exe from a 32-bit mingw toolchain (yabridge's own docs cover this), because no package provides it")
    howto+=("the runtime: a Wine build with 32-bit support -- wine-staging's multilib package, or a custom build such as the d2d1-nspa one here, which is 64-bit only")
  fi

  local missing_json="[]" howto_json="[]"
  ((${#missing[@]})) && missing_json="$(printf '%s\n' "${missing[@]}" | jq -R . | jq -sc .)"
  ((${#howto[@]})) && howto_json="$(printf '%s\n' "${howto[@]}" | jq -R . | jq -sc .)"
  jq -nc --arg pkg "$pkg" --arg host64 "$host64" --arg host32 "$host32" \
    --arg wine32 "$wine32" --arg wine64 "$wine64" \
    --argjson missing "$missing_json" --argjson howto "$howto_json" \
    '{yabridge:$pkg, host64:(if $host64=="" then null else $host64 end),
      host32:(if $host32=="" then null else $host32 end),
      wine32:(if $wine32=="" then null else $wine32 end),
      wine64only:(if $wine64=="" then null else $wine64 end),
      canBridge32:($host32!="" and $wine32!=""), missing:$missing, howto:$howto}'
}

plugin_health_json() {
  local name="$1" base problems=() notes=()
  base="$(basename "$name")"
  local low; low="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"

  local found=0 kind="" stem hit
  stem="$(printf '%s' "$base" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  [[ -n $stem ]] || stem="$low"
  for root in "$VST_VST3" "$VST_VST2" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r hit; do
      [[ -n $hit ]] || continue
      found=1
      case "$hit" in *.vst3) kind="vst3" ;; *.dll) kind="vst2" ;; *.vst2|*.clap) kind="${hit##*.}" ;; esac
    done < <(find "$root" -maxdepth 2 \( -name '*.vst3' -o -name '*.dll' -o -name '*.vst2' -o -name '*.clap' \) 2>/dev/null |
             awk -v want="$stem" '{ n=$0; gsub(/[^[:alnum:]]/,"",n); n=tolower(n);
                                     if (index(n, want) || index(want, n)) { print; exit } }')
  done
  local shared="$found"

  if (( ! found )); then
    problems+=("no loadable binary in the shared plugin folders (only an uninstaller was installed, or the installer never wrote the VST)")
  fi

  local quar="" qhit
  if [[ -d "$HOME/.cache/vst-quarantine" ]]; then
    while IFS= read -r qhit; do
      [[ -n $qhit ]] || continue
      quar="${quar:+$quar }$(dirname "$qhit")"
    done < <(find "$HOME/.cache/vst-quarantine" -maxdepth 4 \
                  \( -name '*.vst3' -o -name '*.vst2' -o -name '*.vst2.so' -o -name '*.dll' -o -name '*.clap' \) \
                  2>/dev/null |
               awk -v want="$stem" '{ n=$0; gsub(/[^[:alnum:]]/,"",n); n=tolower(n);
                                     if (index(n, want) || index(want, n)) { print; exit } }' |
               sort -u)
  fi
  if [[ -n $quar ]] && (( ! found )); then
    problems+=("its binary is NOT lost: it is in the vst-quarantine, moved aside by an uninstall ($quar) -- restore it by copying it back into the shared folder, no installer needed")
  fi

  local stale=0 stale_where=""
  for yb in "$HOME/.vst/yabridge" "$HOME/.vst3/yabridge" "$HOME/.clap/yabridge"; do
    [[ -d $yb ]] || continue
    while IFS= read -r entry; do
      [[ -n $entry ]] || continue
      local base_lc; base_lc="$(printf '%s' "$(basename "$entry")" | tr '[:upper:]' '[:lower:]')"
      case "$base_lc" in
        *"$stem"*) ;;
        *) continue ;;
      esac
      if [[ -L $entry && ! -e $entry ]]; then
        stale=1
        case " $stale_where " in
          *" $(dirname "$entry") "*) ;;
          *) stale_where="${stale_where:+$stale_where }$(dirname "$entry")" ;;
        esac
      fi
    done < <(find "$yb" -maxdepth 2 -mindepth 1 2>/dev/null)
  done
  if (( stale )); then
    problems+=("yabridge still has entries for this plugin but they are dangling symlinks, so the host cannot load it:$stale_where")
  fi

  local want_rt="" active
  want_rt="$(recommended_runtime_for "$base" 2>/dev/null || true)"
  if [[ -z $want_rt && ( $low == *serum* || $low == *xfer* ) ]]; then
    want_rt=ableton
  fi
  active="$(apm_wine_runtime 2>/dev/null || echo system)"
  if [[ -n $want_rt && $active != "$want_rt" ]]; then
    problems+=("needs the '$want_rt' wine runtime (DirectComposition); the active one is '$active'")
  fi
  if [[ $want_rt == ableton && -z "$(apm_nspa_wine)" ]]; then
    problems+=("the '$want_rt' runtime is recommended but not installed on this machine")
  fi

  local host32=no
  if command -v yabridgectl >/dev/null 2>&1; then
    if yabridgectl status 2>/dev/null | grep -q 'yabridge-host-32.exe: .'; then
      local line; line="$(yabridgectl status 2>/dev/null | grep 'yabridge-host-32.exe:' || true)"
      [[ $line == *yabridge-host-32.exe:* && $line != *"<not found>"* ]] && host32=yes
    fi
  fi

  local problem_json="[]" p
  if (( ${#problems[@]} )); then
    problem_json="$(printf '%s\n' "${problems[@]}" | jq -R . | jq -sc .)"
  fi
  jq -nc --arg plugin "$base" --argjson payload "$shared" --arg kind "${kind:-}" \
    --arg activeRuntime "$active" --arg wantRuntime "$want_rt" --arg host32 "$host32" \
    --argjson problems "$problem_json" \
    '{plugin:$plugin, payload:$payload, kind:(if $kind=="" then null else $kind end),
      activeRuntime:$activeRuntime,
      wantRuntime:(if $wantRuntime=="" then null else $wantRuntime end),
      host32:($host32=="yes"), problems:$problems,
      healthy:($problems|length==0)}'
}

fixes_for_installer_json() {
  local file="$1" rec token
  rec="$(known_plugin_record "$file" 2>/dev/null || true)"
  token=""
  [[ -n $rec ]] && token="$(known_plugin_field "$rec" 1)"

  local id title scope desc category plugin rec needs_installed
  while IFS='|' read -r id title scope desc category plugin rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    needs_installed=false
    if [[ -z $plugin ]]; then
      [[ -n $token ]] || continue
    elif [[ -n $token ]]; then
      local low; low="$(printf '%s' "$token")"
      case "$plugin" in
        *) [[ "${low// /}" == "${plugin// /}" || "${plugin,,}" == *"${low// /}"* ]] || continue ;;
      esac
    else
      continue
    fi
    [[ $scope == plugin ]] && needs_installed=true
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" \
      --arg category "$category" --arg plugin "$plugin" --argjson needsInstalled "$needs_installed" \
      --arg vst "$vst" \
      --argjson recommended "$([[ $rec == yes ]] && echo true || echo false)" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,
        plugin:(if $plugin=="" then null else $plugin end), needsInstalled:$needsInstalled,
        recommended:$recommended, vst:$vst}'
  done < <(fixes_catalog)
}

fixes_list_json() {
  local id title scope desc category plugin rec
  while IFS='|' read -r id title scope desc category plugin rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" --arg category "$category" --arg plugin "$plugin" --arg vst "$vst" \
      --argjson recommended "$([[ $rec == yes ]] && echo true || echo false)" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,plugin:$plugin,recommended:$recommended,vst:$vst}'
  done < <(fixes_catalog)
}

fix_applied_plugins() {
  fixes_state_init
  jq -r --arg id "$1" '.applied[$id] // [] | .[]' "$FIXES_STATE" 2>/dev/null
}

fix_is_global_applied() {
  fixes_state_init
  local r
  while IFS= read -r r; do
    [[ $r == __global__ ]] && return 0
  done < <(fix_applied_plugins "$1")
  return 1
}

fixes_applied_plugins() {
  fixes_state_init
  jq -r '.applied // {} | to_entries[] | .value[]' "$FIXES_STATE" 2>/dev/null |
    while IFS= read -r p; do
      [[ -n $p && $p != __global__ ]] || continue
      fix_plugin_canonical "$p"
    done | fix_dedupe_stems | sort -f -u
}

fixes_state_path_of() {
  local p="$1"
  case "$p" in
    vst:*)    p="${p#vst:}"; p="${p#*:}" ;;
    native:*) p="${p#native:}" ;;
    win:*)    p="${p#win:}" ;;
  esac
  printf '%s\n' "$p"
}

fix_plugin_canonical() {
  local p="$1" path stem
  [[ $p == __global__ ]] && { printf '%s\n' "$p"; return 0; }
  case "$p" in
    vst:*)    p="${p#vst:}"; p="${p#*:}" ;;
    native:*) p="${p#native:}" ;;
    win:*)    p="${p#win:}" ;;
  esac
  path="${p%/}"
  stem="${path##*/}"
  stem="${stem%%.*}"
  [[ -n $stem ]] || stem="$p"
  printf '%s\n' "$stem"
}

fix_applied_for_plugin() {
  local id="$1" plugin="$2" want stored
  want="$(fix_plugin_canonical "$plugin")"
  want="${want,,}"
  while IFS= read -r stored; do
    [[ -n $stored ]] || continue
    [[ $stored == __global__ ]] && return 0
    stored="$(fix_plugin_canonical "$stored")"
    [[ "${stored,,}" == "$want" ]] && return 0
  done < <(fix_applied_plugins "$id")
  return 1
}

fix_token_stem() {
  local token="$1" key stem
  [[ -n $token ]] || return 0
  while IFS= read -r key; do
    [[ -n $key ]] || continue
    stem="$(fix_plugin_canonical "$key")"
    if [[ "${stem,,}" == "${token,,}" ]]; then
      printf '%s\n' "$stem"
      return 0
    fi
  done < <(jq -r '(.plugins // {}) | keys[]' "$STATE_FILE" 2>/dev/null)
  printf '%s\n' "$token"
}

fix_dedupe_stems() {
  awk '{ k = tolower($0); if (!(k in seen)) { seen[k] = 1; print } }'
}

fix_set_applied_list() {
  local id="$1"; shift
  local tmp json
  if (($#)); then
    json="$(printf '%s\n' "$@" | fix_dedupe_stems | jq -R . | jq -s 'unique')"
  else
    json='[]'
  fi
  tmp="$(mktemp)"
  jq --arg id "$id" --argjson list "$json" '.applied[$id] = $list' "$FIXES_STATE" > "$tmp" && mv "$tmp" "$FIXES_STATE"
}

fixes_for_plugin_json() {
  local plugin="$1" id title scope desc category pfix rec vst applied
  case "$plugin" in
    *.lv2|*.lv2.disabled) return 0 ;;
  esac
  while IFS='|' read -r id title scope desc category pfix rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    applied=false
    fix_applied_for_plugin "$id" "$plugin" && applied=true
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" --arg category "$category" --arg plugin "$pfix" --arg vst "$vst" --argjson applied "$applied" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,plugin:$plugin,applied:$applied,vst:$vst}'
  done < <(fixes_catalog)
}

fix_re_escape() {
  python3 - "$1" <<'FIX_ESC_PY'
import re, sys
B = chr(92)
# Chars re.escape() touches that are NOT regex metacharacters.
BARE = set(" .-_/")
name = sys.argv[1]
r = re.escape(name)
out, i = [], 0
while i < len(r):
    c = r[i]
    # re.escape leaves a quote alone (not a metachar) but an unescaped quote
    # ENDS the Lua string, silently truncating the rule.
    if c == chr(34):
        out.append(B + chr(34)); i += 1; continue
    if c != B:
        out.append(c); i += 1; continue
    # re.escape writes a literal backslash as a doubled pair; Lua must yield
    # one, so the source carries two.
    if i + 1 < len(r) and r[i + 1] == B:
        out.append(B + B); i += 2; continue
    if i + 1 >= len(r):
        out.append(B); i += 1; continue
    nxt = r[i + 1]
    if nxt == chr(34):
        out.append(B + chr(34)); i += 2; continue
    if nxt in BARE:
        out.append(nxt); i += 2; continue
    if nxt == "-":
        out.append("-")
    elif nxt == "]":
        out.append("]")
    elif nxt == "^":
        out.append("[a^]")
    else:
        out.append("[" + nxt + "]")
    i += 2; continue
print("".join(out))
FIX_ESC_PY
}

fix_render_rules() {
  local fix="$1"; shift
  local -a plugins=("$@")
  local p esc
  case "$fix" in
    wine_gui_input)
      printf '%s\n' '-- Keeps wine/yabridge plugin editor windows floating + unblurred.'
      printf '%s\n' 'o.window({ class = "^(yabridge-.*|.*\\.exe|wine.*)$" }, { float = true, no_blur = true })'
      for p in "${plugins[@]}"; do
        [[ -n $p ]] || continue
        esc="$(fix_re_escape "$(fix_plugin_canonical "$p")")"
        printf 'o.window({ title = "(?i).*%s.*", xwayland = true }, { float = true, no_blur = true, allows_input = true })\n' "$esc"
      done
      ;;
    wine_tooltip)
      printf '%s\n' '-- Ableton/Wine hover tooltips: float, no blur/animation, never focused.'
      printf '%s\n' 'o.window({ class = "^ableton live 12 suite\\.exe$", title = "^tooltip$" },'
      printf '%s\n' '         { float = true, no_blur = true, no_anim = true, no_focus = true,'
      printf '%s\n' '           suppress_event = "activate activatefocus" })'
      ;;
    cursor_no_warp)
      printf '%s\n' '-- GLOBAL: stop Hyprland warping/recentering the cursor on focus changes.'
      printf '%s\n' 'hl.config({ cursor = { no_warps = true, persistent_warps = true } })'
      ;;
    msvc_runtime)
      ;;
  esac
}

apm_daw_prefixes() {
  local pf
  for pf in "$HOME"/.wine*; do
    local hc="$pf/drive_c/ProgramData/Kilohearts/HeartCore.core_64"
    [[ -f $hc && ! -L $hc ]] || continue
    [[ -d $pf/drive_c/ProgramData/Kilohearts && ! -L $pf/drive_c/ProgramData/Kilohearts ]] || continue
    printf '%s\n' "$pf"; break
  done
  for pf in "$HOME"/.wine*; do
    local iz="$pf/drive_c/Program Files/iZotope"
    [[ -d $iz && ! -L $iz ]] || continue
    compgen -G "$iz/*/Cores" >/dev/null 2>&1 || continue
    printf '%s\n' "$pf"; break
  done
  for pf in "$HOME"/.wine*; do
    [[ -d $pf/drive_c ]] || continue
    compgen -G "$pf/drive_c/ProgramData/Ableton/Live */Program/Ableton Live*.exe" \
      >/dev/null 2>&1 || continue
    printf '%s\n' "$pf"
  done
  return 0
}

apm_daw_prefixes_unique() {
  local pf seen=" "
  while IFS= read -r pf; do
    [[ -n $pf ]] || continue
    [[ $seen == *" $pf "* ]] && continue
    seen="$seen$pf "
    printf '%s\n' "$pf"
  done < <(apm_daw_prefixes)
}

apm_prefix_wine_root() {
  local pf="$1" helper d
  if [[ $pf == "$HOME/.wine-vst" || $pf == "$HOME"/.wine-vst* ]]; then
    helper="$HOME/mosquitomarchy/code/lib/wine-runtime-daw.bash"
    [[ -f $helper ]] || helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/wine-runtime-daw.bash"
    if [[ -f $helper ]] && source "$helper" 2>/dev/null; then
      d="$(mosquitomarchy_nspa_wine_dir)"
      [[ -n $d ]] && { printf '%s' "$(dirname "$d")"; return; }
    fi
  fi
  printf '%s' /usr
}

apm_has_real_msvc_atomic_wait() {
  local pf="$1" f="$1/drive_c/windows/system32/msvcp140_atomic_wait.dll" sym
  [[ -f $f && ! -L $f ]] || return 1
  if grep -qa "Wine builtin DLL" "$f"; then
    return 1
  fi
  command -v objdump >/dev/null 2>&1 || return 0
  local exports sym
  exports="$(objdump -p "$f" 2>/dev/null)" || return 1
  for sym in __std_atomic_notify_all_direct __std_atomic_notify_one_direct \
             __std_atomic_wait_direct __std_atomic_wait_get_deadline \
             __std_atomic_wait_get_remaining_timeout; do
    [[ $exports == *"$sym"* ]] || return 1
  done
  return 0
}

apm_plugin_needs_msvc_atomic_wait() {
  [[ -f $1 ]] || return 1
  command -v objdump >/dev/null 2>&1 || return 1
  local imports
  imports="$(objdump -p "$1" 2>/dev/null)" || return 1
  [[ ${imports,,} == *msvcp140_atomic_wait* ]]
}

fix_install_msvc_runtime() {
  local pf root missing=() installed=() seen=" " candidates=()
  command -v winetricks >/dev/null 2>&1 || {
    warn "winetricks is not installed -- the Microsoft C++ runtime cannot be added"
    return 0
  }
  while IFS= read -r pf; do
    [[ -n $pf && -d $pf/drive_c ]] || continue
    [[ $seen == *" $pf "* ]] && continue
    seen="$seen$pf "
    candidates+=("$pf")
  done < <(apm_daw_prefixes_unique; printf '%s\n' "$@")
  for pf in "${candidates[@]}"; do
    apm_has_real_msvc_atomic_wait "$pf" && continue
    missing+=("$pf")
  done
  if ((${#missing[@]} == 0)); then
    ok "the Microsoft C++ runtime is already present in every DAW prefix"
    return 0
  fi
  for pf in "${missing[@]}"; do
    root="$(apm_prefix_wine_root "$pf")"
    if PATH="$root/bin:$PATH" WINEPREFIX="$pf" winetricks -q vcrun2022 >/dev/null 2>&1 \
       && apm_has_real_msvc_atomic_wait "$pf"; then
      installed+=("$pf")
    else
      warn "the Microsoft C++ runtime could not be installed in $pf"
    fi
  done
  ((${#installed[@]})) && ok "Microsoft C++ runtime installed in: ${installed[*]}"
  command -v true >/dev/null 2>&1
  return 0
}

fix_write_block() {
  local fix="$1"; shift
  local -a plugins=("$@")
  [[ $fix == msvc_runtime ]] && return 0
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — fix rules not written"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  if ! FIX_STRIP="$fix" python3 - "$lua" <<'PYLUA'
import os, re, sys
path = sys.argv[1]
fix = os.environ["FIX_STRIP"]
with open(path, encoding="utf-8") as f:
    original = f.read()
# Bounded strip: never cross the next `-- >>> ...` start marker, so a block
# with a missing end marker can't swallow unrelated content.
data = re.sub(
    r"(?ms)^-- >>> mosquito_fix_" + re.escape(fix) + r"\n(?:(?!^-- >>> ).)*?^-- <<< mosquito_fix_" + re.escape(fix) + r"[^\n]*\n?",
    "",
    original,
)
def has_preamble(s):
    return "default.hypr.omarchy" in s or "require(" in s
if not data.strip() or (has_preamble(original) and not has_preamble(data)):
    sys.stderr.write("refusing to write a gutted hyprland.lua\n")
    sys.exit(3)
with open(path, "w", encoding="utf-8") as f:
    f.write(data)
PYLUA
  then
    rm -f "$_before"
    warn "hyprland.lua looks gutted — fix rules left untouched"
    return 0
  fi
  if ((${#plugins[@]})); then
    {
      printf '%s\n' "-- >>> mosquito_fix_${fix}"
      printf '%s\n' "-- mosquito fix: $(fix_title_for "$fix") — applied for: ${plugins[*]}"
      fix_render_rules "$fix" "${plugins[@]}"
      printf '%s\n' "-- <<< mosquito_fix_${fix}"
    } >> "$lua"
    ok "hyprland rule block written: $fix"
  else
    ok "hyprland rule block removed: $fix"
  fi
  if cmp -s "$_before" "$lua"; then
    rm -f "$_before"
    return 0
  fi
  rm -f "$_before"
  if command -v hyprctl >/dev/null 2>&1; then hyprctl reload >/dev/null 2>&1 || true; fi
}

fix_apply() {
  local plugin="$1"; shift
  (($#)) || { echo "no fixes given" >&2; return 2; }
  fixes_state_init
  local fix scope target
  for fix in "$@"; do
    fix_id_valid "$fix" || { echo "unknown fix: $fix" >&2; return 2; }
    scope="$(fix_scope_of "$fix")"
    target="$(fix_plugin_canonical "$plugin")"
    local -a list=()
    if [[ $scope == global ]]; then
      list=("__global__")
    else
      list=("$target")
      local p
      while IFS= read -r p; do
        [[ -n $p ]] || continue
        [[ "${p,,}" == "${target,,}" ]] && continue
        list+=("$p")
      done < <(fix_applied_plugins "$fix")
    fi
    case "$fix" in
      msvc_runtime) fix_install_msvc_runtime ;;
    esac
    fix_set_applied_list "$fix" "${list[@]}"
    local -a plugins=()
    while IFS= read -r p; do [[ -n $p ]] && plugins+=("$p"); done < <(fix_applied_plugins "$fix")
    fix_write_block "$fix" "${plugins[@]}"
    ok "fix applied: $(fix_title_for "$fix")"
  done
}

fix_remove() {
  local plugin="$1"; shift
  (($#)) || { echo "no fixes given" >&2; return 2; }
  fixes_state_init
  local fix target p
  for fix in "$@"; do
    target="$(fix_plugin_canonical "$plugin")"
    local -a list=()
    while IFS= read -r p; do
      [[ -n $p ]] || continue
      [[ $p == __global__ ]] && continue
      [[ "${p,,}" == "${target,,}" ]] && continue
      list+=("$p")
    done < <(fix_applied_plugins "$fix")
    fix_set_applied_list "$fix" "${list[@]}"
    local -a plugins=()
    while IFS= read -r p; do [[ -n $p ]] && plugins+=("$p"); done < <(fix_applied_plugins "$fix")
    fix_write_block "$fix" "${plugins[@]}"
    ok "fix removed: $(fix_title_for "$fix")"
  done
}

known_plugin_fixes() {
  awk -F'|' '!/^#/ && NF>=7 { print $1 "|" $5 }' "$KNOWN_PLUGINS_FILE"
}

known_plugin_recommended_fixes() {
  awk -F'|' '!/^#/ && NF>=7 && $6!="no" && $6!="" { print $1 "|" $6 }' "$KNOWN_PLUGINS_FILE"
}

apply_known_fixes_for() {
  local want="$1" pat ids fix
  [[ -n $want ]] || return 0
  while IFS='|' read -r pat ids; do
    [[ -n $pat && -n $ids ]] || continue
    [[ "${pat,,}" == "${want,,}" ]] || continue
    local rec_ids stem
    rec_ids="$(awk -F'|' -v w="$pat" '$1==w{print $6}' <<<"$(known_plugin_recommended_fixes)")"
    stem="$(fix_token_stem "$pat")"
    for fix in $ids; do
      fix_apply "$stem" "$fix"
      if [[ " $rec_ids " == *" $fix "* ]]; then
        ok "fix applied (recommended): $fix"
      else
        msg "fix applied (not recommended -- applied because it is listed for $pat): $fix"
      fi
    done
  done < <(known_plugin_fixes)
}

propose_fixes_after_install() {
  local plugin="$1" id title scope desc category pfix
  [[ -n $plugin ]] || return 0
  local -a ids=()
  while IFS='|' read -r id title scope desc category pfix; do
    [[ -n $id ]] || continue
    [[ $scope == plugin ]] || continue
    fix_applied_for_plugin "$id" "$plugin" && continue
    ids+=("$id")
  done < <(fixes_catalog)
  if ((${#ids[@]})); then
    ui_confirm "Apply fixes for $(basename "$(fixes_state_path_of "$plugin")") now?" \
      && fix_apply "$plugin" "${ids[@]}" || true
  fi
  return 0
}

write_dir_readme() {
  local dir="$HOME/.config/audio-plugin-manager"
  mkdir -p "$dir" 2>/dev/null || return 0
  local fp fp_label
  fp="$(current_file_picker 2>/dev/null || echo default)"
  if [[ $fp == superfile ]]; then fp_label="Superfile"; else fp_label="Default"; fi
  cat > "$dir/README.md" <<EOF
# mosquito Audio Plugin Manager

This file is regenerated automatically whenever you change a preference
via the TUI (Main menu → Settings).

## Current configuration

- **Default plugin installation file directory**: \`${DOWNLOADS_DIR:-$HOME/Downloads}\`
- **Windows plugins**: the wine prefix's standard VST2/VST3/CLAP folders (bridged by yabridge into \`~/.vst\`, \`~/.vst3\`, \`~/.clap\`)
- **Native plugins**: \`~/.vst\`, \`~/.vst3\`, \`~/.clap\`, \`~/.lv2\`
- **File picker**: ${fp_label}

EOF
}

current_file_picker() {
  local m
  m=$(cat "$FILE_PICKER_MODE_FILE" 2>/dev/null || echo default)
  [[ $m == superfile ]] && echo superfile || echo default
}

switch_file_picker() {
  local mode other other_label
  mode=$(current_file_picker)
  if [[ $mode == superfile ]]; then
    other=default; other_label="Default"
  else
    other=superfile; other_label="Superfile"
  fi
  if [[ $other == superfile ]] && ! command -v spf >/dev/null 2>&1; then
    ui_confirm "Superfile isn't installed. Install it now (pacman, official repo — opens a terminal for the sudo password) and switch to it?" "No" "Yes, install" \
      || { ok "kept the current file picker"; return 0; }
    ensure_superfile_installed || { err "superfile install failed — file picker unchanged."; return 1; }
  fi
  mkdir -p "$(dirname "$FILE_PICKER_MODE_FILE")"
  printf '%s\n' "$other" > "$FILE_PICKER_MODE_FILE"
  ok "File picker set to: $other_label"
}

ensure_superfile_installed() {
  local cmd='set -e; echo "Installing superfile (pacman, official repo)…"; sudo pacman -S --needed superfile; echo; echo "Done — press Enter to close."; read -r _'
  if command -v foot >/dev/null 2>&1; then
    foot --app-id=org.omarchy.superfile-install -e bash -c "$cmd"
  elif command -v xterm >/dev/null 2>&1; then
    xterm -e bash -c "$cmd"
  else
    err "no terminal emulator found (foot/xterm) to run the install in."
    return 1
  fi
  command -v spf >/dev/null 2>&1
}

pick_file_via_superfile() {
  local chosen_file
  chosen_file="$(mktemp -u)"
  local cmd
  cmd="spf --chooser-file $(printf '%q' "$chosen_file") $(printf '%q' "$HOME")"
  if command -v foot >/dev/null 2>&1; then
    foot --app-id=org.omarchy.superfile-picker -e bash -c "$cmd"
  elif command -v xterm >/dev/null 2>&1; then
    xterm -e bash -c "$cmd"
  else
    err "no terminal emulator found (foot/xterm) to run superfile in."
    return 1
  fi
  if [[ -s $chosen_file ]]; then
    cat "$chosen_file"
    rm -f "$chosen_file"
    return 0
  fi
  rm -f "$chosen_file"
  return 1
}

menu_settings() {
  local opt rc=0 fp_label
  while :; do
    fp_label="File picker: $([[ $(current_file_picker) == superfile ]] && echo "Superfile" || echo "Default")"
    opt=$(ui_select --plain "Settings" \
      "$fp_label"$'\tswitch_file_picker' \
      $'Back\tback') || return 0
    case "$opt" in
      switch_file_picker) switch_file_picker ;;
      back|"")             return 0 ;;
      *)                   return 0 ;;
    esac
  done
}

main_menu() {
  local opt rc=0
  suppress_launch_osd
  while :; do
    opt=
    opt=$(ui_select --plain \
      $'mosquito Audio Plugin Manager — wine plugins' \
      $'Plugin list\tlist' \
      $'Install a plugin\tinstall' \
      $'Uninstall a plugin\tuninstall' \
      $'Manage prefixes\tprefixes' \
      $'Launch a standalone executable\tstandalone' \
      $'Manage visible executables in Omarchy Menu\texecs' \
      $'Cleanup inconsistencies\tcleanup' \
      $'Settings\tsettings' \
      $'Close\tquit' ) || rc=$?
    if (( rc == 2 )); then ok "bye (input closed)"; return 0; fi
    if [[ -z $opt ]]; then
      ui_confirm "Close the mosquito Audio Plugin Manager?" || { ok "kept open"; rc=0; continue; }
      ok "bye (menu dismissed)"; return 0
    fi
    rc=0
    case "$opt" in
      list)        plugin_list || true ;;
      install)     install_flow || true ;;
      uninstall)   uninstall_plugin || true ;;
      prefixes)    manage_prefixes || true ;;
      standalone)  launch_standalone ;;
      execs)       manage_executables || true ;;
      cleanup)     cleanup || true ;;
      settings)    menu_settings ;;
      quit)        ui_confirm "Close the mosquito Audio Plugin Manager?" || { ok "kept open"; continue; }
                   ok "bye"; return 0 ;;
      *)           ok "bye (unexpected)"; return 0 ;;
    esac
  done
}

install_flow() {
  local file="" attempted_superfile=no
  if [[ $(current_file_picker) == superfile ]] && command -v spf >/dev/null 2>&1; then
    attempted_superfile=yes
    file=$(pick_file_via_superfile "Install a plugin — pick the installer (exe/msi)")
  fi
  if [[ -n $file || $attempted_superfile == yes ]]; then
    :
  elif command -v omarchy-file-select >/dev/null 2>&1 && { [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} || -n ${OMARCHY_WL:-} ]]; }; then
    file=$(omarchy-file-select --title "Install a plugin — pick the installer (exe/msi)" --extensions "exe msi" 2>/dev/null | head -1)
  elif command -v omarchy-menu-file >/dev/null 2>&1; then
    file=$(omarchy-menu-file "Install a plugin — pick the installer (exe/msi)" "$HOME/Downloads:$HOME/" "exe msi" 2>/dev/null | head -1)
  elif command -v zenity >/dev/null 2>&1 && { [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]]; }; then
    file=$(zenity --file-selection --title="Install a plugin — pick the installer (exe/msi)" \
      --file-filter='Windows installers | *.exe *.EXE *.msi *.MSI' --filename="$HOME/" 2>/dev/null)
  else
    read -rp "Installer path (exe/msi): " file
  fi
  [[ -n $file && -f $file ]] || { ui_info "No file selected."; return 0; }

  local stem already=no
  stem="$(basename "$file")"; stem="${stem%.exe}"; stem="${stem%.msi}"
  local k
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    if [[ $k == *"$stem"* || $stem == *"$(plugin_prefix_label "$k")"* ]]; then already=yes; break; fi
  done <<< "$(state_list_keys)"
  if [[ $already == yes ]]; then
    ui_confirm "'$stem' is already installed — re-install over it?" || { ok "kept as-is."; return 0; }
  fi

  local prefix
  prefix="$(default_prefix)"
  if ui_confirm "Install into the same wine prefix ($prefix)?"; then
    if [[ ! -d "$prefix/drive_c" ]]; then
      msg "Creating wine prefix: $prefix"
      WINEPREFIX="$prefix" wineboot -u >/dev/null 2>&1 || warn "(wineboot returned a non-zero code — continuing)"
      if [[ -d "$prefix/drive_c" ]]; then WINE_PREFIXES+=("$prefix"); fi
    fi
    install_plugin "$file" "$prefix"
  else
    local name newpf
    name=$(ui_input "Name of the new wine prefix (e.g. 'early' → ~/.wine-early):" "") || { ok "cancelled."; return 0; }
    [[ -n $name ]] || { warn "Empty prefix name — cancelled."; return 0; }
    name="$(printf '%s' "$name" | tr ' ' '-' | tr -cd '[:alnum:]-' | tr '[:upper:]' '[:lower:]')"
    newpf="$HOME/.wine-$name"
    if [[ ! -d "$newpf/drive_c" ]]; then
      msg "Creating wine prefix: $newpf"
      WINEPREFIX="$newpf" wineboot -u >/dev/null 2>&1 || warn "(wineboot returned a non-zero code — continuing)"
    fi
    WINE_PREFIXES+=("$newpf")
    install_plugin "$file" "$newpf" new
  fi
}

usage() {
  sed -n '2,15p' "$0"
  cat <<'HELP'

Usage:
  mosquito-audio-plugin-manager             open the interactive TUI
  mosquito-audio-plugin-manager --replace   close any other open TUI, then open it
  mosquito-audio-plugin-manager status      show the current state
  mosquito-audio-plugin-manager launch EXE  launch a plugin's standalone
  mosquito-audio-plugin-manager install FILE  install a plugin from a file
  mosquito-audio-plugin-manager --help | --version
HELP
}

main() {
  state_init
  load_prefs
  case "${1:-menu}" in
    --help|-h)   usage; exit 0 ;;
    --version)   echo "mosquito-audio-plugin-manager v0.4.0"; exit 0 ;;
    launch)
      [[ -n ${2:-} ]] || { err "usage: mosquito-audio-plugin-manager launch <exe>"; exit 1; }
      local _pfx=""
      case "$2" in */drive_c/*) _pfx="${2%%/drive_c/*}" ;; esac
      [[ -d $_pfx ]] || _pfx="$(default_prefix)"
      if is_manager_exe "$2"; then
        exec watch_for_plugins "$2" "$_pfx" >/dev/null 2>&1
      fi
      msg "Launching wine $2 in $_pfx"
      setsid env WINEPREFIX="$_pfx" wine start /unix "$2" >/dev/null 2>&1 &
      exit 0 ;;
    install)
      [[ -n ${2:-} ]] || { err "usage: mosquito-audio-plugin-manager install <file>"; exit 1; }
      install_plugin "$2"; exit 0 ;;
    status)
      status_report; exit 0 ;;
    menu|"")
      reconcile || true
      ui_ready_or_die
      main_menu
      ;;
    *) err "Unknown option: $1"; usage >&2; exit 1 ;;
  esac
}

plugin_group_rows() {
  local f type key grp label sortkey enabled fmt
  local -A g_label=() g_formats=() g_first=() g_enabled=() g_any=() g_variants=()
  local -a order=() sort_args=(-t "$(printf '\t')")
  case "$PLUGIN_SORT_MODE" in
    vendor) sort_args+=(-k2,2 -k1,1) ;;          # folder, then label
    date)   sort_args+=(-r -k1,1) ;;             # newest install first
    *)      sort_args+=(-k1,1) ;;                # global name / format
  esac

_apm_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/mosquito-audio-plugin-manager"
  local _apm_fp _apm_rc _apm_rtmp _apm_rname
  _apm_fp="$(plugin_scan_fingerprint)"
  if [[ -n $_apm_fp ]]; then
    _apm_rc="$_apm_cache_dir/groups-$_apm_fp.tsv"
    if [[ -s $_apm_rc ]]; then
      plugin_group_rows_emit "$_apm_rc" | sort "${sort_args[@]}"
      return 0
    fi
  fi

  local _apm_body="${TMPDIR:-/tmp}/apm-groups-body.$$"
  plugin_group_rows_build > "$_apm_body"
  if [[ -n $_apm_fp && -s $_apm_body ]]; then
    mkdir -p "$_apm_cache_dir" 2>/dev/null || true
    _apm_rtmp="$_apm_cache_dir/groups-$_apm_fp.tsv.$$"
    if cp "$_apm_body" "$_apm_rtmp" 2>/dev/null; then
      mv -f "$_apm_rtmp" "$_apm_rc" 2>/dev/null || rm -f "$_apm_rtmp"
      _apm_rname="groups-$_apm_fp.tsv"
      find "$_apm_cache_dir" -maxdepth 1 -name 'groups-*.tsv' \
        ! -name "$_apm_rname" ! -newer "$_apm_rc" \
        -exec rm -f {} + 2>/dev/null || true
    else
      rm -f "$_apm_rtmp"
    fi
  fi
  plugin_group_rows_emit "$_apm_body" | sort "${sort_args[@]}"
  rm -f "$_apm_body"
  return 0
}

plugin_scan_fingerprint() {
  local -a roots=("$VST_VST2" "$VST_VST3" "$VST_CLAP")
  local d
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_LV2_DIRS_SYSTEM[@]}" \
           "${NATIVE_CLAP_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_SYSTEM[@]}" \
           "${NATIVE_VST3_DIRS_USER[@]}" "${NATIVE_VST3_DIRS_SYSTEM[@]}"; do
    [[ -n $d ]] && roots+=("$d")
  done
  {
    find "${roots[@]}" -maxdepth 6 \( -type f -o -type l \) -printf '%T@|%s|%p\n' 2>/dev/null
    printf 'h2=%s h32=%s g=7\n' "${HIDE_VST2:-false}" "${HIDE_32BIT:-false}"
  } | sort | md5sum | cut -c1-16
}

plugin_group_rows_emit() {
  local src="$1" k label grp formats enabled value variants key date
  while IFS=$'\t' read -r label grp formats enabled value variants key date; do
    [[ -n $key ]] || continue
    case "$PLUGIN_SORT_MODE" in
      format) gkey="-"; skey="$formats|$label" ;;
      name)   gkey="-"; skey="$label" ;;
      date)   gkey="-"; skey="$date|$label" ;;
      *)      gkey="$grp"; skey="$label" ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$skey" "$gkey" "$label" "$grp" "$formats" "$enabled" "$value" "$variants" "$key"
  done < "$src"
}

vendor_for_known_plugin(){
  local name="${1%.*}"
  local base="${1##*/}"
  local stem="$name"
  stem="$(printf '%s' "$name" | sed -E 's/[0-9].*$//; s/[[:space:]]+$//')"
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null || true)"
  if [[ -z $rec && -n $stem && $stem != "$name" ]]; then
    rec="$(known_plugin_record "$stem" 2>/dev/null || true)"
  fi
  [[ -n $rec ]] || return 1
  local vendor=""
  vendor="$(awk -F'|' -v n="$stem" 'tolower($1)==tolower(n) {
      for (i = 1; i <= NF; i++) if ($i ~ /^vendor=/) {
        sub(/^vendor=/, "", $i); print $i; exit
      }
    }' "$KNOWN_PLUGINS_FILE" 2>/dev/null)"
  [[ -n $vendor ]] || return 1
  printf '%s\n' "$vendor"
  return 0
}

vendor_folder_for_plugin(){
  local f="$1" src dir base
  src="$(wine_source_of "$f" 2>/dev/null || true)"
  [[ -n $src ]] || return 1
  dir="$(dirname "$src")"
  local i
  for ((i = 0; i < 6; i++)); do
    base="$(basename "$dir")"
    case "$base" in
      vst3|vst2|VST3|VST2|clap|CLAP|Contents|"x86_64-win"|"x86-win"|win64|win32|\
      "x86_64-linux"|"aarch64-linux"|"arm64-linux")
        dir="$(dirname "$dir")"
        continue
        ;;
      *.vst3|*.clap|*.lv2)
        dir="$(dirname "$dir")"
        continue
        ;;
      "Common Files"|"common files")
        return 1   # no vendor of its own; it belongs to whoever installed it
        ;;
    esac
    break
  done
  [[ $(basename "$(dirname "$dir")") == "drive_c" ]] && return 1
  printf '%s\n' "$(basename "$dir")"
  return 0
}

plugin_group_rows_build() {
  local f type key grp label sortkey enabled fmt first p
  local -A g_label=() g_formats=() g_first=() g_enabled=() g_any=() g_variants=() g_grp=()
  local -a order=()

  _wine_source_index

  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
    if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
      file -b "${f%.hidden}" 2>/dev/null | grep -q '^PE32 executable' && continue
    fi
    key="$(plugin_key "$f")"
    [[ $type == so ]] && key="$(plugin_group_key_for "vst:so:$f" "$f")"
    case "$key" in
      *.vst3/*) key="${key%%.vst3/*}.vst3" ;;
      *.clap/*)  key="${key%%.clap/*}.clap" ;;
    esac
    grp_full="${key%/*}"
    if [[ $key == "$grp_full" ]]; then
      local _owner
      _owner="$(vendor_folder_for_plugin "$f" || true)"
      if [[ -z $_owner ]]; then
        _owner="$(vendor_for_known_plugin "$(basename "$f")" || true)"
      fi
      if [[ -n $_owner ]]; then
        grp_full="$_owner"
      else
        grp_full="${key%.*}"
      fi
    fi
    grp_full="${grp_full#VST2/}"; grp_full="${grp_full#VST3/}"; grp_full="${grp_full#CLAP/}"
    grp="$grp_full"
    if [[ $grp_full != */* && $grp_full != native && ${grp_full,,} != kilohearts ]]; then
      base="${key##*/}"
      if [[ $base =~ ^([A-Za-z]+[[:space:]]+[0-9]+) ]]; then
        grp="$grp_full/${BASH_REMATCH[1]}"
      elif [[ $base =~ ^iZ?([A-Za-z]+)([0-9]+) ]]; then
        grp="$grp_full/${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
      fi
    fi

    if [[ -z ${g_any[$key]:-} ]]; then
      g_any[$key]=1
      order+=("$key")
      g_grp[$key]="$grp"
      g_label[$key]="${key##*/}"
      g_formats[$key]="$type"
      g_first[$key]="vst:$type:$f"
      g_variants[$key]="vst:$type:$f"
      g_enabled[$key]=true
    else
      case ",${g_formats[$key]}," in
        *",$type,"*) ;;
        *) g_formats[$key]="${g_formats[$key]},$type" ;;
      esac
    fi
    if [[ -n ${g_any[$key]:-} && $f != "${g_first[$key]#vst:*:}" ]]; then
      g_variants[$key]="${g_variants[$key]};vst:$type:$f"
    fi
    [[ $f == *.hidden ]] && g_enabled[$key]=false
  done <<< "$(scan_plugins)"

  local entry fmt loc nenabled
  while IFS=$'\t' read -r entry fmt loc nenabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    key="native/$label"
    if [[ -z ${g_any[$key]:-} ]]; then
      g_any[$key]=1
      order+=("$key")
      g_grp[$key]="native"
      g_label[$key]="$label"
      g_formats[$key]="$fmt"
      g_first[$key]="native:$entry"
      g_variants[$key]="native:$entry"
      g_enabled[$key]="$nenabled"
    else
      case ",${g_formats[$key]}," in
        *",$fmt,"*) ;;
        *) g_formats[$key]="${g_formats[$key]},$fmt" ;;
      esac
      g_variants[$key]="${g_variants[$key]};native:$entry"
    fi
  done < <(scan_native_plugins)

  local k
  local date
  for k in "${order[@]}"; do
    grp="${g_grp[$k]}"
    first="${g_first[$k]}"
    case "$first" in
      vst:*:*) p="${first#vst:}"; p="${p#*:}" ;;
      native:*) p="${first#native:}" ;;
      *) p="$first" ;;
    esac
    date="$(stat -c '%W %Y' "$p" 2>/dev/null | awk '{print ($1 > 0 ? $1 : $2)}')"
    [[ -n $date ]] || date=0
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${g_label[$k]}" "$grp" "${g_formats[$k]}" "${g_enabled[$k]}" "${g_first[$k]}" "${g_variants[$k]}" "$k" "$date"
  done
  return 0
}

FIX_PREF_FILE=""

apm_fix_pref_file() {
  printf '%s\n' "${FIX_PREF_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fix-prefs}"
}

apm_fix_pref_get() {
  local v want="${2:-yes}"
  v="$(grep -E "^$1=" "$(apm_fix_pref_file)" 2>/dev/null | tail -1 | cut -d= -f2-)"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  [[ -z $v ]] && v="$want"
  case "$v" in no) printf 'no\n' ;; *) printf 'yes\n' ;; esac
}

apm_fix_pref_set() {
  local key="$1" v="${2:-yes}" f tmp
  case "$v" in yes|no) ;; *) return 1 ;; esac
  f="$(apm_fix_pref_file)"
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  tmp="$(mktemp)" || return 1
  if [[ -f $f ]]; then
    grep -vE "^$key=" "$f" > "$tmp" 2>/dev/null || true
  fi
  printf '%s="%s"\n' "$key" "$v" >> "$tmp"
  sort -o "$tmp" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$f" || return 1
  chmod 0644 "$f" 2>/dev/null || true
  return 0
}
