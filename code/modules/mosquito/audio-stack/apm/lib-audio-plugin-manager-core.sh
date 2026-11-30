#!/usr/bin/env bash
# lib-audio-plugin-manager-core.sh — mosquito Audio Plugin Manager shared core (install /
# uninstall / standalone launch / prefixes)
#
# All the actual plugin-management logic — everything that doesn't change
# between entry points. NOT an entry point: sourced by `mosquito-audio-plugin-manager-
# actions` (a thin, non-interactive backend — see that file's own header) on
# behalf of `mosquito-audio-plugin-manager-tui`, a real Bubble Tea program (Go,
# tui-go/) that owns every interactive decision itself; and by the stable
# dispatcher `mosquito-audio-plugin-manager` for the flag-driven one-shot actions
# (launch/install/status — see below). The TUI is the ONLY interface: the
# dispatcher routes no-argument launches straight into it (opening a
# terminal if needed), so there is no interface switch anywhere and no
# separate native-mode entry point. Same architecture as the sibling
# mosquito-move-manager module — see its lib-move-manager-core.sh for the
# fuller rationale.
#
#   mosquito-audio-plugin-manager               interactive menu (the TUI)
#   mosquito-audio-plugin-manager install <file>.exe|.msi   install a given installer
#   mosquito-audio-plugin-manager launch <exe>  run a standalone executable (via wine)
#   mosquito-audio-plugin-manager --version | --help
#
# UI PRIMITIVE CONTRACT — when an interactive prompt is genuinely needed
# (the flag-driven paths that run through the shared core), the ui_*
# functions are defined INSIDE this file, guarded by
# ${MOSQUITO_AUDIO_PLUGIN_MANAGER_NATIVE_UI} (set by the dispatcher): the native
# Omarchy overlay (mosquito.audio-plugin-manager, omarchy-menu-input/-select), zenity as
# fallback, plain read on a tty. The actions backend pre-defines its own
# stubs and sources this file with the guard unset, so they keep winning —
# the Go TUI never needs a bash-rendered prompt, every decision is made in
# Go before an action is invoked:
#   ui_confirm MSG [NO_LABEL] [YES_LABEL]   0 = yes/second button, 1 = no/cancel
#   ui_info MSG                             single-OK-button notice
#   ui_input PROMPT [DEFAULT]               echoes entered text; 1 on cancel
#   ui_select [--plain] PROMPT OPTION...    each OPTION "display<TAB>value";
#                                           echoes chosen value; 0/1/2 = chosen/
#                                           cancelled/stdin EOF
#   ui_ready_or_die                         errors out if nothing usable to
#                                           render with, called once, early
#
# State: a machine-scoped log lives next to the script (audio-plugin-manager-state.json). It
# records the CURRENT TRUTH of the installed plugins (which wine prefix owns
# each plugin, which plugin files were created) plus the prefix-move history.
# If the log belongs to another machine, it is ignored (a fresh state is used).
#
# The "displayed executables" feature writes/removes .desktop launchers for the
# standalone executables you choose, so a given VST's standalone appears in the
# Omarchy app menu. Uninstallers and native Windows apps are never offered.
set -euo pipefail

# Wine's Mono/Gecko installers open a bare white window in the corner of
# the screen when a prefix lacks .NET/HTML support (seen during every
# wine install in setup-ableton.sh and the audio plugin manager). The
# documented ok kill-switch: empty overrides for mscoree (Mono) and
# mshtml (Gecko) — wine never spawns those helper dialogues, and each
# script honors an user-exported override by keeping it.
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILE_PICKER_MODE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/file-picker"
PREFS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/prefs"
FIXES_STATE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fixes.json"

# ── Paths (same conventions as setup-audio-stack.sh) ────────────────────────
# This is a bare fallback only, for anything that sources the core without
# ever calling load_prefs() (there is no such caller today, but this keeps
# every var non-empty regardless). Every real entry point (the actions
# script, main()) calls load_prefs() early, which re-derives all of this
# from the persisted PLUGINS_ROOT preference via apply_plugins_root() below
# -- AUDIOSTACK_VST_ROOT still wins over everything, same as before, for
# test-fixture isolation. Default root resolution must agree with
# setup-yabridge.sh's resolve_vst_root / link-vst-shared.sh: the shared
# root is the folder the wine prefixes' "Common Files/VST3|CLAP" symlinks
# point at (~/Music/Audio Plugins on this machine), NOT the legacy ~/VST —
# otherwise an installer writes through the prefix link into the real
# shared folder while this manager scans a path that doesn't exist and
# the whole install/uninstall/visibility chain breaks silently.
if [[ -n "${AUDIOSTACK_VST_ROOT:-}" ]]; then
  VST_ROOT="$AUDIOSTACK_VST_ROOT"
elif find "$HOME/VST" -mindepth 2 \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) 2>/dev/null -print -quit | grep -q .; then
  # Legacy root that still holds REAL plugins: keep using it. An empty ~/VST
  # (just the vst/vst3/clap skeleton) is never the default any more; falling
  # back to it would recreate the folder this module is supposed to leave gone.
  VST_ROOT="$HOME/VST"
else
  VST_ROOT="$HOME/Music/Audio Plugins"
fi
VST_VST2="$VST_ROOT/vst"
VST_VST3="$VST_ROOT/vst3"
VST_CLAP="$VST_ROOT/clap"
BIN_DIR="$HOME/.local/bin"
APPS_DIR="$HOME/.local/share/applications"
DESKTOP_SLUG="vst-standalone"

# The machine-scoped state log lives in the mosquitOmarchy module folder
# (where link-vst-shared.sh sits), NOT in the deployed copy under ~/.local/bin.
# VST_STATE_DIR overrides it for tests / exotic layouts.
if [[ -n "${VST_STATE_DIR:-}" ]]; then
  STATE_DIR="$VST_STATE_DIR"
elif [[ -f "$SCRIPT_DIR/link-vst-shared.sh" ]]; then
  STATE_DIR="$SCRIPT_DIR"
else
  STATE_DIR="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm"
fi
STATE_FILE="$STATE_DIR/audio-plugin-manager-state.json"
MACHINE_ID="$(cat /etc/machine-id 2>/dev/null || hostname)"

# Vendor data the manager learned about from a real install (one relative path
# per line: "ProgramData/Arturia") and the registry roots that go with it
# ("Arturia|HKLM\Software\Arturia"). link-vst-shared.sh reads both, so a new
# vendor's support tree reaches every prefix without a hardcoded table entry.
APM_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager"
APM_VENDOR_DATA_FILE="$APM_CONFIG_DIR/vendor-data"
APM_VENDOR_REGISTRY_FILE="$APM_CONFIG_DIR/vendor-registry"

# ── Colors / messages ───────────────────────────────────────────────────────
G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*" >&2; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }

# ── Shared wine-menu helpers ────────────────────────────────────────────────
# Dropping the Start-Menu shortcuts Wine republishes under
# ~/.local/share/applications/wine/Programs. Every plugin installer (smartEQ,
# CrispyTuner, FabFilter…) writes "Uninstall"/"Manual" shortcuts there, and
# they have no business in the launcher: this module installs AND uninstalls
# the plugin itself, and writes its own vst-standalone-*.desktop entry.
_mq_wm_lib="$SCRIPT_DIR/../../../../lib/wine-menu.bash"
[[ -f $_mq_wm_lib ]] || _mq_wm_lib="$HOME/mosquitOmarchy/code/lib/wine-menu.bash"
if [[ -f $_mq_wm_lib ]]; then
  # shellcheck source=/dev/null
  source "$_mq_wm_lib"
else
  warn "wine-menu.bash not found ($_mq_wm_lib) — Wine menu shortcuts will not be cleaned up."
fi
unset _mq_wm_lib

# Privilege elevation for the one step that needs it: the yabridge build
# installs meson/ninja when they are absent (see yabridge_build).
_mq_elevate="$SCRIPT_DIR/../../../../lib/elevate.bash"
[[ -f $_mq_elevate ]] || _mq_elevate="$HOME/mosquitOmarchy/code/lib/elevate.bash"
if [[ -f $_mq_elevate ]]; then
  # shellcheck source=/dev/null
  source "$_mq_elevate"
fi
unset _mq_elevate

# ── Native Omarchy UI (same helpers as the Move manager) ────────────────────
is_tty() { [[ -t 0 ]] && [[ -n ${TERM:-} && ${TERM:-} != dumb ]]; }

# The ui_* prompts are defined ONLY when ${MOSQUITO_AUDIO_PLUGIN_MANAGER_NATIVE_UI}
# is non-empty — that's the flag-driven path, where the stable dispatcher
# routes one-shot flag actions here (launch/install/status) and the shared
# core's own functions still need real prompts. The non-interactive actions
# backend (mosquito-audio-plugin-manager-actions) sources this file with the flag
# unset and pre-defines its own stubs, so they must keep winning there —
# the Go TUI makes every decision in Go before an action is ever invoked.
if [[ -n ${MOSQUITO_AUDIO_PLUGIN_MANAGER_NATIVE_UI:-} ]]; then

ui_confirm() {
  # $1 = message, $2 = optional "no"-button label (default "No"), $3 =
  # optional "yes"-button label (default "Yes") — 0 = yes/second button,
  # 1 = no/cancel. Native square overlay, zenity, or read.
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
  # $1 = message(s). A native notice with a single OK button (Enter / Escape /
  # click all dismiss it). Falls back to a plain print + Enter on a tty.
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
  # $1 = prompt, $2 = default. Echoes the entered text; returns 1 on cancel.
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
  # Usage: ui_select [--plain] <prompt> <option>...
  # Each option is "display<TAB>value". --plain omits the subtext.
  # Echoes the value of the chosen option; returns 1 on cancel, 2 on EOF.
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

# ── State log (machine-scoped current truth) ────────────────────────────────
state_compatible() {
  # The log is only valid on the machine that created it.
  [[ -f $STATE_FILE ]] || return 1
  # One jq, not two: the machine id is read once and kept, because this is
  # called by every log read and a second spawn per call doubled that cost.
  _state_machine_id="${_state_machine_id:-$(jq -r .machine "$STATE_FILE" 2>/dev/null)}"
  [[ $_state_machine_id == "$MACHINE_ID" ]]
}

# ── Bulk log reads ──────────────────────────────────────────────────────────
#
# state_has and state_plugin_files each spawn a jq, which is the right shape for
# a one-off question and the wrong one for a sweep: reconcile-orphans asked
# "is this plugin tracked?" once per plugin, so a machine with twenty-three
# plugins paid twenty-three jq processes before the menu appeared. On a machine
# with a few hundred it is the entire startup cost.
#
# These load the whole log ONCE into shell arrays. They are deliberately NOT
# wired into state_has: a memo that can go stale is worse than a slow call, and
# the write paths (state_register_install and friends) change the log
# mid-sweep. Use them from read-only passes, where nothing can mutate and the
# snapshot is true by construction.
declare -gA _state_keys_all=()
declare -gA _state_files_all=()
_state_bulk_loaded=

# state_bulk_load snapshots the log's keys and files with two jq calls.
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

  # An entry with an EMPTY file list is invisible to every scan built on this
  # cache, so the plugin reads as untracked forever even though it is listed.
  # That is exactly what happened to the Kilohearts suite: the log had every
  # key and half of them carried no path at all, so state_bulk_has said no and
  # the reconcile screen offered twenty-three plugins that were registered all
  # along. Such an entry is repaired from the disk, which is the truth.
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

# plugin_path_for_key <plugin_key> — the file that key names, from the disk.
#
# Purely a lookup: it re-derives the scan's own grouping so a log entry with no
# path can be given the one it should have had. Nothing is created here.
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

# state_bulk_has is the snapshot equivalent of state_has. It answers about the
# log as it was when state_bulk_load ran, which is what a read-only sweep needs
# and NOT what a write-then-check pass needs.
#
# The FILES are read straight out of _state_files_all by the caller rather than
# through an accessor: a `files_for "$key"` helper would have to print its
# result, and a command substitution is a fork — one per tracked plugin, which
# is the cost this whole mechanism exists to remove.
state_bulk_has() { state_bulk_load; [[ -n ${_state_keys_all["$1"]:-} ]]; }

state_init() {
  # Ensures the state file exists for THIS machine. If a foreign log is found
  # (e.g. the repo was copied to another machine), it is ignored and replaced.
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
  # $1 = plugin key. Echoes the wine prefix owning it, or empty.
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].prefix // empty' "$STATE_FILE" 2>/dev/null
}

state_plugin_files() {
  # $1 = plugin key. Emits one file per line (current truth of created files).
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].files[]?' "$STATE_FILE" 2>/dev/null
}

