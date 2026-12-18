#!/usr/bin/env bash
set -euo pipefail

export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILE_PICKER_MODE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/file-picker"
PREFS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/prefs"
FIXES_STATE="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fixes.json"

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*" >&2; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }

_apm_paths="$SCRIPT_DIR/apm-paths.bash"
[[ -f $_apm_paths ]] || _apm_paths="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/apm-paths.bash"
if [[ -f $_apm_paths ]]; then
  # shellcheck source=/dev/null
  source "$_apm_paths"
else
  err "apm-paths.bash not found ($_apm_paths)"
  exit 1
fi
unset _apm_paths

APM_WINE_PREFIX="$APM_PATH_WINE_PREFIX"
VST_VST2="$APM_PATH_VST2"
VST_VST3="$APM_PATH_VST3"
VST_CLAP="$APM_PATH_CLAP"
BIN_DIR="$HOME/.local/bin"
APPS_DIR="$HOME/.local/share/applications"
DESKTOP_SLUG="vst-standalone"

STATE_DIR="$(apm_state_dir)"
STATE_FILE="$STATE_DIR/audio-plugin-manager-state.json"

# One-time migration from the old repo-checkout state store. Only $HOME-owned
# candidates are considered so test runs with a temp HOME never touch real state.
_apm_legacy_state_dir="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm"
if [[ -z ${VST_STATE_DIR:-} && $SCRIPT_DIR == "$HOME"/* && -f "$SCRIPT_DIR/audio-plugin-manager-state.json" ]]; then
  _apm_legacy_state_dir="$SCRIPT_DIR"
fi
if [[ -z ${VST_STATE_DIR:-} && ! -f $STATE_FILE && -f "$_apm_legacy_state_dir/audio-plugin-manager-state.json" ]]; then
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  if cp -p "$_apm_legacy_state_dir/audio-plugin-manager-state.json" "$STATE_FILE" 2>/dev/null; then
    rm -f "$_apm_legacy_state_dir/audio-plugin-manager-state.json"
    for _apm_legacy_f in yabridge-driver.json yabridge-build.log; do
      if [[ ! -e "$STATE_DIR/$_apm_legacy_f" && -f "$_apm_legacy_state_dir/$_apm_legacy_f" ]]; then
        cp -p "$_apm_legacy_state_dir/$_apm_legacy_f" "$STATE_DIR/$_apm_legacy_f" 2>/dev/null && \
          rm -f "$_apm_legacy_state_dir/$_apm_legacy_f"
      fi
    done
  fi
fi
unset _apm_legacy_state_dir _apm_legacy_f

MACHINE_ID="$(cat /etc/machine-id 2>/dev/null || hostname)"

APM_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager"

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

# Sourced parts — deployed next to this file by setup-audio-plugin-manager.sh.
for _apm_part in \
  lib-audio-plugin-manager-state.sh \
  lib-audio-plugin-manager-scan.sh \
  lib-audio-plugin-manager-prefix-backup.sh \
  lib-audio-plugin-manager-yabridge-wine.sh \
  lib-audio-plugin-manager-quarantine-uninstall.sh \
  lib-audio-plugin-manager-fixes-prefs.sh; do
  if [[ -f $SCRIPT_DIR/$_apm_part ]]; then
    # shellcheck source=/dev/null
    source "$SCRIPT_DIR/$_apm_part"
  else
    err "APM core part not found: $SCRIPT_DIR/$_apm_part"
    exit 1
  fi
done
unset _apm_part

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