state_plugin_standalones() {
  # $1 = plugin key. Emits the standalone executables registered for it.
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_list_keys() {
  # Emits the plugin keys (current truth: what the log says is installed).
  state_compatible || return 0
  jq -r '.plugins | keys[]' "$STATE_FILE" 2>/dev/null
}

state_list_standalones() {
  # Emits every standalone executable the manager registered (state truth).
  # Only these are offered for launching / menu visibility — programs put into
  # wine by other means (regular installs, bottles, manual copies…) never show
  # up, so the toggle list can't grow with foreign executables.
  state_compatible || return 0
  jq -r '.plugins[].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_has() {
  # $1 = plugin key. Returns 0 when installed (per the log).
  local key="$1"
  state_compatible || return 1
  jq -e --arg k "$key" '.plugins | has($k)' "$STATE_FILE" >/dev/null 2>&1
}

state_set_prefix() {
  # $1 = plugin key, $2 = prefix. Updates the owning prefix of a plugin.
  local key="$1" prefix="$2" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg p "$prefix" \
    '.plugins[$k].prefix = $p' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_add_history() {
  # $1 = plugin key, $2 = from prefix, $3 = to prefix.
  local key="$1" from="$2" to="$3" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg f "$from" --arg t "$to" --arg at "$(date '+%Y-%m-%d %H:%M')" \
    '.history += [{"plugin":$k,"from":$f,"to":$t,"at":$at}]' "$STATE_FILE" > "$tmp" \
    && mv "$tmp" "$STATE_FILE"
}

state_history_text() {
  # Emits history lines as "plugin  :  prefix1 → prefix2".

  state_compatible || return 0
  jq -r '.history[] | "\(.plugin)  :  \(.from) → \(.to)"' "$STATE_FILE" 2>/dev/null
}

state_register_install() {
  # $1 = plugin key, $2 = prefix. Registers an installed plugin with the files
  # created by the installer (the truth of what exists now). The remaining
  # arguments are the "path<TAB>type" lines from scan_plugins — paths only.
  local key="$1" prefix="$2" tmp
  local -a files=() all=()
  local item f seen=""
  shift 2
  for item in "$@"; do files+=("${item%%$'\t'*}"); done
  # Preserve previously-known files for this key (re-installs keep old truth)
  # plus the freshly created ones, deduplicated.
  if state_compatible; then
    while IFS= read -r f; do [[ -n $f ]] && all+=("$f"); done <<< "$(state_plugin_files "$key")"
  fi
  all+=("${files[@]}")
  tmp=$(mktemp)
  jq -S --arg k "$key" --arg p "$prefix" \
    --argjson files "$(printf '%s\n' "${all[@]}" | grep -v '^$' | jq -R . | jq -s 'unique')" \
    '.plugins[$k] = {prefix:$p, files:$files}' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

# state_register_batch <"key<TAB>prefix<TAB>file" ...>
# One jq pass and one atomic replace for a whole sweep. The per-plugin version
# reads, rewrites and fsyncs the log for every file; a 50-plugin adoption did
# that ~150 times and took ~4.5s here. Same semantics: keep files already
# known for a key, add the new ones, deduplicate.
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
  # $1 = plugin key, $2 = standalone exe path (registered for standalone use).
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

# state_forget_standalone <exe-basename> — drop a registration that is no longer
# a program worth offering.
#
# The skip list grew (crash reporters, plugin scanners, uninstallers), but the
# entries those files had already registered stayed in the log: the filter only
# runs at registration time, so a helper registered before the list knew about it
# kept its row in the toggle list and its menu entry forever.
state_forget_standalone(){
  local base="${1##*/}" stem="${1##*/}" tmp
  stem="${stem%.exe}"
  state_init
  [[ -f $STATE_FILE ]] || return 0
  # The key the registration used is the basename minus .exe.
  tmp=$(mktemp)
  jq -S --arg k "$stem" 'if .plugins[$k] then (.plugins[$k].standalones // []) as $all
      | (.plugins[$k].standalones) = [$all[] | select((split("/") | last | sub("\\.exe$"; "")) != $k)]
      | (if ((.plugins[$k].standalones // []) | length) == 0 then .plugins[$k] |= del(.standalones) else . end)
    else . end' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_remove() {
  # $1 = plugin key. Removes the plugin from the state (current truth).
  local key="$1" tmp
  state_compatible || return 0
  tmp=$(mktemp)
  jq --arg k "$key" 'del(.plugins[$k])' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

state_clear_files() {
  # $1 = plugin key. Keeps the plugin in the log (key + prefix stay
  # "installed") but empties its tracked files, so reconcile() stops
  # reporting it as "in the log but NOT on this computer".
  local key="$1" tmp
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" '.plugins[$k].files = []' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

purge_missing_keys() {
  # $1... = plugin keys. Removes the plugin everywhere (log + any standalone
  # .desktop menu entry it generated), for the "remove everywhere" choice.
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
  # $1... = plugin keys. "Add to log": keep the shared-log entry (it belongs
  # to another machine or will be synced back), but stop flagging it here.
  local k
  for k in "$@"; do
    state_clear_files "$k"
  done
}

# ── Wine prefixes (auto-detected on every run) ──────────────────────────────
scan_prefixes() {
  # Emits every wine prefix (any ~/.wine* directory holding a drive_c).
  local p
  for p in "$HOME"/.wine*; do
    [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
  done
  if [[ -n "${AUDIOSTACK_VST_ROOT:-}" ]]; then
    for p in "${AUDIOSTACK_VST_ROOT:-}"/*.wine*; do
      [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
    done
  fi
}

WINE_PREFIXES=()
while IFS= read -r p; do
  [[ -n $p ]] && WINE_PREFIXES+=("$p")
done < <(scan_prefixes | sort -u)

default_prefix() {
  # The prefix used when the user keeps the "same prefix" at install, and the
  # prefix the "launch an executable" action runs in.
  #
  # An explicit DEFAULT_PREFIX preference wins over everything. It is a real
  # risk knob, which is why Settings warns before setting it: the manager's
  # default is chosen so plugin installs stay out of the prefixes regular wine
  # applications use, and pointing it at ~/.wine puts plugin .exe installs in
  # the same prefix as everything else. The user's call, but not one to make
  # by accident — so the setting is confirm-gated in the TUI.
  #
  # Then: a prefix that already owns installed plugins (state truth).
  # Finally the dedicated ~/.wine-vst, never an existing generic prefix.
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

# ── Detection helpers ───────────────────────────────────────────────────────
is_uninstaller() {
  # $1 = basename. unins000.exe, Uninstall.desktop, uninstaller… never offered.
  local b="${1,,}"
  [[ $b == unins* || $b == uninstall* || $b == *unins000* || $b == uninstaller* ]]
}

# Native Windows apps (iexplore, wmplayer, wordpad…), browser wheels (all Edge /
# WebView2 flavors), Copilot, anything "witch", and Guitar Pro (guitarpro.exe /
# gp7/8 etc.) are never VST standalones and are hidden automatically from every
# prefix (scan + standalone log), including future ones.
# is_native_win_app — a Windows program that is not a plugin editor.
#
# It also covers the helpers that ship INSIDE a plugin's own folder: a crash
# reporter, a plugin scanner, an uninstaller. None of them is an editor the
# user would ever launch, and each one registered itself as a standalone
# plugin, so the list offered them as programs to run.
# standalone_icon_for <exe-path> — an icon path for a standalone editor.
#
# Vendors ship a PlugIn.ico next to the plugin, in the shared folder and inside
# the prefix. ImageMagick converts it to a PNG the desktop can use, cached under
# the manager's own directory, and the two most common sizes are written so
# whichever the shell asks for exists. Falls back to the generic audio icon when
# the vendor ships nothing, rather than leaving Icon= pointing at a missing file
# (which renders as a broken-image glyph in the menu).
# standalone_slug <exe> -> the .desktop path for an executable.
standalone_slug(){
  local base="${1##*/}" stem
  stem="$(printf '%s' "$base" | sed 's/\.[eE][xX][eE]$//')"
  printf '%s/%s-%s.desktop' "$APPS_DIR" "$DESKTOP_SLUG" \
    "$(printf '%s' "$stem" | tr ' ' '-' | tr -cd '[:alnum:]-')"
}

# standalone_icon_warm <exe> — make sure an icon exists for an executable that is
# already in the menu, so toggling one on never writes an entry without one.
standalone_icon_warm(){ standalone_icon_for "$1" >/dev/null; }

# toggle_executable_menu <exe> — show or hide one executable in the menu.
#
# The SINGLE writer of these entries. It used to exist twice: once here and
# once inline in the actions dispatcher, and the Go TUI called the copy in the
# dispatcher — so this one was never called, its repairs never ran, and the copy
# kept writing the old shape ("SubLabXL.exe", no Icon=) over the top.
toggle_executable_menu(){
  local exe="$1" base stem slug icon
  # A manager has no menu entry on purpose: opening it from the app menu would
  # bypass the adoption watcher, which is exactly how its plugins came back
  # untracked. It lives in "Launch a standalone executable" instead.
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
  # Under ~/.local/share/icons, NOT the cache. A cache directory is a thing
  # users and cleaners delete without being asked, and a menu entry pointing
  # into one loses its icon the day it is cleared — which is the same "the fix
  # is in the code and there is still no icon" symptom, one reboot away.
  cache="$HOME/.local/share/icons/audio-plugin-manager"
  mkdir -p "$cache" 2>/dev/null || true
  out="$cache/${stem// /-}.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi

  # Vendors put the icon in different places, and which one applies is not
  # knowable in advance: iZotope ships PlugIn.ico in the shared plugin folder,
  # RXDoc_Win.ico beside the executable in the prefix, and nothing at all for
  # a plugin whose folder has no icon. Look everywhere plausible, nearest first.
  src=""
  local cand exe_dir vendor
  exe_dir="$(dirname "$exe")"
  vendor="$(basename "$(dirname "$exe_dir")")"
  for cand in \
      "$exe_dir/PlugIn.ico" "$exe_dir/Plugin.ico" "$exe_dir"/*.ico \
      "$(dirname "$exe_dir")/PlugIn.ico" "$(dirname "$exe_dir")"/*.ico \
      "$VST_ROOT/vst3/$vendor/PlugIn.ico" "$VST_ROOT/vst3/$vendor/Plugin.ico" \
      "$VST_ROOT/vst2/$vendor/PlugIn.ico" "$VST_ROOT/vst/$vendor/PlugIn.ico" \
      "$VST_ROOT/clap/$vendor/PlugIn.ico" "$VST_ROOT/vst3/$vendor"/*.ico; do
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
  # No vendor art: a music note, in the accent colour, written ONCE. Not a
  # generic theme icon, which reads as "this entry has no icon" — and not a
  # broken path either, which renders as a tofu box in the menu.
  fallback_music_note
}

# fallback_music_note draws the placeholder icon: a beamed eighth note in the
# accent colour, cached like a real one so Icon= always points at a file.
fallback_music_note() {
  local cache="$HOME/.local/share/icons/audio-plugin-manager"
  local out="$cache/audio-plugin-manager-placeholder.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi
  mkdir -p "$cache" 2>/dev/null || true
  if command -v convert >/dev/null 2>&1; then
    # U+266B BEAMED EIGHTH NOTES, filled, in the mosquito accent.
    #
    # The font is ASKED FOR rather than named: hardcoding DejaVu-Sans-Mono fails
    # on a machine whose fontconfig does not answer to that exact family name,
    # and ImageMagick then renders nothing at all — which is what produced a
    # 323-byte empty PNG. Whatever monospace font the system has will do.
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

# sort_mode_for_page <page> / save_sort_for_page <page> <mode>
#
# One sort per LIST, not one for the whole manager. The pages sit side by side
# and answer different questions — which plugins are installed, which to
# remove, which carry a fix — so the order that suits one is not the order that
# suits another, and a shared value meant sorting one page quietly reordered the
# others and lost its own choice on the next visit.
#
# The default is "vendor", which is what every page showed before.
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

# apply_page_sort <page> — make the page's stored sort the ACTIVE one.
#
# Called by every list verb that renders a page, so the order a page remembers
# is the order it draws in. Without it the stored value was written but never
# read back, and the page opened in whatever PLUGIN_SORT_MODE the shared prefs
# happened to hold.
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

# Scan ~/VST for plugin files. Emits "path<TAB>type" lines (type = format).
# No depth cap (same as the install detection) so bundle-depth installs
# (VST3/…/Plugin.vst3/Contents/…) show up in every list.
# is_runtime_dep_dll <file> — dependency runtime shims that installers drop
# NEXT TO plugins for wine hosts (sonible_onnxruntime_v1-15-1.dll, MSVC
# bundles…). They are NOT plugins: they must not be offered as orphans, never
# registered, and never counted by the reconciler.
is_runtime_dep_dll() {
  local low
  # Lowercase with the shell's own ${var,,}, not a `tr` pipe.
  #
  # This runs once per file on disk, and the pipe made it one `tr` PROCESS per
  # plugin: 50 spawns to decide that 50 files are not runtime dependencies,
  # which is most of the cost of scanning the tree. The expansion is the same
  # operation with no process at all.
  low="${1##*/}"
  low="${low,,}"
  case "$low" in
    sonible_*.dll|*onnx*.dll|*openxr*.dll|*openal32.dll|*msvcp*.dll|*vcruntime*.dll|\
    *vc_redist*.dll|*api-ms-win-*.dll|*ucrtbase.dll|*crashpad*.dll|*libmmd.dll|\
    *mfc*.dll|*concrt*.dll|*vcomp*.dll|*firewall*.dll) return 0 ;;
  esac
  return 1
}

scan_plugins() {
  local f ext base
  # Also matches a hidden plugin (see toggle_vst_plugin_hidden(): renamed
  # with a trailing ".hidden" so yabridge/a DAW never sees it) -- the type
  # is read off the real extension, one level in from the ".hidden" suffix.
  find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( \
    -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' -o -iname '*.so' \
    -o -iname '*.dll.hidden' -o -iname '*.vst3.hidden' -o -iname '*.clap.hidden' -o -iname '*.so.hidden' \
    \) 2>/dev/null | while IFS= read -r f; do
    # Runtime dependency DLLs are never plugin candidates.
    is_runtime_dep_dll "$f" && continue
    base="${f%.hidden}"
    ext="${base##*.}"; ext="${ext,,}"
    # The .so inside a VST3 bundle is not a separate VST2 plug-in; without
    # this, every native VST3 also showed up a second time as "vst/so".
    if [[ $ext == so ]]; then
      case "${f,,}" in
        *".vst3/"*|*".clap/"*|*".lv2/"*|*"/contents/"*) continue ;;
      esac
    fi
    case "$ext" in
      dll)   printf '%s\tvst2\n' "$f" ;;
      # Native Linux .clap/.vst3 now live in these same folders: an ELF
      # .clap is a native plug-in, not a Windows bundle to bridge, and a
      # native VST3 is a directory, never a loose file here.
      vst3|clap)
        file -b "$base" 2>/dev/null | grep -q '^ELF ' && continue
        printf '%s\t%s\n' "$f" "$ext" ;;
      so)    printf '%s\tso\n' "$f" ;;
    esac
  done
  return 0
}

# Scan the wine prefixes for program folders that contain an uninstaller
# (i.e. properly installed Windows apps). Emits one line per folder.
scan_wine_programs() {
  local p d
  for p in "${WINE_PREFIXES[@]}"; do
    for d in "$p/drive_c/Program Files"/* "$p/drive_c/Program Files (x86)"/*; do
      [[ -d "$d" ]] || continue
      find "$d" -maxdepth 1 -type f \( -iname 'unins*.exe' -o -iname 'uninstall*.exe' \) \
        2>/dev/null | grep -q . || continue
      # A folder reduced to its own uninstaller is a dead category: nothing
      # left to show, only an empty row in the plugin list / uninstall tree.
      wine_program_folder_dead "$d" && continue
      printf '%s\n' "$d"
    done
  done
}

# wine_program_folder_dead <folder> — returns 0 when the folder holds
# nothing but its own uninstaller and trivial debris (unins*.exe/dat,
# *.log, desktop.ini). The uninstall flow parks the whole folder in the
# quarantine before it uninstalls, so a folder left with only those files
# can be dropped entirely instead of lingering as an empty category row.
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

# yabridge chainloader present next to a plugin file?
# The vendor/product label for a plugin file (relative to the VST root).
plugin_label() {
  local f="$1" rel
  rel="${f#$VST_ROOT/}"
  printf '%s\n' "${rel%/*}"
}

# The group (vendor folder) a plugin belongs to, without the vst/vst3/clap
# prefix, so same-source plugins cluster under one name.
plugin_group_label() {
  local f="$1" rel
  rel="$(plugin_label "$f")"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  printf '%s\n' "${rel:-/}"
}

# The plugin key (a stable id) for a plugin file. Based on the vendor/filename
# so install and uninstall agree even if the list changes.
plugin_key() {
  local f="$1" rel base
  # A hidden plugin (see toggle_vst_plugin_hidden()) is the exact same
  # tracked plugin under a renamed path -- strip the suffix first so its
  # key matches the state entry recorded when it was installed, whether or
  # not it's currently hidden.
  f="${f%.hidden}"
  # Prefer the top-level structure: vendor + filename without the extension.
  rel="${f#$VST_ROOT/}"
  # A BUNDLE keys as the bundle directory, not by what is inside it.
  #
  # "…/vst3/Serum2.vst3/PlugIn.x86_64-win/Serum2.vst3" used to key as
  # "Serum2.vst3/PlugIn.x86_64-win/Serum2", which names a path that is an
  # implementation detail of the bundle: it changes with the yabridge layout,
  # so the same plugin got a different key on a different machine and could
  # never match its own log entry. Every open offered it as an orphan again.
  # Only for bridged bundles inside VST_ROOT: a native ~/.vst3/MyPlug.vst3
  # also matches "*.vst3/*" through its parent folder and used to key as an
  # empty "native/" shared by every VST3/CLAP on the machine.
  case "$f" in
    "$VST_ROOT"/*)
      case "$rel" in
        *.vst3/*) rel="${rel%%.vst3/*}.vst3" ;;
        *.clap/*)  rel="${rel%%.clap/*}.clap" ;;
      esac
      ;;
  esac
  # Drop the leading format folder (vst/ vst3/ clap/) so "vst3/Vendor/Plugin.vst3"
  # keys consistently as "Vendor/Plugin" whether it lives in vst3 or clap.
  base="$(basename "$rel")"; base="${base%.*}"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  # NOT under the shared folder at all — a system-wide native plugin such as
  # /usr/lib/lv2/lsp-plugins.lv2. The old rel was the whole ABSOLUTE path, so
  # the key embedded "/usr/lib/lv2/…" and only matched on the machine the log
  # was written on. Key it by its bundle name, which identifies the plugin.
  #
  # The test is the PREFIX STRIP above, not "is it an absolute path": a plugin
  # in the shared folder has an absolute path too, and keying those as native
  # moved every one of them out of its vendor folder.
  case "$f" in
    "$VST_ROOT"/*) ;;
    *) printf 'native/%s\n' "$base"; return 0 ;;
  esac
  case "$rel" in
    */*) printf '%s\n' "${rel%/*}/$base" ;;
    *)   printf '%s\n' "$base" ;;
  esac
}

# ── Install ─────────────────────────────────────────────────────────────────
# Point a wine prefix's standard install locations at the shared ~/VST folders
# (the same table as link-vst-shared.sh) so an installer that writes to
# "Program Files/Common Files/VST3" (or CLAP / Steinberg/VSTPlugins) lands
# directly inside the tracked folders and is detected after the run. This must
# happen BEFORE the installer launches — the shared linking in post_install is
# too late for the new-file detection. Idempotent.
link_prefix_to_vst() {
  local prefix="$1" pair rel target link
  [[ -d "$prefix/drive_c" ]] || return 0
  local -a pairs=(
    "Program Files/Common Files/VST3:$VST_VST3"
    "Program Files (x86)/Common Files/VST3:$VST_VST3"
    "Program Files/Common Files/CLAP:$VST_CLAP"
    "Program Files (x86)/Common Files/CLAP:$VST_CLAP"
    "Program Files/Steinberg/VSTPlugins:$VST_VST2"
    "Program Files (x86)/Steinberg/VSTPlugins:$VST_VST2"
    "Program Files/VSTPlugins:$VST_VST2"
    "Program Files (x86)/VSTPlugins:$VST_VST2"
  )
  for pair in "${pairs[@]}"; do
    rel="${pair%%:*}"; target="${pair#*:}"
    link="$prefix/drive_c/$rel"
    if [[ -L $link ]] && [[ "$(readlink -f "$link")" == "$(readlink -f "$target")" ]]; then
      continue
    fi
    if [[ -d $link && ! -L $link ]]; then
      # A real folder from a previous (unlinked) install or from wine itself —
      # move its content into the shared folder instead of losing it, then link.
      warn "found a real '$rel' folder in $prefix — moving its content into $(basename "$target") and linking it to the shared folder"
      mkdir -p "$target"
      find "$link" -mindepth 1 -maxdepth 1 -exec mv -t "$target" -- {} + 2>/dev/null || true
      rm -rf "$link"
    fi
    mkdir -p "$(dirname "$link")"
    rm -f "$link"
    ln -s "$target" "$link"
    ok "linked $prefix → $rel → shared $(basename "$target")"
  done
}

# ─── Detection helpers (mtime-independent) ────────────────────────────────
# Every plugin file currently in the shared folders.

# ─── Known plugin library ───────────────────────────────────────────
# The per-plugin table lives in known-plugins.tsv next to this script, not in a
# heredoc here.  It used to be inline, which meant the one table that encodes
# everything we know about individual plugins could not be reviewed on its own,
# extended without touching a 134 KB shell file, or cited in a bug report.
# Format and column meanings are documented in that file.
APM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The table is a data file, so it has to travel with the code.  The dispatcher and
# the library are deployed side by side into ~/.local/bin, and the table was not
# -- which made every installer report known:false with no error anywhere, the
# same silent failure as the missing verbs had been.  Look next to the library
# first, then in the repository checkout.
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

# Emits one pipe-separated row per known plugin: token, prefix, runtime,
# needs32, note.  See known-plugins.tsv for the column meanings.  Tolerates a missing or unreadable file: an absent table means
# "no recommendation", never a crash in the install wizard.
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

# dll_exports_plugin_entry <file> -- does this DLL actually export a plugin
# entry point?  VST2 exports VSTPluginMain*, VST3 GetPluginFactory, AAX
# GetEffectProcessorFactory.  A size threshold cannot tell a plugin from a
# dependency: sonible_onnxruntime_v1-15-1.dll is 6.1 MB, well over any cut-off,
# and it is a *runtime dependency* -- the smartEQ4 install registered it as a
# plugin, which is why a fix was offered against it and why no smartEQ4 ever
# appeared.  Reading the PE export table is decisive instead of a guess.  If
# objdump is unavailable we answer "assume plugin" so a missing tool can never
# hide a real plugin; it just reverts to the old behaviour.
# is_redistributable_runtime <basename> — true for a C/C++ runtime DLL.
#
# These are shared by everything on the machine and are resolved by Windows
# itself; copying one into a plugin folder changes nothing and clutters the
# list. A suite's own companion module (Meter Tap, a vendor's shared engine) is
# NOT one of these: the plugin looks for it next to itself.
# link_suite_support used to mirror every Cores/Presets directory found in
# the prefix into the plugin's vendor folder by PREFIX-relative path. That put
# them at <vendor>/drive_c/ProgramData/... — a path no plugin reads — and it
# did it for every vendor in the prefix, so Plugin Alliance received Arturia's
# Presets. Vendor support data is link-vst-shared.sh's job (it links the real
# path into every prefix); this only removes what the old mirror left behind.
#
# The signature is exact on purpose: a drive_c tree holding nothing but
# symlinks into a wine prefix. Anything else may be a real bundle.
apm_clean_stray_suite_links() {
  local root d l t links foreign n=0
  for root in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r -d '' d; do
      links=0 foreign=0
      while IFS= read -r -d '' l; do
        links=$((links + 1))
        t="$(readlink -f "$l" 2>/dev/null || true)"
        case "$t" in "$HOME"/.wine*/*) ;; *) foreign=1 ;; esac
      done < <(find "$d" -type l -print0 2>/dev/null)
      ((links)) || continue
      ((foreign)) && continue
      [[ -z $(find "$d" -type f -print -quit 2>/dev/null) ]] || continue
      rm -rf -- "$d" && { ok "stray support link removed: ${d#"$VST_ROOT"/}"; n=$((n + 1)); }
    done < <(find "$root" -mindepth 2 -maxdepth 2 -type d -name drive_c -print0 2>/dev/null)
  done
  return 0
}

# Windows Explorer metadata, not plugin data: an installer (or a Wine Explorer
# visit) leaves desktop.ini + PlugIn.ico in the vendor folder. They do nothing
# for a DAW and show up as clutter in the plugin store.
apm_clean_shared_leftovers() {
  local root f
  for root in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r -d '' f; do
      rm -f -- "$f" && ok "Windows folder metadata removed: ${f#"$VST_ROOT"/}"
    done < <(find "$root" -mindepth 2 -maxdepth 2 -type f \
      \( -iname 'desktop.ini' -o -iname 'PlugIn.ico' \) -print0 2>/dev/null)
  done
  apm_clean_stray_suite_links
  return 0
}

# The legacy ~/VST root is no longer the default: an empty skeleton there
# (vst/, vst3/, clap/ with no plugin files) is what older runs created. Remove
# it so nothing keeps pointing at a folder the user does not want. A legacy root
# that still holds real plugins is left alone.
apm_clean_empty_legacy_vst_root() {
  local root="$HOME/VST"
  [[ -d $root ]] || return 0
  if find "$root" -mindepth 1 \( -type f -o -type l \) -print -quit 2>/dev/null | grep -q .; then
    return 0
  fi
  find "$root" -depth -type d -empty -delete 2>/dev/null || true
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

# known_plugin_record <installer-path> -> "token|prefix|runtime|needs32|fixes|recommended|note"
# First hit wins, so the file's ordering is the matching order.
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

# known_plugin_field <record> <n> -- column n (1-based) of a record.
#
# The records are PIPE-separated (see the format note in known-plugins.tsv),
# so `cut -fN` was wrong: cut splits on TAB, and a record has no tab, so every
# call returned the WHOLE line. That is not a cosmetic mistake -- it made
# recommended_runtime_for() answer the entire record instead of "ableton",
# known_plugin_needs32() answer the record instead of yes/no/unknown, and
# recommended_prefix_for() answer a record where a prefix path belongs. The
# visible symptom was a category list that knew crispy but not sonible: those
# lookups all fed on this.
known_plugin_field() {
  local rec="$1" n="$2"
  [[ -n $rec && -n $n ]] || return 1
  printf '%s' "$rec" | awk -F'|' -v n="$n" '{ print $n; exit }'
}

# The wine runtime a known plugin's editor needs, or empty when not established.
recommended_runtime_for() {
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  known_plugin_field "$rec" 3
}

# Does the known plugin need a 32-bit bridge?  yes|no|unknown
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
  # ".wine-vst" is relative to $HOME and its leading dot is part of the name.
  # Stripping it ("${pfx#.}") silently produced ~/wine-vst, a different
  # directory that no plugin would ever be installed into.
  case "$pfx" in
    /*) printf '%s\n' "$pfx" ;;
    *)  printf '%s/%s\n' "$HOME" "$pfx" ;;
  esac
}

# is_known_plugin <installer> — the "recommended" marker wording.
is_known_plugin() {
  recommended_prefix_for "$1" >/dev/null 2>&1 && return 0
  is_sonible_installer "$1" && return 0
  return 1
}

list_shared_plugin_files() {
  # Same filtering as scan_plugins(): a runtime dependency DLL dropped next to a
  # plugin (sonible_onnxruntime_v1-15-1.dll) is not a plugin, and listing it
  # made the health report claim smartEQ4's own runtime was a broken install.
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    is_runtime_dep_dll "$f" && continue
    printf '%s\n' "$f"
  done < <(find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
    -printf '%p\n' 2>/dev/null | sort)
}

# Every plugin-like file inside the prefix (used to recover plugins an
# installer dropped into a private folder instead of the shared VST dirs).
#
# A vendor whose data lives on another drive usually leaves a symlinked
# PROGRAMDATA/VENDOR directory behind. A plain `find` never enters it, so the
# plugin it holds looked absent and the install was reported as having produced
# no file. The standard data roots are followed ONE level: that reaches
# ProgramData/Arturia -> external disk without turning the walk into a
# whole-filesystem scan through any link an installer happened to drop.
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
        # Never walk a link back to / or to the prefix root through a vendor
        # symlink: one bad link would turn an install check into a full-disk
        # scan. A real vendor root is shallow.
        [[ -n $target && $target != / && $target != "$prefix/drive_c" ]] || continue
        find -L "$link" -maxdepth 12 -type f \
          \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
          -printf '%p\n' 2>/dev/null
      done < <(find "$base" -mindepth 1 -maxdepth 1 -type l -print0 2>/dev/null)
    done
  } | sort -u
}

# The top-level directories a Windows installer can create for vendor data.
# Snapshotting them before/after an install is what lets a NEW vendor be
# recognised without naming it here: "ProgramData/<Vendor>" is the pattern.
apm_vendor_roots_snapshot() {
  local prefix="$1" base
  [[ -d $prefix/drive_c ]] || return 0
  for base in "ProgramData" "Program Files" "Program Files (x86)"; do
    [[ -d "$prefix/drive_c/$base" ]] || continue
    find "$prefix/drive_c/$base" -mindepth 1 -maxdepth 1 \
      -printf "$base/%f\n" 2>/dev/null
  done | sort -u
}

apm_vendor_root_ignored() {
  case "$1" in
    ProgramData/Microsoft|ProgramData/Temp|ProgramData/Packages) return 0 ;;
    ProgramData/Package\ Cache) return 0 ;;
    "Program Files/Common Files"|"Program Files (x86)/Common Files") return 0 ;;
    "Program Files/Windows NT"|"Program Files (x86)/Windows NT") return 0 ;;
    "Program Files/Windows Media Player"|"Program Files (x86)/Windows Media Player") return 0 ;;
  esac
  return 1
}

# The top-level vendor roots that are already redirects to another drive. A
# user who pre-created C:\ProgramData\<Vendor> -> external before running the
# installer must still get it shared: that link is the whole point, and waiting
# for it to be "new" would miss it.
apm_vendor_symlink_roots() {
  local prefix="$1" base
  [[ -d $prefix/drive_c ]] || return 0
  for base in "ProgramData" "Program Files" "Program Files (x86)"; do
    [[ -d "$prefix/drive_c/$base" ]] || continue
    find "$prefix/drive_c/$base" -mindepth 1 -maxdepth 1 -type l \
      -printf "$base/%f\n" 2>/dev/null
  done | sort -u
}

# Installers write .lnk / .desktop shortcuts into the Wine user's Desktop
# (which Wine maps to ~/ here) and into the Start Menu (all-users ProgramData
# and per-user AppData — "Uninstall X.lnk", "Manual.lnk", the standalone app).
# The manager owns its own menu entries and does not need a second, unmanaged
# launcher per plugin. Snapshot before/after so only files THIS install created
# are removed.
apm_shortcuts_snapshot() {
  local prefix="$1" d
  {
    for d in "$prefix"/drive_c/users/*/Desktop "$HOME/Desktop"; do
      [[ -d $d ]] || continue
      find -L "$d" -maxdepth 1 -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
    # Start Menu shortcuts sit in vendor subfolders (Programs/<Vendor>/), hence
    # the recursive find (no maxdepth).
    for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
             "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
      [[ -d $d ]] || continue
      find -L "$d" -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
    # ONE sort for the whole output: comm in the removal needs a globally
    # sorted list, and two per-loop sorts made it see pre-existing files as
    # new (and delete them).
  } | sort -u
}

# $1 = prefix, $2/$3 = before/after snapshots (strings, not temp files —
# nothing to clean up on the error paths that way).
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
  # A vendor Start Menu folder emptied by the removal is litter, not a menu.
  # Real directories only (no -L: a symlinked/shared folder is never touched),
  # and -mindepth 2 so the standard Start Menu/Programs skeleton survives even
  # when a sweep empties it.
  for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
           "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
    [[ -d $d ]] || continue
    find "$d" -mindepth 2 -type d -empty -delete 2>/dev/null || true
  done
}

apm_vendor_data_known() {
  local rel="$1"
  [[ -f $APM_VENDOR_DATA_FILE ]] || return 1
  grep -Fqx -- "$rel" "$APM_VENDOR_DATA_FILE"
}

apm_record_vendor_data() {
  local rel="$1"
  apm_vendor_data_known "$rel" && return 0
  mkdir -p "$(dirname "$APM_VENDOR_DATA_FILE")" 2>/dev/null || true
  printf '%s\n' "$rel" >> "$APM_VENDOR_DATA_FILE"
  ok "vendor data recorded for sharing: $rel"
}

apm_vendor_registry_known() {
  local entry="$1"
  [[ -f $APM_VENDOR_REGISTRY_FILE ]] || return 1
  grep -Fqx -- "$entry" "$APM_VENDOR_REGISTRY_FILE"
}

apm_record_vendor_registry() {
  local label="$1" key="$2" entry
  entry="$label|$key"
  apm_vendor_registry_known "$entry" && return 0
  mkdir -p "$(dirname "$APM_VENDOR_REGISTRY_FILE")" 2>/dev/null || true
  printf '%s\n' "$entry" >> "$APM_VENDOR_REGISTRY_FILE"
}

# apm_registry_has_root <prefix> <HKLM|HKCU> <Software\Vendor> — does the
# prefix already carry any section under that root?
apm_registry_has_root() {
  local prefix="$1" hive="$2" path="$3" file want
  file="$prefix/system.reg"
  [[ $hive == HKCU ]] && file="$prefix/user.reg"
  [[ -f $file ]] || return 1
  want="[${path//\\/\\\\}"
  grep -Fqi -- "$want" "$file"
}

# apm_record_vendor_state <prefix> <before-file> <after-file>
#
# The new top-level vendor directories from an install become shared data;
# each vendor name is also checked for a matching registry root, because that
# is where vendors like Arturia store the path their plugin actually reads.
apm_record_vendor_state() {
  local prefix="$1" before="$2" after="$3" rel name
  local -a names=()
  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    apm_vendor_root_ignored "$rel" && continue
    [[ -d "$prefix/drive_c/$rel" ]] || continue
    apm_record_vendor_data "$rel"
    name="${rel##*/}"
    names+=("$name")
  done < <(comm -13 "$before" "$after" 2>/dev/null)
  # A vendor root that was pre-created as a symlink to another drive is
  # already a record worth sharing, even though it is not new this run.
  while IFS= read -r rel; do
    [[ -n $rel ]] || continue
    apm_vendor_root_ignored "$rel" && continue
    [[ -d "$prefix/drive_c/$rel" ]] || continue
    apm_record_vendor_data "$rel"
    name="${rel##*/}"
    names+=("$name")
  done < <(apm_vendor_symlink_roots "$prefix")
  ((${#names[@]})) || return 0
  local key path hive
  for name in "${names[@]}"; do
    for hive in HKLM HKCU; do
      path="Software\\$name"
      apm_registry_has_root "$prefix" "$hive" "$path" || continue
      apm_record_vendor_registry "$name" "$hive\\$path"
    done
  done
}

# ── Redundant wine drive letters ────────────────────────────────────────────
#
# Wine keeps one X: symlink per mount and an X:: symlink per block device, and
# neither is removed when a disk is unplugged or a partition is recreated. An
# installer then offers D:, H: and K: for the SAME disk, plus blank E:/F:/M:
# entries that are raw devices with no drive letter at all. The duplicates are
# harmless in principle, but they confuse every file chooser and make a stored
# D:\ path depend on which prefix and which boot happened to create it.
#
# The cleanup only touches dosdevices symlinks. A letter that any registry
# value or the manager's own state still references is kept, and c:/z: are
# never candidates. Every removal is logged, so a surprising result can be
# read back rather than guessed at.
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
    # Require a PATH (X:\), not a time format such as "h:mm tt": a bare
    # "letter:" match kept H: forever because user.reg stores sShortTime="h:mm".
    grep -qiE "(^|[^[:alnum:]])${letter}:\\\\" "$f" 2>/dev/null && return 0
  done
  return 1
}

# apm_drive_alias_rows <prefix> — one "path|reason" line per symlink the
# cleanup would remove. Empty when the prefix is already tidy.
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
      # A letter an installed app still references is the one that MUST
      # survive: that is usually the one the vendor installer chose (Arturia
      # stores K:\). Keeping D: because its raw device is present left two
      # Crucial X9 entries in the chooser forever.
      apm_letter_referenced "$prefix" "$l" && rank=0
      if (( rank < best )) || { (( rank == best )) && [[ $l < $keeper ]]; }; then
        best=$rank; keeper=$l
      fi
    done
    for l in "${letters[@]}"; do
      [[ $l == "$keeper" ]] && continue
      # An installed app may have stored H:\... in its registry. Removing that
      # letter would turn a cosmetic duplicate into a broken install.
      apm_letter_referenced "$prefix" "$l" && continue
      remove["$dd/$l:"]="duplicate of ${keeper^^}:"
      [[ -L "$dd/$l::" ]] && remove["$dd/$l::"]="duplicate of ${keeper^^}:"
    done
  done
  # Raw-only X:: links are NOT touched. Wine recreates one for every block
  # device on each start (verified: after removing d::/f::, a single
  # `wine reg query` brought them back), so they are not a stale alias and
  # they are not the duplicate Crucial letters either. Counting them made the
  # dialog offer a cleanup that could never converge.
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

# A prefix is BLOCKED for cleanup only while something other than wineserver
# itself is using it. An idle wineserver is left behind by every installer and
# used to make cleanup report "already clean" while the pending symlinks were
# in the skipped prefix — the confusing two-run behaviour.
apm_prefix_clients() {
  local prefix="$1" pid comm envfile
  # One grep across all environ files, not a shell loop per PID: the old loop
  # cost ~1.3 s per call and status-json calls this for every prefix.
  while IFS= read -r envfile; do
    [[ -n $envfile ]] || continue
    pid="${envfile#/proc/}"; pid="${pid%/environ}"
    [[ $pid == "$$" ]] && continue
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
    # Wine itself keeps these alive for every running prefix. They are not a
    # user-facing client and must not make the cleanup report "close it first"
    # forever.
    case "${comm,,}" in
      wineserver|services.exe|winedevice.exe|plugplay.exe|svchost.exe|rpcss.exe|explorer.exe|conhost.exe|wineboot.exe) continue ;;
    esac
    printf '%s\n' "$pid"
  done < <(grep -laF "WINEPREFIX=$prefix" /proc/[0-9]*/environ 2>/dev/null)
}

apm_prefix_blocked() { [[ -n "$(apm_prefix_clients "$1")" ]]; }

# An idle wineserver is safe to stop: it serves no window and no installer.
# Returns 0 when the prefix is now free (or was already), 1 when clients keep
# it busy.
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

# apm_prune_drive_aliases <prefix> [apply] — count or remove the rows above.
# Busy prefixes are left alone: a wineserver owns the mapping until it exits.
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
  for pf in "${WINE_PREFIXES[@]:-}"; do
    [[ -d "$pf/dosdevices" ]] || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done
  printf '%s\n' "$total"
}

# Pending rows that the cleanup can act on NOW (idle wineservers are
# releasable, so they do not count as blocked).
apm_drive_aliases_blocked_total() {
  local pf n total=0
  for pf in "${WINE_PREFIXES[@]:-}"; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done
  printf '%s\n' "$total"
}

apm_drive_aliases_blocked_names() {
  local pf n out=""
  for pf in "${WINE_PREFIXES[@]:-}"; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    (( n > 0 )) || continue
    out="${out}${out:+, }$(basename "$pf")"
  done
  printf '%s\n' "$out"
}

# JSON report for the TUI's manual cleanup action.
apm_cleanup_drive_aliases_json() {
  local pf p reason n=0 pending removed="" skipped="" fragment target
  for pf in "${WINE_PREFIXES[@]:-}"; do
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
  done
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$n" "$skipped"
}

# Empty the temp folders wine and installers fill in every prefix APM knows.
# The folders themselves stay; a prefix with real clients is skipped because an
# installer may be reading its own temp right now. An idle wineserver is released
# first, like the drive-letter cleanup.
apm_temp_cleanup_log() { printf '%s/prefix-temp-cleanup.log' "$APM_CONFIG_DIR"; }
apm_cleanup_prefix_temps_json() {
  local pf d u p count total=0 removed="" skipped="" fragment
  for pf in "${WINE_PREFIXES[@]:-}"; do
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
  done
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$total" "$skipped"
}

# is_manager_installer <path> — an installer whose payload is a MANAGER app, not
# a plugin.
#
# Kilohearts ships one installer that installs a desktop manager, and the
# plugins come later, from inside that manager, into the same shared folder.
# Running the normal install path on it is wrong twice over: the installer
# copies no plugin, so the "did it install anything" check fails, and the
# plugins it does eventually produce would arrive with nobody watching to
# register them.
#
# So it is recognised, installed as an app, registered in the menu, and left
# with the adoption sweep running while it is open.
is_manager_installer() {
  local f="${1,,}"
  case "$f" in
    *kilohearts*|*kilo*hearts*|*collectivemusic*)
      return 0 ;;
  esac
  return 1
}

# is_sonible_installer() — strong Sonible / "smart chain" / SmartEQ detection.
# is_manager_exe <path> — a registered executable that is a plugin MANAGER.
#
# Managers are excluded from the Omarchy menu toggle for a reason that is not
# cosmetic: launching one from there drops the watcher that registers the
# plugins it installs. It is remembered in the log rather than worked out from
# the file, because the manager was recognised at INSTALL time by the installer
# that brought it, and that is not something the executable's name can say.
# state_mark_manager <stem> — remember that a registered executable is a
# manager, so it can be listed apart from the toggleable ones. Kept in the log
# because the manager was recognised at INSTALL time by the installer that
# brought it, and nothing about the file says so afterwards.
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

# A manager that installs plugins from INSIDE its own window: launching it
# detached leaves its output untracked. Kilohearts is remembered in the log at
# install time; Mercurial Tones Hub arrives as a plain MSI, so name it here.
is_plugin_manager_exe(){
  is_manager_exe "${1:-}" && return 0
  # Match the BASENAME: an uninstaller sitting in the manager's folder is not
  # the manager, and launching it must not leave a watcher behind.
  local low="${1##*/}"; low="${low,,}"
  case "$low" in
    *mercurial*|*software*center*|*kilohearts*|*collectivemusic*) return 0 ;;
  esac
  return 1
}

# WebView2 apps (Mercurial Tones Hub) look for the Evergreen runtime in their
# own wine prefix, and a plugin MSI never installs it. Reuse a runtime another
# prefix already has: link its version folder here and point the loader at it
# with its documented folder override for this launch. No download, no registry
# import, and nothing changes for apps that do not need WebView2.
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

# installer_uses_isskin <file> — the Inno Setup builds that embed the ISSKIN
# skin (ISSKINU.DLL) before their wizard. ISSKINU.DLL links against the Visual
# C++ 6 / MFC42 runtime, which Wine does not ship: without it the installer dies
# with "Cannot import dll: … ISSKINU.DLL" before drawing anything. The DLL is
# part of the installer's own payload; what it lacks is MFC42, so the fix is the
# runtime, not a copied DLL. The string is plain in the installer, so a binary
# scan finds it before the wizard runs; sonible installers are also recognised
# by name because their build compresses it.
installer_uses_isskin() {
  local f="$1"
  [[ -f $f ]] || return 1
  grep -a -i -q -m1 'isskin' -- "$f" 2>/dev/null
}

needs_isskin_runtime() {
  is_sonible_installer "$1" && return 0
  installer_uses_isskin "$1"
}

# Idempotent: install the MFC42 runtime (mfc42.dll/mfc42u.dll) into a prefix
# when missing. winetricks caches the download; safe to call every time.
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

# match_installed_plugin <installer-path> — when an installer produced NO new
# file because the plugin is ALREADY installed (a reinstall/update, or files
# written with archive timestamps that pre-date the run), match the installer
# to existing plugin files by name tokens so the run still counts as success.
# Tokens come from the installer filename and its parent folder, minus generic
# installer words and pure numbers (e.g. "Install_Xfer_Serum2_2.0.16.exe" in
# ".../Serum 2/WIN/" -> "serum2" / "serum").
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
  # Longest tokens first: a more specific match wins.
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
  # Keep only hits matching the MOST specific token length.
  for f in "${hits[@]:-}"; do
    [[ -n $f ]] || continue
    low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    for tok in "${sorted[@]}"; do
      [[ ${#tok} == "$best" ]] || continue
      [[ $low == *"$tok"* ]] && { printf '%s\n' "$f"; break; }
    done
  done | sort -u
}

# fix_sonible_runtime_deps <prefix> — Sonible plugins (smartEQ4 …) import
# `sonible_onnxruntime_v1-15-1.dll`, which their installer drops into the
# PREFIX system32. yabridge hosts load the plugin from the SHARED folder and
# may run under a DIFFERENT wine prefix (the DAW's own, shown as
# "wine prefix: <default>"), where that runtime is missing → import_dll not
# found → the yabridge host dies hard and the DAW (Bitwig, REAPER…) crashes
# at startup. Fix: copy the sonible runtime NEXT TO every installed sonible
# plugin (its Contents/x86_64-win bundle dir for VST3 bundles, the plugin
# folder otherwise) so Windows' LoadLibrary finds it in the module's own
# directory whatever prefix loads it. Idempotent.
fix_sonible_runtime_deps() {
  # Overload semantics: $1 = the SOURCE prefix. The runtime is ALSO written
  # into EVERY other known wine prefix's system32 (the DAWs may load the
  # plugin under the DEFAULT ~/.wine or under Ableton's), because Windows'
  # LoadLibrary looks in the .exe dir + System32 of the ACTIVE prefix — not
  # in the plugin's own folder.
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
  # And into every OTHER wine prefix's system32 (the active one when the
  # DAW loads the bridge). Covers ~/.wine (the DAWs' default), ~/.wine-ableton…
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

# ── Wine runtime selection for wine plugin hosting (v2) ───────────────────
# Two wine runtimes exist (both work for plain plugins; ONLY the ableton
# wine-d2d1-nspa runtime implements Windows DirectComposition — serum-style
# VST3 editors crash under the stock staging build):
#   system  → /usr/bin/wine (wine-staging; recommended for INSTALLERS that
#             expect a stock wine? no — both fine; default = ableton now)
#   ableton → ~/.local/opt/wine-d2d1-nspa-11.13/bin/wine (RECOMMENDED:
#             complete DComp + NSPA patches; the runtime Ableton itself uses)
# State: ~/.config/audio-plugin-manager/wine-runtime ("system"|"ableton").
# Recommendation is shown in the picker; the installed tests (PLUGIN-TESTS.md)
# carry it too.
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

# The wine command for THIS runtime (used by install_plugin and friends).
apm_wine() {
  local rt bin
  rt="$(apm_wine_runtime)"
  if [[ $rt == ableton ]]; then
    bin="${HOME}/.local/opt/wine-d2d1-nspa-11.13/bin"
    [[ -x $bin/wine ]] && { printf '%s\n' "$bin/wine"; return 0; }
  fi
  printf '%s\n' "wine"
}

# install_manager_app <installer> <prefix> — install a manager, register it in
# the menu, and report what the caller should do next.
#
# The plugins do not arrive from the installer; they arrive from INSIDE the
# manager while it is open. So this installs the app, puts a menu entry on it,
# and returns the manager's own executable so the caller can offer to open it
# with the adoption sweep watching the folder.
# Manager apps that install plugins by DOWNLOADING an .exe/.msi and running it
# themselves leave those plugins outside the log. While such a manager is open,
# watch the downloads folder: once a new installer stops growing, move it out
# of the manager's reach and run it through install_plugin — the exact path
# "Install a plugin from file" uses — so the files land in the shared folders
# and are registered. Existing files are seeded, so nothing is run twice.
# shortcut: a one-second stable-size window; a manager firing its installer
# inside that second still runs it, and the close sweep adopts what it wrote.
declare -gA _apm_seen_installers=() _apm_installer_sizes=()
# Everything already on disk when the manager opens is marked 2 (ignore for
# good); a file first seen during the session is 1 and needs one stable tick.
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
    # A file still being downloaded is not safe to run yet.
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

# watch_for_plugins <manager-exe> <prefix> — run the manager and adopt whatever
# it drops into the shared folder while it is open.
#
# This is what makes the two-step install work end to end: the installer only
# brings the manager, and the plugins appear one at a time from inside it, each
# written straight into the shared folder. Without a sweep running they are all
# untracked on the next launch, which is the complaint that started this.
#
# The sweep is a plain loop on the same principle as adopt-plugins: it is
# non-destructive, idempotent, and a plugin already registered is skipped.
watch_for_plugins(){
  local exe="$1" prefix="$2" _p_secs=2 pid before after shortcuts_before shortcuts_after
  # A WebView2 manager cannot find its runtime in a prefix that only got a
  # plugin MSI. Set it up BEFORE the launch so the window actually opens.
  apm_ensure_webview2 "$prefix" "$exe"
  # Snapshot what is already tracked, so what the manager ADDS can be named.
  before="$(plugin_group_rows 2>/dev/null | cut -f9 | sort -u)"
  # Same shortcut snapshot as install_plugin: installing from inside a manager
  # window can drop Desktop / Start Menu .lnk too.
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_seed_manager_installers
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  WINEPREFIX="$prefix" "$(apm_wine)" "$exe" &
  pid=$!
  # Follow the whole process tree, and wait on THAT — not on a name, which
  # matched the waiting loop's own command line and hung after the window had
  # gone.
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
  # ONE sweep, at the end.
  #
  # Not a loop while it is open: an install from a GUI manager writes files
  # across seconds, and reading the folder mid-write can register a half-written
  # bundle. Waiting until the app is closed means every file it produced is
  # complete, and the folder is not being touched by anything.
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

# adopt_plugins_silent is adopt-plugins' body with no output, for the watcher.
# $1 = the prefix the manager ran in (optional; default prefix otherwise).
adopt_plugins_silent(){
  local -a out=()
  mapfile -t out < <(adopt_plugin_rows "${1:-}")
  ((${#out[@]})) || return 0
  printf '%s\n' "${out[@]}"
  # Registration alone leaves the native host with no chainloader to load.
  apm_yabridge_sync
  return 0
}

# adopt_plugin_rows emits one line per plugin newly registered.
# $1 = prefix to attribute wine plugins to (optional).
adopt_plugin_rows(){
  local pfx_override="${1:-}"
  local _f key pfx first variants k
  local -A known=()
  local -a pending=() names=()
  local _tmp="${TMPDIR:-/tmp}/apm-adopt.$$"
  plugin_group_rows > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; return 0; }

  # ONE state read for all keys and ONE prefix lookup, not one of each per
  # plugin: default_prefix() itself scans the log for an owning prefix, so the
  # old loop was O(plugins²) jq calls.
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
      # Native plugins are keyed "native/<label>" by plugin_group_rows; using
      # plugin_key() here files LV2 as "lv2/<label>" and the row stays untracked
      # forever (the same mismatch add-orphan documented).
      k="$(plugin_group_key_for "$_f" "$bare")"
      pending+=("$(printf '%s\t%s\t%s' "$k" "$rowpfx" "$bare")")
    done <<< "$(printf '%s' "$variants" | tr ';' '\n')"
    names+=("${first##*/}")
  done < "$_tmp"
  rm -f "$_tmp"

  # One write, not one mv+jq suite per plugin.
  if ((${#pending[@]})); then state_register_batch "${pending[@]}"; fi
  for k in "${names[@]}"; do ok "registered from the manager: $k"; done
  return 0
}

# is_wine_version_mismatch <wine output> — the client/server build disagreement.
#
# Recognised by its own text so it can be told apart from an installer that ran
# and failed on its own terms, which is a different problem with a different
# answer.
is_wine_version_mismatch(){
  [[ "$1" == *"version mismatch"* ]] && return 0
  return 1
}

# other_wine_runtime — the wine build this one is not.
#
# The default runtime is whatever Settings says; the other is the one available
# beside it. It is a PATH lookup rather than a fixed path so it follows the
# machine instead of a layout.
other_wine_runtime(){
  local here other
  here="$(apm_wine)"
  other="$(command -v wine 2>/dev/null || true)"
  [[ -n $other && $other != "$here" ]] && { printf '%s\n' "$other"; return 0; }
  # Nothing else on PATH: try the ableton runtime by hand.
  local alt="$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine"
  [[ -x $alt && $alt != "$here" ]] && { printf '%s\n' "$alt"; return 0; }
  printf '%s\n' "$here"
}

# fingerprint_of <file> — "mtime:size:md5": the cheap "did this change?" triple.
#
# md5 is enough here and not a security claim: the only question is whether the
# bytes an installer left differ from the bytes it found.
fingerprint_of(){
  local f="$1"
  printf '%s:%s:%s' "$(stat -c '%Y:%s' -- "$f" 2>/dev/null || echo 0)" \
    "$(md5sum -- "$f" 2>/dev/null | cut -d' ' -f1)"
}


# Wine/Inno Setup maps a blank window titled exactly "Setup" next to the real
# "Setup - <product>" wizard. It is the immovable black rectangle that sits in
# a corner for the whole install; Hyprland window rules cannot catch it because
# the title is set after the window maps. This watcher polls the one session it
# runs in, and moves ONLY a "Setup" window whose class also owns a titled
# "Setup - ..." sibling — so an installer whose actual wizard is titled
# "Setup" is never hidden.
apm_installer_bg_watch_start(){
  # Small standalone polling helper: the title of the blank "Setup" window is
  # set after the window maps, so a Hyprland window rule cannot catch it. The
  # helper moves only a "Setup" window that has a "Setup - ..." / language
  # dialog sibling; the real wizard is never hidden.
  local helper="$HOME/.local/bin/mosquito-wine-installer-bg"
  [[ -x $helper ]] || return 0
  # The helper runs UNTIL this file exists, so start with a path that is not
  # created yet. `mktemp` creates it, and the old code passed that file
  # straight in: the helper's first check saw the stop file and exited before
  # ever looking at a window. That is why the black Setup window came back.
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

  # Copy it into the prefix BEFORE launching it.
  #
  # The picked file lives in ~/Downloads, which the user is free to move, rename
  # or empty while the manager is open — and a self-updating manager rewrites
  # itself in place, so the file that was launched and the file on disk stop
  # being the same thing. A copy taken first is stable for the whole session and
  # is what the manager is tracked as afterwards, so reopening it later works
  # even if the original is gone.
  local src="$file" base="${file##*/}" stem dst_dir dst vendor
  stem="$(basename "$base" .exe)"
  # The vendor is the name without its role suffix — "Kilohearts Installer"
  # belongs under ProgramData/Kilohearts, not a folder of its own called
  # "Kilohearts Installer". When the prefix already has that folder, that is
  # where the app keeps itself and the copy belongs there too.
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

  # Same ISSKIN/MFC42 pre-flight as install_plugin: a manager installer is
  # still an Inno Setup build and can die before its window on the same DLL.
  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$prefix"
  fi

  # Same before/after shortcut snapshot as install_plugin: a manager installer
  # writes Desktop / Start Menu .lnk of its own (and so may the plugins the
  # user installs from its window before closing it).
  local shortcuts_before shortcuts_after
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"

  msg "Wait for it to open, install what you want, then close it. Nothing is touched before that."
  # Wait for the WINDOW, not for the exit code.
  #
  # A GUI installer exits non-zero as a matter of course — it returns whatever
  # its own framework hands back — so reading the status reported Kilohearts as
  # a failed install while it had in fact run. The process is followed and
  # waited on, and its exit code is not consulted: what the user closing the
  # window means is that it is DONE.
  local -a _pids=()
  apm_installer_bg_watch_start
  WINEPREFIX="$prefix" "$(apm_wine)" "$file" &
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
  # For Kilohearts the installer IS the manager, so the thing being watched is
  # the very file that was launched — not anything discovered afterwards.
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  # Wait on the processes we actually started, never on a NAME.
  #
  # `pgrep -f <name>` matches the waiting loop's own command line — it contains
  # the installer's basename — so the loop waited for itself and the whole thing
  # hung after the window had long gone. The wine process tree is followed with
  # the pids already collected, plus one re-scan for a wineserver that outlived
  # its client, and only those are waited on.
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
  # A manager installs its plugins from INSIDE its own window: there is no
  # installer payload to diff, and nothing was watching the folder. Whatever it
  # wrote is untracked at this point, so register it now that it is closed (the
  # files are complete and the app is not touching them any more).
  adopt_plugins_silent "$prefix" || true
  # The manager's own exe is whatever the installer just wrote that is not a
  # plugin and not an uninstaller.
  exe=""
  # NEW files, not RECENT ones.
  #
  # `-newermt '-10 minutes'` is the wrong filter and it is the reason Kilohearts
  # was reported as "installed but its executable was not found": an installer
  # that lays down files with the archive's own timestamps writes nothing recent,
  # which is the same trap that made Serum 2 look like it had installed nothing.
  # Diffing the file list before and after asks the question that is actually
  # being asked.
  local _before_exes _after_exes
  _before_exes="$(mktemp)"; _after_exes="$(mktemp)"
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_before_exes"
  # (the snapshot is taken in install_manager_app's caller; if it is absent,
  # fall back to a full listing so the app is still found)
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_after_exes"
  local _cand_all="$_after_exes"
  if [[ -f "${_prefix_before_exes:-}" ]]; then
    _cand_all="$(comm -13 "$_prefix_before_exes" "$_after_exes")"
  fi
  # Kilohearts' installer IS the manager.
  #
  # There is nothing else to find: it installs plugins from its own window and
  # leaves itself in ProgramData, so a before/after diff is empty by design —
  # which is why it kept being reported as "installed but its executable was
  # not found". The file to watch is the one the user launched, and it is
  # tracked under its ProgramData copy so it can be reopened later.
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
    # A manager's own name beats anything else: a manager writes helpers of its
    # own, and the first alphabetically is not always the one to launch.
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
  # NO menu entry. The manager is only ever opened THROUGH the plugin manager —
  # that is what keeps the adoption sweep attached to it — so a standalone
  # Omarchy entry would be a way to launch it that silently skips that. It is
  # listed under "Launch a standalone executable" instead.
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

# hypr-kinetic-scroll turns a scroll into synthetic momentum frames. Wine's
# installers and their file choosers create/destroy windows rapidly while the
# pointer is over them, and the momentum frames then land on a window that no
# longer exists — the observed crash when scrolling a Wine file chooser. The
# plugin has no wildcard class rule for arbitrary <installer>.exe windows, so
# suspend its default DURING the installer and restore it on exit. Only the
# plugin's default rule is touched; the user's own per-app rules stay.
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
  local file="$1" wine_prefix="${2:-$(default_prefix)}" f dst base
  # An MSI can launch its own app at the end ("Launch the hub" checked). That
  # child inherits THIS process environment, so the WebView2 override has to be
  # set before wine starts — doing it only when the app is opened from the menu
  # is too late for a launch triggered by the installer itself.
  apm_ensure_webview2 "$wine_prefix" "$file"

  # A manager installer takes its own path: it copies no plugin, so the
  # new-file check below would report it as a failure, and the plugins arrive
  # later from inside the app with nobody watching the folder for them.
  if is_manager_installer "$file"; then
    link_prefix_to_vst "$wine_prefix"
    # What the prefix holds BEFORE the installer runs, so what it brings can be
    # told from what was already there. Recorded here because this is the only
    # point where "before" is still true.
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

  # Wine's drive letters are re-discovered from the mounted devices every time
  # a wineserver starts, so "cleaning" them just before an installer only
  # removes the letter the installer media is on and lets Wine recreate it.
  # The cleanup is a manual action (TUI), never part of an install.

  # The prefix must point at the shared folders BEFORE the installer runs,
  # otherwise the new files land inside the prefix and detection misses them.
  link_prefix_to_vst "$wine_prefix"

  # mtime-INDEPENDENT detection: snapshot the FILE LISTS (shared folders + the
  # whole prefix) before the installer runs, then diff the sets after. Using
  # `find -newer <stamp>` missed installers that write files with an OLD mtime
  # (archive timestamps) — exactly the Serum 2 "No new VST file detected" case.
  local before after before_pfx after_pfx before_state="" vendor_before vendor_after shortcuts_before shortcuts_after
  before="$(mktemp)"; after="$(mktemp)"
  before_pfx="$(mktemp)"; after_pfx="$(mktemp)"
  vendor_before="$(mktemp)"; vendor_after="$(mktemp)"
  list_shared_plugin_files > "$before" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$before_pfx" 2>/dev/null || true
  apm_vendor_roots_snapshot "$wine_prefix" > "$vendor_before" 2>/dev/null || true
  shortcuts_before="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"

  # ── PRE-INSTALLATION PATCH (automatic, no prompt) ─────────────────────
  # Inno Setup installers that embed the ISSKINU.DLL skin runtime need native
  # MFC42u — without it the installer dies with "Runtime error: Cannot import
  # dll: … ISSKINU.DLL" before drawing anything. This is not specific to one
  # vendor: any installer carrying the ISSKIN string is detected (sonible
  # builds are also matched by name), and the patch only adds the MFC42 runtime
  # (winetricks-managed, idempotent, cached).
  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$wine_prefix"
  fi

  msg "Running $file through wine ($(apm_wine_runtime) runtime; prefix: $wine_prefix — the installer shows its own window)…"
  apm_kinetic_scroll_suspend
  local wine_rc=0 wine_out=""
  apm_installer_bg_watch_start
  wine_out="$(WINEPREFIX="$wine_prefix" "$(apm_wine)" "$file" 2>&1)" || wine_rc=$?
  apm_installer_bg_watch_stop
  apm_kinetic_scroll_resume
  [[ -n $wine_out ]] && printf '%s\n' "$wine_out" >&2
  # A wine that exits non-zero is the FAILURE, and it must be reported as such.
  #
  # It used to be a warning that continued, and then the "no new file" check
  # reported the ALREADY-PRESENT plugins as the problem — which sent the user
  # looking at smartcomp3 when smart chain never ran at all. When wine refuses
  # to start (a stale wineserver from another build gives "version mismatch
  # 962/957"), nothing was written because nothing ran, and that is the whole
  # story.
  if ((wine_rc != 0)); then
    warn "wine exited with code $wine_rc — the installer did not run, so nothing was installed."
    if is_wine_version_mismatch "$wine_out"; then
      # Offer the other build rather than only explaining the problem.
      #
      # The mismatch is a wine client/server disagreement, and the other build
      # is very often the one that works: a prefix written by the system wine
      # then installed to with a different runtime is exactly this. Proposing it
      # costs nothing and is the thing that actually unblocks the install — for
      # this installer AND for every other that trips the same wire.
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
  rm -f "$before" "$after" "$before_pfx" "$after_pfx" "$vendor_before" "$vendor_after"
        return 1
      fi
    else
      [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx" "$vendor_before" "$vendor_after"
      return 1
    fi
  fi

  list_shared_plugin_files > "$after" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$after_pfx" 2>/dev/null || true
  apm_vendor_roots_snapshot "$wine_prefix" > "$vendor_after" 2>/dev/null || true
  # Learn the vendor's support tree BEFORE post_install runs the linker, so a
  # new ProgramData/<Vendor> reaches every prefix on this very install.
  apm_record_vendor_state "$wine_prefix" "$vendor_before" "$vendor_after"
  shortcuts_after="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$wine_prefix" "$shortcuts_before" "$shortcuts_after"

  # .aux support files = files that appear in the shared folders or the prefix.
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
    # The installer wrote nothing into the shared folders: scan the WHOLE
    # prefix for files that appeared during this run (set difference, not
    # mtime). Exclude Windows/Temp/staging and obvious system DLLs, then
    # treat size > 450 KB as a real plugin bundle and copy it into place.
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
      # Vendor data, not a plugin: a DLL under ProgramData that exports no
      # plugin entry is an engine/resource the vendor's tree provides (Arturia
      # ships ~70 *Processor.dll files under ProgramData/Arturia). Copying them
      # flat beside the plugin was the "suite companion" rule applied to a
      # whole library tree. ProgramData/<Vendor> is shared as a tree instead.
      if [[ $f == *"/drive_c/ProgramData/"* && ${b,,} == *.dll ]] && \
         ! dll_exports_plugin_entry "$f"; then
        continue
      fi
      # A .vst3/.clap BUNDLE is a directory, and stat on a directory returns the
      # directory size (4096), so a size threshold silently dropped every bundle
      # -- including Serum2, which yabridge itself reports as "bundle". The
      # threshold is only meaningful for a single file.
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
            # A bare .dll the installer dropped outside any VST folder is a
            # candidate VST2 -- but only if it exports a plugin entry point.
            # Otherwise it is a dependency of the plugin and installing it into
            # the VST2 folder just creates an entry that yabridge will ignore.
            if dll_exports_plugin_entry "$f_pkg"; then
              dst="$VST_VST2"
            else
              # A dependency is not a plugin, so it must NOT be filed as one —
              # but it does have to REACH the shared folder, beside the plugin
              # that needs it.
              #
              # They used to be left in the prefix "on purpose", which is right
              # for a redistributable runtime (msvcrt, a VC++ redistributable)
              # and wrong for a companion module shipped WITH a suite. iZotope's
              # Neutron and RX load "Meter Tap 3.dll" by relative path from the
              # folder they were copied to; left behind in Program Files, every
              # single module of both suites failed to load in Ableton with
              # "one of the files this plugin needs cannot be found" — while
              # loading fine when launched from the prefix itself, which is why
              # it looked like the install was fine.
              #
              # So a non-plugin DLL is copied beside the plugin when it comes
              # from a suite's own folder, and only redistributable runtimes
              # stay behind.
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
  rm -f "$before" "$after" "$before_pfx" "$after_pfx" "$vendor_before" "$vendor_after"


  # What the installer rewrote, as opposed to created.
  #
  # "No new path appeared" is the wrong test on its own. An upgrade, a re-run
  # after a failure and a repair all rewrite files that were already there:
  # Smart Chain was attempted twice, the first dying on a wine mismatch after
  # laying the bundle down and the second rewriting it, and the check called
  # the second a failure while the plugin sat there unregistered. A plugin the
  # installer actually rewrote HAS been installed.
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
    # The installer RAN, to completion, and left nothing new — because it
    # reinstalled the very same build, so the bytes it wrote are the bytes that
    # were already there.
    #
    # That is a successful reinstall, not a conflict and not a failure. It was
    # reported as a failure, which made an ordinary "install it twice" look like
    # something went wrong. Nothing is duplicated and nothing needs merging: the
    # plugin is one row either way, and its files were replaced in place.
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
    # Reinstall/update: the plugin is already there and the installer rewrote
    # it IN PLACE, so no NEW path appeared.
    #
    # That is NOT a successful install, and treating it as one is how installing
    # Smart Chain "succeeded" while doing nothing at all: the installer put
    # nothing new on disk, the manager matched the name against smartcomp3,
    # which had been installed earlier, adopted it as the result, and reported
    # a clean install of a plugin the user never ran. Nothing new, no install —
    # whatever the installer did, the user asked for this plugin to appear and
    # it did not.
    #
    # The one thing a rewrite of existing files proves is that wine DID write;
    # it is reported as a failed install with that reason attached, not quietly
    # turned into a success against a plugin that was already there.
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
    # An install that produced NO plugin file is a FAILED (or aborted by
    # the user) install — not a successful no-op. The TUI reads the exit
    # status to decide between "installed ✓ / see log" and
    # "installation failed/aborted — see log"; silently returning 0
    # here painted "✓ success" over a wine window the user had just
    # cancelled. Exit 1 with the same explanation; the state file stays
    # untouched (nothing was installed).
    warn "No new VST file detected in $VST_ROOT — the install likely did not complete (or was cancelled)."
    register_standalones_from_prefix "$wine_prefix"
    return 1
  fi
  for f in "${newfiles[@]}"; do
    base="$(basename "$f")"
    case "${f##*.}" in vst3|VST3) dst="$VST_VST3";; clap|CLAP) dst="$VST_CLAP";; *) dst="$VST_VST2";; esac
    rel="${f#$dst/}"; rel="${rel%/*}"
    if [[ $rel == "$f" ]]; then
      # Not under the right shared folder yet (the installer dropped it
      # somewhere else in the prefix) — copy it into place.
      rel=""
      mkdir -p "$dst"
      if [[ -d "$f" ]]; then cp -a "$f" "$dst/"; else cp -n "$f" "$dst/"; fi
      ok "$base → $dst/"
    else
      # Already inside the shared folder (the prefix links into it) — done.
      ok "$base → $dst/$rel (already in the shared folder)"
    fi
  done
  # One entry PER FILE, each under its own key.
  #
  # This registered every file the installer dropped under the key of whichever
  # one it wrote FIRST, and registered it once. A suite that ships seventeen
  # modules therefore became a single log entry holding seventeen paths, while
  # the scan groups per FILE and produces seventeen keys. Sixteen of them were
  # untracked on the very next launch — and stayed untracked forever, because
  # installing again re-ran the same single-entry write. iZotope RX 11 on this
  # machine is exactly that: "iZotope/RX 11 Breath Control" holding seventeen
  # files, and sixteen modules the manager claimed to have never seen.
  #
  # The other two write paths (add-to-manager, adopt-plugins) already loop per
  # file; this is the same loop, so all three agree on what a plugin is.
  # One log write for the whole suite, not one jq+mv per file (iZotope RX
  # drops 17 modules in a single install).
  local -a _pending=()
  for _f in "${newfiles[@]}"; do
    _pending+=("$(printf '%s\t%s\t%s' "$(plugin_key "$_f")" "$wine_prefix" "$_f")")
  done
  unset _f
  state_register_batch "${_pending[@]}"
  register_standalones_from_prefix "$wine_prefix"
  apm_ensure_rx_external_editors "$wine_prefix"
  post_install
  # A plugin importing MSVCP140_ATOMIC_WAIT.dll cannot run under Wine's builtin
  # stub: the stub exports the names and aborts when called, which kills the
  # Wine plugin host and yabridge then takes the DAW down (REAPER SIGABRT).
  # smart:comp3 and smart:gate are the case; smartEQ4 does not import it, so the
  # check is on the installed binary rather than on the installer's name.
  for f in "${newfiles[@]}"; do
    if apm_plugin_needs_msvc_atomic_wait "$f"; then
      fix_install_msvc_runtime "$wine_prefix"
      break
    fi
  done
  hide_wine_menu_entries "$wine_prefix"
  # Close an idle wineserver the installer left behind, so the NEXT install
  # does not find the prefix "busy". Drive aliases are left alone: Wine
  # re-discovers them from the mounted devices on every start, and removing the
  # one that points at the installer media mid-install is worse than the
  # cosmetic duplicate. The cleanup is a manual action instead.
  apm_prefix_release_idle "$wine_prefix" || true
  # Known per-plugin fixes (e.g. CrispyTuner's editor input) are applied on
  # first install so the GUI works out of the box; state + Lua block are
  # idempotent, so re-installing never duplicates rules.
  # Attribute the fix to the PRODUCT, via the installer's own known-plugin
  # record.  newfiles[0] is the wrong key: on a partial install it is whatever
  # the installer wrote first, which for smartEQ4 was its onnxruntime runtime
  # library rather than the plugin.
  # No per-product fix is applied here any more.
  #
  # Applying a fix silently, before anyone is asked, means the plugin the user
  # installed is not the plugin on disk — and for the fixes that rewrite a
  # third-party binary that is not something to do behind their back. The
  # knowledge base is still consulted: it decides whether the fixes page is
  # OFFERED, and the user then applies from there, one fix at a time, having
  # been told what each one does.
  local fix_rec
  fix_rec="$(known_plugin_record "$file" 2>/dev/null || true)"
  if [[ -z $fix_rec ]]; then
    msg "$(basename "$file") is not in the plugin knowledge base -- no fix offered"
  else
    msg "no fix applied automatically: the fixes page is offered instead"
  fi
  # The editor's wine runtime, if this product needs a specific one. Applied
  # AFTER announcing it, right here, because the crash it prevents is the one
  # the user cannot diagnose on their own: the plugin is installed, yabridge
  # lists it, REAPER shows it, and it dies the moment the editor opens.
  ensure_daw_runtime_for_known_plugin "$fix_rec"
  # Hand the freshly installed plugin to the caller in the same
  # self-describing shape list-all-plugins uses, then offer any remaining
  # plugin-scope fixes. The line is plain text on stdout so the Go TUI's
  # Runner can pick it up when this runs through the actions backend.
  local installed_value
  case "${newfiles[0]}" in
    "$VST_VST3"/*) installed_value="vst:vst3:${newfiles[0]}" ;;
    "$VST_CLAP"/*) installed_value="vst:clap:${newfiles[0]}" ;;
    *)             installed_value="vst:vst2:${newfiles[0]}" ;;
  esac
  printf 'installed-plugin: %s\n' "$installed_value"
  propose_fixes_after_install "$installed_value"
}

# A plugin's known record says which wine runtime its EDITOR needs (column 3).
# When that is "ableton", the editor can only be created under the patched
# DirectComposition build; the DAWs therefore have to launch with it. This was
# the Serum 2 bug: everything about the install was correct and the editor still
# took the host down, because REAPER's launcher used the system wine.
#
# Proposes first, then applies: the runtime switch is a change to how the user's
# DAWs start, so it is stated plainly rather than done silently.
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
    warn "$token: its editor needs the ableton wine runtime, but the shared runtime helper is missing — REAPER/Bitwig will keep the system wine and the editor may crash on open."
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
    ok "REAPER + Bitwig launchers now use the patched runtime — the $token editor will open."
  else
    warn "no wine-d2d1-nspa runtime under ~/.local/opt: REAPER/Bitwig keep the system wine and the $token editor will crash on open. Run the Ableton setup, or code/lib/daw-wine-runtime-install.sh."
  fi
}

register_standalones_from_prefix() {
  # After an install, register the standalone executables of the prefix that
  # are not native Windows apps, so the "standalone" category stays accurate.
  #
  # Depth 6, not 3: vendors bury their editor several folders down
  # ("Program Files/iZotope/RX 11 Audio Editor/win64/<editor>.exe" is level 4),
  # so at depth 3 the whole iZotope suite registered nothing and "Launch a
  # standalone plugin" showed only whatever sat directly under Program Files.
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

# A DAW's external editor needs a real executable command: REAPER appends the
# item's temporary WAV path to it. A .desktop file (or the bare Windows .exe)
# cannot be used, so drop one launcher per installed RX Audio Editor version.
# Silent by design — no prompt, no version hardcoding: the version comes from
# the editor folder name, so RX 11, RX 12, … each get their own wrapper.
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
  # RX opens its output with 10 channels (7.1.2 engine) and lets the OS
  # downmix. Wine's Pulse driver rejects a channel count the sink does not
  # have, so RX cannot open any device and shows "The audio device you used
  # last time cannot be opened" at startup. Wine's ALSA driver passes the
  # 10-channel stream through to PipeWire, which downmixes it, so the device
  # opens normally.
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

# ── yabridge driver: keep the fixed build ahead of the distro package ───────
# The distro yabridge (5.1.1) predates the Wine 9.22+ embedding fix: an
# embedded VST editor only learns its real position on a reconfigure event,
# so mouse clicks are offset by the window position and only register when
# the editor sits at (0,0) — the reason this manager used to force every
# plugin GUI to the top-left via Hyprland rules. The fix lives only in git
# master ([Unreleased] in CHANGELOG.md). This driver builds master into
# ~/.local/share/yabridge — the flat, canonical location both yabridgectl and
# yabridge's runtime search need — records the built commit, and rebuilds
# whenever master moves forward. post_install() forces a refresh after every
# plugin install; every other entry point (status, TUI) checks the remote on
# a throttled cadence so a new commit lands within the day without a manual
# rebuild.
#
# Two machine facts keep this working:
#  - yabridgectl's config must pin yabridge_home = $YABRIDGE_DST, otherwise
#    sync copies the distro chainloaders (which point back at /usr) back into
#    ~/.vst*.
#  - the distro `yabridge` package must be removed: its /usr/bin/yabridge-host.exe
#    always wins the chainloader's host lookup, so the fixed runtime would
#    never load. yabridgectl can stay (it reads yabridge_home and syncs from
#    our build).
YABRIDGE_SRC="${YABRIDGE_SRC:-$HOME/.local/opt/yabridge-master}"
YABRIDGE_DST="${YABRIDGE_DST:-$HOME/.local/share/yabridge}"
YABRIDGE_URL="${YABRIDGE_URL:-https://github.com/robbert-vdh/yabridge}"
YABRIDGE_STATE="$STATE_DIR/yabridge-driver.json"
YABRIDGE_LOCK="$STATE_DIR/yabridge-driver.lock"
YABRIDGE_LOG="$STATE_DIR/yabridge-build.log"
YABRIDGE_STATEVERSION=1
# Seconds between two non-forced remote polls. Frequent enough to land a new
# fix within a day, cheap enough to run on every status/menu.
YABRIDGE_POLL="${YABRIDGE_POLL:-21600}"

yabridge_artifacts() {
  printf '%s\n' \
    libyabridge-chainloader-vst2.so libyabridge-chainloader-vst3.so \
    libyabridge-chainloader-clap.so libyabridge-vst2.so libyabridge-vst3.so \
    libyabridge-clap.so yabridge-host.exe yabridge-host.exe.so
}

yabridge_commit() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.commit // ""' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_built_date() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.date // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_checked() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.checked // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }

# The flat install is current when the recorded commit matches and every
# artifact is present in $YABRIDGE_DST.
yabridge_installed() {
  [[ -f "$YABRIDGE_DST/libyabridge-chainloader-vst2.so" ]] || return 1
  local a
  for a in $(yabridge_artifacts); do
    [[ -e "$YABRIDGE_DST/$a" ]] || return 1
  done
  return 0
}

# Is the distro `yabridge` package still installed and shadowing our build?
yabridge_distro_shadowing() {
  [[ -e /usr/bin/yabridge-host.exe || -e /usr/lib/libyabridge-vst2.so ]]
}

# Pin yabridgectl to our build AND to the folders the manager actually scans.
# "set --path" on the Arch package panics (clap_builder bug), so the config is
# written directly: yabridge_home must be a *top-level* key, never inside the
# [last_known_config] table.
#
# The folder list matters as much as the home. A config carried over from
# another user (or an older layout) points yabridgectl at paths that do not
# exist; sync then drops no chainloader into ~/.vst* and every DAW reports
# "no plugins" even though the runtime is built. Register the folders the
# manager really scans and drop the dead entries.
yabridge_pin_yabridgectl() {
  local cfg="${YABRIDGE_CFG:-$HOME/.config/yabridgectl/config.toml}"
  mkdir -p "$(dirname "$cfg")" 2>/dev/null || return 0
  [[ -f $cfg ]] || : > "$cfg"
  if ! grep -qF "yabridge_home = \"$YABRIDGE_DST\"" "$cfg" 2>/dev/null && \
     ! grep -qF "yabridge_home = '$YABRIDGE_DST'" "$cfg" 2>/dev/null; then
    # Shell-quote the path: it is a double-quoted TOML string.
    local quoted
    quoted="$(printf '%s' "$YABRIDGE_DST" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    {
      printf 'yabridge_home = "%s"\n' "$quoted"
      # grep exits 1 when the old file had nothing else in it; that is not an
      # error here, only an empty remainder.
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

# apm_yabridge_sync — regenerate the Linux chainloaders after the log changed.
#
# Registering a plugin only writes our own state: until yabridgectl syncs, the
# native host has no .so/.vst3 bundle to load, so the plugin is "tracked" and
# still invisible. Every path that ADDS plugins calls this.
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
  local commit="$1" checked="${2:-$(date +%s)}" built="${3:-}"
  [[ -n $built ]] || built="$(date +%s)"
  jq -nc --arg commit "$commit" --argjson date "$built" \
    --argjson checked "$checked" --argjson version "$YABRIDGE_STATEVERSION" \
    --arg src "$YABRIDGE_SRC" --arg dst "$YABRIDGE_DST" \
    '{version:$version, commit:$commit, date:$date, checked:$checked, src:$src, dst:$dst}' \
    > "$YABRIDGE_STATE"
}

# Mark that the remote was polled, keeping the original build date intact.
yabridge_touch_check() {
  [[ -f $YABRIDGE_STATE ]] || return 0
  jq --argjson checked "$(date +%s)" '.checked = $checked' "$YABRIDGE_STATE" > "$YABRIDGE_STATE.tmp" \
    && mv "$YABRIDGE_STATE.tmp" "$YABRIDGE_STATE"
}

# Build master into $YABRIDGE_DST (flat layout) w/ sources in $YABRIDGE_SRC.
# Serialized with flock so a throttled status check can never race post_install.
yabridge_build() {
  local ok=1
  # meson's cross build runs a small test binary through Wine. Using the
  # user's real prefix starts its services, and those services inherit FD 9
  # (the build lock): an interrupted build then leaves the lock held forever,
  # so the next run blocks on flock before doing anything. A private build
  # prefix is disposable and can be shut down without touching the user's
  # Wine session.
  local build_prefix="${YABRIDGE_BUILD_PREFIX:-${XDG_CACHE_HOME:-$HOME/.cache}/mosquito-audio-plugin-manager/yabridge-build-prefix}"
  exec 9>"$YABRIDGE_LOCK"
  if ! flock -w 10 9; then
    # An interrupted build leaves the private prefix's wineserver holding the
    # lock. No build tool is running then, so shut that prefix down and retry
    # once; a real concurrent build keeps the lock and is left alone.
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

  local commit
  commit="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
  if [[ $ok == 1 && $(yabridge_commit) == "$commit" ]] && yabridge_installed; then
    # Already built and installed for exactly this commit — nothing to do.
    ok "yabridge: already built at $commit"
    yabridge_write_state "$commit" "$(date +%s)"
    return 0
  fi

  if [[ $ok == 1 ]]; then
    msg "yabridge: building master ($commit) — this takes a couple of minutes the first time"
    if ! command -v meson >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1; then
      # First plugin setup on a machine where only the runtime packages were
      # installed: the build half was never needed before, so install it here
      # rather than failing the whole bridge with "meson required".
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
    # meson refuses an already-configured build dir, and a failed run leaves
    # one behind; a from-source tree has nothing in it worth keeping.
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
    # A fresh build invalidates the running winelib host: yabridge-host is
    # short-lived (spawned per plugin), so nothing else to clean up.
    yabridge_write_state "$commit" "$(date +%s)"
    return 0
  fi
  return 1
}

# The driver entry point. Force refreshes the remote check+build immediately
# (post_install); otherwise it is throttled by $YABRIDGE_POLL.
yabridge_ensure() {
  local force="${1:-}"
  if yabridge_distro_shadowing; then
    warn "yabridge: the distro package shadows the fixed build at $YABRIDGE_DST"
    warn "  remove it: sudo pacman -R yabridge   (yabridgectl can stay)"
  fi
  # No sensible state dir (tests, exotic setups) — stay out of the way.
  [[ -n $STATE_DIR && -d $STATE_DIR ]] || return 0
  command -v git >/dev/null 2>&1 || { warn "yabridge: git is required to track master"; return 0; }

  # Register the scanned folders even when the runtime is already built and
  # current: a config carried over from another machine is the difference
  # between "yabridgectl sync OK" and a DAW that sees no plugin at all.
  yabridge_pin_yabridgectl

  if [[ $force != force ]]; then
    local now; now="$(date +%s)"
    local last; last="$(yabridge_checked)"
    if (( now - last < YABRIDGE_POLL )); then
      if yabridge_installed; then return 0; fi
    fi
  fi

  # Poll the remote; rebuild only when master moved past what we built.
  local head
  head="$(git ls-remote "$YABRIDGE_URL" refs/heads/master 2>/dev/null | awk '{print $1}')"
  if [[ -z $head ]]; then
    if yabridge_installed; then return 0; fi
    warn "yabridge: could not reach GitHub — rebuilding from the local clone"
    head="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
    [[ $head == unknown || $(yabridge_commit) != "$head" ]] || return 0
  fi
  if [[ $(yabridge_commit) == "$head" ]] && yabridge_installed; then
    yabridge_touch_check
    ok "yabridge: master is current ($(printf '%s' "${head:0:8}"))"
    return 0
  fi

  yabridge_build || return 1
  yabridge_pin_yabridgectl
  return 0
}

# yabridge_state_json — for the actions backend / TUI row.
yabridge_state_json() {
  local commit built_date distro="no"
  commit="$(yabridge_commit)"
  built_date="$(yabridge_built_date)"
  yabridge_distro_shadowing && distro="yes"
  jq -nc --arg dir "$YABRIDGE_DST" --arg commit "$commit" --arg built "$built_date" \
    --arg installed "$(yabridge_installed && echo yes || echo no)" --arg distro "$distro" \
    '{dir:$dir, commit:$commit, built:$built, installed:$installed, distro:$distro}'
}

# AAX only serves Pro Tools, which is not installed here. Vendors still drop
# AAX copies, and their own reinstaller then reports "components already
# installed: 64-bit AAX Plugins". Delete the copies after every install or
# uninstall instead of keeping a format nothing on this machine can load.
# shortcut: AAX is deleted because Pro Tools is not installed; revisit if Pro Tools is added.
purge_aax() {
  local pf root n=0
  local -A seen=()
  # Every prefix the manager knows, not just the three historical names: a
  # plugin installed into a custom DEFAULT_PREFIX drops its AAX copy there.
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
        # Inno leaves the empty Avid/Audio parents behind; an empty "AAX" tree
        # still reads as "AAX is installed" to some uninstallers. rmdir only
        # removes them when they are really empty, so nothing else is touched.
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
  # In a batch, everything machine-wide is skipped and the batch's final call
  # does it once. NOTE the sense of the test: the yabridge remote check runs
  # when NOT deferred. It was written the other way round, so each of forty
  # removals asked GitHub whether master had moved — "yabridge: master is
  # current" forty times — and the single call that should have done it was the
  # one skipping it.
  #
  # The batch runs uninstall_plugin once per selected plugin and each one used
  # to call the FULL post-install: yabridge rebuild, the Sonible runtime fix on
  # every prefix, the distro chainloader re-copy, and a complete
  # `yabridgectl sync`. Removing twenty plugins therefore synced twenty times,
  # which is most of why an uninstall felt so long — and each sync re-reads
  # every prefix, so the cost grows with the batch.
  #
  # Nothing between two removals needs a sync: the folder state is already
  # correct, and only the final state has to reach yabridge. The batch does it
  # once, at the end.
  # Accepts either the word or a plain flag: the batch exports 1, and the
  # comparison used to be against the word alone, so the deferral never matched
  # and every removal synced again — the exact thing it was added to stop.
  # $1 is the flag the caller passes; APM_DEFER_SYNC is the environment the
  # batch exports. `VAR=1 func` sets the variable only for the duration of a
  # SIMPLE command — it does not put it in the function's environment — so
  # reading only $1 worked and reading only the environment did not. Both are
  # read, so either caller is right.
  local defer_sync="${1:-${APM_DEFER_SYNC:-}}"
  # In a batch these run once at the end, not once per removed plugin: every
  # prefix is walked, and nothing between two removals depends on the result.
  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    purge_aax
    apm_clean_shared_leftovers
    apm_clean_empty_legacy_vst_root
    apm_fix_native_daw_paths
    apm_fix_xln_vst3_path
    if ! yabridge_ensure force; then
      # Not fatal to the install (the plugin files are in place), but fatal to
      # "REAPER sees the plugin": say so instead of swallowing it.
      warn "yabridge: runtime not installed — the plugin is in the shared folder but no DAW will load it until this is fixed (see $YABRIDGE_LOG)"
    fi
    local pf
    for pf in "${WINE_PREFIXES[@]:-}"; do
      fix_sonible_runtime_deps "$pf"
    done
    fix_sonible_runtime_deps "$(default_prefix)"
  fi

  # Deferred in a batch, like the sync: re-linking every prefix and re-fixing
  # the runtime once per removed plugin is the same cost, repeated.
  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    apm_yabridge_sync
  fi
  local linker="$SCRIPT_DIR/link-vst-shared.sh"
  if [[ ! -x $linker ]]; then
    # Deployed copy: resolve the module folder from the repo path convention.
    linker="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/link-vst-shared.sh"
  fi
  if [[ $defer_sync == defer-sync || $defer_sync == 1 ]]; then
    # Nothing to link until the batch is over; the batch's final call does it.
    return 0
  fi
  if [[ -x $linker ]]; then AUDIOSTACK_VST_ROOT="$VST_ROOT" bash "$linker" >/dev/null 2>&1 && ok "VST prefixes linked"; fi
}

# A Windows plugin installer drops its Start-Menu shortcuts in the prefix, and
# Wine republishes each of them as a launcher entry. Scoped to ONE prefix — the
# one the installer just ran in — so a plugin install can never take down the
# entries another module (Guitar Pro, Ableton) legitimately published.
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

# The Program Files path matching a given plugin filename (any prefix), or empty.
wine_source_of() {
  # Emits the first Program Files copy of a file across all known prefixes.
  # Returns non-zero when nothing is found (the caller relies on this to
  # decide whether a plugin belongs to a wine program folder or is a
  # standalone drop).
  #
  # -L matters: the wine prefixes' "Program Files/Common Files/VST3|CLAP"
  # and "Steinberg/VSTPlugins" paths are SYMLINKS into the shared program
  # root (~/Music/Audio Plugins/...). A plain `find -type f` does not follow
  # directory symlinks by default, so every plugin installed through the
  # linked folders (the normal path for an install) appeared UNOWNED and
  # would not group under its installer folder in the TUI's uninstall tree
  # (the user's "no way to open the crispy audio folder, plugins outside").
  local base="${1##*/}" lower="${1##*/}"
  lower="${lower,,}"
  # The walk behind this used to be a `find -L` over every prefix's Program
  # Files, PER CALL. wine_program_parent_of() calls it for every row of the
  # plugin list and each call is a sub-shell (`parent="$(...)"`), so the index
  # below was rebuilt from scratch every time: 96 full walks of four prefixes
  # to draw 53 rows. The plugin page took 20-37s and re-ran all of it every
  # time the page was shown.
  #
  # Built once per shell, in memory, no sub-shell. Keys are lowercased because
  # Windows filesystems are case-insensitive.
  _wine_source_index
  local hit="${_WINE_SOURCE_INDEX[$lower]:-}"
  [[ -n $hit ]] && { printf '%s\n' "$hit"; return 0; }
  return 1
}

# A plugin found under a prefix's VST folder is NOT owned by that prefix when
# the path is a link into the shared store — every prefix has that link, so the
# first one in the scan order won (`.wine`, the gaming prefix) and got recorded
# as the owner. Resolve the hit and keep the real prefix only when the file
# really lives under that prefix's drive_c.
wine_owner_prefix_of(){
  local src="$1" prefix real
  [[ -n $src ]] || return 1
  prefix="${src%%/drive_c/*}"
  [[ $prefix != "$src" ]] || return 1
  real="$(readlink -f "$src" 2>/dev/null || printf '%s' "$src")"
  [[ $real == "$prefix/drive_c/"* ]] || return 1
  printf '%s\n' "$prefix"
}

# declare -A, NOT a plain array. A plain array makes bash evaluate the subscript
# as an arithmetic expression, so any filename with a "." in it died with
#   arithmetic syntax error: invalid arithmetic operator (error token is ".dll")
# on the FIRST plugin of the list — which is every one of them.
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
    # Let find do the extension filtering: four prefixes expose ~9k files but
    # only ~1k are plugin candidates, and this loop ran a dozen bash tests on
    # every line. Filtering here cut the cold group scan from ~2.5s to ~1s.
    done < <(find -L "$p/drive_c/Program Files" "$p/drive_c/Program Files (x86)" \
      -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' -o -iname '*.so' \) \
      2>/dev/null)
  done
  return 0
}

# ── Wine-program folder grouping (shared by uninstall + plugin list) ────────
# The list-uninstallable tree groups a plugin under the wine-program folder
# that installed it; list-all-plugins (the "Installed plugins" setup list)
# uses the exact same helpers so both screens show the same folder rows and
# the same nesting. The wine-program scan is cached once per process.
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

# wine_program_parent_of <plugin-value-or-path> — echoes "win:<folder>" for
# the wine-program folder that owns the plugin (direct ancestry, a DAT
# mention, the installer's ±1h mtime cluster, or the vendor-folder name
# match), or nothing for a standalone drop. Same heuristics list-uninstallable
# always used, factored out so the setup list cannot drift from the uninstall
# tree.
# wine_parent_map — reads plugin values on stdin, writes "value<TAB>parent".
#
# This exists because wine_program_parent_of() is unusable in a loop that draws
# the list: callers capture it as parent="$(wine_program_parent_of ...)", and a
# command substitution is a sub-shell, so the memoised wine-source index dies
# with it and the four-prefix / ~1450-file walk was rebuilt for every one of the
# 53 rows. The page took 20-37 s and re-ran it all every time it was shown.
#
# Here the walk happens ONCE, in the caller's shell, and the answers are read
# back from a file — so no per-row sub-shell rebuilds anything.
wine_parent_map() {
  _wine_source_index
  local value src parent plug_stem plug_mtime fm diff plug_vendor plug_vendor_lc wf_base
  local -a folders=()
  local wf
  while IFS= read -r wf; do [[ -n $wf ]] && folders+=("$wf"); done < <(wine_program_folders)
  # Dat text and installer mtime, read ONCE per folder.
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
  # Read the memoised index DIRECTLY. This used to be src="$(wine_source_of ...)"
  # — a sub-shell inside a sub-shell, because every caller captures this whole
  # function as parent="$(wine_program_parent_of ...)", so the in-memory index
  # was discarded and rebuilt for every row of the plugin list. That walk (four
  # prefixes, ~1450 files) was the entire cost of the page.
  _wine_source_index
  key="${1##*/}"; key="${key,,}"
  src="${_WINE_SOURCE_INDEX[$key]:-}"
  [[ -n $src ]] || return 0
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    case "$src" in "$wf"/*) printf 'win:%s\n' "$wf"; return 0 ;; esac
  done < <(wine_program_folders)
  # DAT mention: the uninstaller's data blob lists its product's own files;
  # scale-side companions keep the vendor stem in the file name.
  plug_stem="$(basename "$src")"; plug_stem="${plug_stem%%.*}"
  plug_mtime="$(stat -c %Y "$src" 2>/dev/null || echo 0)"
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    dat="$wf/unins000.dat"
    if [[ -f $dat ]] && tr -d '\0' < "$dat" 2>/dev/null | grep -qiF "${plug_stem}"; then
      printf 'win:%s\n' "$wf"; return 0
    fi
    # ±1 hour cluster (installer writes the uninstaller last).
    fm="$(stat -c %Y "$wf/unins000.exe" 2>/dev/null || stat -c %Y "$wf" 2>/dev/null || echo 0)"
    diff=$(( plug_mtime > fm ? plug_mtime - fm : fm - plug_mtime ))
    if (( plug_mtime > 0 && fm > 0 && diff < 3600 )); then
      printf 'win:%s\n' "$wf"; return 0
    fi
  done < <(wine_program_folders)
  # Last-resort: the plugin's own vendor folder name matches the installer
  # folder name (e.g. "Crispy Audio").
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

# wine_program_rows_json — the folder-header rows for the tree, in the same
# JSON shape list-uninstallable/list-all-plugins emit for their plugin rows.
wine_program_rows_json() {
  local wf
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    jq -nc --arg display "$(basename "$wf")" --arg value "win:$wf" \
      '{display:$display,value:$value,kind:"folder",parent:""}'
  done < <(wine_program_folders)
}

# ── Open a folder in the system file manager ─────────────────────────────────
# The canonical opener used elsewhere in this repo is xdg-open; the desktop
# fallbacks cover a machine where xdg-open is missing. Detached so a slow or
# hanging file manager never blocks the caller. Silent: returns 0 when an
# opener was launched, 1 when none is available (the caller reports the
# folder so the user still knows where the files are).
open_folder_path() {
  local dir="$1"
  if [[ ! -d $dir ]]; then
    dir="$(dirname "$dir")"
  fi
  [[ -n $dir ]] || return 1
  # Honour the file-picker setting. If the user chose Superfile, BROWSE
  # actions open Superfile in a terminal rooted at that folder; otherwise use
  # the system file manager (Nautilus / Dolphin / Thunar) by name. This binds
  # the "open plugins folder / default install file directory" actions to the
  # picker preference so the behaviour stays consistent with the choice.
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

# ── Uninstall ───────────────────────────────────────────────────────────────
# Sort plugin scan lines by vendor/folder (the rel dir) so same-source plugins
# cluster together, then render with the group shown as a heading prefix.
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

# Quarantine (copy to $2, delete on success) a ~/VST file given its absolute
# path. Used by the uninstall companion-files cleanup.
quarantine_vst_file() {
  local abs="$1" qdir="$2" rel
  rel="${abs#$VST_ROOT/}"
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

# The mechanical part of uninstall_plugin, split out so
# mosquito-audio-plugin-manager-actions (the Go TUI's non-interactive backend) can
# call it once Go has already picked which plugin and confirmed — the only
# two decisions this whole function makes. $1 is "kind:target", exactly
# uninstall_plugin's own $pick shape, so both callers agree on it.
uninstall_target() {
  local pick="$1"
  local kind="${pick%%:*}"
  local target="${pick#*:}"

  local qdir="${APM_QUARANTINE_DIR:-$HOME/.cache/vst-quarantine/$(date +%Y%m%d-%H%M%S)-uninstall}"
  mkdir -p "$qdir"
  export APM_QUARANTINE_DIR="$qdir"

  # Snapshot which ~/VST plugins have a Windows source BEFORE the uninstaller
  # runs (the uninstaller will remove those sources; the ~/VST copies then
  # become orphaned and are cleaned too).
  local -a had_source=()
  local f t
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    if wine_source_of "$f" >/dev/null 2>&1; then had_source+=("$f"); fi
  done <<< "$(scan_plugins)"

  # 1. Locate the wine program folder (explicit win pick, or discover it from a
  #    VST pick via the plugin's Windows source copy), then run its uninstaller
  #    silently when one exists.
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
      msg "Running uninstaller: $(basename "$unins")"
      wine "$unins" /VERYSILENT /NORESTART >/dev/null 2>&1 || warn "(uninstaller exit code ignored)"
      APM_SEEN_UNINSTALLERS="${APM_SEEN_UNINSTALLERS:-}|$unins|"
      export APM_SEEN_UNINSTALLERS
      sleep 1
    fi
  fi

  # 2. Quarantine the wine folder (leave the original untouched).
  #
  # ONCE per folder, not once per plugin. A suite is forty plugins in ONE wine
  # program folder, and copying that folder — hundreds of megabytes — happened
  # for each of them: forty identical copies into forty separate quarantine
  # directories. The first copy of a folder is the one that matters, since the
  # source is not touched until the batch ends.
  if [[ -n $winedir && -d $winedir ]]; then
    if [[ -z ${APM_SEEN_FOLDERS:-} || $APM_SEEN_FOLDERS != *"|$winedir|"* ]]; then
      if cp -a "$winedir" "$qdir/" 2>/dev/null; then
        ok "windows folder → quarantine"
        APM_SEEN_FOLDERS="${APM_SEEN_FOLDERS:-}|$winedir|"
        export APM_SEEN_FOLDERS
      fi
    fi
  fi

  # 3. Quarantine + remove the plugin files from ~/VST whose folder matches
  #    the plugin/vendor name being removed, and every plugin that had a
  #    Windows source before the uninstall and lost it (orphans). For each
  #    matched plugin its companion leftovers in the same folder go too:
  #    same-stem files of any kind (.aux / .dat sidecars, yabridge .so
  #    bridges…) plus .aux files regardless of name — nothing non-VST stale
  #    survives the uninstall.
  local f rel vendor orphan src
  declare -A done_file=()
  vendor="$(basename "$target")"
  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    rel="${f#$VST_ROOT/}"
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

  # 4. Remove the plugin's wine .desktop menu entries (quarantine them).
  #    The name-based match below only fires when the entry happens to contain
  #    the plugin file name; the shortcuts an installer publishes are named
  #    after the Start-Menu FOLDER ("Sonible/smartEQ4/Uninstall.desktop" for a
  #    "smartEQ 4.dll" plugin), so it used to miss most of them. The
  #    prefix-scoped sweep is the reliable half: every entry whose Exec pins the
  #    prefix this plugin lives in belongs to it.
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

  # 5. Update the state log (this plugin is no longer installed).
  local k
  for k in $(state_list_keys); do
    if [[ $k == *"$vendor"* || $k == *"$(basename "${target%.*}")"* ]]; then
      state_remove "$k"
      ok "state log: removed '$k'"
    fi
  done
  if [[ $kind == vst2 ]]; then state_remove "$(basename "${target%.*}")"; fi
  if [[ $kind == vst3 ]]; then
    local k3="${target#$VST_ROOT/}"; k3="${k3%.*}"
    state_remove "${target#$VST_ROOT/}" 2>/dev/null || true
    state_remove "$(dirname "$k3")/$(basename "$k3")" 2>/dev/null || true
  fi

  # 6. Clean up leftovers.
  remove_vst_dir "$target"
  post_install "${APM_DEFER_SYNC:-}"
  if [[ -n ${APM_SEEN_FOLDERS:-} && $APM_SEEN_FOLDERS == *"|$winedir|"* ]]; then
    ok "Done"
  else
    ok "Done — see $qdir"
  fi

  # 7. An uninstall that empties its windows folder now drops the folder
  #    itself: it was already copied WHOLE into the quarantine (step 2), so
  #    nothing is lost, and a folder reduced to its own uninstaller used to
  #    linger as a dead "category" row in the plugin list and the uninstall
  #    tree (the user's "I removed every Crispy plugin and the folder still
  #    shows in the list").
  if [[ -n ${winedir:-} && -d $winedir ]] && wine_program_folder_dead "$winedir"; then
    rm -rf "$winedir"
    ok "windows folder removed (kept in quarantine): $(basename "$winedir")"
  fi
}

# Hide/show a VST plugin without uninstalling it: rename the file under the
# shared root's vst/vst3/clap folders with a trailing ".hidden" suffix so it no
# longer matches any of the extensions yabridge/a DAW scans for -- same mechanism
# as toggle_native_plugin_enabled() below, applied to the wine side. A
# yabridgectl sync (post_install(), the same helper install/uninstall
# already call) runs afterward so the change actually takes effect instead
# of only being true on next unrelated sync.
toggle_vst_plugin_hidden() {
  local entry="$1" new
  case "$entry" in
    "$VST_ROOT"/*) ;;
    *) err "not a plugin under $VST_ROOT: $entry"; return 1 ;;
  esac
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

# ── Manage prefixes ─────────────────────────────────────────────────────────
plugin_prefix_label() {
  # "Vendor/Plugin" → "Plugin"; "Plugin" → "Plugin"; standalone key → itself.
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
    # Fall back to the live scan so the option is still useful before any install.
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

  # Management history is ALWAYS last in "Manage prefixes".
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

    # Move the chosen plugin to another prefix (or its own).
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
    for tp in "${WINE_PREFIXES[@]}"; do
      [[ $tp != "$cur_prefix" ]] || continue
      targets+=("$(basename "$tp")"$'\t'"$tp")
    done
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
    # Refresh the option labels after the move.
    if [[ $pick != win:* ]]; then
      prefix="$(state_plugin_prefix "$pick")"
    fi
  done
}

move_plugin() {
  # $1 = plugin key, $2 = from prefix, $3 = to prefix.
  local k="$1" from="$2" to="$3"
  # Physically relocate the wine program folder if the plugin lives there and
  # the plugin key has a ~/VST file whose source is in $from.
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

# ── Standalone executables ─────────────────────────────────────────────────
# The lists below are built from the state log (what THIS manager registered),
# never from a live scan of the prefixes. Programs installed by other means
# (bottles, manual wine, other installers…) stay out of both "Launch a
# standalone plugin" and the app-menu toggle, automatically.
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
    # A manager installs plugins from inside its own window. Wait for it and
    # adopt what it wrote; a plain launch would leave them untracked.
    msg "Opening the plugin manager — what it installs is tracked when it closes."
    watch_for_plugins "$pick" "$pfx"
    return 0
  fi
  msg "Launching wine $pick"
  setsid wine start /unix "$pick" >/dev/null 2>&1 &
  ok "launched (standalone window may open)"
}

# Manage which standalone executables get a .desktop launcher in the app menu.
# Selecting an executable does NOT return to the previous menu: several can be
# toggled in a row. Escape (or cancelling) returns to the main menu.
manage_executables() {
  local pick
  while :; do
    local -a entries=()
    local f base slug shown
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      # Managers belong in "Launch a standalone executable" (watcher attached), not
      # in the app-menu toggle.
      is_plugin_manager_exe "$f" && continue
      base="$(basename "$f")"
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      shown=hide
      [[ -f $slug ]] && shown=show
      entries+=("$([ $shown = show ] && echo '✓' || echo '○')  $base"$'\t'"$f")
    done <<< "$(executable_list)"
    # Repair the entries already written, on every visit.
    #
    # The name and the icon were both wrong in what is on disk ("SubLabXL.exe",
    # no Icon= at all) and the toggle only ever wrote a NEW entry, so an entry
    # created before those fixes kept the old shape forever — the fix was correct
    # in the code and invisible in the menu.
    local -a regen=()
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      local rbase="${f##*/}" rstem
      rstem="$(printf '%s' "$rbase" | sed 's/\.[eE][xX][eE]$//')"
      local rslug="$APPS_DIR/$DESKTOP_SLUG-$(printf '%s' "$rstem" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      [[ -f $rslug ]] || continue
      # Only rewrite what is actually wrong, so nothing else is disturbed.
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
      # The menu entry is a PROGRAM, not a file. "SubLabXL.exe" is the name of a
    # file on a disk the user never sees; the program is "SubLabXL". Exec keeps
    # the full path with the extension, which is what Wine actually runs.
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
    # Loop: stay here so multiple executables can be toggled (Escape returns).
  done
}

# ── Status (one-shot CLI only, not a menu option) ───────────────────────────
status_report() {
  local plist line f type label verdict acc
  # Throttled yabridge refresh: keep master current without a manual rebuild.
  yabridge_ensure || true
  plist=$(scan_plugins)
  if [[ -z $plist ]]; then
    warn "No plugin found in $VST_ROOT/{vst,vst3,clap}"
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

# ── Plugin list (first menu option) ─────────────────────────────────────────
# Grouped overview: "Plugin - wine prefix". A "Readme" entry is always last and
# explains where DAWs must point their plugin folders. Selecting the Readme
# opens it in a native info prompt; dismissing it (Enter / Escape / OK) returns
# to the list. Escape on the list itself returns to the main menu.
plugin_list() {
  local -a rows=()
  local f type key prefix pfx grp label sortkey name
  while IFS=$'\t' read -r sortkey grp name val; do
    rows+=("[$grp]  $name"$'\t'"$val")
  done < <(
    while IFS=$'\t' read -r f type; do
      [[ -n $f ]] || continue
      # VST settings filters (Hide VST2 / Hide 32-bit) -- see menu_vst_settings().
      # Bitness is only checked for .dll (vst2) scans: scan_plugins() only
      # matches FILES, and a real Windows VST3 bundle is a directory (never
      # matched here), so `file -b` on the scanned path is only meaningful
      # for the vst2 case in practice.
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
    prompt="No plugin found in $VST_ROOT/{vst,vst3,clap} — the Readme below explains where DAWs must point:"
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

# ── Native plugins (LV2 / CLAP / native-Linux VST3 — no Wine involved) ─────
# A genuinely separate plugin universe from everything above: these formats
# are directory-scan-based (any host just looks in a fixed set of folders
# at startup), so there is no wine prefix, no yabridge, no install-into-a-
# prefix step — just "put the bundle where hosts look, or don't."
#
# Scan roots: user paths (~/.lv2, ~/.clap, ~/.vst3 — writable without sudo,
# so install/uninstall/enable-disable only ever touch these) plus the
# system paths (/usr/lib/{lv2,clap,vst3}, /usr/local/lib/{lv2,clap,vst3} —
# where a pacman/AUR-installed plugin lands) shown read-only: this tool
# never uninstalls or disables a system package, only tells you to use
# pacman.
#
# ~/.vst3 disambiguation: this is ALSO the standard yabridge target for
# bridged Windows VST3 plugins (see setup-audio-stack.sh's yabridge.toml
# step) — every entry found there is readlink'd first, and anything whose
# resolved target path contains "/.wine" is a yabridge bridge stub, not a
# native plugin, and is excluded here (it already appears in the VST list
# above).
# Bare fallback only (same caveat as VST_ROOT above) -- every real entry
# point overrides these via apply_plugins_root() (PLUGINS_ROOT/lv2, /clap
# and /vst3) once load_prefs() runs. Native VST3/CLAP share the same
# folders as the bridged ones; scan_native_plugins() and scan_plugins()
# separate them by file type, not by directory.
NATIVE_LV2_DIRS_USER=("$HOME/.lv2")
NATIVE_LV2_DIRS_SYSTEM=("/usr/lib/lv2" "/usr/local/lib/lv2")
NATIVE_CLAP_DIRS_USER=("$VST_ROOT/clap")
NATIVE_CLAP_DIRS_SYSTEM=("/usr/lib/clap" "/usr/local/lib/clap")
NATIVE_VST3_DIRS_USER=("$VST_ROOT/vst3")
NATIVE_VST3_DIRS_SYSTEM=("/usr/lib/vst3" "/usr/local/lib/vst3")

# An LV2 bundle folder is only counted as a plugin (not a spec/extension
# bundle like atom.lv2, core.lv2, … which ship with the lv2 package itself
# and also end in .lv2) if its manifest.ttl actually declares an
# `lv2:Plugin` (or a Plugin subclass, e.g. lv2:InstrumentPlugin) — the
# standard RDF self-description every real LV2 plugin bundle carries. Not a
# full Turtle parser, just the same substring check most lightweight LV2
# scanners use.
is_lv2_plugin_bundle() {
  local manifest="$1/manifest.ttl" body
  [[ -f $manifest ]] || return 1
  # Read the manifest with a builtin redirect and match in the shell, instead of
  # piping it through grep. This is asked once per .lv2 on the system, so the
  # grep was one process per plugin before any of the list could be drawn.
  body="$(<"$manifest")" 2>/dev/null || return 1
  # Deliberately looser than the grep it replaces: whether a directory is a
  # plugin must not hinge on catching one particular block spelling. A URI-keyed
  # manifest always carries "lv2:" somewhere ahead of a "Plugin" class line.
  [[ $body == *"lv2:"*"Plugin"* ]]
}

# A native VST3 bundle carries an ELF .so under Contents/. A bridged Windows
# bundle is a directory too (Serum2.vst3/Contents/x86_64-win/Serum2.vst3), so
# "is a directory" alone double-counted it as a native plugin the moment the
# native scan started looking in the shared vst3 folder.
is_native_vst3_bundle() {
  local entry="$1" so
  [[ -d $entry ]] || return 1
  for so in "$entry"/Contents/*/*.so; do
    [[ -f $so ]] || continue
    file -b "$so" 2>/dev/null | grep -q '^ELF ' && return 0
  done
  return 1
}

# Emits one line per native plugin found: path<TAB>format<TAB>location<TAB>enabled
#   format:   lv2 | clap | vst3
#   location: user | system
#   enabled:  true | false (a ".disabled"-suffixed entry is how this tool
#             disables a plugin without uninstalling it — see
#             toggle_native_plugin_enabled())
scan_native_plugins() {
  local dir entry base fmt loc enabled name

  _scan_one() {
    local dir="$1" fmt="$2" loc="$3" pattern="$4"
    [[ -d $dir ]] || return 0
    local entry
    for entry in "$dir"/$pattern "$dir"/$pattern.disabled; do
      [[ -e $entry ]] || continue
      # A symlink in a scan root is a mirror/chainloader whose real file lives
      # elsewhere (a wine prefix or ~/.vst3/yabridge), never a native plugin
      # this manager can track or toggle. The "*-native.vst3" links to
      # yabridge stubs otherwise came back as untracked on every launch.
      [[ -L $entry ]] && continue
      base="$(basename "$entry")"
      enabled=true
      [[ $base == *.disabled ]] && enabled=false
      if [[ $fmt == lv2 ]]; then
        # manifest.ttl lives inside the bundle directory itself -- a
        # .disabled rename only touches the directory's own name, the
        # manifest is still found at $entry/manifest.ttl either way.
        is_lv2_plugin_bundle "$entry" || continue
      fi
      if [[ $fmt == vst3 ]]; then
        # Native VST3 is a bundle DIRECTORY with an ELF .so in Contents/; a
        # bridged Windows bundle (loose file or Contents/x86_64-win/ layout)
        # is handled by scan_plugins().
        is_native_vst3_bundle "$entry" || continue
      fi
      if [[ $fmt == clap ]]; then
        # Bridged Windows CLAP files share this folder: only ELF shared
        # objects are native CLAP plug-ins.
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
  return 0
}

native_plugin_label() {
  local entry="$1" base
  base="$(basename "$entry")"
  base="${base%.disabled}"
  base="${base%.lv2}"; base="${base%.clap}"; base="${base%.vst3}"
  printf '%s\n' "$base"
}

# plugin_group_key_for <value> <path> — the ONE key both the grouped list and
# the state log use. A Linux VST2 .so is native code like LV2/CLAP/VST3, so it
# shares their "native/<name>" row instead of becoming a second category.
plugin_group_key_for(){
  local value="$1" path="$2"
  case "$value" in
    native:*) printf 'native/%s\n' "$(native_plugin_label "$path")" ;;
    vst:so:*) printf 'native/%s\n' "$(basename "$path" .so)" ;;
    *)        plugin_key "$path" ;;
  esac
}

# Sorted, filtered (per PLUGIN_SORT_MODE) list for display. Emits:
#   sortkey<TAB>label<TAB>format<TAB>location<TAB>enabled<TAB>path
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

# ── Unified plugin list (VST + native together) ─────────────────────────────
# One list, one set of sort/hide rules, per explicit request: the tool
# manages "plugins" in general, format is just an attribute of a row, not a
# separate section to navigate to. Emits:
#   sortkey<TAB>label<TAB>origin<TAB>format<TAB>enabled<TAB>value
#   origin: vst | native
#   value:  "vst:<type>:<path>" or "native:<path>" -- self-describing, so
#           install/uninstall/toggle dispatch (mosquito-audio-plugin-manager-
#           actions) never has to guess which side a picked row came from.
# Sort modes: vendor (VST-only grouping; native rows fall back to name,
# same as native_plugin_list_rows() does alone), name, format, date.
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

# Detects the format of a picked file/folder (possibly an archive) and
# installs it into the matching user plugin folder: LV2/CLAP/VST3 bundles,
# Linux VST2 .so files (with their sibling .res resources), and optional
# preset folders that travel with the plug-in. No sudo, no system paths.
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
        # A Makeself .run is a shell header followed by a tar stream. Read the
        # payload without EXECUTING the installer: its own install.sh would
        # move files into ~/.vst3 and drop a desktop entry, bypassing the log.
        # shortcut: gzip payloads only, extend when a bzip2/xz .run appears.
        local skip
        skip="$(grep -a -m1 -o 'skip="[0-9]*"' "$src" 2>/dev/null | tr -dc '0-9')"
        [[ -n $skip ]] || { err "not a Makeself archive: $src"; rm -rf "$work"; return 1; }
        tail -n "+$((skip + 1))" "$src" | tar -xzf - -C "$work" 2>/dev/null \
          || { err "could not extract Makeself payload: $src"; rm -rf "$work"; return 1; }
        ;;
      *)     tar -xf "$src" -C "$work" 2>/dev/null || { err "could not extract $src"; rm -rf "$work"; return 1; } ;;
    esac
    # A Windows installer is not a plugin: what it ships is a setup.exe plus
    # payload DLLs that only make sense after it runs. Copying the tree blind
    # would scatter that payload into ~/.lv2 / ~/.clap / ~/.vst3, so refuse
    # before anything is copied and tell the user to extract it by hand.
    local installer
    installer="$(find "$work" -type f \( -iname '*.exe' -o -iname '*.msi' \) -print -quit 2>/dev/null)"
    if [[ -n $installer ]]; then
      err "archive contains a Windows installer ($(basename "$installer")) — extract it and install the plugin manually"
      rm -rf "$work"
      return 1
    fi
  fi

  # LV2 (and some VST3/CLAP) bundles read as plain folders to file
  # explorers: superfile AND nautilus show foo.lv2 as a directory, so
  # entering it and picking anything inside must resolve to the bundle
  # itself instead of descending. Walk up to the nearest *.lv2/*.clap/
  # *.vst3 ancestor, innermost first (a picked bundle matches itself).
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

  # One archive can ship several formats side by side (a vendor zip often has
  # VST2 + VST3 + CLAP + LV2, plus presets), so install everything found, not
  # just the first bundle. Four levels covers the usual product/format wrapper
  # folders; the search never leaves the temporary extraction dir.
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
    # The .so INSIDE a VST3/CLAP/LV2 bundle is not a second plugin: glitch2's
    # VST3 bundle, for instance, wraps the same binary as its VST2 build.
    case "$lower" in
      *.vst3/*|*.clap/*|*.lv2/*) [[ $lower == *.so ]] && continue ;;
    esac
    # Cross-platform ZIPs ship Mac and Windows builds with the same bundle
    # name. Only the Linux build is installable here: a VST3 bundle must
    # contain a Contents/<arch>-linux directory, and a CLAP must be an ELF
    # shared object rather than a Windows PE .clap.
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
        # A bare Linux shared object is only a plug-in if it exports a VST
        # entry point — runtime DLL lookalikes shipped beside a plug-in are
        # not plugins and must not be registered as such.
        [[ -f $entry ]] || continue
        grep -aqE 'VSTPluginMain|GetPluginFactory' "$entry" 2>/dev/null || continue
        dest_dir="$VST_VST2"; kind=VST2
        ;;
      *) continue ;;
    esac
    # Native hosts scan LV2/VST3 bundles as directories and CLAP as a single
    # shared object; the inner *.vst3 of a bridged bundle is skipped above.
    if [[ $kind == CLAP || $kind == VST2 ]]; then
      [[ -f $entry ]] || continue
    else
      [[ -d $entry ]] || continue
    fi
    mkdir -p "$dest_dir"
    dest="$dest_dir/$(basename "$entry")"
    if [[ -e $dest ]]; then
      # Keep going: one already-present format must not block the others.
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
      # VST2 plug-ins that ship resources (skins, default banks) look for a
      # sibling <name>.res directory. glitch2.so without glitch2.res reports
      # "Missing resource files", so carry the whole folder over.
      stem="$(basename "$dest" .so)"
      while IFS= read -r res; do
        [[ -n $res ]] || continue
        cp -a "$res" "$dest_dir/" 2>/dev/null \
          && ok "resources installed: $(basename "$res") -> $dest_dir" \
          || warn "could not copy resources: $res"
      done < <(find "$(dirname "$entry")" -maxdepth 1 -mindepth 1 -type d \
                -iname "${stem}.*" -print 2>/dev/null | sort)
      # Some older VST2 .so files carry an executable stack, which recent
      # kernels/distros refuse to map. Clear it on OUR copy when patchelf is
      # there; no new dependency and the original archive is untouched.
      if command -v patchelf >/dev/null 2>&1; then
        patchelf --clear-execstack "$dest" >/dev/null 2>&1 \
          || warn "could not clear the executable stack on $dest"
      fi
      vst2_dest="$dest"
    fi
    [[ -n $label ]] || label="$(basename "$dest")"
    label="${label%.*}"
    ok "$kind plugin installed: $(basename "$dest") -> $dest_dir"
    # Register each copy in the log. The prefix is empty on purpose: a native
    # plug-in belongs to no wine prefix, and "" keeps "which prefix owns this"
    # honest instead of blaming whatever prefix was default at the time.
    # Native bundles now share the managed folders, so plugin_key() would
    # file them under "clap/…" / "vst3/…" (the Windows keys) instead of the
    # "native/<label>" key the scan and reconcile screens use. VST2 .so
    # files belong to the VST side and keep their plain plugin_key.
    if [[ $kind == VST2 ]]; then key="$(plugin_group_key_for "vst:so:$dest" "$dest")"; else key="$(plugin_group_key_for "native:$dest" "$dest")"; fi
    pending+=("$(printf '%s\t%s\t%s' "$key" "" "$dest")")
    printf '%s\n' "$dest"
    installed=$(( installed + 1 ))
  done

  # Vendor ZIPs often bundle preset banks next to the plug-in. They are not
  # plug-ins and hosts do not scan them, but the plug-in's own browser needs
  # them somewhere stable: put them under XDG data and, when a VST2 plug-in
  # was installed, link them beside it so the browser finds them immediately.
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
        local link="$VST_VST2/${label}_Presets"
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

# Non-destructive uninstall (same "never actually delete" spirit as
# quarantine_vst_file() above, separate quarantine dir since these are a
# different plugin universe entirely). Refuses system-path entries -- those
# came from pacman and go back through pacman.
uninstall_native_plugin() {
  local entry="$1" d owned=1
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_USER[@]}" "${NATIVE_VST3_DIRS_USER[@]}"; do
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
  ok "quarantined: $(basename "$entry") -> $qdir (files go to ~/.cache/audio-plugin-manager-quarantine, nothing is destroyed)"
}

# Enable/disable without uninstalling: every native-plugin host recognizes
# exactly the ".lv2"/".clap"/".vst3" suffix when scanning its folders, so
# appending ".disabled" makes a bundle invisible to every host without
# touching its contents; stripping the suffix re-enables it. Refuses
# system-path entries for the same reason uninstall does.
toggle_native_plugin_enabled() {
  local entry="$1" new
  case "$entry" in
    "$HOME"/.lv2/*|"$HOME"/.clap/*|"$HOME"/.vst3/*) ;;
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
    ok "disabled: $(basename "$entry")"
    printf '%s\n' "$new"
  fi
}

# ── Launch reconciliation ───────────────────────────────────────────────────
# On every launch the log and the disk are compared:
#   1. plugins listed in the log whose files are missing on disk are reported
#      (native info prompt — "in the log but not on this computer");
#   2. plugin files found on disk but not tracked in the log are offered as a
#      native checkbox list; the ticked ones get registered into the manager.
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

# "Scripts present on the computer but not in the log": show them as a native
# toggle (checkbox) list, register the ticked ones, remember the chosen ones.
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

# ── Native DAW path repair ───────────────────────────────────────────────────
# apm_fix_native_daw_paths — keep a native DAW pointed at what it can load.
#
# An older version of the first-run wizard added the shared WINDOWS plugin
# folders (<root>/vst, /vst3, /clap) to REAPER's vstpath. A native REAPER
# cannot load a Windows PE .vst3, so every one it finds there is cached as a
# failed scan — and REAPER keys that cache by BASENAME, so the failure hides
# the working yabridge bundle of the same name. That is the Kilohearts case:
# 35 kHs*.vst3 failures in reaper-vstplugins64.ini while every chainloader in
# ~/.vst3/yabridge was valid. The earlier correction only stopped ADDING those
# paths; the entries already written stayed. Remove them, and drop the
# failure-only cache lines so the chainloaders are scanned again.
apm_fix_native_daw_paths(){
  # Same location the wizard writes, so both agree even when XDG_CONFIG_HOME
  # is set to something else.
  local ini="$HOME/.config/REAPER/reaper.ini"
  [[ -f $ini ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  python3 - "$ini" "$VST_ROOT" "$HOME" >/dev/null 2>&1 <<'PY' || true
import os
import re
import shutil
import sys

ini, root, home = sys.argv[1], os.path.abspath(sys.argv[2].rstrip("/")), sys.argv[3]
windows_roots = {os.path.normpath(os.path.join(root, d)) for d in ("vst", "vst3", "clap")}
defaults = {
    "vstpath": [os.path.join(home, ".vst"), os.path.join(home, ".vst3")],
    "vst3path": [os.path.join(home, ".vst3")],
    "clappath": [os.path.join(home, ".clap")],
    "lv2path_linux": [os.path.join(home, ".lv2")],
}


def norm(p):
    p = p.strip().strip('"').rstrip("\\/")
    return os.path.normpath(os.path.expanduser(p)) if p else ""


def is_windows_root(p):
    # A wine prefix's Common Files path is just as unloadable as the shared one.
    return p in windows_roots or "/drive_c/" in p


src = ini + ".mosquito.bak"

with open(ini, encoding="utf-8") as f:
    lines = f.read().splitlines()

out = []
changed = False
for line in lines:
    key, sep, raw = line.partition("=")
    if not sep or key not in defaults:
        out.append(line)
        continue
    # REAPER Linux separates paths with ";" (older code split only on ","/"|",
    # which treated the whole list as one entry and never removed anything).
    keep = []
    for part in re.split(r"[;|,]", raw):
        p = norm(part)
        if not p or is_windows_root(p) or p in keep:
            continue
        keep.append(p)
    for d in defaults[key]:
        if d not in keep:
            keep.append(d)
    new = key + "=" + ";".join(keep)
    changed = changed or new != line
    out.append(new)

# The cache purge below must run even when `reaper.ini` is already clean: an
# earlier run that fixed the paths left the failure-only cache lines behind,
# and those still shadow the chainloaders.
if changed:
    # Keep the state the user actually had before this repair.
    shutil.copy2(ini, src)
    with open(ini, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")

# A cached failure has only a hash after "=", no plugin name/unique-id fields.
# Remove those so the next start retries the (now correct) chainloader.
for cache in ("reaper-vstplugins64.ini", "reaper-vstplugins.ini"):
    c = os.path.join(os.path.dirname(ini), cache)
    if not os.path.exists(c):
        continue
    with open(c, encoding="utf-8") as f:
        cached = f.read().splitlines()
    kept = [l for l in cached if not re.match(r"^[^=]+\.(vst3|so|clap)=[0-9A-Fa-f]+$", l)]
    if len(kept) != len(cached):
        with open(c, "w", encoding="utf-8") as f:
            f.write("\n".join(kept) + "\n")
PY
}

# apm_fix_xln_vst3_path — let XLN's plugins find their VST3 install again.
#
# The XLN installer stores the VST3 folder it was given in
# ProgramData/XLN Audio/XLN Online Installer/App/config.txt as a Windows path.
# Under yabridge the plugin is started with the canonical (Z:) path of the
# shared folder, so an old C:\... record makes Analog Lab/Addictive Drums abort
# with "Wrong binary location" and the DAW scan hangs. Rewrite it to the Z:
# path yabridge actually reports; the VST2/AAX entries stay untouched.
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

# ── Cleanup (one-shot, non-destructive) ──────────────────────────────────────
# "cleanup!" -- checks every plugin/log inconsistency in one pass instead of
# letting the startup dialog nag one at a time, then fixes them WITHOUT
# leaning toward deletion: the log and the files on disk are both treated as
# truth to keep.
#   1. missing plugins (in the log, files gone somewhere)   → KEPT in the log
#      (their tracked files are emptied -- stop flagging, entry stays);
#   2. untracked files on disk (orphans)                    → REGISTERED into
#      the log (the file stays, the log gains it), same as reconcile_tick_to_add;
#   3. a file tracked under several keys (duplicate refs)   → deduplicated,
#      kept only under its first key -- disk untouched;
#   4. dangling menu entries (.desktop whose standalone exe no longer exists)
#                                                           → removed (debris).
# The only deletion is that debris (a generated launcher for a file that is
# gone); real plugin files and log entries are never removed here.
# Last stdout line is a machine-readable JSON report; the actions script
# (`cleanup` command) uses `cleanup | tail -1` to get exactly it.
cleanup() {
  local -a kept=() registered=() desktops=() deduped=()

  # A native DAW must never be pointed at the shared Windows plugin folders:
  # see apm_fix_native_daw_paths. Idempotent, and also repairs the cache
  # entries that shadow the chainloaders. Runs on demand and after installs.
  apm_fix_native_daw_paths

  # 1. Missing: in the log, at least one tracked file, all absent on disk.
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

  # 2. Orphans: files on disk not tracked in the log.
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
  # Registering is not enough for a native host: yabridge must rebuild the
  # chainloaders it just learned about. (In an `if`: a bare
  # `((n)) && cmd` returns 1 when n is 0, and set -e would abort cleanup.)
  if ((${#registered[@]})); then apm_yabridge_sync; fi

  # 3. Duplicate file tracking: one path referenced by several keys. Keep it
  #    under the alphabetically-first key only; the disk is never touched.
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

  # 4. Dangling launchers: a generated .desktop for a standalone whose exe no
  #    longer exists on disk is pure debris (the launcher can only fail).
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

  # Machine-readable report -- only when something consumes it (stdout is not
  # a terminal; e.g. the actions script's `cleanup | tail -1`). Interactive
  # runs just show the human lines above.
  if [[ ! -t 1 ]]; then
    jq -nc \
      --argjson kept "$(printf '%s\n' "${kept[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson registered "$(printf '%s\n' "${registered[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson desktops "$(printf '%s\n' "${desktops[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson deduped "$(printf '%s\n' "${deduped[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      '{kept:$kept,registered:$registered,desktops:$desktops,deduped:$deduped}'
  fi
}

# Permanently empty the two quarantine folders where uninstalls park files
# instead of deleting them (~/.cache/vst-quarantine for Windows/VST plugins,
# ~/.cache/audio-plugin-manager-quarantine for native LV2/CLAP/VST3 bundles).
# Deliberately destructive — the parked files are gone for good, so the
# caller (the Go TUI) double-confirms first. Human ok()/warn() lines to
# stdout always, then a machine-readable report when stdout is not a
# terminal (the actions script's `empty_quarantine | tail -1`):
#   {"dirs":[{"dir":"/abs/path","removed":N},...]}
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
    ok "quarantine emptied: $d ($remains entr(y/ies) permanently deleted, ${bytes:-0} bytes)"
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

# ── Interactive menu ────────────────────────────────────────────────────────
# Omarchy's app launcher shows a "Launching <app>…" OSD (AppLibrary.qml) that
# only closes when an app opens a toplevel window. This menu opens none, so the
# OSD would linger the whole session; close it best-effort a few times around
# the launch window instead.
suppress_launch_osd() {
  command -v omarchy-shell >/dev/null 2>&1 || return 0
  ( for _ in 1 2 3 4; do sleep 1; omarchy-shell -q osd close >/dev/null 2>&1; done ) &
}

# Flat prefs file (same load_prefs/save_prefs shape as the sibling
# mosquito-move-manager module's lib-move-manager-core.sh — one shared
# convention across both managers rather than a second, different
# persistence mechanism). The file-picker preference (above) stays its own
# single-value file — already deployed and working, no reason to migrate
# it into this one too.
load_prefs() {
  HIDE_VST2="false"
  HIDE_32BIT="false"
  PLUGIN_SORT_MODE="vendor"   # vendor (default) | name | format | date
  # How yabridged plugin EDITOR windows are managed. "hyprland" (the
  # Omarchy way): the editor surface is a plain toplevel Hyprland handles
  # itself — the current default everywhere. "classic" adds a static
  # Hyprland rule so wine plugin editors float with normal system
  # decorations (the "plasma/gnome-style frame" the user asked for, since
  # plain XWayland editor windows without it refuse interaction on this
  # setup).Configured in Settings; applies to future installs and to a
  # freshly written yabridge toml (see apply_plugin_handler).
  PLUGIN_WIN_HANDLER="hyprland"  # hyprland | classic
  PLUGINS_ROOT=""
  DOWNLOADS_DIR="$HOME/Downloads"   # default plugin installation file directory
  # Explicit "use this prefix for installs / for launching" choice, empty when
  # the automatic rule (a prefix that owns plugins, else ~/.wine-vst) decides.
  # See default_prefix().
  DEFAULT_PREFIX=""
  WIZARD_DONE=0   # 1 once the first-launch wizard has run (actions wizard-set-root)
  [[ -f $PREFS_FILE ]] && source "$PREFS_FILE" || true
  [[ ${WIZARD_DONE:-0} == 1 ]] && WIZARD_DONE=1 || WIZARD_DONE=0
  case "${PLUGIN_WIN_HANDLER:-}" in hyprland|classic) ;; *) PLUGIN_WIN_HANDLER="hyprland" ;; esac
  # A DEFAULT_PREFIX pointing at a directory that no longer exists is dropped
  # rather than honoured: default_prefix() would otherwise keep handing a dead
  # path to the installer, and wine would create it silently.
  if [[ -n ${DEFAULT_PREFIX:-} && ! -d ${DEFAULT_PREFIX:-} ]]; then
    DEFAULT_PREFIX=""
    save_prefs
  fi
  if [[ -z $PLUGINS_ROOT ]]; then
    # First run under this version: an existing install already has real
    # plugin files under the legacy default ($HOME/VST) -- keep using it
    # rather than silently switching underneath it (would orphan
    # yabridgectl's plugin_dirs and the state log's file tracking without
    # an explicit migration); a genuinely fresh install starts directly at
    # the new unified default. Either way this is saved once so it's a
    # stable decision from here on -- the only thing that changes it again
    # is an explicit migrate_plugins_root() call (Settings -> Plugins
    # folder).
    if [[ -d "$HOME/VST" ]] && find "$HOME/VST" -mindepth 1 -type f -print -quit 2>/dev/null | grep -q .; then
      PLUGINS_ROOT="$HOME/VST"
    else
      PLUGINS_ROOT="$HOME/Music/Audio Plugins"
      init_plugins_root
    fi
    save_prefs
  elif [[ "$PLUGINS_ROOT" == "$HOME/VST" || "$PLUGINS_ROOT" == "$HOME/Music/Plugins" ]] \
      && ! find "$PLUGINS_ROOT" -mindepth 1 -type f -print -quit 2>/dev/null | grep -q .; then
    # A legacy root that never accumulated any real plugin files (only the
    # empty per-format subfolders, like a half-initialized setup): point the
    # manager at the new default instead of leaving it aiming at an empty
    # legacy path -- non-destructive, nothing to move.
    PLUGINS_ROOT="$HOME/Music/Audio Plugins"
    init_plugins_root
    save_prefs
  fi
  apply_plugins_root
  # An empty legacy ~/VST is only clutter now; drop it every launch so a
  # half-initialized old root cannot linger. A root with real plugins stays.
  apm_clean_empty_legacy_vst_root
  # NOTE: deliberately NO apply_plugin_handler here. Loading prefs (every
  # status/list/launch invocation) must never touch ~/.config/hypr/hyprland.lua
  # — doing so rewrote the Omarchy config and triggered a hyprctl reload on
  # every launch, which the user experienced as "my Hyprland config reset when
  # I opened the manager". The handler rule block is written ONLY when the
  # user actually flips the Plugin window handler setting (set_plugin_handler)
  # or when a per-plugin fix is applied/removed (fix_apply/fix_remove ->
  # fix_write_block).
}

# Fresh root layout for the plugins folder: one Music-level folder holding
# one lowercase per-format subfolder, all created up-front so the manager
# (and any DAW pointed at it) has a complete structure from day one.
init_plugins_root() {
  mkdir -p "$PLUGINS_ROOT"/{vst,vst3,clap,lv2}
  set_plugins_root_icon "$PLUGINS_ROOT"
}

# Best-effort custom folder icon (reuses the app's own deployed icon) for a
# freshly created PLUGINS_ROOT, via GVFS metadata (gio) -- respected by
# Nautilus/GTK file managers and pickers; a no-op where gio or the icon
# file isn't available (e.g. superfile, the terminal FM this module's own
# setup defaults to, has no concept of folder icons at all -- this is
# purely for anyone who also browses the folder graphically).
set_plugins_root_icon() {
  local dir="$1" icon="$HOME/.local/share/icons/hicolor/256x256/apps/mosquito-audio-plugin-manager.png"
  command -v gio >/dev/null 2>&1 || return 0
  [[ -f $icon ]] || return 0
  gio set "$dir" metadata::custom-icon "file://$icon" >/dev/null 2>&1 || true
}

# sanitize_path_pref strips terminal escape sequences and control bytes from
# a path about to be persisted. A folder picker running inside this terminal
# (superfile, zenity portal stdout capture) once wrote its own alt-screen
# init/exit bytes into DOWNLOADS_DIR, and every later render of the settings
# row re-emitted them — including ESC[?1049l, which kicks the terminal OUT of
# the TUI's alt-screen mid-frame and breaks the display permanently. A real
# path never contains these bytes, so stripping is always safe; the value is
# returned on stdout.
sanitize_path_pref() {
  # NOTE: one bracket class per expression — this sed silently fails a
  # substitution whose pattern holds two adjacent classes ([..][..]), so the
  # textbook single-regex CSI matcher does nothing here. OSC first (it holds
  # letters inside), then ESC + non-letters + letter (CSI and friends), then
  # ESC + any one char for strays, then the C0 controls and DEL.
  printf '%s' "$1" | sed -e 's|\x1b\][^\x07]*\x07||g' -e 's|\x1b[^a-zA-Z]*[a-zA-Z]||g' -e 's|\x1b\[[- !"#$%&'"'"'()*+,.0-9:;<=>?]*||g' -e 's|\x1b.||g' -e 's|\x1b||g' | tr -d '\000-\012\014-\037\177'
}

save_prefs() {
  mkdir -p "$(dirname "$PREFS_FILE")"
  PLUGINS_ROOT="$(sanitize_path_pref "$PLUGINS_ROOT")"
  DOWNLOADS_DIR="$(sanitize_path_pref "$DOWNLOADS_DIR")"
  DEFAULT_PREFIX="$(sanitize_path_pref "$DEFAULT_PREFIX")"
  cat > "$PREFS_FILE" <<EOF
HIDE_VST2="$HIDE_VST2"
HIDE_32BIT="$HIDE_32BIT"
PLUGIN_SORT_MODE="$PLUGIN_SORT_MODE"
PLUGINS_ROOT="$PLUGINS_ROOT"
DOWNLOADS_DIR="$DOWNLOADS_DIR"
PLUGIN_WIN_HANDLER="$PLUGIN_WIN_HANDLER"
DEFAULT_PREFIX="$DEFAULT_PREFIX"
WIZARD_DONE="$WIZARD_DONE"
EOF
  write_dir_readme
}

# apply_plugin_handler: install/remove the STATIC Hyprland rules that make
# wine plugin editor windows behave like classic GTK/Qt windows (floating,
# with the system title bar — the "plasma/gnome-style frame" that lets
# their GUIs receive interaction under this compositor; several yabridged
# editors were reported inert before this toggle). Written into Omarchy's
# own hyprland.lua between label markers, so re-running the flip removes
# and rewrites exactly its own block, idempotently. handler="hyprland"
# removes the block (Hyprland's own tiling manages the editors).
apply_plugin_handler() {
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — plugin-handler rules skipped"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  # Idempotent strip of our labeled block. SAFE by construction: it drops
  # ONLY the known handler lines (its markers, its comment lines, its one
  # o.window rule) line by line — never a regex that can span unrelated
  # content. The previous "legacy" regex (`start marker .. first o.window`)
  # could delete the whole Omarchy preamble when a stray marker sat above
  # it, gutting hyprland.lua (the "emergency mode" bug).
  #
  # GUARD: the ORIGINAL file's preamble is captured first and the write is
  # refused only when the strip would DROP a preamble that WAS present. The
  # old guard tested the post-strip result for the literal tokens and so
  # false-positived ("refusing to write a gutted hyprland.lua") on any valid
  # config that legitimately has neither token, and never actually protected
  # anything when the original was already empty. Writing an empty result is
  # refused outright.
  #
  # The old drop entry for the `-- "\\."` comment line spelled the pattern
  # with ONE backslash, so it never matched the line the block actually
  # emits (two backslashes) — every run re-appended that comment, leaving
  # the repeating "-- \\." lines the user saw. The pattern below matches the
  # real line.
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
    # Silent on purpose: this runs from set_plugin_handler (the user just
    # confirmed the change) and `ok` writes to stdout — printing here would
    # pollute the JSON command output the Go TUI parses (status-json,
    # list-all-plugins, …). The user-visible confirmation is
    # set_plugin_handler()'s own msg.
  fi
  # Reload Hyprland ONLY when the file really changed. This used to run on
  # EVERY actions invocation because load_prefs() called it; an unconditional
  # `hyprctl reload` re-applied the whole config (monitors/autostart/rules)
  # and read as "opening the manager reset my Hyprland config". The call was
  # removed from load_prefs entirely, and even here an unchanged file is a
  # no-op.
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

# ── Plugin fixes ────────────────────────────────────────────────────────────
# A fix is a small, independently idempotent rule block written into
# ~/.config/hypr/hyprland.lua between its own markers
# (-- >>> mosquito_fix_<id> .. -- <<< mosquito_fix_<id>). The applied state
# (which plugin a fix was applied for) lives in fixes.json; the Lua block is
# always regenerated from that state, so re-applying or removing cannot stack
# duplicate rules. Global fixes (scope=global) ignore the plugin and use the
# synthetic "__global__" marker so they are applied at most once.
fixes_state_init() {
  mkdir -p "$(dirname "$FIXES_STATE")" 2>/dev/null || true
  [[ -f $FIXES_STATE ]] || printf '%s\n' '{"applied":{}}' > "$FIXES_STATE"
}

# id|title|scope|description|category|plugin — one fix per line. The
# category is the picker's expanded-folder heading ("▾ Plugin windows"), so
# fixes that belong together are visually grouped and a whole category can be
# toggled with one key. The optional 6th field names the product a fix is
# specific to (e.g. "CrispyTuner"); the TUI groups such fixes under their
# "<Product> specific" category and does NOT tag the row again — the category
# already names the product. A plugin-specific fix is NEVER hidden: it stays
# visible and selectable for every plugin, since the same Wine issues can
# show up elsewhere. Fixes with an empty 6th field are generic. Fields 1/2/3
# must keep their fixed index (fix_id_valid/fix_scope_of/fix_title_for).
# id|title|scope|description|category|plugin|recommended
# `plugin` is empty for a fix that applies to any known Wine plugin; otherwise it
# is the product it belongs to. `recommended` is yes only when applying the fix is
# what is actually known to make the plugin work HERE -- it is the difference
# between "this fix exists" and "this fix is what your problem is". The wizard
# marks recommended ones so a fix the user did not ask for is never presented as
# an equal candidate next to the one that matters.
# The fix catalog. Columns, pipe-separated:
#   id | title | scope (global|plugin) | description | category | product | rec (yes|no) | vst
#
# The LAST column is which plugin format a fix applies to: "any" (the default,
# omitted below means any) applies to the product's VST2 AND VST3 copies at
# once, while "vst2" or "vst3" restricts it to that one format. It matters
# because a fix is recorded per PRODUCT STEM, not per file: one entry covers
# both formats at once, which is what a user means by "apply the fix to this
# plugin" — the editor windows of the VST2 and the VST3 copy are the same
# window and need the same rule. Only a genuinely one-format fix (a patch that
# rewrites a .vst2 binary) says so, and its row is tagged so the restriction is
# visible instead of implied.
fixes_catalog() {
  cat <<'FIXCAT'
wine_gui_input|Wine plugin GUI input (Hyprland/XWayland)|plugin|Plugin editor windows float, unblurred and receive XWayland input even when the plugin asks not to (fixes inert / non-clickable GUIs such as CrispyTuner in Bitwig or REAPER). Applied per plugin, matched on the window title because these editors usually have an empty class. The rule is written per plugin you tick it on, so it belongs to ANY plugin — CrispyTuner is the case it was found on, not the only one it helps.|Plugin windows||yes|any
wine_tooltip|Ableton/Wine hover tooltips|plugin|Keeps the hover tooltips Wine plugins (e.g. CrispyTuner) create inside Ableton floating, unblurred, animation-free and never focused, so hovering them stops stealing input from the plugin. Applied once, independently of the chosen plugin.|CrispyTuner specific|CrispyTuner|yes|any
msvc_runtime|Install the Microsoft C++ runtime in the DAW prefixes|plugin|Some plugins need a Microsoft DLL that Wine only stubs. smart:gate is the case: its only import that smartEQ4 does not have is MSVCP140_ATOMIC_WAIT.dll, and Wine ships a stub for that name in every runtime, so the plugin fails to map its image and the host reports error 299 (STATUS_PARTIAL_COPY) for both its VST2 and its VST3, which is how a scan crash with a perfectly intact plugin looks. The prefixes are detected rather than assumed: the one Ableton is installed in, and the one the plugins were installed in. Recorded per plugin; the effect is per prefix.|Plugin data||yes|any
prefix_data|Link the plugin data into every wine prefix|plugin|A Windows plugin is not prefix-independent. The Kilohearts kHs*.vst3 are 240 KB stubs that call LoadLibrary for HeartCore, a single 74 MB DLL the installer drops under ProgramData/Kilohearts, and the iZotope bundles point their Cores and Presets back at Program Files/iZotope. Those paths live INSIDE the prefix, so a DAW running under a prefix that lacks them reports Could not load HeartCore or missing impulse response files while the plugin files themselves are perfectly fine in the shared store. This links the vendor data from the prefix that owns it into the others, and sets an incomplete copy aside instead of keeping it, because a partial install leaves a populated folder missing exactly the load-bearing file. Recorded per plugin like the GUI-input fix: the effect is machine-wide, the record says which plugin was verified.|Plugin data||yes|any
cursor_no_warp|Stop the cursor recentering|global|Hyprland 0.56.2 has no per-window warp rule: this is a GLOBAL cursor option (cursor:no_warps + cursor:persistent_warps). Affects the whole desktop, not just Wine — only enable after confirming the recentering is Hyprland focus-warp and not Wine's own pointer handling.|Cursor||no|any
FIXCAT
}

fix_id_valid() { fixes_catalog | cut -d'|' -f1 | grep -qx -- "$1"; }
fix_scope_of() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $3}'; }
fix_title_for() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $2}'; }
# yabridge_check_json
# A precise answer to "is 32-bit bridging set up, and if not why not".
#
# This exists because two different things are both called "32-bit support" and
# only one of them can be missing.  32-bit VSTs need *both* a 32-bit Wine and a
# 32-bit yabridge host; installing one without the other changes nothing, and
# `yabridgectl` reports only the host.  On Arch the `yabridge` package ships
# yabridge-host.exe and its .so and nothing else, and there is no lib32-yabridge
# in the repositories, so the host cannot simply be installed -- a 32-bit mingw
# build of it is the only route.  Saying "install lib32-wine-staging" (the advice
# this replaced) would have left the host missing and the error unchanged.
yabridge_check_json() {
  local host64="" host32="" wine32="" wine64="" pkg="" missing=() howto=()
  if command -v yabridgectl >/dev/null 2>&1; then
    host64="$(command -v yabridge-host.exe 2>/dev/null || true)"
    [[ -z $host64 ]] && host64="$(ls /usr/bin/yabridge-host.exe 2>/dev/null || true)"
    # Our own master build (the driver's canonical home) supersedes the
    # distro package; report it as the real source of the 64-bit host.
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

  # Which wine runtimes can load 32-bit PE files at all?  i386-unix is the marker:
  # a 64-bit-only build has no way to start a 32-bit process under it.
  # Report only the runtime in use plus the system one.  Listing every
  # wine-* directory under ~/.local/opt also lists the transaction and rollback
  # copies left by previous updates, which buries the one that matters.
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

# plugin_health_json <name-or-path>
# Reports what is actually true about one plugin, rather than what a window rule
# could change.  The fixes catalog is entirely Hyprland window decoration, so it
# has nothing to say about the two failures that actually happen here: an editor
# that crashes because it needs DirectComposition, and a plugin that yabridge
# cannot load because the binary is not in the shared folder.  Those are setup
# facts, and a diagnostic that only knew about window rules would report
# "healthy" for both.
#
# Checks, in order of how badly they break things:
#   payload     the shared folder has a real binary, not just an uninstaller
#   runtime     the active wine runtime is the one the product needs
#   bridge      yabridge is registered for the plugin's type
#   host32      a 32-bit host exists, for 32-bit VSTs
plugin_health_json() {
  local name="$1" base problems=() notes=()
  base="$(basename "$name")"
  local low; low="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"

  # ── payload: does the shared folder hold something loadable? ──
  # Matched against the real shared roots (VST_VST3 and friends), not a guessed
  # PLUGIN_ROOT: with the wrong variable every plugin came back "no payload",
  # including Serum2, whose .vst3 is sitting in the shared folder.
  local found=0 kind="" stem hit
  # compare on a normalised stem so "smartEQ4" also matches "smarteq"
  stem="$(printf '%s' "$base" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  [[ -n $stem ]] || stem="$low"
  for root in "$VST_VST3" "$VST_VST2" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r hit; do
      [[ -n $hit ]] || continue
      found=1
      # A VST2 is a plain .dll -- there is no ".vst2" file extension. Matching
      # only *.vst3|*.vst2|*.clap made a perfectly good, yabridge-synced VST2
      # (smartEQ4.dll) report "no loadable binary in the shared plugin folders".
      case "$hit" in *.vst3) kind="vst3" ;; *.dll) kind="vst2" ;; *.vst2|*.clap) kind="${hit##*.}" ;; esac
    done < <(find "$root" -maxdepth 2 \( -name '*.vst3' -o -name '*.dll' -o -name '*.vst2' -o -name '*.clap' \) 2>/dev/null |
             awk -v want="$stem" '{ n=$0; gsub(/[^[:alnum:]]/,"",n); n=tolower(n);
                                     if (index(n, want) || index(want, n)) { print; exit } }')
  done
  local shared="$found"

  if (( ! found )); then
    problems+=("no loadable binary in the shared plugin folders (only an uninstaller was installed, or the installer never wrote the VST)")
  fi

  # ── the binary may be sitting in the quarantine ──
  # An uninstall MOVES the plugin aside instead of deleting it (that is the
  # whole point of ~/.cache/vst-quarantine), so the usual verdict "the installer
  # never wrote the VST" is wrong in that case and the useful advice is not
  # "reinstall" but "move it back". smartEQ4 was exactly this: the VST2 and VST3
  # binaries are 77 MB files in a quarantine dir, while every symlink in
  # ~/.vst{,3}/yabridge points at a target that no longer exists.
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

  # ── yabridge entries that point at nothing ──
  # A plugin can look installed -- there is a .so, a directory, a name in
  # yabridge's tree -- while its shared-folder binary has been deleted, and then
  # the host is simply not there.  `yabridgectl status` will not mention it
  # either, because the listing is built from the files it can resolve.  This is
  # exactly the smartEQ4 state: the wrapper .so and the yabridge directory are
  # both present and the plugin still cannot load, because the .dll symlink is
  # dangling.  A stale link is worth naming explicitly, because "reinstall" is
  # the wrong advice when the real fix is relinking.
  local stale=0 stale_where=""
  for yb in "$HOME/.vst/yabridge" "$HOME/.vst3/yabridge" "$HOME/.clap/yabridge"; do
    [[ -d $yb ]] || continue
    while IFS= read -r entry; do
      [[ -n $entry ]] || continue
      # Compare case-insensitively: the file on disk is "smartEQ4.dll" while the
      # normalised stem is "smarteq4", so a plain glob never matched and the
      # dangling link went unreported.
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

  # ── runtime ──
  # Ask known-plugins.tsv which runtime this product's editor needs, instead of
  # hard-coding "serum/xfer": the hard-coded pair left every other DComp editor
  # (smartEQ among them) with a null wantRuntime, so the health check could not
  # warn that it was running under a wine that cannot create its editor. The
  # heuristic stays as a fallback for a product the table has no row for yet.
  local want_rt="" active
  want_rt="$(recommended_runtime_for "$base" 2>/dev/null || true)"
  if [[ -z $want_rt && ( $low == *serum* || $low == *xfer* ) ]]; then
    want_rt=ableton
  fi
  active="$(apm_wine_runtime 2>/dev/null || echo system)"
  if [[ -n $want_rt && $active != "$want_rt" ]]; then
    problems+=("needs the '$want_rt' wine runtime (DirectComposition); the active one is '$active'")
  fi
  if [[ $want_rt == ableton && ! -x "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine" ]]; then
    problems+=("the '$want_rt' runtime is recommended but not installed on this machine")
  fi

  # ── 32-bit host ──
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

# fixes_for_installer_json <installer-path>
# The fixes worth *offering* for this installer, before it has been run.  This is
# the "propose fixes by default" path: the wizard calls it right after the prefix
# question so the fixes are a decision the user makes up front rather than
# something they have to go looking for afterwards.
#
# Only fixes that can apply at this point are returned.  A fix that needs the
# plugin to be installed (per-plugin window rules matched on the live window
# title) is still listed, but flagged needsInstalled, because offering to match a
# window that does not exist yet would be a promise the code cannot keep.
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
    # Generic fixes apply to any known wine plugin; a product-specific fix only
    # when this installer is that product.  A plugin we do not recognise gets
    # nothing: guessing would be worse than silence.
    if [[ -z $plugin ]]; then
      [[ -n $token ]] || continue
    elif [[ -n $token ]]; then
      local low; low="$(printf '%s' "$token")"
      case "$plugin" in
        # the token is the detection key, the plugin field the product name;
        # accept either spelling, case-insensitively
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

# Plugin labels recorded for a fix id.
fix_applied_plugins() {
  fixes_state_init
  jq -r --arg id "$1" '.applied[$id] // [] | .[]' "$FIXES_STATE" 2>/dev/null
}

# fix_is_global_applied — is this GLOBAL fix on, regardless of plugin?
#
# Its own predicate rather than a special case of fix_applied_plugins. The
# marker "__global__" is filtered out of every per-plugin list on purpose (a
# global cursor option must not light up every plugin row), which had the side
# effect that the ONLY record of a global fix being on was that same filtered
# list — so it was empty, and "applied" and "never applied" were the same thing
# to the TUI. cursor_no_warp ended up with an EMPTY list, which is a state the
# apply path can no longer even produce: fix_apply writes "__global__".
#
# So the answer is read where it is written, not inferred from a list that was
# deliberately emptied.
fix_is_global_applied() {
  fixes_state_init
  local r
  while IFS= read -r r; do
    [[ $r == __global__ ]] && return 0
  done < <(fix_applied_plugins "$1")
  return 1
}

# fixes_applied_plugins — every plugin stem (fix_plugin_canonical form) that
# has at least one fix recorded as applied. A "__global__" entry is skipped:
# a global fix is not a per-plugin signal, so it must not light up every row.
# Feeds the fixes plugin chooser's accent indicator (list-applied-fix-plugins).
fixes_applied_plugins() {
  fixes_state_init
  jq -r '.applied // {} | to_entries[] | .value[]' "$FIXES_STATE" 2>/dev/null |
    while IFS= read -r p; do
      [[ -n $p && $p != __global__ ]] || continue
      fix_plugin_canonical "$p"
    done | fix_dedupe_stems | sort -f -u
}

# fixes_state_path_of <plugin> — the bare plugin path behind a picker value
# ("vst:<type>:<path>", "native:<path>", "win:<path>") or a plain path.
fixes_state_path_of() {
  local p="$1"
  case "$p" in
    vst:*)    p="${p#vst:}"; p="${p#*:}" ;;
    native:*) p="${p#native:}" ;;
    win:*)    p="${p#win:}" ;;
  esac
  printf '%s\n' "$p"
}

# fix_plugin_canonical <plugin> — the stable per-plugin key a fix is recorded
# under: the product stem (basename minus extension), the same shape
# install_plugin() passes to apply_known_fixes_for(). Reducing every
# self-describing value ("vst:<type>:<path>", "native:<path>", "win:<folder>",
# a bare path, or a bare stem) to this one key is what makes fixes.json
# independent of the picker shape a change arrived in — and, for
# wine_gui_input, makes the generated title regex match the editor WINDOW
# TITLE (the product name) instead of the full "vst:vst3:/…" path. The
# synthetic "__global__" marker passes through untouched.
fix_plugin_canonical() {
  local p="$1" path stem
  [[ $p == __global__ ]] && { printf '%s\n' "$p"; return 0; }
  # Inlined, and with ${path##*/} instead of basename.
  #
  # This runs once per plugin in the applied-fix list, and the nested "$(…)" plus
  # the basename process was three forks per plugin — about 130 ms to answer
  # "which plugins carry a fix" for a suite of twenty. The logic is a handful of
  # prefix strips and a basename that the shell can do itself.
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

# fix_applied_for_plugin <fix-id> <plugin> — is the fix recorded as applied
# for this plugin? Both sides are canonicalized, so EVERY representation the
# state may hold (the full self-describing picker value, the bare plugin path,
# or the product stem install-time known fixes are recorded under) matches
# EVERY query shape — fixing the old one-way bug where a full value stored by
# the TUI never matched a stem query, leaving an applied fix unchecked and
# reporting "no change" on re-apply. A "__global__" entry also counts, so a
# global rule (or one mis-recorded globally) still reads as applied.
#
# The comparison is CASE-INSENSITIVE, and that is not cosmetic. An
# install-time fix is recorded under the known-plugins.tsv key, which is
# lowercase by convention ("crispytuner"), while every later query uses the
# real product stem ("CrispyTuner"). Compared exactly, an install that had
# already applied wine_gui_input read back as NOT applied, so the TUI offered
# it again, the user re-applied it under the proper name, and fixes.json ended
# up holding the same plugin twice. Matching case-insensitively makes the two
# spellings one entry everywhere.
fix_applied_for_plugin() {
  local id="$1" plugin="$2" want stored
  want="$(fix_plugin_canonical "$plugin")"
  # Fold BOTH sides: comparing a raw "CrispyTuner" against a lowercased
  # "crisryptuner" never matches, which would leave every install-time fix
  # reading as not applied.
  want="${want,,}"
  while IFS= read -r stored; do
    [[ -n $stored ]] || continue
    [[ $stored == __global__ ]] && return 0
    stored="$(fix_plugin_canonical "$stored")"
    [[ "${stored,,}" == "$want" ]] && return 0
  done < <(fix_applied_plugins "$id")
  return 1
}

# fix_token_stem <known-plugins key> — the product stem the manager itself
# knows this plugin by, or the key unchanged when it cannot be resolved.
#
# The table's keys are lowercase slugs chosen for MATCHING ("crispytuner",
# "smart:eq"), not for display. Recording a fix under the slug writes
# "crispytuner" into fixes.json and into the "applied for:" comment of the
# generated Hyprland rule, where the product's real name belongs. This looks
# the stem up among the plugins the manager has on record (it is called after
# the plugin was registered), so an install-time fix is recorded the way every
# later query will look for it.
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

# fix_dedupe_stems — reads plugin entries on stdin, one per line, and writes
# back only the first spelling of each case-insensitive duplicate.
#
# A fix is recorded per PRODUCT STEM, never per plugin file, so a product
# shipped as both a .vst2 and a .vst3 is ONE entry and the fix reaches both (the
# rules match the editor's window TITLE, which carries the product name, not
# the file). What broke the one-entry rule was spelling: state written by
# different installs had drifted to "CrispyTuner" AND "crispytuner", and
# jq's `unique` compares exactly, so both survived. The result was a duplicated
# plugin row, a doubled title regex, and two rule lines for one product. This
# collapses them, keeping the first spelling seen.
fix_dedupe_stems() {
  awk '{ k = tolower($0); if (!(k in seen)) { seen[k] = 1; print } }'
}

# fix_set_applied_list <fix-id> <plugin...> — replaces the recorded plugin
# list for a fix id with exactly the given entries (already canonical).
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

# list-plugin-fixes <plugin>: every fix with an "applied" flag for that plugin.
fixes_for_plugin_json() {
  local plugin="$1" id title scope desc category pfix rec vst applied
  # LV2 bundles get no fixes, ever: every fix in the catalog is a Wine /
  # Windows-plugin affair (prefix data, MSVC runtimes, XWayland window
  # rules for Wine editors). Offering them on a native LV2 — and worse,
  # recording them as applied — would be a lie either way, so the list is
  # empty before the catalog is even read.
  case "$plugin" in
    *.lv2|*.lv2.disabled) return 0 ;;
  esac
  while IFS='|' read -r id title scope desc category pfix rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    applied=false
    # One matcher for both scopes now: fix_applied_for_plugin treats a
    # "__global__" record as applied for any plugin (so a global fix is
    # globally on and a global-but-recorded-per-plugin fix still lights up
    # for that plugin), and a per-plugin record matches only its plugin.
    fix_applied_for_plugin "$id" "$plugin" && applied=true
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" --arg category "$category" --arg plugin "$pfix" --arg vst "$vst" --argjson applied "$applied" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,plugin:$plugin,applied:$applied,vst:$vst}'
  done < <(fixes_catalog)
}

# RE2/Lua-safe rendering of a plugin name into a Hyprland title regex.
# fix_re_escape — escape a plugin name for BOTH engines that see it.
#
# The title goes into hyprland.lua as a Lua string that is ALSO a regex, so it
# has to satisfy two different sets of rules at once:
#
#   * the regex engine wants the metacharacters escaped: \( \. \* \+ …
#   * Lua 5.4 accepts ONLY \" and \\ as escapes. ANY other \<char> is an
#     "invalid escape sequence" and the whole config file fails to load.
#
# re.escape() alone produced the second kind, so a plugin with a space or a
# dash in its name — which is most of them, "FabFilter Pro-C 2" — wrote
# "FabFilter\ Pro\-C\ 2" and took hyprland.lua down with
#
#   invalid escape sequence near '"(?i).*FabFilter\ '
#
# This was not a regression from the vendor-wide fix apply, it was a latent bug
# it exposed: fixes used to be applied one plugin at a time, so the names that
# reach this function were mostly single words and the bad escapes never landed
# in the file.
#
# So: escape for the regex, then express every escape Lua cannot carry as a
# character class instead — "[(]" means the same thing to the regex as "\(" and
# needs no backslash at all. Space, dash, slash, underscore and dot are not
# regex metacharacters, so they are emitted bare rather than escaped at all.
# fix_re_escape — escape a plugin name for BOTH engines that see it.
#
# The title lands in hyprland.lua as a Lua string that is ALSO a regex, so it
# has to satisfy two rule sets at once:
#
#   * the regex engine wants its metacharacters escaped
#   * Lua 5.4 accepts ONLY \" and \\ as escapes. Any other \<char> is an
#     "invalid escape sequence" and the WHOLE config file fails to load.
#
# re.escape() alone produced the second kind, so a plugin with a space or a
# dash in its name — which is most of them, "FabFilter Pro-C 2" — wrote
# "FabFilter\\ Pro\\-C\\ 2" and took hyprland.lua down with
#
#   invalid escape sequence near '"(?i).*FabFilter\\ '
#
# That was not a regression from the vendor-wide fix apply, it was a latent bug
# it exposed: fixes used to be applied one plugin at a time, so the names that
# reached this function were mostly single words and the bad escapes never made
# it into the file.
#
# So: escape for the regex, then express every escape Lua cannot carry as a
# CHARACTER CLASS instead — "[(]" means the same to the regex as "\\(" and
# needs no backslash at all. Space, dash, slash, underscore and dot are not
# regex metacharacters, so they are emitted bare rather than escaped.
#
# "^" gets "[a^]" rather than "[^]": a caret FIRST in a class is negation, so
# "[^]" is an unterminated set and takes the file down. Anywhere but first it
# is a plain literal.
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

# fix_render_rules <fix> <plugin...> — the Lua body (comments + rules) for a
# fix. For global fixes the plugin list is ignored.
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
        # Canonicalize here too, so a state written by an older build (full
        # "vst:vst3:/…" value) still emits a title regex that matches the
        # editor window title (the product stem) instead of the file path.
        esc="$(fix_re_escape "$(fix_plugin_canonical "$p")")"
        # Match the editor's REAL title, which is host-prefixed, e.g.
        # "VST3: CrispyTuner (CrispyAudio) - Track 1" in REAPER — an anchored
        # "^CrispyTuner" never matched (the user's inert-GUI bug). Case-
        # insensitive substring on the product name.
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
    prefix_data)
      # Not a window rule: this one acts on the filesystem, inside fix_apply.
      # Rendering nothing is what keeps hyprland.lua free of an empty block.
      ;;
    msvc_runtime)
      # Likewise: a prefix-side install, no window rule.
      ;;
  esac
}

# fix_link_prefix_data -- link the vendor support data into every wine prefix
# that runs a DAW, from the prefix that owns it.
#
# Runs the shared linker, which is the same code the audio-stack setup uses, so
# an install-time repair and a setup-time repair cannot drift apart.
# apm_daw_prefixes -- the wine prefixes that actually run a DAW, one per line.
#
# Detected by content, not by name. Hardcoding ~/.wine-ableton and ~/.wine-vst
# would be the same class of assumption that produced the original bugs: a user
# with Ableton somewhere else, or a second VST prefix, would get the runtime
# installed into prefixes nobody runs while the one that matters stayed broken.
#
#   * The plugin prefix is the one that holds the vendor support data, i.e. the
#     one an installer actually wrote into (HeartCore, the iZotope Cores).
#   * The Ableton prefix is the one carrying Ableton's own per-user state, which
#     is what makes it recognisable without trusting its directory name.
apm_daw_prefixes() {
  local pf
  # The load-bearing file, not "the folder has files in it": a partial install
  # leaves a populated ProgramData/Kilohearts with no HeartCore in it, and
  # picking that prefix would target the broken one.
  # NOT a symlink: once the data linker has done its job, every prefix resolves
  # HeartCore, and the one that merely POINTS at it would win a naive test. The
  # owner is the prefix holding the bytes.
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
  # The installed Live EXECUTABLE, not Ableton's ProgramData folder: a prefix
  # that once ran an installer keeps ProgramData/Ableton behind, and keying off
  # that would pick the prefix Live was merely touched in.
  # No break here: Live really is installed in more than one prefix on some
  # machines, and every one of them runs plugins. Stopping at the first would
  # leave the others with a Wine-stubbed runtime and the same crash.
  for pf in "$HOME"/.wine*; do
    [[ -d $pf/drive_c ]] || continue
    compgen -G "$pf/drive_c/ProgramData/Ableton/Live */Program/Ableton Live*.exe" \
      >/dev/null 2>&1 || continue
    printf '%s\n' "$pf"
  done
  return 0
}

# de-duplicate while keeping order
apm_daw_prefixes_unique() {
  local pf seen=" "
  while IFS= read -r pf; do
    [[ -n $pf ]] || continue
    [[ $seen == *" $pf "* ]] && continue
    seen="$seen$pf "
    printf '%s\n' "$pf"
  done < <(apm_daw_prefixes)
}

# The wine runtime a prefix must be serviced with. Serving it with a different
# build is what triggers the builtin-DLL rewrite, so this follows the same rule
# as the DAW wrappers: the plugin prefix uses the patched runtime, and anything
# else uses the system one its DAW already runs under.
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

# Is a real (Microsoft) MSVCP140_ATOMIC_WAIT.dll installed in this prefix?
#
# Only the prefix counts. Wine's builtin lives in the runtime's PE directory and
# is always present, so looking there would always answer yes and the fix would
# never fire.
apm_has_real_msvc_atomic_wait() {
  local pf="$1" f="$1/drive_c/windows/system32/msvcp140_atomic_wait.dll" sym
  [[ -f $f && ! -L $f ]] || return 1
  # Wine's builtin exports the same five __std_atomic_* names, so the export
  # list alone cannot tell it from Microsoft's DLL. What it does instead is
  # abort when a plugin calls one:
  #   wine: Call from ... to unimplemented function
  #   msvcp140_atomic_wait.dll.__std_atomic_wait_get_deadline, aborting
  # That abort kills the Wine plugin host, the socket hits EOF, and yabridge's
  # uncaught std::system_error takes the DAW down with it (REAPER SIGABRT).
  # Wine stamps its own DLLs with this literal; Microsoft's do not carry it.
  if grep -qa "Wine builtin DLL" "$f"; then
    return 1
  fi
  command -v objdump >/dev/null 2>&1 || return 0
  # Read objdump's output ONCE. Piping it into `grep -q` under `set -o pipefail`
  # reports failure every time: grep exits at the first match, objdump dies of
  # SIGPIPE, and the pipeline's status becomes objdump's. That made a correctly
  # installed runtime look absent in two prefixes.
  local exports sym
  exports="$(objdump -p "$f" 2>/dev/null)" || return 1
  for sym in __std_atomic_notify_all_direct __std_atomic_notify_one_direct \
             __std_atomic_wait_direct __std_atomic_wait_get_deadline \
             __std_atomic_wait_get_remaining_timeout; do
    [[ $exports == *"$sym"* ]] || return 1
  done
  return 0
}

# apm_plugin_needs_msvc_atomic_wait <plugin-file>
#
# True when the Windows PE imports MSVCP140_ATOMIC_WAIT.dll. This is checked on
# the installed plugin, not guessed from its name: smart:comp3 and smart:gate
# import it and smartEQ4 does not, and an installer name is not a contract.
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
  # The DAW prefixes are detected; the caller adds the prefix the plugin was
  # just installed into, because a plugin installed in a prefix the detector
  # does not recognise would otherwise be left with Wine's stub.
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
  # Whatever landed is now a real DLL, so the dependency linker owns it from
  # here and does not need to be told about it again.
  command -v true >/dev/null 2>&1
  return 0
}

fix_link_prefix_data() {
  local script
  script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/link-vst-shared.sh"
  if [[ ! -x $script ]]; then
    warn "plugin data linker missing: $script"
    return 0
  fi
  if ! "$script" -y >/dev/null 2>&1; then
    warn "plugin data could not be linked into every prefix"
    return 0
  fi
  ok "plugin data linked into every wine prefix"
}

# Strips this fix's block from hyprland.lua, then rewrites it from the current
# plugin list (no list -> the block stays removed).
fix_write_block() {
  local fix="$1"; shift
  local -a plugins=("$@")
  # A filesystem fix has no window rule to write, and an empty block in
  # hyprland.lua would be noise the next reader has to explain.
  [[ $fix == prefix_data || $fix == msvc_runtime ]] && return 0
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — fix rules not written"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  # GUARD: capture the ORIGINAL first and refuse only when the strip would
  # DROP a preamble that WAS present (never on a valid file that happens not
  # to contain the literal tokens, and never writing an empty result). See
  # the fuller rationale on apply_plugin_handler's identical guard.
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
  # Only reload Hyprland when the file actually changed.
  if cmp -s "$_before" "$lua"; then
    rm -f "$_before"
    return 0
  fi
  rm -f "$_before"
  if command -v hyprctl >/dev/null 2>&1; then hyprctl reload >/dev/null 2>&1 || true; fi
}

# fix_apply <plugin> <fix...>
# Records the plugin under its canonical stem (not the raw picker value) and
# drops any older, equivalent entry first, so the state stays shape-stable
# and a re-apply can never leave a stale full "vst:vst3:/…" duplicate behind.
# Global fixes collapse to the single "__global__" marker.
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
      # The target goes FIRST so the case-insensitive dedupe in
      # fix_set_applied_list keeps THIS spelling. It matters: an old state
      # could hold both "CrispyTuner" and "crispytuner", and appending the
      # target last made the lowercase leftover win, so re-applying a fix to
      # CrispyTuner silently downgraded its name in the recorded list and in
      # the "applied for:" comment of the written Hyprland rule.
      list=("$target")
      local p
      while IFS= read -r p; do
        [[ -n $p ]] || continue
        # Case-insensitive, for the same reason the dedupe is: a leftover
        # "crispytuner" must not survive next to the target "CrispyTuner".
        [[ "${p,,}" == "${target,,}" ]] && continue
        list+=("$p")
      done < <(fix_applied_plugins "$fix")
    fi
    case "$fix" in
      prefix_data) fix_link_prefix_data ;;
      msvc_runtime) fix_install_msvc_runtime ;;
    esac
    fix_set_applied_list "$fix" "${list[@]}"
    local -a plugins=()
    while IFS= read -r p; do [[ -n $p ]] && plugins+=("$p"); done < <(fix_applied_plugins "$fix")
    fix_write_block "$fix" "${plugins[@]}"
    ok "fix applied: $(fix_title_for "$fix")"
  done
}

# fix_remove <plugin> <fix...>
# Removes the plugin whatever shape it was recorded in (full value, bare path,
# stem) plus any stale "__global__" marker, so the checkbox really clears.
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
      # Case-insensitive: unticking "CrispyTuner" must also clear a stale
      # "crispytuner" recorded by an older build, or the fix stays applied and
      # the row re-checks itself on the next load.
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

# Install-time dependencies: plugins whose editor needs a fix applied
# automatically the first time they are installed. Pattern (case-insensitive
# substring) <TAB> fix ids.
# product -> fix ids, read from the SAME data file as prefix/runtime so a plugin's
# fixes can never be attributed to a product the table does not know. Fixes were
# a second heredoc keyed on the installed FILE name, which is how a smartEQ4
# install came to offer a fix against "sonible_onnxruntime_v1-15-1": the runtime
# dependency was the only new file the installer wrote, so its basename was taken
# for the product.
known_plugin_fixes() {
  awk -F'|' '!/^#/ && NF>=7 { print $1 "|" $5 }' "$KNOWN_PLUGINS_FILE"
}

# The fixes RECOMMENDED for a product (column 6), i.e. the ones known to be what
# makes it work here rather than merely available.
known_plugin_recommended_fixes() {
  awk -F'|' '!/^#/ && NF>=7 && $6!="no" && $6!="" { print $1 "|" $6 }' "$KNOWN_PLUGINS_FILE"
}

# apply_known_fixes_for <token> [--installer <path>]
# The product is identified by its token in known-plugins.tsv, never by the name
# of whichever file the installer happened to write. Passing a file basename here
# is what made a smartEQ4 install target its onnxruntime dependency.
apply_known_fixes_for() {
  local want="$1" pat ids fix
  [[ -n $want ]] || return 0
  while IFS='|' read -r pat ids; do
    [[ -n $pat && -n $ids ]] || continue
    [[ "${pat,,}" == "${want,,}" ]] || continue
    # The fix ids the table marks as RECOMMENDED for this product, so the
    # report can say which ones are the ones that actually make it work here.
    #
    # This read `rec_ids` without ever assigning it, while the variable that
    # WAS computed (`opt_ids`) was never read. Under `set -u` the first
    # iteration dies with "rec_ids: unbound variable" — which aborted
    # apply_known_fixes_for in the middle of the loop, so a product with two
    # fixes (CrispyTuner: wine_gui_input + wine_tooltip) had only the FIRST
    # one applied and the install reported an error while the plugin itself
    # installed perfectly. The user saw exactly that.
    local rec_ids stem
    rec_ids="$(awk -F'|' -v w="$pat" '$1==w{print $6}' <<<"$(known_plugin_recommended_fixes)")"
    # Record under the product's real stem, not the table's lowercase slug:
    # the slug is for matching, the stem is what every later query uses and
    # what belongs in fixes.json and in the rule's "applied for:" comment.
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

# propose_fixes_after_install <plugin> — after a successful install, offer the
# catalog's plugin-scope fixes that are not applied yet for the freshly
# installed plugin. Uses the core's own ui_confirm: the interactive
# flag-driven path prompts, while the non-interactive actions backend stubs
# ui_confirm to "no" (so a TUI/headless install never blocks here — the Go
# TUI runs its own tuikit confirm and drives apply-fixes instead). Always
# returns 0 so `set -e` never turns a dismissed prompt into an install error.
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

# Writes a small README.md into the manager's config directory, reflecting the
# current preferences. Regenerated on every save_prefs() call (any setting
# change) and at install time, so the file is always up-to-date.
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
- **Plugins folder**: \`${PLUGINS_ROOT:-$HOME/Music/Plugins}\`
- **File picker**: ${fp_label}

EOF
}

# Derives every plugin-storage path from PLUGINS_ROOT -- called at the end
# of load_prefs() so every real entry point (the actions script, main())
# picks this up automatically. One folder per format: Windows, bridged and
# native plug-ins all share vst/vst3/clap under that root. scan_plugins()
# and scan_native_plugins() tell the two worlds apart by file type (PE vs
# ELF, bundle dir vs bridged symlink), not by folder name, so a DAW only
# ever needs one path per format.
apply_plugins_root() {
  VST_ROOT="${AUDIOSTACK_VST_ROOT:-$PLUGINS_ROOT}"
  VST_VST2="$VST_ROOT/vst"
  VST_VST3="$VST_ROOT/vst3"
  VST_CLAP="$VST_ROOT/clap"
  # LV2 has no Windows counterpart here, so its standard XDG folder stays
  # scanned alongside the managed root as well.
  NATIVE_LV2_DIRS_USER=("$HOME/.lv2")
  [[ "$VST_ROOT/lv2" != "$HOME/.lv2" ]] && NATIVE_LV2_DIRS_USER+=("$VST_ROOT/lv2")
  NATIVE_CLAP_DIRS_USER=("$VST_ROOT/clap")
  NATIVE_VST3_DIRS_USER=("$VST_ROOT/vst3")
}

# Rewrites the state log's recorded plugin file paths after a
# migrate_plugins_root() move, so prefix-tracking/reconcile-missing keep
# matching reality instead of pointing at the now-vacated old root.
# Standalone-executable paths are untouched -- those live under the wine
# PREFIX itself (Program Files/...), which migrate_plugins_root() never
# moves, only PLUGINS_ROOT does.
state_rewrite_root() {
  local old="$1" new="$2" tmp
  state_compatible || return 0
  tmp=$(mktemp)
  jq --arg old "$old" --arg new "$new" \
    '.plugins |= with_entries(.value.files |= map(if startswith($old + "/") then ($new + ltrimstr($old)) else . end))' \
    "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

# Moves every plugin file from the CURRENT PLUGINS_ROOT to a new one,
# re-registers yabridgectl's watched directories (it independently tracks
# which folders to scan — plugin_dirs — separately from where the files
# physically live), re-links every wine prefix + re-syncs yabridge via the
# existing post_install(), and rewrites the state log so prefix
# tracking/reconcile-missing survive the move. Non-destructive: `mv -n`
# never overwrites an existing file at the destination.
migrate_plugins_root() {
  local new_root="${1:?new plugins folder required}" old_root="$VST_ROOT"
  new_root="${new_root%/}"
  if [[ $new_root == "$old_root" ]]; then
    ok "already using $new_root"
    return 0
  fi

  local old_vst2="$VST_VST2" old_vst3="$VST_VST3" old_clap="$VST_CLAP"
  local old_lv2="${NATIVE_LV2_DIRS_USER[0]}"
  local new_vst2="$new_root/vst" new_vst3="$new_root/vst3" new_clap="$new_root/clap"
  local new_lv2="$new_root/lv2"

  msg "Moving plugins: $old_root → $new_root"
  mkdir -p "$new_root"
  set_plugins_root_icon "$new_root"

  local pair src dst
  for pair in "$old_vst2:$new_vst2" "$old_vst3:$new_vst3" "$old_clap:$new_clap" \
              "$old_lv2:$new_lv2"; do
    src="${pair%%:*}"; dst="${pair#*:}"
    [[ -d $src ]] || continue
    mkdir -p "$dst"
    find "$src" -mindepth 1 -maxdepth 1 -exec mv -n -t "$dst" -- {} + 2>/dev/null || true
  done

  if command -v yabridgectl >/dev/null; then
    local d
    for d in "$old_vst2" "$old_vst3" "$old_clap"; do
      yabridgectl list 2>/dev/null | grep -qx "$d" && { yabridgectl rm "$d" >/dev/null 2>&1 || true; }
    done
    for d in "$new_vst2" "$new_vst3" "$new_clap"; do
      yabridgectl list 2>/dev/null | grep -qx "$d" || { yabridgectl add "$d" >/dev/null 2>&1 || true; }
    done
  fi

  state_rewrite_root "$old_root" "$new_root"

  PLUGINS_ROOT="$new_root"
  save_prefs
  apply_plugins_root
  post_install

  # setup-audio-stack.sh's optional autosync systemd unit (a SEPARATE
  # module) hardcodes the watched folders at the time it was enabled --
  # only touched here if the user actually has it, same managed-heredoc
  # shape that module itself uses.
  local autosync_unit="$HOME/.config/systemd/user/yabridge-autosync.path"
  if [[ -f $autosync_unit ]]; then
    cat > "$autosync_unit" <<EOF
[Unit]
Description=Watch the VST folders for yabridgectl

[Path]
PathModified=$new_vst2
PathModified=$new_vst3
PathModified=$new_clap

[Install]
WantedBy=default.target
EOF
    if command -v systemctl >/dev/null 2>&1; then
      systemctl --user daemon-reload >/dev/null 2>&1 || true
      systemctl --user restart yabridge-autosync.path >/dev/null 2>&1 || true
    fi
    ok "autosync watch updated to the new folders"
  fi

  ok "Plugins folder is now $new_root"
}

current_file_picker() {
  local m
  m=$(cat "$FILE_PICKER_MODE_FILE" 2>/dev/null || echo default)
  [[ $m == superfile ]] && echo superfile || echo default
}

# switch_file_picker() and pick_file_via_superfile() below never need to
# relaunch/reboot the manager: the file-picker preference is just a
# one-line file re-read fresh every time install_flow() runs — the exact
# same process, same session, picks it up on its very next use with
# nothing to restart. superfile itself needs no daemon/reload either: once
# installed, `spf` is immediately runnable.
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
  # Runs the actual install in a real, visible terminal (not silently in
  # the background) since it needs the user's sudo password — same
  # foot/xterm pair the rest of this module already relies on for exactly
  # this reason (gui-run.bash, the TUI dispatcher's own terminal spawn).
  # Blocks until that terminal closes, so the caller knows install success/
  # failure before deciding whether to flip the preference.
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
  # $1 = prompt (unused by superfile itself, kept for call-site symmetry
  # with pick_file_manually). Echoes the chosen path, or nothing if the
  # user quit superfile without picking (Esc/q — --chooser-file is simply
  # never written in that case).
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
      # Prompt 1 dismissed (Escape): ask to close, like the Close option.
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
  # A file explorer like the old VST manager: superfile first if that's
  # the chosen preference (Settings — File picker) and it's actually
  # installed, then the native Omarchy chooser, then zenity file-selection,
  # then a tty prompt. superfile is the user's OWN explicit choice, so if
  # they quit it without picking (Esc/q), that's a cancel -- it must NOT
  # silently fall through to a completely different chooser UI underneath
  # (previously did, which looked like "superfile closed and nautilus/a
  # zenity dialog opened instead" — confusing and not what was cancelled).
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

  # Re-install? Offer to re-run the installer over an existing plugin.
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

  # Same prefix (default) or a new one?
  local prefix
  prefix="$(default_prefix)"
  if ui_confirm "Install into the same wine prefix ($prefix)?"; then
    if [[ ! -d "$prefix/drive_c" ]]; then
      # The dedicated default (~/.wine-vst) does not exist yet — bootstrap it.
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

# ── Entry point ─────────────────────────────────────────────────────────────
main() {
  state_init
  load_prefs
  case "${1:-menu}" in
    --help|-h)   usage; exit 0 ;;
    --version)   echo "mosquito-audio-plugin-manager v0.4.0"; exit 0 ;;
    launch)
      [[ -n ${2:-} ]] || { err "usage: mosquito-audio-plugin-manager launch <exe>"; exit 1; }
      # A standalone's exe path names its own prefix. Running it under the
      # generic ~/.wine ignored that prefix's audio settings — RX then
      # could not open an output device. Same derivation as launch-exe.
      local _pfx=""
      case "$2" in */drive_c/*) _pfx="${2%%/drive_c/*}" ;; esac
      [[ -d $_pfx ]] || _pfx="$(default_prefix)"
      # A manager (Kilohearts Installer…) is not a plugin GUI: hold the
      # adoption watcher until it closes, so the plugins it installs from its
      # own window are tracked. A .desktop entry may still point here.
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

# plugin_group_rows — ONE line per logical plugin, with the formats it is
# installed in.
#
# The list actions emit one row per FILE, so a plugin present as vst2 + vst3 +
# clap appeared three times under the same name. The user asked for a single
# line carrying the name and the formats instead, so the same plugin is one
# choice instead of three, and the count of a folder reflects plugins rather
# than files.
#
# Emitted fields (TAB):
#   1 sortkey   2 label   3 group   4 formats (comma list)   5 enabled
#   6 value     (one value; the FIRST installed format)
#   7 variants  ("value<TAB>format" records, so the Go side can still act on
#               every installed file of the plugin)
#
# Grouping is by plugin_key() ("Vendor/Plugin"), which is already
# format-independent by construction: plugin_key() strips the leading
# vst/ vst3/ clap/ folder, so vst3/FabFilter/Pro-Q.vst3 and
# vst2/FabFilter/Pro-Q.dll both key as "FabFilter/Pro-Q".
#
# The first format wins as the row's own value so a row is always actionable;
# Go multiplies it out to every variant when the user acts on it.
#
# ── Caching ────────────────────────────────────────────────────────────────
#
# Grouping is a pure function of what is on disk, and the plugin list is
# re-derived every time the page is opened, every reconcile, every adopt. Reading
# the tree and grouping it again each time is what made the list feel slow on a
# machine with a few dozen plugins.
#
# So the grouped rows are memoised, keyed on a fingerprint of the SCAN INPUTS:
# every candidate file's path, size and mtime, plus the two hide flags. Any
# install, removal, rename, hide or show changes one of those and the key
# changes with it, which is what makes the cache self-invalidating — nothing has
# to remember to clear it, and a stale entry cannot be read.
#
# The sort key is NOT cached: it is derived from PLUGIN_SORT_MODE at read time,
# so switching the sort with `s` reorders instantly without touching the disk.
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
      # SORT here, not only on the fresh path. plugin_group_rows_emit prepends
      # the sort key for the CURRENT mode but never ordered by it, and the only
      # place that sorted was the uncached caller's pipe — so the FIRST render
      # after a cache write came out ordered and every later one, cache hit,
      # came out in scan order. Pressing `s` then set the mode, saved it, and
      # changed nothing on screen: the list came back in the same order.
      # Sort by the GROUP key first (folder order), then by the row key
      # (order inside it). Sorting only -k1 made "vendor" identical to
      # "name": the emitted first key is the label in both modes.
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
      # Keep the last few. A stale entry is never READ (the key has to match),
      # but every install makes a new one, so without this the cache directory
      # would accumulate one file per plugin change for as long as the machine
      # lives.
      #
      # The current entry is excluded BY NAME, not by mtime: find's -newer is
      # strict, so a file is never newer than itself, and a mtime-based filter
      # deletes the very entry that was just written — which silently turns the
      # cache back into a rescan on every call.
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

# plugin_scan_fingerprint is a cheap digest of everything the grouping reads.
#
# One find over the same roots the scan uses, asking only for the fields that
# matter (path, size, mtime), sorted so the order find happened to return does
# not leak in. It is a fraction of the cost of the scan it stands in for, and
# the hide flags are mixed in because they change which rows exist.
#
# The file EXTENSIONS are not in the key: every path is, and a rename changes
# the path, so the extension is already covered.
plugin_scan_fingerprint() {
  # An ARRAY, not a space-joined string: the plugins root is
  # "~/Music/Audio Plugins/…", so a single unquoted expansion word-splits it into
  # "/home/me/Music/Audio" and "Plugins/vst3", find is handed two paths that
  # exist in neither, and the fingerprint silently becomes a constant — a cache
  # that never invalidates, which is the worst possible failure for a cache.
  local -a roots=("$VST_VST2" "$VST_VST3" "$VST_CLAP")
  local d
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_LV2_DIRS_SYSTEM[@]}" \
           "${NATIVE_CLAP_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_SYSTEM[@]}" \
           "${NATIVE_VST3_DIRS_USER[@]}" "${NATIVE_VST3_DIRS_SYSTEM[@]}"; do
    [[ -n $d ]] && roots+=("$d")
  done
  {
    find "${roots[@]}" -maxdepth 6 \( -type f -o -type l \) -printf '%T@|%s|%p\n' 2>/dev/null
    # g must change whenever the SCAN rules change (native VST3 now needs an
    # ELF .so in Contents/) or the cached rows resurrect plugins already gone.
    printf 'h2=%s h32=%s g=7\n' "${HIDE_VST2:-false}" "${HIDE_32BIT:-false}"
  } | sort | md5sum | cut -c1-16
}

# plugin_group_rows_emit turns cached/grouped rows into the public output,
# prepending the sort key for the CURRENT sort mode. Cached rows hold no sort
# key, which is what lets one cache serve all three orderings.
plugin_group_rows_emit() {
  local src="$1" k label grp formats enabled value variants key date
  while IFS=$'\t' read -r label grp formats enabled value variants key date; do
    [[ -n $key ]] || continue
    # Two keys, not one. The first orders the FOLDERS, the second orders the
    # plugins inside each of them. One key could not do both: sorting by vendor
    # ordered the folders and left every folder's contents in scan order, which
    # is why only the groupings ever appeared to change when `s` was pressed.
    # "-" (not "") marks a GLOBAL order: a leading TAB would be skipped by
    # `IFS=$'\t' read` in every consumer and shift every field one to the left.
    # Vendor is the only mode that clusters by folder; name/format/date sort
    # the whole list, which is what the labels promise.
    case "$PLUGIN_SORT_MODE" in
      format) gkey="-"; skey="$formats|$label" ;;
      name)   gkey="-"; skey="$label" ;;
      date)   gkey="-"; skey="$date|$label" ;;
      *)      gkey="$grp"; skey="$label" ;;
    esac
    # NINE fields: skey, gkey, label, grp, formats, enabled, value, variants, key.
    # The format string listed eight %s for nine arguments, so the LAST field —
    # the canonical plugin_key every state lookup indexes on — was never printed,
    # and every consumer read one field to the left of where it meant to.
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$skey" "$gkey" "$label" "$grp" "$formats" "$enabled" "$value" "$variants" "$key"
  done < "$src"
}

# plugin_group_rows_build does the actual scan and grouping, and emits the rows
# WITHOUT a sort key (field 1), ready to be cached and sorted at read time.
# vendor_folder_for_plugin <plugin-file> — the vendor folder the file was
# installed from, if any.
#
# Only answers for a plugin sitting at the ROOT of the shared folder, where
# there is no folder above it to read. The prefix the file was installed from
# is searched for a program directory containing it; a plugin inside a vendor
# folder has one already and never comes here.
# vendor_for_known_plugin <basename> — the vendor column of the knowledge base.
#
# Only used for a plugin with no vendor folder of its own, where the prefix
# cannot answer. An empty result is normal and means "not recorded": the row
# then groups under its own name, which is honest.
vendor_for_known_plugin(){
  local name="${1%.*}"
  local base="${1##*/}"
  # Separate declarations: bash evaluates a single `local` left to right, so
  # `stem="$name"` on the same line sees name UNSET — and under `set -u` that
  # aborts the whole scan rather than just reading empty.
  local stem="$name"
  # The table's first column is the PRODUCT TOKEN ("serum"), while the file is
  # named after it ("Serum2.vst3"). Matching the token against the file name
  # never fired, so the vendor was never found and the plugin kept its own name
  # as a vendor. Try the record first, then the file's own stem with its digits
  # and version suffix removed.
  # The stem is derived FIRST, unconditionally: known_plugin_record matches on a
  # SUBSTRING of the path, so it succeeds on "Serum2.vst3" and the branch that
  # would have computed the stem never ran — leaving "Serum2" to be looked up in
  # a table that spells it "serum".
  stem="$(printf '%s' "$name" | sed -E 's/[0-9].*$//; s/[[:space:]]+$//')"
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null || true)"
  if [[ -z $rec && -n $stem && $stem != "$name" ]]; then
    rec="$(known_plugin_record "$stem" 2>/dev/null || true)"
  fi
  [[ -n $rec ]] || return 1
  # The note column carries the vendor for a plugin that has no folder of its
  # own, written as "vendor=Xfer Records" at the end. Anything else is ignored,
  # so an existing row keeps working and a note never becomes a vendor by
  # accident.
  local vendor=""
  # PIPE-separated, like every other reader of this table — a tab-separated awk
  # never matches a single row, which is why the vendor came back empty.
  vendor="$(awk -F'|' -v n="$stem" 'tolower($1)==tolower(n) {
      # The value ends at the first space or em dash: the note continues with
      # prose, and taking the whole field made the vendor a sentence.
      # Its own pipe-separated field, so the value is exactly what was written
      # and never runs into the note beside it.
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
  # Walk up out of any bundle structure to the vendor's PROGRAM directory.
  #
  # "Program Files (x86)/Common Files/VST3" is where an installer drops a plugin
  # that belongs to no vendor folder of its own, and a vendor directory is its
  # SIBLING of "Common Files", not its parent. So the walk stops as soon as it
  # reaches a "Common Files" — going one further lands on "Program Files", which
  # names every vendor at once and is why the answer came back as "VST3".
  local i
  for ((i = 0; i < 6; i++)); do
    base="$(basename "$dir")"
    # Architecture folders INSIDE a bundle are implementation details, not
    # vendors. Without the Linux variants, a native glitch2.so whose VST3
    # bundle is linked into a wine prefix was filed under "x86_64-linux".
    case "$base" in
      vst3|vst2|VST3|VST2|clap|CLAP|Contents|"x86_64-win"|"x86-win"|win64|win32|\
      "x86_64-linux"|"aarch64-linux"|"arm64-linux")
        dir="$(dirname "$dir")"
        continue
        ;;
      *.vst3|*.clap|*.lv2)
        # The plugin's OWN bundle. Stepping over it is what reaches the vendor
        # directory above; stopping on it returned the bundle's name, which is
        # the product's and not the vendor's.
        dir="$(dirname "$dir")"
        continue
        ;;
      "Common Files"|"common files")
        return 1   # no vendor of its own; it belongs to whoever installed it
        ;;
    esac
    break
  done
  # The program folder's parent is the vendor.
  [[ $(basename "$(dirname "$dir")") == "drive_c" ]] && return 1
  printf '%s\n' "$(basename "$dir")"
  return 0
}

plugin_group_rows_build() {
  local f type key grp label sortkey enabled fmt first p
  local -A g_label=() g_formats=() g_first=() g_enabled=() g_any=() g_variants=() g_grp=()
  local -a order=()

  # Build the prefix index ONCE in this shell. vendor_folder_for_plugin runs
  # inside command substitutions below, and a subshell that builds the index
  # itself throws it away on exit, so every root-level plugin paid a full walk.
  _wine_source_index

  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
    if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
      file -b "${f%.hidden}" 2>/dev/null | grep -q '^PE32 executable' && continue
    fi
    key="$(plugin_key "$f")"
    # A bare Linux VST2 .so is native code: give it the same key as the
    # LV2/CLAP/VST3 rows so glitch2 appears once with "so,vst3", not twice.
    [[ $type == so ]] && key="$(plugin_group_key_for "vst:so:$f" "$f")"
    # A macOS-style .vst3/.clap is a BUNDLE: "Serum2.vst3/Contents/x86_64-win/
    # Serum2.vst3". plugin_key() only strips the leading format folder, so the
    # key kept the whole bundle path and the vendor came out as
    # "Serum2.vst3/Contents/x86_64-win" — a folder row with a path in its name,
    # and every file inside the bundle a separate plugin. Collapse the bundle
    # back to the bundle directory, which is the unit a person recognises.
    case "$key" in
      *.vst3/*) key="${key%%.vst3/*}.vst3" ;;
      *.clap/*)  key="${key%%.clap/*}.clap" ;;
    esac
    # A plugin with no vendor FOLDER is not a native plugin.
    #
    # "native" was being used as the fallback for a key with no "/" in it, which
    # put Serum2.vst3 and SubLabXL.dll — both sitting at the root of the shared
    # folder, because no vendor folder exists for them — in the native category
    # next to the genuine Linux plugins. Native means "a .clap/.lv2/.so loaded
    # by the host directly, installed without wine"; a root-level VST is a
    # Windows plugin that simply has no folder above it, and it groups under its
    # own name.
    grp_full="${key%/*}"
    if [[ $key == "$grp_full" ]]; then
      # A plugin at the ROOT of the shared folder has no vendor folder above it.
      # Its vendor is the PROGRAM FOLDER it was installed from, which is where
      # the answer actually is: Serum 2 sits at the root because Xfer Records
      # installs it straight into Common Files/VST3, with nothing named Xfer
      # beside it — so it filed itself under its own product name and looked
      # like a vendor of one. The prefix it came from knows.
      # `|| true` on both: a helper that cannot answer RETURNS NON-ZERO, and
      # under `set -e` an assignment whose command substitution fails kills the
      # whole scan — which is why plugin_group_rows_build went silent and every
      # plugin vanished from the list at once.
      local _owner
      _owner="$(vendor_folder_for_plugin "$f" || true)"
      if [[ -z $_owner ]]; then
        # The prefix cannot answer: Xfer Records installs Serum straight into
        # Common Files/VST3 and leaves nothing but an uninstaller behind, so
        # there is no folder to read the vendor from. The knowledge base can.
        _owner="$(vendor_for_known_plugin "$(basename "$f")" || true)"
      fi
      if [[ -n $_owner ]]; then
        grp_full="$_owner"
      else
        grp_full="${key%.*}"
      fi
    fi
    grp_full="${grp_full#VST2/}"; grp_full="${grp_full#VST3/}"; grp_full="${grp_full#CLAP/}"
    # Vendor/subgrouping: for vendors with multiple product lines (Izotope, etc.)
    # the vendor becomes the top-level group, subfolder becomes the subgroup.
    grp="$grp_full"
    # A suite like iZotope installs FLAT into vst3/iZotope/, with the product
    # line only in the file name ("Neutron 5 Sculptor.vst3", "RX 11 Connect.
    # vst3"). So there is no sub-folder to read the line from -- it has to come
    # out of the NAME. Splitting on folders alone therefore produced one
    # enormous "iZotope" folder holding every module of every product, which is
    # exactly the pile this grouping exists to avoid.
    #
    # The pattern is "<words> <number>" at the head of the name, which is how
    # every audio suite versions its lines ("Neutron 5", "RX 11", "Ozone 12",
    # "Nectar 4", "Pro-Q 3"). It is anchored at the START of the name and
    # requires the version number, so a plain name ("Console", "De-clip")
    # never matches and stays directly under the vendor.
    # Kilohearts ships one flat folder of products whose names are not product
    # lines. Splitting "Analog Obsession" out of "Kilohearts" invents a
    # structure the vendor does not have, so its products stay directly under
    # the vendor.
    if [[ $grp_full != */* && $grp_full != native && ${grp_full,,} != kilohearts ]]; then
      base="${key##*/}"
      if [[ $base =~ ^([A-Za-z]+[[:space:]]+[0-9]+) ]]; then
        grp="$grp_full/${BASH_REMATCH[1]}"
      # Same suite, different spelling: some installers drop the space
      # ("iZNeutron5VisualMixer.dll"). Requiring the space meant that one file
      # sat alone under the bare vendor folder while the other twenty-nine were
      # correctly grouped, which is what a stray row in an otherwise tidy tree
      # always turns out to be.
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
      # Append the format only if it is not already listed, so a plugin
      # installed twice in the same format (a .dll and a .vst2 under vst/) is
      # still one "vst2" in the format list.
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

  # Native plugins: LV2/CLAP/VST3 bundles and Linux VST2 .so files. A key can
  # already exist from the VST scan (the .so was seen first) -- merge the
  # formats and variants so one plugin appears ONCE with all its formats.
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
    # The group computed while scanning, NOT "${k%/*}" again: the suite
    # subgrouping lives in that value, and recomputing it here threw the
    # grouping away — every row came back under its bare vendor folder, which
    # is exactly what this was meant to stop.
    grp="${g_grp[$k]}"
    # Field 8 is the canonical plugin_key, the same string the state log indexes
    # on. The reconcile screen has to ask "is this plugin tracked?" and it
    # cannot rebuild the key from the display label — "FabFilter Micro" and
    # "FabFilter Micro (Mono)" are different plugins, and the vendor folder is
    # already split out into field 3, so the key is not derivable from the row.
    # A ninth, trailing field caches the install date `date` sorts on: one
    # stat per plugin at BUILD time instead of one per row on every cache read.
    # Use the file's birth time (%W) — cp -a preserves an archive's old mtime,
    # so %Y reported a 2014 preset as a 2014 install. Fall back to mtime where
    # the filesystem has no birth time.
    first="${g_first[$k]}"
    case "$first" in
      vst:*:*) p="${first#vst:}"; p="${p#*:}" ;;
      native:*) p="${first#native:}" ;;
      *) p="$first" ;;
    esac
    date="$(stat -c '%W %Y' "$p" 2>/dev/null | awk '{print ($1 > 0 ? $1 : $2)}')"
    [[ -n $date ]] || date=0
    # No sort key here: the cache stores the grouping, and the sort is applied
    # at read time so `s` reorders without a rescan.
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${g_label[$k]}" "$grp" "${g_formats[$k]}" "${g_enabled[$k]}" "${g_first[$k]}" "${g_variants[$k]}" "$k" "$date"
  done
  return 0
}

# ── Fix-on-install behaviour (two independent switches) ────────────────────
#
# The post-install flow has two steps that can each be unwanted, and they are
# wanted to be turned off SEPARATELY:
#
#   AUTO_FIX  — a fix that is ALREADY applied to this plugin gets re-applied
#               automatically at install time, with no question asked. This is
#               the "the fix currently applied to this plugin is applied again"
#               case: the same rule is rewritten, silently, on every install.
#   FIX_PROMPT— the "apply fixes now?" question at the end of an install. This
#               is the DISCOVERY step: the plugin is new, fixes exist for it,
#               and this is the only place the user is told.
#
# Turning off the second must not turn off the first and vice versa, so they
# are two settings rather than one "don't touch fixes after install" switch.
# Both default to ON: absent means unchanged, which is what a settings file
# written by an older build should do.
FIX_PREF_FILE=""

apm_fix_pref_file() {
  printf '%s\n' "${FIX_PREF_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fix-prefs}"
}

apm_fix_pref_get() {
  # $1 = AUTO_FIX | FIX_PROMPT | AUTO_GUI_INPUT
  # $2 = the default when the key is not written yet (default: yes)
  local v want="${2:-yes}"
  # The file is KEY="value" (the same shell-sourceable shape as the Live Mode
  # settings), so the quotes have to come off. They were left on here and every
  # lookup fell through to the default — the switch appeared to do nothing.
  v="$(grep -E "^$1=" "$(apm_fix_pref_file)" 2>/dev/null | tail -1 | cut -d= -f2-)"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  # An unset key is the DEFAULT, and the default here is on: the switch exists
  # to turn it OFF, so an absent key must not read as "no".
  [[ -z $v ]] && v="$want"
  case "$v" in no) printf 'no\n' ;; *) printf 'yes\n' ;; esac
}

apm_fix_pref_set() {
  local key="$1" v="${2:-yes}" f tmp
  case "$v" in yes|no) ;; *) return 1 ;; esac
  f="$(apm_fix_pref_file)"
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  tmp="$(mktemp)" || return 1
  # Rewrite just this key, keep the other one and anything else in the file.
  if [[ -f $f ]]; then
    grep -vE "^$key=" "$f" > "$tmp" 2>/dev/null || true
  fi
  printf '%s="%s"\n' "$key" "$v" >> "$tmp"
  sort -o "$tmp" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$f" || return 1
  chmod 0644 "$f" 2>/dev/null || true
  return 0
}
