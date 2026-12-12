#!/usr/bin/env bash
set -euo pipefail

_mq_elevate="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/elevate.bash"
[[ -f $_mq_elevate ]] || _mq_elevate="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"
[[ -f $_mq_elevate ]] && source "$_mq_elevate"
unset _mq_elevate
if ! declare -F mq_sudo >/dev/null 2>&1; then
  mq_sudo_noninteractive() { if [[ ${EUID:-$(id -u)} -eq 0 ]]; then "$@"; else sudo -n "$@"; fi; }
  mq_sudo() {
    if [[ ${1:-} == -n ]]; then shift; mq_sudo_noninteractive "$@"; return $?; fi
    if [[ ${EUID:-$(id -u)} -eq 0 ]]; then "$@"; else sudo -n "$@"; fi
  }
fi

export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/move-session"
STATE_DIR="${MOVE_STATE_DIR:-$HOME/.local/state/move-session}"
PREFS_FILE="$CONFIG_DIR/prefs"
LOG_FILE="$STATE_DIR/move-session.log"
CONVERTED_LOG="$STATE_DIR/converted.log"
MANAGER_BASELINE_FILE="$STATE_DIR/manager-baseline"
SESSION_START_FILE="$STATE_DIR/session-start"
ALS_WATCH_FILE="$STATE_DIR/als-watch"
ALS_INOTIFY_LOG="$STATE_DIR/als-inotify.log"
ALS_WATCH_PIDFILE="$STATE_DIR/als-inotify.pid"

CONVERSION_LOG_DIR="$STATE_DIR/conversion-logs"
CONVERSION_LOG=""
CONVERSION_LOG_CURRENT="$STATE_DIR/conversion-current"
MAX_CONVERSION_LOGS=20
MAX_CONVERSION_LOG_BYTES=2097152   # 2 MiB per session segment

mkdir -p "$CONFIG_DIR" "$STATE_DIR"

MUSIC_DIR="${MOVE_MUSIC_DIR:-$(xdg-user-dir MUSIC 2>/dev/null || true)}"
MUSIC_DIR="${MUSIC_DIR:-$HOME/Music}"

MOVE_DIR=""
BUNDLE_DIR=""
ALS_DIR=""
BWPROJECT_DIR=""
MIDI_DIR=""

if [[ -n ${MOVE_DOWNLOAD_DIR:-} ]]; then
  IFS=: read -r -a DOWNLOAD_DIRS <<<"$MOVE_DOWNLOAD_DIR"
else
  DOWNLOAD_DIRS=("$HOME/Downloads" "$HOME/Desktop")
fi

ABLETON_VENDOR="2982"
BIN_DIR="$HOME/.local/bin"
TUI_BIN="$BIN_DIR/mosquito-move-manager-tui"
FILE_PICKER_MODE_FILE="$CONFIG_DIR/file-picker"
ABLETON_LIVE_BIN="$BIN_DIR/ableton-live"
MIDI_CONVERTER="move-bundle-to-midi"
ALS_CONVERTER="move-bundle-to-als"
BITWIG_BIN="bitwig-studio"
WEBAPP_ID="ableton-move-manager"
WEBAPP_NAME="Move Manager"
WEBAPP_LAUNCHER="$BIN_DIR/move-manager-webapp"
WEBAPP_ICON_DIR="$HOME/.local/share/icons/hicolor/256x256/apps"
WEBAPP_ICON_FILE="$WEBAPP_ICON_DIR/${WEBAPP_ID}.png"
MAX_WAIT_MANAGER=7200       # 2 h guard on the manager window wait
MAX_WAIT_ABLETON=14400      # 4 h guard on the Ableton session (active editing expected)
MAX_WAIT_BITWIG_SAVE=300    # 5 min guard on the post-handoff Bitwig-save wait — this is
MAIN_MENU_IDLE_TIMEOUT=1800 # 30 min: if the main menu just sits there unanswered this

DEMO=false
SKIP_MANAGER=false
DO_BITWIG=true
DO_MIDI=false
FORCE_PICK=false
MANAGER_MODE=false
MANAGER_MODE_BASELINE=0
ABLETON_LAUNCH_PID=""  # set by open_in_ableton(); read by open_ableton_route_phase1
BITWIG_OPENED=false  # set true the moment open_in_bitwig() actually runs — lets

ICON_CONNECTED="🟢"  # Move reachable
ICON_BLOCKED="🔴"    # Move unreachable / action refused
ICON_WAITING="◎"     # an app is open, waiting on you
ICON_ACTION="🔳"     # click this notification
ICON_DONE="✅"       # a conversion step completed
ICON_EMPTY="⚪"       # nothing to do, empty state

_conversion_log_clip() {
  [[ -n ${CONVERSION_LOG:-} && -f $CONVERSION_LOG ]] || return 0
  local size
  size=$(stat -c %s "$CONVERSION_LOG" 2>/dev/null || printf '0')
  [[ $size =~ ^[0-9]+$ ]] || size=0
  (( size > MAX_CONVERSION_LOG_BYTES )) || return 0
  mv -f "$CONVERSION_LOG" "$CONVERSION_LOG.old" 2>/dev/null || true
  printf '[%s] log segment rotated (> %s bytes); previous kept as %s.old\n' \
    "$(date '+%H:%M:%S')" "$MAX_CONVERSION_LOG_BYTES" "$CONVERSION_LOG" > "$CONVERSION_LOG" 2>/dev/null || true
}

_prune_conversion_logs() {
  [[ -d $CONVERSION_LOG_DIR ]] || return 0
  local -a logs=()
  mapfile -t logs < <(ls -1t "$CONVERSION_LOG_DIR"/conversion-*.log 2>/dev/null || true)
  (( ${#logs[@]} > MAX_CONVERSION_LOGS )) || return 0
  local f
  for f in "${logs[@]:MAX_CONVERSION_LOGS}"; do rm -f -- "$f" 2>/dev/null || true; done
}

start_conversion_log() {
  local tag="${1:-conversion}" reuse="${2:-false}"
  [[ -n ${CONVERSION_LOG:-} && -f $CONVERSION_LOG ]] && return 0
  mkdir -p "$CONVERSION_LOG_DIR" 2>/dev/null || true
  if [[ $reuse != false && $reuse != "" && -f $CONVERSION_LOG_CURRENT ]]; then
    local -a _cur=()
    mapfile -t _cur < "$CONVERSION_LOG_CURRENT" 2>/dev/null || true
    local prev="${_cur[0]:-}" prev_tag="${_cur[1]:-}" allowed ok=0
    if [[ -n $prev && -f $prev ]]; then
      for allowed in $reuse; do
        [[ $prev_tag == "$allowed" ]] && { ok=1; break; }
      done
      (( ok )) && CONVERSION_LOG="$prev"
    fi
  fi
  if [[ -z ${CONVERSION_LOG:-} ]]; then
    CONVERSION_LOG="$(mktemp "$CONVERSION_LOG_DIR/conversion-$(date '+%Y%m%d-%H%M%S')-XXXXXX.log" 2>/dev/null || true)"
    if [[ -z ${CONVERSION_LOG:-} ]]; then
      CONVERSION_LOG="$CONVERSION_LOG_DIR/conversion-$(date '+%Y%m%d-%H%M%S')-$$.log"
      : > "$CONVERSION_LOG" 2>/dev/null || CONVERSION_LOG=""
    fi
    if [[ -n ${CONVERSION_LOG:-} ]]; then
      printf '%s\n%s\n' "$CONVERSION_LOG" "$tag" > "$CONVERSION_LOG_CURRENT" 2>/dev/null || true
      _prune_conversion_logs
    fi
  fi
  [[ -n ${CONVERSION_LOG:-} ]] || return 0
  export CONVERSION_LOG
  {
    printf '\n===== conversion session %s (tag %s, pid %s) =====\n' \
      "$(date '+%Y-%m-%d %H:%M:%S')" "$tag" "$$"
    printf 'ALS_DIR=%s\n' "${ALS_DIR:-<unset>}"
    printf 'SESSION_START_FILE=%s\n' "${SESSION_START_FILE:-<unset>}"
  } >> "$CONVERSION_LOG" 2>/dev/null || true
  printf '  … conversion log: %s\n' "$CONVERSION_LOG" >&2
}

stop_conversion_log() {
  [[ -n ${CONVERSION_LOG:-} ]] || return 0
  printf '===== end conversion session %s =====\n' "$(date '+%Y-%m-%d %H:%M:%S')" >> "$CONVERSION_LOG" 2>/dev/null || true
}

log() {
  local line
  line="$(printf '[%s] %s' "$(date '+%H:%M:%S')" "$*")"
  printf '%s\n' "$line" >> "$LOG_FILE"
  if [[ -n ${CONVERSION_LOG:-} ]]; then
    printf '%s\n' "$line" >> "$CONVERSION_LOG" 2>/dev/null || true
    _conversion_log_clip
  fi
}
info() { log "INFO: $*"; }
msg()  { echo "==> $*"; printf '==> %s\n' "$*" >> "$LOG_FILE"; }
ok()   { echo "  ✓ $*"; printf '  ✓ %s\n' "$*" >> "$LOG_FILE"; }
warn() { echo "  !  $*" >&2; printf '  !  %s\n' "$*" >> "$LOG_FILE"; }
err()  { echo "  ✗  $*" >&2; printf '  ✗  %s\n' "$*" >> "$LOG_FILE"; }
progress() {
  printf '  … %s\n' "$*" >&2
  log "PROGRESS: $*"
}

notify() {
  local headline="$1" desc="$2" urgency="${3:-low}" glyph="${4:-◉}"
  shift $(( $# < 4 ? $# : 4 ))
  if ! command -v omarchy-notification-send >/dev/null 2>&1; then
    timeout 10 notify-send -i audio-x-generic "$headline" "$desc" 2>/dev/null || true
    return 0
  fi
  local persist=false timeout_ms=""
  while true; do
    case "${1:-}" in
      --persist) persist=true; shift ;;
      --timeout) timeout_ms=$(( $2 * 1000 )); shift 2 ;;
      *) break ;;
    esac
  done
  local -a args=("$headline" "$desc" -g "$glyph" -u "$urgency")
  if (( $# > 0 )); then
    args+=(-t -1 "$@")
  elif $persist; then
    args+=(-t -1)
  elif [[ -n $timeout_ms ]]; then
    args+=(-t "$timeout_ms")
  else
    args+=(-t 6000)
  fi
  timeout 10 omarchy-notification-send "${args[@]}" >/dev/null 2>&1 || true
}

notify_dismiss() {
  command -v omarchy-notification-dismiss >/dev/null 2>&1 && omarchy-notification-dismiss "$1" >/dev/null 2>&1 || true
}

load_prefs() {
  MOVE_ADDRESS=""
  LEARNED_ABLETON_EXE=""
  AUTO_BITWIG="ask"
  MOVE_PROJECTS_DIR=""
  HIDE_BWPROJECT_CONVERTED="true"
  OPEN_ALS_WITH_YDOTOOL="true"
  [[ -f $PREFS_FILE ]] && source "$PREFS_FILE" || true
}

save_prefs() {
  cat > "$PREFS_FILE" <<EOF
MOVE_ADDRESS="$MOVE_ADDRESS"
LEARNED_ABLETON_EXE="$LEARNED_ABLETON_EXE"
AUTO_BITWIG="$AUTO_BITWIG"
MOVE_PROJECTS_DIR="$MOVE_PROJECTS_DIR"
HIDE_BWPROJECT_CONVERTED="$HIDE_BWPROJECT_CONVERTED"
OPEN_ALS_WITH_YDOTOOL="$OPEN_ALS_WITH_YDOTOOL"
EOF
  info "prefs saved ($PREFS_FILE)"
}

is_tty() { [[ -t 0 ]] && [[ -n ${TERM:-} && ${TERM:-} != dumb ]]; }

if [[ -n ${MOSQUITO_MOVE_MANAGER_NATIVE_UI:-} ]]; then

ui_confirm() {
  local msg="$1" no_label="${2:-No}" yes_label="${3:-Yes}"
  if is_tty; then
    local ans
    read -r -p "$msg [Y/N] " ans || return 1
    [[ $ans =~ ^[yYoO]$ ]]
    return
  fi
  if command -v omarchy-shell >/dev/null 2>&1; then
    local sel done payload _mq_i
    sel=$(mktemp); done=$(mktemp); rm -f "$done"
    payload=$(jq -cn --arg message "$msg" --arg selectionFile "$sel" --arg doneFile "$done" \
      --arg noLabel "$no_label" --arg yesLabel "$yes_label" \
      '{message:$message, selectionFile:$selectionFile, doneFile:$doneFile, noLabel:$noLabel, yesLabel:$yesLabel}')
    omarchy-shell shell summon mosquito.move-manager "$payload" >/dev/null 2>&1 || true
    for _mq_i in {1..600}; do [[ -e $done ]] && break; sleep 0.05; done   # 30 s max
    if [[ ! -e $done ]]; then
      warn "UI overlay did not answer — continuing without it"
      rm -f "$sel" "$done"
      return 1
    fi
    local ret=1
    [[ $(cat "$sel" 2>/dev/null) == yes ]] && ret=0
    rm -f "$sel" "$done"
    return $ret
  fi
  if command -v zenity >/dev/null 2>&1; then
    zenity --question --title="Move Session" --text="$msg" 2>/dev/null || return 1
    return 0
  fi
  warn "No GUI to ask — continuing as 'no'."
  return 1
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
  local plain=false to=""
  while [[ ${1:-} == --plain || ${1:-} == --timeout ]]; do
    if [[ $1 == --plain ]]; then plain=true; shift
    else to="$2"; shift 2
    fi
  done
  local prompt="$1"; shift
  local -a displays=() values=() native_opts=()
  local opt d v i
  for opt in "$@"; do
    d="${opt%%$'\t'*}"
    if [[ $opt == *$'\t'* ]]; then v="${opt#*$'\t'}"; else v="$d"; fi
    displays+=("$d"); values+=("$v")
    if $plain; then
      native_opts+=($'\t'"$d")
    else
      native_opts+=($'\t'"$d"$'\t'"$v")
    fi
  done

  if is_tty; then
    echo "$prompt" >&2
    for i in "${!displays[@]}"; do echo "  $((i+1)). ${displays[$i]}" >&2; done
    local n
    if [[ -n $to ]]; then
      read -rt "$to" -rp "> " n; local rrc=$?
      (( rrc > 128 )) && return 3           # read -t timeout
      (( rrc != 0 )) && return 2            # stdin closed = EOF, not a cancel
    else
      read -rp "> " n || return 2           # stdin closed = EOF, not a cancel
    fi
    if [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#displays[@]} )); then
      printf '%s\n' "${values[$((n-1))]}"
      return 0
    fi
    return 1
  fi

  if command -v omarchy-menu-select >/dev/null 2>&1; then
    local out label rc=0
    if [[ -n $to ]]; then
      out=$(timeout "$to" omarchy-menu-select "$prompt" "${native_opts[@]}" -- --width 720 --maxheight 520 2>/dev/null) || rc=$?
      (( rc == 124 )) && return 3           # timeout: nobody answered
    else
      out=$(omarchy-menu-select "$prompt" "${native_opts[@]}" -- --width 720 --maxheight 520 2>/dev/null || true)
    fi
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
  usage >&2
  exit 1
}

fi

ui_input_number() {
  local answer
  answer=$(ui_input "$1" "${2:-}") || return 1
  [[ -n $answer ]] || { echo ""; return 0; }
  if [[ $answer =~ ^[0-9]+$ ]] && (( answer >= 1 && answer <= 99 )); then
    echo "$answer"
  else
    warn "Invalid address: $answer (digits 1…99) — keeping move.local"
    echo ""
  fi
}

detect_move() {
  if command -v lsusb >/dev/null 2>&1 && lsusb -d "${ABLETON_VENDOR}:" 2>/dev/null | grep -q .; then
    info "Move detected via USB (lsusb ${ABLETON_VENDOR}:)"
    return 0
  fi
  if timeout 1.5 ping -c 1 -W 1 "$(move_host)" >/dev/null 2>&1; then
    info "Move detected via network ($(move_host))"
    return 0
  fi
  return 1
}

move_url() { printf 'http://move%s.local' "${MOVE_ADDRESS:+$MOVE_ADDRESS}"; }
move_host() { printf 'move%s.local' "${MOVE_ADDRESS:+$MOVE_ADDRESS}"; }

hyprland_session_active() {
  [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && return 0
  command -v hyprctl >/dev/null 2>&1 || return 1
  pgrep -x Hyprland >/dev/null 2>&1
}

expand_path() {
  local p="${1//\~/$HOME}"
  [[ $p == /* ]] || p="$PWD/$p"
  printf '%s\n' "$p"
}

DEFAULT_PROJECTS_DIR_NAME="Ableton Move Projects"

resolve_projects_dir() {
  MOVE_DIR="${MOVE_PROJECTS_DIR:-$MUSIC_DIR/$DEFAULT_PROJECTS_DIR_NAME}"
  MOVE_DIR="$(expand_path "$MOVE_DIR")"
  BUNDLE_DIR="$MOVE_DIR/ablbundle"
  ALS_DIR="$MOVE_DIR/als"
  BWPROJECT_DIR="$MOVE_DIR/bwproject"
  MIDI_DIR="$BWPROJECT_DIR/midi"
}

migrate_projects_dir_name() {
  [[ -n ${MOVE_PROJECTS_DIR:-} ]] || return 0
  [[ "$(basename "$MOVE_PROJECTS_DIR")" == "Move Projects" ]] || return 0
  local new_dir
  new_dir="$(dirname "$MOVE_PROJECTS_DIR")/$DEFAULT_PROJECTS_DIR_NAME"
  [[ -e $new_dir ]] && return 0
  if [[ -d $MOVE_PROJECTS_DIR ]]; then
    mv "$MOVE_PROJECTS_DIR" "$new_dir" 2>/dev/null || return 0
    info "projects folder renamed: $MOVE_PROJECTS_DIR -> $new_dir"
  fi
  MOVE_PROJECTS_DIR="$new_dir"
  save_prefs
}

write_projects_readme() {
  cat > "$MOVE_DIR/README.md" <<EOF
# Ableton Move Projects

This folder **is** the working directory for the Ableton Move → Ableton Live →
Bitwig conversion (managed by \`mosquito-move-manager\`). Its location can be
changed any time from **Settings → Change working directory location**.

| Folder | Content |
|---|---|
| \`ablbundle\` | Sets downloaded from the Move Manager webapp |
| \`als\` | Ableton Live projects saved while converting a set |
| \`bwproject\` | Bitwig Studio projects converted from an \`als\` export |
| \`bwproject/midi\` | MIDI exports (the MIDI route skips Ableton/Bitwig) |
| \`Presets\` | Converted device presets (.adg + .ablpresetbundle), incl. Bitwig .bwpreset conversions |

**Save and quit Ableton yourself when you're done.** After a set opens in
Ableton, the manager only waits: save the project (ideally in the \`als\` folder
above) and then QUIT Ableton. It detects the \`.als\` this session saved wherever
you put it and opens that exact file in Bitwig — nothing is copied or backed up.
EOF
}

ensure_projects_dir() {
  resolve_projects_dir
  [[ -d $MOVE_DIR ]] && return 0
  local def="$MUSIC_DIR/$DEFAULT_PROJECTS_DIR_NAME"
  if $DEMO; then
    MOVE_PROJECTS_DIR="$def"
    resolve_projects_dir
    return 0
  fi

  local choice
  choice=$(ui_select "The $DEFAULT_PROJECTS_DIR_NAME folder isn't there yet." \
    $'Create it\tcreate' \
    $'Locate an existing folder\tlocate') || choice="create"

  if [[ $choice == locate ]]; then
    local custom
    custom=$(ui_input "Path to the existing $DEFAULT_PROJECTS_DIR_NAME folder") || choice="create"
    if [[ -n ${custom:-} ]]; then
      MOVE_PROJECTS_DIR="$(expand_path "$custom")"
      save_prefs
      resolve_projects_dir
      return 0
    fi
  fi

  if ui_confirm "Create it at the default path « $def » ?"; then
    MOVE_PROJECTS_DIR="$def"
  else
    local custom
    custom=$(ui_input "Custom projects folder path (e.g. ~/Music/Bitwig/Projects)") || { MOVE_PROJECTS_DIR="$def"; save_prefs; resolve_projects_dir; return 0; }
    custom="$(expand_path "$custom")"
    MOVE_PROJECTS_DIR="${custom:-$def}"
  fi
  save_prefs
  resolve_projects_dir
}

ensure_folders() {
  local fresh=false
  [[ -d $MOVE_DIR ]] || fresh=true
  mkdir -p "$BUNDLE_DIR" "$ALS_DIR" "$BWPROJECT_DIR" "$MIDI_DIR" "$MOVE_DIR/Presets"
  if $fresh && [[ ! -f "$MOVE_DIR/README.md" ]]; then
    write_projects_readme
  fi
  info "folders ready: $MOVE_DIR/{ablbundle,als,bwproject,bwproject/midi,Presets}"
}

normalize_webapp_name() {
  local file="$1"
  sed -i "s|^Name=.*|Name=$WEBAPP_NAME|" "$file"
  sed -i "s|^Comment=.*|Comment=$WEBAPP_NAME|" "$file"
  ok "webapp shown as « $WEBAPP_NAME » ($(basename "$file"))"
}

ensure_webapp() {
  local desktop="$HOME/.local/share/applications/${WEBAPP_ID}.desktop"
  local url
  url="$(move_url)"
  local exec_line
  if [[ -x $WEBAPP_LAUNCHER ]]; then
    exec_line="Exec=$WEBAPP_LAUNCHER"
  else
    exec_line="Exec=omarchy-launch-webapp \"$url\""
  fi

  if [[ -f $desktop ]]; then
    local current
    current=$(grep -oP 'Exec=.*?"\K[^"]+' "$desktop" 2>/dev/null || true)
    if [[ -n $current && $current != "$url" && $current != "$WEBAPP_LAUNCHER" ]]; then
      sed -i "s|^Exec=.*|$exec_line|" "$desktop"
      ok "webapp launcher updated"
    else
      ok "webapp already installed ($desktop)"
    fi
    normalize_webapp_name "$desktop"
    return 0
  fi

  msg "Installing the Move Manager webapp…"
  if command -v omarchy-webapp-install >/dev/null 2>&1; then
    if omarchy-webapp-install "$WEBAPP_ID" "$url" "$WEBAPP_ID" >/dev/null 2>&1 \
       && [[ -f $desktop ]]; then
      ok "Move Manager webapp installed (omarchy-webapp-install)"
      sed -i "s|^Exec=.*|$exec_line|" "$desktop"
      normalize_webapp_name "$desktop"
      return 0
    fi
    warn "omarchy-webapp-install failed — manual desktop entry"
  fi

  local icon_ref="$WEBAPP_ID"
  [[ -f $WEBAPP_ICON_FILE ]] || icon_ref="audio-x-generic"

  mkdir -p "$HOME/.local/share/applications"
  cat > "$desktop" <<DESKTOP
[Desktop Entry]
Version=1.0
Name=$WEBAPP_NAME
Comment=$WEBAPP_NAME
$exec_line
Terminal=false
Type=Application
Icon=$icon_ref
StartupNotify=true
Categories=AudioVideo;Audio;
DESKTOP
  chmod +x "$desktop"
  ok "Move Manager webapp installed (manual desktop entry)"
}

open_webapp() {
  info "opening manager → $(move_url)"
  if [[ -x $WEBAPP_LAUNCHER ]]; then
    MOVE_MANAGER_NO_NOTIFY=1 "$WEBAPP_LAUNCHER" >/dev/null 2>&1 3>&- &
  elif command -v omarchy-launch-webapp >/dev/null 2>&1; then
    omarchy-launch-webapp "$(move_url)" >/dev/null 2>&1 3>&- &
  else
    xdg-open "$(move_url)" >/dev/null 2>&1 3>&- &
  fi
}

manager_running() {
  local profile="${XDG_CACHE_HOME:-$HOME/.cache}/move-manager"
  pgrep -f -- "--user-data-dir=$profile" >/dev/null 2>&1
}

close_manager_now() {
  local profile="${XDG_CACHE_HOME:-$HOME/.cache}/move-manager"
  pkill -f -- "--user-data-dir=$profile" >/dev/null 2>&1 || true
}

newest_downloaded_bundle() {
  local since="$1" f t newest="" newest_t=0
  [[ -d $BUNDLE_DIR ]] || return 1
  while IFS= read -r -d '' f; do
    t=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    if (( t > newest_t )); then newest_t=$t; newest="$f"; fi
  done < <(find "$BUNDLE_DIR" -maxdepth 1 \( -iname "*.abletonbundle" -o -iname "*.ablbundle" -o -iname "*.abl" \) -newer "$since" -print0 2>/dev/null)
  [[ -n $newest ]] || return 1
  printf '%s\n' "$newest"
}

wait_manager_close() {
  $SKIP_MANAGER && { ok "manager wait skipped (--skip-manager)"; return 0; }

  local headline="Move Manager"
  notify "$headline" "Download a set, wait for the download to finish, then close the Manager to continue" normal "$ICON_WAITING" --persist

  local seen=0 elapsed=0
  while (( elapsed < 60 )); do
    manager_running && { seen=1; break; }
    sleep 2; elapsed=$((elapsed + 2))
  done

  if (( seen == 0 )); then
    if ui_confirm "Is the Move Manager already closed?"; then
      notify_dismiss "$headline"
      ok "Move Manager closed"
      return 0
    fi
    warn "Waiting for the Move Manager to close…"
  fi

  local prompted_for=""
  elapsed=0
  while (( elapsed < MAX_WAIT_MANAGER )); do
    if ! manager_running; then
      notify_dismiss "$headline"
      ok "Move Manager closed"
      return 0
    fi
    local newest
    if newest=$(newest_downloaded_bundle "$MANAGER_BASELINE_FILE" 2>/dev/null) && [[ $newest != "$prompted_for" ]]; then
      prompted_for="$newest"
      if ui_confirm "$(basename "$newest") finished downloading — close the Manager and continue?"; then
        close_manager_now
        sleep 1
        notify_dismiss "$headline"
        ok "Move Manager closed (confirmed after download)"
        return 0
      else
        ok "kept open — will ask again if another set finishes downloading"
      fi
    fi
    sleep 2; elapsed=$((elapsed + 2))
  done
  notify_dismiss "$headline"
  warn "Wait time exceeded — moving on anyway."
}

scan_bundles() {
  BUNDLES=()
  [[ -d $BUNDLE_DIR ]] || return
  local f ft
  while IFS= read -r -d '' f; do
    if [[ $HIDE_BWPROJECT_CONVERTED == true && $(basename "$f") == *-converted-bwproject* ]]; then continue; fi
    if $MANAGER_MODE; then
      ft=$(stat -c %Y "$f" 2>/dev/null || echo 0)
      (( ft >= MANAGER_MODE_BASELINE )) || continue
    fi
    BUNDLES+=("$f")
  done \
    < <(find "$BUNDLE_DIR" -maxdepth 1 \
        \( -iname "*.abletonbundle" -o -iname "*.ablbundle" -o -iname "*.abl" \) \
        -printf '%T@\t%p\0' | sort -t$'\t' -k1,1nr -z | sed -z 's/^[^\t]*\t//' 2>/dev/null)
}

deposit_downloads() {
  local baseline=0
  [[ -f $MANAGER_BASELINE_FILE ]] && baseline=$(cat "$MANAGER_BASELINE_FILE" 2>/dev/null || 0)
  local moved=0 dir f base
  for dir in "${DOWNLOAD_DIRS[@]}"; do
    [[ -d $dir ]] || continue
    while IFS= read -r -d '' f; do
      [[ -f $f ]] || continue
      base="$(basename "$f")"
      if [[ -f "$BUNDLE_DIR/$base" ]]; then
        warn "already imported: $base (skipped)"
        continue
      fi
      mv -f "$f" "$BUNDLE_DIR/$base" 2>/dev/null \
        || { cp -f "$f" "$BUNDLE_DIR/$base" 2>/dev/null && rm -f "$f"; }
      moved=$((moved + 1))
    done < <(find "$dir" -maxdepth 2 \
        \( -iname "*.abletonbundle" -o -iname "*.ablbundle" -o -iname "*.abl" \) \
        -newermt "@$baseline" -print0 2>/dev/null || true)
  done
  if (( moved > 0 )); then ok "$moved set(s) deposited into $BUNDLE_DIR"; fi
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

pick_file_manually() {
  local title="$1" chosen=""
  if [[ $(current_file_picker) == superfile ]] && command -v spf >/dev/null 2>&1; then
    chosen=$(pick_file_via_superfile "$title") || true
    [[ -n $chosen && -f $chosen ]] || return 1
    printf '%s\n' "$chosen"
    return 0
  fi
  if command -v zenity >/dev/null 2>&1; then
    chosen=$(zenity --file-selection --title="$title" \
      --file-filter="Ableton sets | *.ablbundle *.abletonbundle *.abl" 2>/dev/null || true)
  fi
  if [[ -z $chosen ]]; then
    chosen=$(ui_input "$title — full path to the file") || chosen=""
  fi
  [[ -n $chosen && -f $chosen ]] || return 1
  printf '%s\n' "$chosen"
}

converted_label() {
  if is_tty; then
    printf '\033[32m%s ✓\033[0m' "$1"
  else
    printf '%s ✓' "$1"
  fi
}

is_legacy_converted() {
  local base="$1"
  [[ $base == *-converted-midi* || $base == *-converted-bwproject* ]] && return 1
  [[ $base == *-converted.* || $base == *-converted ]]
}

choose_bundle() {
  local -a opts=()
  local f base label
  for f in "${BUNDLES[@]}"; do
    [[ -f $f ]] || continue
    base="$(basename "$f")"
    label="$base"
    if [[ $base == *-converted-midi* ]]; then
      label="$(converted_label "$base (converted to MIDI)")"
    elif [[ $base == *-converted-bwproject* ]]; then
      label="$(converted_label "$base (converted to Bitwig)")"
    elif is_legacy_converted "$base"; then
      label="$(converted_label "$base (converted)")"
    fi
    opts+=("$label"$'\t'"$f")
  done
  (( ${#opts[@]} > 0 )) || return 1
  if (( ${#opts[@]} == 1 )); then
    printf '%s\n' "${opts[0]#*$'\t'}"
    return 0
  fi
  ui_select "Which ablbundle set?" "${opts[@]}"
}

open_in_ableton() {
  local bundle="$1" exe

  if [[ -x $ABLETON_LIVE_BIN ]]; then
    if [[ -n ${LEARNED_ABLETON_EXE:-} && -f $LEARNED_ABLETON_EXE ]]; then
      info "launching ableton-live (ABLETON_LIVE_EXE=$(basename "$LEARNED_ABLETON_EXE")) with $bundle"
      ABLETON_LIVE_EXE="$LEARNED_ABLETON_EXE" "$ABLETON_LIVE_BIN" "$bundle" </dev/null >/dev/null 2>&1 3>&- &
    else
      info "launching ableton-live with $bundle"
      "$ABLETON_LIVE_BIN" "$bundle" </dev/null >/dev/null 2>&1 3>&- &
    fi
    ABLETON_LAUNCH_PID=$!
    disown 2>/dev/null || true
    printf '%s\n' "$ABLETON_LAUNCH_PID"
    return 0
  fi

  exe=$(choose_ableton_exe) || return 1
  info "launching Ableton ($(basename "$exe")) directly with $bundle — ableton-live wrapper not found"
  "$exe" "$bundle" </dev/null >/dev/null 2>&1 3>&- &
  ABLETON_LAUNCH_PID=$!
  disown 2>/dev/null || true
  printf '%s\n' "$ABLETON_LAUNCH_PID"
}

export_als() {
  local bundle="$1"
  ALS_EXPORTED_PATH=""
  if ! command -v "$ALS_CONVERTER" >/dev/null 2>&1; then
    err "ALS converter not found ($ALS_CONVERTER)."
    return 1
  fi
  ALS_EXPORTED_PATH=$("$ALS_CONVERTER" -o "$ALS_DIR" "$bundle") || { ALS_EXPORTED_PATH=""; return 1; }
  ok "ALS saved (beta): $ALS_EXPORTED_PATH"
  notify "Move → .als (beta)" "Set converted to Live format — $(basename "$ALS_EXPORTED_PATH")" normal "$ICON_DONE"
}

export_midi() {
  local bundle="$1" out
  if ! command -v "$MIDI_CONVERTER" >/dev/null 2>&1; then
    err "MIDI converter not found ($MIDI_CONVERTER)."
    return 1
  fi
  out=$("$MIDI_CONVERTER" -o "$MIDI_DIR" "$bundle") || return 1
  ok "MIDI saved: $out"
  mark_converted "$bundle" midi >/dev/null
  notify "Move → Ableton → Bitwig" "Set exported as MIDI — $(basename "$out")" normal "$ICON_DONE"
  if ui_confirm "Open the MIDI folder ($MIDI_DIR)?"; then
    xdg-open "$MIDI_DIR" >/dev/null 2>&1 3>&- &
    ok "opened $MIDI_DIR"
  fi
}

is_ableton_running() {
  [[ -n $(ableton_pids) ]]
}

ableton_live_image() {
  if [[ -n ${LEARNED_ABLETON_EXE:-} ]]; then
    basename "$LEARNED_ABLETON_EXE"
  else
    printf '%s\n' 'Ableton Live'
  fi
}

ableton_prefix_dir() {
  if [[ -n ${LEARNED_ABLETON_EXE:-} && ${LEARNED_ABLETON_EXE} == */drive_c/* ]]; then
    printf '%s\n' "${LEARNED_ABLETON_EXE%%/drive_c/*}"
  else
    printf '%s\n' "$HOME/.wine-ableton"
  fi
}

_ableton_pid_cmdline() {
  [[ -r /proc/$1/cmdline ]] || return 0
  tr '\0' ' ' 2>/dev/null < "/proc/$1/cmdline" || true
}

_ableton_deny_image() {
  local n="${1,,}"
  [[ -n $n ]] || return 1
  case "$n" in
    bash|sh|dash|zsh|ksh|fish|\
    grep|pgrep|egrep|fgrep|rg|sed|awk|gawk|cat|find|env|timeout|watch|xargs|\
    sort|uniq|tr|tee|inotifywait|inotifywatch|ps|kill|sleep|head|tail) return 0 ;;
    wine|wine64|wine-preloader|wine64-preloader|.wine-wrapped|\
    wineserver|wineserver64) return 0 ;;
    services.exe|winedevice.exe|plugplay.exe|svchost.exe|rpcss.exe|\
    explorer.exe|winemenubuilder.exe|start.exe|conhost.exe|wineboot.exe|\
    rundll32.exe) return 0 ;;
    ableton-live|ableton-linkd) return 0 ;;
  esac
  return 1
}

ableton_pid_is_live() {
  local pid="$1" needle="${2:-$(ableton_live_image)}" cmd lcmd comm lcomm
  [[ $pid =~ ^[0-9]+$ ]] || return 1
  needle="${needle,,}"
  [[ -n $needle ]] || return 1
  comm="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
  _ableton_deny_image "$comm" && return 1
  cmd="$(_ableton_pid_cmdline "$pid")"
  lcmd="${cmd,,}"
  case "$lcmd" in
    *"/ableton-live"*|*"ableton-live "*) return 1 ;;
    *move-manager*|*move-session*|*lib-move-manager*) return 1 ;;
  esac
  lcomm="${comm,,}"
  [[ $lcmd == *"$needle"* || $lcomm == *"$needle"* ]]
}

ableton_pids() {
  local p
  {
    pgrep -f "Ableton Live" 2>/dev/null
    pgrep -f "ableton-live" 2>/dev/null
    pgrep -f "wine.*Ableton" 2>/dev/null
  } | sort -u | while IFS= read -r p; do
    [[ -n $p ]] || continue
    ableton_pid_is_live "$p" || continue
    printf '%s\n' "$p"
  done
}

ableton_live_pids() {
  ableton_pids
}

ableton_close_all() {
  local p pids
  pids="$(ableton_pids)" || true
  [[ -n $pids ]] || return 0
  for p in $pids; do
    kill -TERM "$p" 2>/dev/null && info "sent SIGTERM to Ableton pid $p" || true
  done
  return 0
}

ableton_launcher_alive() {
  [[ -n ${ABLETON_LAUNCH_PID:-} ]] && kill -0 "$ABLETON_LAUNCH_PID" 2>/dev/null
}

ableton_pid_matches_configured() {
  ableton_pid_is_live "$1"
}

configured_ableton_running() {
  [[ -n $(ableton_pids) ]]
}

bitwig_pids() {
  local p comm
  { pgrep -f "$BITWIG_BIN" 2>/dev/null; pgrep -f "BitwigStudio" 2>/dev/null; } | sort -u | \
  while IFS= read -r p; do
    comm=$(ps -p "$p" -o comm= 2>/dev/null)
    case "$comm" in
      bash|sh|dash|zsh|grep|sed|awk|cat|find|env) ;;
      *) printf '%s\n' "$p" ;;
    esac
  done
}

bitwig_running() {
  [[ -n $(bitwig_pids) ]]
}

ensure_ableton_not_already_open() {
  configured_ableton_running || return 0
  if ! ui_confirm "Ableton is already open. Continuing will force-quit Ableton, so any unsaved work is lost — save your project first. Continue?"; then
    return 1
  fi
  close_configured_ableton_and_wait
}

close_configured_ableton_and_wait() {
  local elapsed=0 stable=0 need_stable="${ABLETON_CLOSE_STABLE:-3}" pids
  pids="$(ableton_pids)" || true
  if [[ -z $pids ]]; then
    ok "no matching Ableton process to close"
    return 0
  fi
  progress "closing the already-open Ableton instance (PIDs: $(printf '%s ' $pids))…"
  ableton_close_all
  while (( elapsed < MAX_WAIT_ABLETON )); do
    pids="$(ableton_pids)" || true
    if [[ -z $pids ]]; then
      stable=$((stable + 1))
      info "post-Ableton(close): all-clear ${stable}/${need_stable} (pids=none)"
      if (( stable >= need_stable )); then
        ok "existing Ableton instance closed"
        return 0
      fi
    else
      stable=0
      (( elapsed % 15 == 0 )) && progress "waiting for the open Ableton to exit… (${elapsed}s; pids=$(printf '%s ' $pids))"
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done
  warn "Ableton is still open after ${MAX_WAIT_ABLETON}s — cannot continue."
  return 1
}

focus_existing_bitwig() {
  bitwig_running || return 1
  if command -v omarchy-hyprland-focus-app >/dev/null 2>&1; then
    omarchy-hyprland-focus-app bitwig >/dev/null 2>&1 && return 0
  fi
  command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
  local clients p addr
  clients=$(hyprctl clients -j 2>/dev/null) || return 1
  for p in $(bitwig_pids); do
    addr=$(jq -r --arg p "$p" '[.[] | select((.pid|tostring) == $p) | .address] | first // empty' <<<"$clients" 2>/dev/null)
    if [[ -n $addr ]]; then
      hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null 2>&1 && return 0
    fi
  done
  return 1
}


ableton_win_class() {
  printf '%s\n' "$(ableton_live_image | tr '[:upper:]' '[:lower:]')"
}

ableton_get_main_win() {
  local id name
  for id in $(xdotool search --class "$(ableton_win_class)" 2>/dev/null || true); do
    name=$(xdotool getwindowname "$id" 2>/dev/null || true)
    if echo "$name" | grep -qi "Ableton Live"; then
      echo "$id"
      return
    fi
  done
  ableton_window_ids | head -n1
}

hypr_dispatch() {
  local out
  command -v hyprctl >/dev/null 2>&1 || return 1
  out=$(hyprctl dispatch "$1" 2>&1) || true
  case "$out" in
    *error*|*unknown*|*"nil value"*|*"expected a dispatcher"*|*"window not found"*) ;;
    *) return 0 ;;
  esac
  [[ -n ${2:-} ]] || return 1
  out=$(hyprctl dispatch "$2" 2>&1) || true
  case "$out" in
    *error*|*unknown*|*"nil value"*|*"expected a dispatcher"*) return 1 ;;
  esac
  return 0
}

MANAGER_WINDOW_SPECIAL="special:mosquito-move-manager"

manager_win_address() {
  command -v hyprctl >/dev/null 2>&1 || return 1
  command -v jq >/dev/null 2>&1 || return 1
  hyprctl clients -j 2>/dev/null | jq -r '
    [ .[]
      | select(((.class // "")        | ascii_downcase | contains("mosquito-move-manager-tui"))
            or ((.initialClass // "") | ascii_downcase | contains("mosquito-move-manager-tui")))
      | .address ] | first // empty' 2>/dev/null
}

manager_window_hide() {
  command -v hyprctl >/dev/null 2>&1 || return 0
  command -v jq >/dev/null 2>&1 || return 0
  local addr ws
  addr="$(manager_win_address)" || return 0
  [[ -n $addr ]] || return 0
  hypr_dispatch \
    "hl.dsp.window.move({ workspace = \"$MANAGER_WINDOW_SPECIAL\", follow = false, window = \"address:$addr\" })" \
    "movetoworkspacesilent $MANAGER_WINDOW_SPECIAL,address:$addr" || true
  ws=$(hyprctl clients -j 2>/dev/null | jq -r --arg a "$addr" '.[] | select(.address == $a) | (.workspace.name // "")' 2>/dev/null)
  if [[ $ws != special:* ]]; then
    hypr_dispatch "hl.dsp.focus({ window = \"address:$addr\" })" "focuswindow address:$addr" || true
    hypr_dispatch \
      "hl.dsp.window.move({ workspace = \"$MANAGER_WINDOW_SPECIAL\", follow = false })" \
      "movetoworkspacesilent $MANAGER_WINDOW_SPECIAL" || true
  fi
  return 0
}

manager_window_show() {
  command -v hyprctl >/dev/null 2>&1 || return 0
  command -v jq >/dev/null 2>&1 || return 0
  local addr ws_id
  addr="$(manager_win_address)" || return 0
  [[ -n $addr ]] || return 0
  ws_id=$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.id // empty' 2>/dev/null)
  [[ -n $ws_id ]] || ws_id=1
  hypr_dispatch \
    "hl.dsp.window.move({ workspace = \"$ws_id\", follow = true, window = \"address:$addr\" })" \
    "movetoworkspace $ws_id,address:$addr" || true
  hypr_dispatch "hl.dsp.focus({ window = \"address:$addr\" })" "focuswindow address:$addr" || true
  return 0
}

ableton_als_roots() {
  local -a roots=(
    "$ALS_DIR"
    "$MUSIC_DIR"
    "$HOME/Documents/Ableton"
    "$HOME/Music/Ableton"
    "$HOME/Music"
    "$HOME/Documents"
    "$HOME/Desktop"
    "$HOME/Downloads"
  )
  local prefix win_user d
  if [[ -n ${LEARNED_ABLETON_EXE:-} && ${LEARNED_ABLETON_EXE} == */drive_c/* ]]; then    prefix="${LEARNED_ABLETON_EXE%%/drive_c/*}"
  fi
  prefix="${prefix:-$HOME/.wine-ableton}"
  if [[ -d $prefix/drive_c/users ]]; then
    while IFS= read -r win_user; do
      [[ -n $win_user ]] || continue
      roots+=("$win_user/Documents/Ableton" "$win_user/Music/Ableton")
    done < <(find "$prefix/drive_c/users" -maxdepth 1 -mindepth 1 -type d ! -name Public 2>/dev/null)
  fi
  local -A seen=()
  for d in "${roots[@]}"; do
    [[ -n $d && -z ${seen[$d]:-} ]] || continue
    seen[$d]=1
    printf '%s\n' "$d"
  done
}

ableton_wait_and_detect() {
  local bundle="${1:-}" i seen last_seen="" elapsed=0 gone=0 new_file=""
  local need_gone="${ABLETON_CLOSE_STABLE:-3}"
  local start_timeout="${ABLETON_START_TIMEOUT:-90}"
  local min_session="${ABLETON_MIN_SESSION:-8}"

  progress "waiting for Ableton to start (up to ${start_timeout}s)…"
  for ((i = 0; i < start_timeout; i++)); do
    is_ableton_running && break
    sleep 1
  done
  if ! is_ableton_running; then
    stop_als_watch 2>/dev/null || true
    err "Ableton never started — no « $(ableton_live_image) » process appeared within ${start_timeout}s. Check the ableton-live wrapper/Wine prefix, then retry."
    return 1
  fi
  info "post-Ableton: live PID(s) for « $(ableton_live_image) »: $(printf '%s ' $(ableton_pids))"
  progress "Ableton is up — PID(s): $(printf '%s ' $(ableton_pids))"

  rm -f "$ALS_WATCH_FILE" 2>/dev/null || true
  if start_als_watch; then
    info "post-Ableton: inotify close_write watch armed on: $(ableton_als_roots | paste -sd, -)"
    progress "watching the .als folders while you work in Ableton…"
  else
    warn "inotifywait unavailable — falling back to the mtime scan only"
  fi

  ableton_save_progress
  while (( elapsed < MAX_WAIT_ABLETON )); do
    if seen=$(latest_watched_als 2>/dev/null) && [[ -n $seen ]]; then
      printf '%s\n' "$seen" > "$ALS_WATCH_FILE"
      if [[ $seen != "$last_seen" ]]; then
        info "post-Ableton: .als finished writing (inotify): $seen"
        last_seen="$seen"
        if _als_candidate_strong "$seen" "$bundle"; then
          progress "new saved .als detected — advancing: $seen"
          new_file="$seen"
          break
        fi
      fi
    fi

    if (( elapsed % 3 == 0 )); then
      if seen=$(detect_als_during_session "$bundle") && [[ -n $seen ]]; then
        progress "new saved .als detected this session — advancing: $seen"
        new_file="$seen"
        break
      fi
    fi

    if is_ableton_running; then
      gone=0
    elif (( elapsed >= min_session )); then
      gone=$((gone + 1))
      info "post-Ableton: all-clear ${gone}/${need_gone} (no « $(ableton_live_image) » PID)"
      if (( gone >= need_gone )); then
        info "post-Ableton: Ableton closed (${gone} consecutive clear checks)"
        break
      fi
    fi

    elapsed=$((elapsed + 1))
    if (( elapsed % 15 == 0 )); then
      progress "waiting for Ableton to close… (${elapsed}s; PIDs: $(printf '%s ' $(ableton_pids) 2>/dev/null || printf 'none'))"
      ableton_save_progress
    fi
  done

  if seen=$(latest_watched_als 2>/dev/null) && [[ -n $seen ]]; then
    printf '%s\n' "$seen" > "$ALS_WATCH_FILE"
    last_seen="$seen"
  fi
  stop_als_watch

  if [[ -n $new_file && -f $new_file ]]; then
    wait_for_als_stable "$new_file" || true
    progress "detected saved ALS: $new_file"
    printf '%s\n' "$new_file"
    return 0
  fi

  if (( elapsed >= MAX_WAIT_ABLETON )) && is_ableton_running; then
    warn "Ableton was still open after the maximum ${MAX_WAIT_ABLETON}s wait"
  fi
  progress "scanning $ALS_DIR (and the Ableton roots) for the saved .als…"
  new_file=$(detect_session_als "$bundle") || new_file=""
  new_file="${new_file%%$'\n'*}"
  if [[ -z $new_file || ! -f $new_file ]]; then
    err "No .als was found in $ALS_DIR after Ableton closed — save the project there, name it like the set${bundle:+ (« $(ableton_set_name "$bundle") »)}, then retry"
    return 2
  fi
  progress "detected saved ALS: $new_file"
  printf '%s\n' "$new_file"
}

ableton_window_ids() {
  command -v xdotool >/dev/null 2>&1 || return 0
  {
    xdotool search --class "$(ableton_win_class)" 2>/dev/null
    xdotool search --name "Ableton Live" 2>/dev/null
  } | sort -un | head -n50
}

ableton_window_count() {
  local n=0 w
  while IFS= read -r w; do
    [[ -n $w ]] && n=$((n + 1))
  done < <(ableton_window_ids 2>/dev/null || true)
  printf '%s\n' "$n"
}

start_als_watch() {
  command -v inotifywait >/dev/null 2>&1 || return 1
  local -a roots=()
  local d
  while IFS= read -r d; do
    [[ -d $d ]] && roots+=("$d")
  done < <(ableton_als_roots)
  (( ${#roots[@]} > 0 )) || return 1
  : > "$ALS_INOTIFY_LOG"
  inotifywait -m -r -e close_write --format '%w%f' "${roots[@]}" >> "$ALS_INOTIFY_LOG" 2>/dev/null 3>&- &
  echo $! > "$ALS_WATCH_PIDFILE"
}

stop_als_watch() {
  [[ -f $ALS_WATCH_PIDFILE ]] || return 0
  local p
  p=$(cat "$ALS_WATCH_PIDFILE" 2>/dev/null)
  [[ -n $p ]] && kill "$p" 2>/dev/null || true
  rm -f "$ALS_WATCH_PIDFILE"
}

latest_watched_als() {
  [[ -f $ALS_INOTIFY_LOG ]] || return 1
  local hit
  hit=$(grep -i '\.als$' "$ALS_INOTIFY_LOG" 2>/dev/null | tail -1)
  [[ -n $hit && -f $hit ]] || return 1
  printf '%s\n' "$hit"
}

scan_als() {
  ALS_FILES=()
  [[ -d $ALS_DIR ]] || return
  local f
  while IFS= read -r -d '' f; do ALS_FILES+=("$f"); done \
    < <(find "$ALS_DIR" -iname "*.als" -newer "$SESSION_START_FILE" -print0 2>/dev/null || true)
}

wait_for_als_stable() {
  local f="$1" prev="" sig stable=0 tries=0
  [[ -f $f ]] || return 1
  while (( tries < 50 )); do
    sig="$(stat -c '%s %Y' "$f" 2>/dev/null || true)"
    if [[ -n $sig && $sig == "$prev" ]]; then
      stable=$((stable + 1))
      (( stable >= 2 )) && { progress "disk stabilized: $f (size+mtime unchanged)"; return 0; }
    else
      stable=0
    fi
    prev="$sig"
    sleep 0.4; tries=$((tries + 1))
  done
  progress "disk never stabilized within the wait — using $f anyway"
  return 1
}

ableton_set_name() {
  local base
  base="$(basename "$1")"
  base="${base%.ablbundle}"
  base="${base%.ablbundle.download}"
  base="${base%.bundle}"
  printf '%s\n' "$base"
}

_als_pick_in_dir() {
  local dir="$1" lset="$2" cand base ts newest="" newest_t=0
  [[ -d $dir ]] || return 0
  if [[ -n $lset ]]; then
    while IFS= read -r -d '' cand; do
      base="$(basename "$cand" .als)"
      if [[ ${base,,} == "$lset" ]]; then
        printf '%s\n' "$cand"
        return 0
      fi
    done < <(find "$dir" -iname '*.als' -print0 2>/dev/null || true)
  fi
  while IFS= read -r -d '' cand; do
    ts=$(stat -c %Y "$cand" 2>/dev/null || echo 0)
    (( ts > newest_t )) && { newest_t=$ts; newest="$cand"; }
  done < <(find "$dir" -iname '*.als' -newer "$SESSION_START_FILE" -print0 2>/dev/null || true)
  printf '%s\n' "$newest"
}

_als_candidate_strong() {
  local path="$1" bundle="${2:-}" base lset
  [[ -f $path ]] || return 1
  [[ -n ${ALS_DIR:-} ]] || return 1
  case "$path" in
    "$ALS_DIR"/*) return 0 ;;
    */Backup/*|*/backup/*) return 1 ;;
  esac
  [[ -n $bundle ]] || return 1
  lset="$(ableton_set_name "$bundle")"
  lset="${lset,,}"
  [[ -n $lset ]] || return 1
  base="$(basename "$path" .als)"
  [[ ${base,,} == "$lset" ]]
}

_als_pick_new_in_dir() {
  local dir="$1" cand ts newest="" newest_t=0
  [[ -d $dir && -f $SESSION_START_FILE ]] || return 0
  while IFS= read -r -d '' cand; do
    ts=$(stat -c %Y "$cand" 2>/dev/null || printf '0')
    [[ $ts =~ ^[0-9]+$ ]] || ts=0
    (( ts > newest_t )) && { newest_t=$ts; newest="$cand"; }
  done < <(find "$dir" -iname '*.als' -newer "$SESSION_START_FILE" -print0 2>/dev/null || true)
  printf '%s\n' "$newest"
}

newest_als_in_dir() {
  local dir="${1:-}" cand ts newest="" newest_t=0
  [[ -n $dir && -d $dir ]] || return 0
  while IFS= read -r -d '' cand; do
    ts=$(stat -c %Y "$cand" 2>/dev/null || printf '0')
    [[ $ts =~ ^[0-9]+$ ]] || ts=0
    (( ts > newest_t )) && { newest_t=$ts; newest="$cand"; }
  done < <(find "$dir" -iname '*.als' -print0 2>/dev/null || true)
  printf '%s\n' "$newest"
}

detect_als_during_session() {
  local bundle="${1:-}" watched d hit
  [[ -f $SESSION_START_FILE ]] || { info "detect_als_during_session: no session stamp yet"; return 1; }

  if [[ -f $ALS_WATCH_FILE ]]; then
    watched=$(cat "$ALS_WATCH_FILE" 2>/dev/null || true)
    if [[ -n $watched && -f $watched ]]; then
      info "detect_als_during_session: inotify close_write candidate: $watched"
      if _als_candidate_strong "$watched" "$bundle"; then
        printf '%s\n' "$watched"; return 0
      fi
      info "detect_als_during_session: inotify candidate is weak; not advancing: $watched"
    fi
  fi

  while IFS= read -r d; do
    [[ -d $d ]] || { info "detect_als_during_session: root missing: $d"; continue; }
    hit=$(_als_pick_new_in_dir "$d")
    if [[ -n $hit ]]; then
      info "detect_als_during_session: session-new in $d: $hit"
      if _als_candidate_strong "$hit" "$bundle"; then
        printf '%s\n' "$hit"; return 0
      fi
      info "detect_als_during_session: weak (backup/broad) candidate; not advancing: $hit"
    fi
  done < <(ableton_als_roots)
  info "detect_als_during_session: no strong session-new .als yet"
  return 1
}

detect_session_als() {
  local bundle="${1:-}" set_name="" lset="" detected="" d watched
  [[ -n $bundle ]] && set_name="$(ableton_set_name "$bundle")"
  lset="${set_name,,}"

  detected="$(_als_pick_in_dir "$ALS_DIR" "$lset")"
  if [[ -n $detected ]]; then
    info "detect_session_als: matched in $ALS_DIR: $detected"
  else
    if [[ -f $ALS_WATCH_FILE ]]; then
      watched="$(cat "$ALS_WATCH_FILE" 2>/dev/null || true)"
      if [[ -n $watched && -f $watched ]]; then
        info "detect_session_als: using inotify-watched file outside ALS_DIR: $watched"
        detected="$watched"
      fi
    fi
  fi

  if [[ -z $detected ]]; then
    while IFS= read -r d; do
      [[ $d == "$ALS_DIR" ]] && continue
      [[ -d $d ]] || continue
      detected="$(_als_pick_in_dir "$d" "$lset")"
      [[ -n $detected ]] && { warn "no .als in $ALS_DIR — using one found in $d"; break; }
    done < <(ableton_als_roots)
  fi

  [[ -n $detected && -f $detected ]] || return 1
  wait_for_als_stable "$detected" || true
  printf '%s\n' "$detected"
}

detect_new_als() {
  local detected=""
  if [[ -f $ALS_WATCH_FILE ]]; then
    local watched
    watched=$(cat "$ALS_WATCH_FILE" 2>/dev/null)
    if [[ -n $watched && -f $watched ]]; then
      info "detect_new_als: using lsof-watched file: $watched"
      detected="$watched"
    fi
  fi

  if [[ -z $detected ]]; then
    local d f t newest="" newest_t=0 count
    while IFS= read -r d; do
      if [[ ! -d $d ]]; then
        info "detect_new_als: root missing, skipped: $d"
        continue
      fi
      count=0
      while IFS= read -r -d '' f; do
        count=$((count + 1))
        t=$(stat -c %Y "$f" 2>/dev/null || echo 0)
        if (( t > newest_t )); then newest_t=$t; newest="$f"; fi
      done < <(find "$d" -iname "*.als" -newer "$SESSION_START_FILE" -print0 2>/dev/null)
      info "detect_new_als: scanned $d — $count candidate(s) newer than session start"
    done < <(ableton_als_roots)
    if [[ -z $newest ]]; then
      info "detect_new_als: no candidate found in any root"
      return 1
    fi
    progress "broad .als scan picked: $newest"
    detected="$newest"
  fi

  wait_for_als_stable "$detected" || true
  printf '%s\n' "$detected"
}

detect_new_bwproject() {
  local since="$1" d f
  local -a roots=("$BWPROJECT_DIR" "$MUSIC_DIR" "$HOME/Documents/Ableton" "$HOME/Music/Ableton" "$HOME/Desktop" "$HOME/Documents" "$HOME/Downloads")
  for d in "${roots[@]}"; do
    [[ -d $d ]] || continue
    f=$(find "$d" -iname "*.bwproject" -newermt "@$since" -print -quit 2>/dev/null)
    [[ -n $f ]] && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}


import_if_outside() {
  local src="$1" target_dir="$2" src_dir dest base n
  src_dir="$(dirname "$src")"
  case "$src_dir" in
    "$target_dir"|"$target_dir"/*) printf '%s\n' "$src"; return 0 ;;
  esac

  local is_broad_root=false r
  for r in "$MUSIC_DIR" "$HOME/Desktop" "$HOME/Documents" "$HOME/Downloads" "$HOME"; do
    [[ $src_dir == "$r" ]] && { is_broad_root=true; break; }
  done

  if $is_broad_root; then
    base="$(basename "$src")"
  else
    src="$src_dir"
    base="$(basename "$src_dir")"
  fi

  dest="$target_dir/$base - backup"
  n=2
  while [[ -e $dest ]]; do dest="$target_dir/$base - backup $n"; ((n++)); done

  if [[ -d $src ]]; then
    cp -a "$src" "$dest" 2>/dev/null || { printf '%s\n' "$1"; return 0; }
    info "project copied into $target_dir ($(basename "$dest"))"
    local ext="${1##*.}" new_file
    new_file=$(find "$dest" -maxdepth 1 -iname "*.$ext" -print -quit 2>/dev/null)
    printf '%s\n' "${new_file:-$1}"
  else
    cp -f "$src" "$dest" 2>/dev/null || { printf '%s\n' "$1"; return 0; }
    info "copied into $target_dir ($(basename "$dest"))"
    printf '%s\n' "$dest"
  fi
}

mark_converted() {
  local path="$1" type="$2" dir base name ext new
  [[ -e $path ]] || { printf '%s\n' "$path"; return 0; }
  base="$(basename "$path")"
  if [[ $base == *-converted-* ]]; then printf '%s\n' "$path"; return 0; fi
  dir="$(dirname "$path")"
  if [[ -d $path ]]; then
    new="$dir/$base-converted-$type"
  else
    name="${base%.*}"; ext="${base##*.}"
    if [[ $name == "$base" ]]; then new="$dir/$base-converted-$type"; else new="$dir/$name-converted-$type.$ext"; fi
  fi
  if mv "$path" "$new" 2>/dev/null; then
    info "marked converted ($type): $(basename "$new")"
    mkdir -p "$STATE_DIR" 2>/dev/null
    printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$type" "$base" "$(basename "$new")" >> "$CONVERTED_LOG" 2>/dev/null || true
    printf '%s\n' "$new"
  else
    printf '%s\n' "$path"
  fi
}


_als_bitwig_restore_inputs() {
  local d
  while IFS= read -r d; do
    [[ -n $d ]] || continue
    hyprctl eval "hl.device({ name = $(printf '%q' "$d"), enabled = true })" >/dev/null 2>&1 || true
  done <<< "$1"
  while IFS= read -r d; do
    [[ -n $d ]] || continue
    hyprctl eval "hl.device({ name = $(printf '%q' "$d"), enabled = true })" >/dev/null 2>&1 || true
  done <<< "$2"
}

_als_bitwig_stop_ydotoold() {
  local pid="$1"
  [[ -n $pid ]] || return 0
  mq_sudo -n kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

_als_bitwig_dialog_address() {
  hyprctl clients -j 2>/dev/null |
    jq -r --arg title "$1" '.[] | select(.title == $title) | .address' |
    head -n 1 || true
}

_als_bitwig_ydokey() {
  local socket="$1"; shift
  mq_sudo -n env YDOTOOL_SOCKET="$socket" ydotool "$@" 2>/dev/null || true
}

open_als_in_bitwig_via_ydotool() {
  local als="$1"
  local bitwig_class="com.bitwig.BitwigStudi"
  local dialog_title="Select Project to Open"
  local socket="/tmp/.ydotool_socket"
  local lock_file="/tmp/open-als.lock"
  local max_lock_time=15
  local ydotoold_pid="" watchdog_pid="" found="" keyboards="" mice="" d working=0 i

  [[ -f $als ]] || { warn "ydotool open: .als not found: $als"; return 1; }

  for d in hyprctl jq ydotool wl-copy; do
    command -v "$d" >/dev/null 2>&1 || {
      warn "ydotool open: $d is required but not installed"
      return 1
    }
  done
  hyprland_session_active || { warn "ydotool open: this only works in a Hyprland session"; return 1; }
  if mq_sudo -n true 2>/dev/null; then
    progress "ydotool: passwordless sudo OK"
  else
    warn "ydotool open: passwordless sudo for ydotoold is NOT installed (the TUI cannot type a password)"
    warn "ydotool open: run once:  sudo bash <module>/setup-ableton-move-manager.sh -y"
    return 1
  fi

  if [[ -e $lock_file ]]; then
    warn "ydotool open: another ydotool open is already in progress"
    return 1
  fi
  : > "$lock_file" 2>/dev/null || true

  if [[ -S $socket ]] \
     && mq_sudo -n env YDOTOOL_SOCKET="$socket" ydotool key 125:1 125:0 >/dev/null 2>&1; then
    working=1
    progress "ydotool: reusing the running ydotoold"
  else
    progress "ydotool: starting ydotoold"
    mq_sudo -n rm -f "$socket" 2>/dev/null || true
    if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
      setsid /usr/bin/ydotoold </dev/null >/tmp/open-als-ydotoold.log 2>&1 3>&- &
    else
      setsid sudo -n /usr/bin/ydotoold </dev/null >/tmp/open-als-ydotoold.log 2>&1 3>&- &
    fi
    ydotoold_pid=$!
    disown 2>/dev/null || true
    for i in $(seq 1 200); do
      if [[ -S $socket ]] \
         && mq_sudo -n env YDOTOOL_SOCKET="$socket" ydotool key 125:1 125:0 >/dev/null 2>&1; then
        working=1
        break
      fi
      sleep 0.025
    done
  fi
  if (( working != 1 )); then
    warn "ydotool open: ydotoold did not respond (see /tmp/open-als-ydotoold.log)"
    _als_bitwig_stop_ydotoold "$ydotoold_pid"
    rm -f "$lock_file" 2>/dev/null || true
    return 1
  fi

  keyboards=$(hyprctl devices -j 2>/dev/null |
    jq -r '.keyboards[]?.name // empty' |
    grep -ivE 'virtual|uinput|ydotool|fcitx|ibus|wvkbd|onboard|virtual-keyboard|input-method|wayland|video-bus|power-button|sleep-button|thinkpad-extra-buttons' |
    sort -u || true)
  mice=$(hyprctl devices -j 2>/dev/null |
    jq -r '.mice[]?.name // empty' |
    grep -ivE 'ydotool|virtual|uinput' |
    sort -u || true)

  ( sleep "$max_lock_time"; _als_bitwig_restore_inputs "$keyboards" "$mice" ) 3>&- &
  watchdog_pid=$!

  while IFS= read -r d; do
    [[ -n $d ]] || continue
    hyprctl eval "hl.device({ name = $(printf '%q' "$d"), enabled = false })" >/dev/null 2>&1 || true
  done <<< "$keyboards"
  while IFS= read -r d; do
    [[ -n $d ]] || continue
    hyprctl eval "hl.device({ name = $(printf '%q' "$d"), enabled = false })" >/dev/null 2>&1 || true
  done <<< "$mice"

  found=$(hyprctl clients -j 2>/dev/null |
    jq -r --arg c "$bitwig_class" '.[] | select(.class == $c) | .address' |
    head -n 1 || true)
  if [[ -z $found ]]; then
    info "ydotool open: launching Bitwig"
    progress "ydotool: launching Bitwig"
    setsid "$BITWIG_BIN" </dev/null >/dev/null 2>&1 3>&- &
    disown 2>/dev/null || true
    for i in $(seq 1 300); do
      found=$(hyprctl clients -j 2>/dev/null |
        jq -r --arg c "$bitwig_class" '.[] | select(.class == $c) | .address' |
        head -n 1 || true)
      [[ -n $found ]] && break
      sleep 0.05
    done
  else
    progress "ydotool: focusing the running Bitwig"
  fi

  local cleanup_needed=0
  if [[ -z $found ]]; then
    warn "ydotool open: could not find or launch Bitwig"
    cleanup_needed=1
  fi

  if (( cleanup_needed == 0 )); then
    hyprctl dispatch "hl.dsp.focus({ window = \"class:$bitwig_class\" })" >/dev/null 2>&1 || true
    sleep 0.05
    _als_bitwig_ydokey "$socket" key 29:1 24:1 24:0 29:0   # Ctrl+O

    local dialog_addr=""
    for i in $(seq 1 200); do
      dialog_addr=$(_als_bitwig_dialog_address "$dialog_title")
      [[ -n $dialog_addr ]] && break
      sleep 0.025
    done
    if [[ -z $dialog_addr ]]; then
      warn "ydotool open: Bitwig's Open dialog did not appear"
      cleanup_needed=1
    else
      progress "ydotool: Open dialog found"
      hyprctl dispatch "hl.dsp.focus({ window = \"address:$dialog_addr\" })" >/dev/null 2>&1 || true
      sleep 0.05
      _als_bitwig_ydokey "$socket" key 29:1 24:1 24:0 29:0   # Ctrl+L (location bar)
      sleep 0.05
      printf '%s' "$als" | wl-copy 2>/dev/null || true
      sleep 0.03
      _als_bitwig_ydokey "$socket" key 29:1 47:1 47:0 29:0   # Ctrl+V
      progress "ydotool: path pasted, confirming"
      sleep 0.05
      _als_bitwig_ydokey "$socket" key 28:1 28:0             # Enter
      for i in $(seq 1 200); do
        [[ -z $(_als_bitwig_dialog_address "$dialog_title") ]] && break
        sleep 0.025
      done
      hyprctl dispatch "hl.dsp.focus({ window = \"class:$bitwig_class\" })" >/dev/null 2>&1 || true
    fi
  fi

  kill "$watchdog_pid" 2>/dev/null || true
  wait "$watchdog_pid" 2>/dev/null || true
  _als_bitwig_restore_inputs "$keyboards" "$mice"
  _als_bitwig_stop_ydotoold "$ydotoold_pid"
  rm -f "$lock_file" 2>/dev/null || true

  if (( cleanup_needed == 1 )); then
    return 1
  fi
  progress "ydotool: done — .als handed to Bitwig"
  ok "opened $(basename "$als") in Bitwig"
}

open_in_bitwig() {
  local als="$1"
  info "launching Bitwig with $als"
  progress "launching Bitwig with $(basename "$als")…"
  setsid "$BITWIG_BIN" "$als" </dev/null >/dev/null 2>&1 3>&- &
  disown 2>/dev/null || true
  ok "Bitwig opened ($!)"
}

wait_bitwig_saved() {
  local start elapsed=0 found=""
  start=$(date +%s)
  while (( elapsed < MAX_WAIT_BITWIG_SAVE )); do
    found=$(detect_new_bwproject "$start") && break
    bitwig_running || { info "post-Bitwig: Bitwig closed before a save was detected"; break; }
    sleep 5; elapsed=$((elapsed + 5))
  done
  if [[ -z $found ]]; then
    warn "no saved Bitwig project detected — leaving it as-is, script moving on."
    return 1
  fi
  import_if_outside "$found" "$BWPROJECT_DIR" >/dev/null
  ok "Bitwig project saved"
}

print_status() {
  local addr="move.local"
  [[ -n ${MOVE_ADDRESS:-} ]] && addr="move${MOVE_ADDRESS}.local"
  msg "mosquito-move-manager"
  msg "  address:      $addr"
  msg "  folders:      $MOVE_DIR → {ablbundle, als, bwproject, bwproject/midi}"
  msg "  ableton exe:  ${LEARNED_ABLETON_EXE:-auto}"
  msg "  downloads:    ${DOWNLOAD_DIRS[*]}"
  scan_bundles
  printf '  sets:           %d (newest first)\n' "${#BUNDLES[@]}"
  scan_als
  printf '  als (session): %d\n' "${#ALS_FILES[@]}"
  if [[ -f $CONVERTED_LOG ]]; then
    printf '  converted log: %d entries (%s)\n' "$(wc -l < "$CONVERTED_LOG" 2>/dev/null || echo 0)" "$CONVERTED_LOG"
  fi
}

usage() {
  cat <<HELP
mosquito-move-manager — Ableton Move → Ableton Live → Bitwig Studio workflow

Usage:
  mosquito-move-manager       interactive menu (🟢/🔴 connection dot + address):
                                  1. Set the Move address (move.local)
                                  2. Open the Move Manager and convert (needs
                                     a connection — downloads → ablbundle)
                                  3. Convert a Move set (MIDI or Bitwig)
  mosquito-move-manager status   current state (address, folders, files)
  mosquito-move-manager --demo   simulation (no Move required)
  mosquito-move-manager --address N   address 1..99 without asking
  mosquito-move-manager --midi   convert with the MIDI route (no route question)
  mosquito-move-manager --skip-manager   don't wait for the Move Manager to close
  mosquito-move-manager --no-bitwig   stop after Ableton (no Bitwig step)
  mosquito-move-manager --pick-file   convert, pointing at one specific file
  mosquito-move-manager --replace   close any other open TUI, then open it
  mosquito-move-manager --help | --version

Folders (chosen at first launch, or if missing, in your Music folder):
  …/ablbundle          sets (the Move Manager webapp downloads straight here)
  …/als                Ableton Live projects (auto-detected wherever saved)
  …/bwproject          converted Bitwig projects (same auto-detect)
  …/bwproject/midi     MIDI exports (move-bundle-to-midi)
HELP
}

find_ableton_exes() {
  local prefix="$HOME/.wine-ableton/drive_c/ProgramData/Ableton"
  [[ -d $prefix ]] || return
  find "$prefix" -mindepth 3 -maxdepth 3 -ipath "*/Program/Ableton Live*.exe" -print0 2>/dev/null
  local d
  while IFS= read -r -d '' d; do
    find "$d" -iname "Ableton Live*.exe" -print0 2>/dev/null
  done < <(find "$prefix" -maxdepth 1 -iname "*updated*" -type d -print0 2>/dev/null)
}

ableton_exe_label() {
  local exe="$1" product="" version="" edition=""
  if command -v python3 >/dev/null 2>&1; then
    local info
    info=$(python3 - "$exe" <<'PYEOF' 2>/dev/null
import sys
try:
    import pefile
    pe = pefile.PE(sys.argv[1], fast_load=True)
    pe.parse_data_directories(directories=[pefile.DIRECTORY_ENTRY['IMAGE_DIRECTORY_ENTRY_RESOURCE']])
    info = {}
    if hasattr(pe, 'FileInfo'):
        for fi in pe.FileInfo:
            for entry in fi:
                if entry.Key == b'StringFileInfo':
                    for st in entry.StringTable:
                        for k, v in st.entries.items():
                            info[k.decode(errors='replace')] = v.decode(errors='replace')
    product = info.get('ProductName', '').strip()
    version = (info.get('ProductVersion') or info.get('FileVersion') or '').strip()
    if product and version:
        print(f"{product}\t{version}")
except Exception:
    pass
PYEOF
) || info=""
    product="${info%%$'\t'*}"
    version="${info#*$'\t'}"
    [[ $info == *$'\t'* ]] || { product=""; version=""; }
  fi
  if [[ -n $product && -n $version ]]; then
    edition="$(basename "$(dirname "$(dirname "$exe")")" 2>/dev/null | grep -oE '[A-Za-z]+$')"
    if [[ -n $edition ]]; then
      printf '%s %s %s\n' "$product" "$edition" "$version"
    else
      printf '%s %s\n' "$product" "$version"
    fi
    return 0
  fi
  local base="$(basename "$exe")"
  printf '%s\n' "${base%.*}"
}

choose_ableton_exe() {
  local -a exes=()
  while IFS= read -r -d '' exe; do exes+=("$exe"); done < <(find_ableton_exes)
  (( ${#exes[@]} > 0 )) || { err "No Ableton installation found."; return 1; }

  if (( ${#exes[@]} == 1 )); then
    LEARNED_ABLETON_EXE="${exes[0]}"
    save_prefs
    info "Only one Ableton install found — using it: $(ableton_exe_label "${exes[0]}")"
    printf '%s\n' "${exes[0]}"
    return 0
  fi

  err "Several Ableton versions found — pick one in Settings > Select Ableton version for conversion."
  return 1
}

select_ableton_version() {
  local -a exes=()
  while IFS= read -r -d '' exe; do exes+=("$exe"); done < <(find_ableton_exes)
  if (( ${#exes[@]} == 0 )); then
    warn "No Ableton installation found."
    return 1
  fi
  if (( ${#exes[@]} == 1 )); then
    LEARNED_ABLETON_EXE="${exes[0]}"
    save_prefs
    ok "Only one Ableton install found — using it: $(ableton_exe_label "${exes[0]}")"
    notify "Ableton version" "Only one install found — using it: $(ableton_exe_label "${exes[0]}")" normal "$ICON_DONE"
    return 0
  fi
  local -a opts=()
  for exe in "${exes[@]}"; do opts+=("$(ableton_exe_label "$exe")"$'\t'"$exe"); done
  local chosen
  chosen=$(ui_select "Which Ableton version should conversions use?" "${opts[@]}") || return 1
  LEARNED_ABLETON_EXE="$chosen"
  save_prefs
  ok "Ableton version set: $(ableton_exe_label "$chosen")"
}

phase_detect() {
  msg "mosquito-move-manager — detecting the Move"
  if ! $DEMO && ! detect_move; then
    err "No Ableton Move detected."
    warn "Plug the Move in via USB-C or connect it to Wi-Fi."
    notify "Move → Ableton → Bitwig" "Move not detected — plug it in and rerun" normal "$ICON_BLOCKED" --persist
    return 1
  fi
  $DEMO && { ok "demo: Move simulated"; return 0; }
  ok "Move detected"
}

phase_address() {
  local saved="${MOVE_ADDRESS:-}"
  if [[ -n ${OPT_ADDRESS:-} ]]; then
    MOVE_ADDRESS="$OPT_ADDRESS"
  else
    local current="move.local"
    [[ -n $saved ]] && current="move${saved}.local"
    if [[ -n $saved ]] && ui_confirm "Saved address: $current — keep it?"; then
      :
    else
      local n
      n=$(ui_input_number "Move address number (1…99, empty = move.local)" "$saved") || return 0
      MOVE_ADDRESS="$n"
    fi
  fi
  save_prefs
  msg "address: $(move_url)"
}

phase_webapp() {
  if $DEMO; then msg "demo: webapp « $WEBAPP_NAME » → $(move_url)"; return 0; fi
  ensure_webapp
}

select_route() {
  local set_name="${1:-the chosen set}"
  ui_select "Convert \"$set_name\" — which route?" \
    $'MIDI export (move-bundle-to-midi)\tmidi' \
    $'Bitwig project (Ableton Live → .als → Bitwig)\tbitwig' \
    $'Convert to .als (beta, no Ableton)\tals'
}

open_ableton_route() {
  local bundle="$1"
  ensure_ableton_not_already_open || { ok "canceled — an existing Ableton instance is still open"; return 1; }
  PHASE1_ALS_RESULT=""
  open_ableton_route_phase1 "$bundle" || return $?
  [[ -n $PHASE1_ALS_RESULT ]] || return 0
  finish_bitwig_open "$bundle" "$PHASE1_ALS_RESULT"
}

ableton_save_headline() {
  printf '%s\n' "Save your project in:"
}

ableton_save_notice() {
  [[ -n ${ALS_DIR:-} ]] || resolve_projects_dir
  printf '%s\nThen QUIT Ableton to continue.' "$ALS_DIR"
}

ableton_save_progress() {
  [[ -n ${ALS_DIR:-} ]] || resolve_projects_dir
  progress "Save your project in:"
  progress "  $ALS_DIR"
  progress "Then QUIT Ableton to continue."
}

open_ableton_route_phase1() {
  local bundle="$1" pid NEW_ALS als detect_rc=0
  PHASE1_ALS_RESULT=""
  [[ -n ${ALS_DIR:-} ]] || resolve_projects_dir
  start_conversion_log "open-ableton-route"
  notify "$(ableton_save_headline)" "$(ableton_save_notice)" normal "$ICON_WAITING" --timeout 30
  ableton_save_progress
  date +%s > "$SESSION_START_FILE"
  progress "launching Ableton with $(basename "$bundle")…"
  manager_window_hide || true
  ABLETON_LAUNCH_PID=""
  open_in_ableton "$bundle" >/dev/null || { err "could not open the set in Ableton"; manager_window_show || true; return 1; }
  pid="${ABLETON_LAUNCH_PID:-}"
  progress "Ableton launcher started (wrapper pid ${pid:-?}) — waiting for the Live process to appear"

  if NEW_ALS=$(ableton_wait_and_detect "$bundle"); then
    detect_rc=0
  else
    detect_rc=$?
    NEW_ALS=""
  fi
  if (( detect_rc == 1 )); then
    notify "Move → Ableton → Bitwig" "Ableton never started — the conversion stopped" normal "$ICON_BLOCKED" --persist
    manager_window_show || true
    return 1
  fi
  NEW_ALS="${NEW_ALS%%$'\n'*}"
  [[ -f $NEW_ALS ]] || NEW_ALS=""

  if ! $DO_BITWIG; then
    ok "Bitwig step skipped (--no-bitwig)"
    [[ -n $NEW_ALS ]] || manager_window_show || true
    return 0
  fi

  if [[ -z $NEW_ALS ]]; then
    err "no .als found in $ALS_DIR after Ableton closed${bundle:+ — save the set as « $(ableton_set_name "$bundle") » there, then retry}"
    notify "Move → Ableton → Bitwig" "No new .als detected in $(basename "$ALS_DIR") — save the project there, then retry" normal "$ICON_BLOCKED" --persist
    manager_window_show || true
    return 2
  fi
  progress "found saved ALS: $NEW_ALS"
  progress "Opening your saved set in Bitwig — conversion complete."
  notify "Bitwig Studio" "Opening your saved set in Bitwig — conversion complete." normal "$ICON_DONE" --timeout 10
  als="$NEW_ALS"
  progress "using $als"
  PHASE1_ALS_RESULT="$als"
}

finish_bitwig_open() {
  local bundle="$1" als="${2:-}" opened_directly=false
  start_conversion_log "finish-bitwig-open" "open-ableton-route export-als"
  if [[ -z $als || ! -f $als ]]; then
    als="$(newest_als_in_dir "$ALS_DIR")"
    [[ -n $als ]] && progress "using the newest .als in $ALS_DIR: $als"
  fi
  [[ -n $als && -f $als ]] || { err "no .als found in ${ALS_DIR:-the als folder} to open in Bitwig"; return 2; }
  progress "opening $(basename "$als") in Bitwig…"
  if [[ ${OPEN_ALS_WITH_YDOTOOL:-true} == true ]]; then
    progress "handing off to Bitwig (ydotool direct-open)…"
    if open_als_in_bitwig_via_ydotool "$als"; then
      opened_directly=true
    else
      warn "ydotool open failed — launching Bitwig normally instead (the .als won't be loaded automatically)"
    fi
  else
    progress "ydotool direct-open is Off in Settings — using the plain Bitwig launch"
  fi
  if ! $opened_directly; then
    if bitwig_running; then
      progress "Bitwig already open — focusing its window"
      focus_existing_bitwig || warn "could not focus the existing Bitwig window — switch to it manually"
    else
      progress "launching Bitwig normally"
      open_in_bitwig "$als"
    fi
    notify "Bitwig Studio" "Open $(basename "$als") in Bitwig Studio to load your set" normal "$ICON_WAITING" --timeout 20
  fi
  BITWIG_OPENED=true
  if wait_bitwig_saved; then
    mark_converted "$bundle" bwproject >/dev/null
    case "$(dirname "$als")" in
      "$ALS_DIR"|"$ALS_DIR"/*) mark_converted "$als" bwproject >/dev/null ;;
    esac
  else
    info "post-Ableton: wait_bitwig_saved returned no saved project"
  fi
}

convert_flow() {
  local bundle="" route
  scan_bundles
  start_conversion_log "convert-flow"

  if $DEMO; then
    if (( ${#BUNDLES[@]} == 0 )); then
      warn "demo: no set in $BUNDLE_DIR — populate it from the Move Manager first."
      return 1
    fi
    warn "demo: no conversion (route question skipped)"
    for f in "${BUNDLES[@]}"; do printf '    · %s\n' "$(basename "$f")"; done
    return 0
  fi

  if (( ${#BUNDLES[@]} == 0 )) || $FORCE_PICK; then
    if ! $FORCE_PICK; then
      warn "no set in $BUNDLE_DIR"
      if ! ui_confirm "No set found in $BUNDLE_DIR — point to a specific file instead?"; then
        notify "Move" "No set found in $BUNDLE_DIR" normal "$ICON_EMPTY"
        return 1
      fi
    fi
    bundle=$(pick_file_manually "Select an Ableton Move set") || { ok "no file chosen"; return 1; }
  fi

  if [[ -z $bundle ]]; then
    msg "$((${#BUNDLES[@]})) set(s) in $BUNDLE_DIR (newest first)"
    bundle=$(choose_bundle) || { ok "set selection canceled"; return 1; }
  fi
  msg "set: $(basename "$bundle")"

  if [[ -n ${OPT_ROUTE:-} ]]; then
    route="$OPT_ROUTE"
  elif $DO_MIDI; then
    route=midi
  elif [[ $DO_BITWIG == false ]]; then
    route=bitwig
  else
    route=$(select_route "$(basename "$bundle")") || { ok "conversion canceled"; return 1; }
  fi
  [[ $route == midi || $route == bitwig || $route == als ]] || { ok "conversion canceled"; return 1; }

  if [[ $route == midi ]]; then
    export_midi "$bundle"
    return 0
  fi
  if [[ $route == als ]]; then
    if export_als "$bundle" && [[ -n $ALS_EXPORTED_PATH ]]; then
      finish_bitwig_open "$bundle" "$ALS_EXPORTED_PATH"
    fi
    return 0
  fi
  open_ableton_route "$bundle"
}

open_manager_and_convert() {
  if ! $DEMO && ! detect_move; then
    warn "Move not detected (USB 2982 / move.local) — still opening the Move Manager."
  fi
  phase_webapp
  if $DEMO; then
    msg "demo: opening the Move Manager → $(move_url) (dedicated profile, downloads in $BUNDLE_DIR)"
    return 0
  fi
  msg "Opening the Move Manager…"
  msg "  $(move_url)"
  date +%s > "$MANAGER_BASELINE_FILE"
  open_webapp
  wait_manager_close
  deposit_downloads

  local baseline=0 f ft downloaded=false
  [[ -f $MANAGER_BASELINE_FILE ]] && baseline=$(cat "$MANAGER_BASELINE_FILE" 2>/dev/null || echo 0)
  scan_bundles
  for f in "${BUNDLES[@]}"; do
    ft=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    if (( ft >= baseline )); then downloaded=true; break; fi
  done

  if $downloaded; then
    ok "set(s) downloaded — choosing which to convert"
    MANAGER_MODE=true
    MANAGER_MODE_BASELINE=$baseline
    convert_flow
    return 0
  fi

  ok "nothing downloaded this session"
  notify "Move Manager" "No set downloaded — click to pick a file and convert" normal "$ICON_ACTION" \
    --exec "$SELF" --pick-file
  exit 0
}

menu_address() {
  phase_address
  if ui_confirm "Open the Move Manager now ($(move_url))?"; then
    open_manager_and_convert
  else
    ok "address saved — the Move Manager can be opened later from the menu"
  fi
}

clear_als_folder() {
  if [[ ! -d $ALS_DIR ]]; then
    notify "Move → Ableton → Bitwig" "No als folder to clear" normal "$ICON_EMPTY"
    return 0
  fi
  local count
  count=$(find "$ALS_DIR" -mindepth 1 -maxdepth 1 | wc -l)
  if (( count == 0 )); then
    notify "Move → Ableton → Bitwig" "als folder is already empty" normal "$ICON_EMPTY"
    return 0
  fi
  ui_confirm "Delete all $count item(s) in « $ALS_DIR »? This can't be undone." || { ok "cleanup canceled"; return 0; }
  rm -rf -- "${ALS_DIR:?}"/* "${ALS_DIR:?}"/.[!.]* 2>/dev/null || true
  notify "Move → Ableton → Bitwig" "als folder cleared ($count item(s) removed)" normal "$ICON_DONE"
  ok "als folder cleared: $ALS_DIR"
}

change_working_directory() {
  command -v zenity >/dev/null 2>&1 || { err "zenity not available — can't open a folder picker"; return 1; }
  local new_parent
  new_parent=$(zenity --file-selection --directory \
    --title="Choose the parent folder for the working directory" 2>/dev/null) || { ok "canceled"; return 0; }
  [[ -n $new_parent ]] || { ok "canceled"; return 0; }
  new_parent="$(expand_path "$new_parent")"

  local base_name
  base_name="$(basename "$MOVE_DIR")"
  local new_dir="$new_parent/$base_name"

  if [[ $new_dir == "$MOVE_DIR" ]]; then
    ok "already there — nothing to do"
    return 0
  fi

  if [[ -d $new_dir ]]; then
    if [[ -d $MOVE_DIR ]]; then
      ui_confirm "« $new_dir » already exists. Merge the current working directory into it?" || { ok "canceled"; return 0; }
      if command -v rsync >/dev/null 2>&1; then
        rsync -a --remove-source-files "$MOVE_DIR"/ "$new_dir"/ 2>/dev/null || true
        find "$MOVE_DIR" -depth -type d -empty -delete 2>/dev/null || true
      else
        cp -an -- "$MOVE_DIR"/. "$new_dir"/ 2>/dev/null || true
        rm -rf -- "$MOVE_DIR"
      fi
      ok "merged into $new_dir"
    fi
  elif [[ -d $MOVE_DIR ]]; then
    mkdir -p -- "$new_parent"
    mv -- "$MOVE_DIR" "$new_dir" || { err "move failed"; return 1; }
    ok "working directory moved to $new_dir"
  else
    mkdir -p -- "$new_dir"
  fi

  MOVE_PROJECTS_DIR="$new_dir"
  save_prefs
  resolve_projects_dir
  ensure_folders
  ok "working directory is now: $MOVE_DIR"
}

menu_settings() {
  local opt rc hc_label ya_label av_label wd_label fp_label
  while true; do
    rc=0
    hc_label="Hide sets converted to Bitwig: $([[ $HIDE_BWPROJECT_CONVERTED == true ]] && echo On || echo Off)"
    ya_label="Open the converted .als directly with Bitwig using ydotool: $([[ ${OPEN_ALS_WITH_YDOTOOL:-true} == true ]] && echo On || echo Off)"
    av_label="Select Ableton version for conversion"
    [[ -n ${LEARNED_ABLETON_EXE:-} && -f ${LEARNED_ABLETON_EXE:-} ]] && av_label+=": $(ableton_exe_label "$LEARNED_ABLETON_EXE")"
    wd_label="Change working directory location: $MOVE_DIR"
    fp_label="File picker: $([[ $(current_file_picker) == superfile ]] && echo "Superfile" || echo "Default")"

    opt=$(ui_select --plain "Settings" \
      "$hc_label"$'\thide_converted' \
      "$ya_label"$'\topen_als_ydotool' \
      "$av_label"$'\tableton_version' \
      "$wd_label"$'\tworking_dir' \
      "$fp_label"$'\tswitch_file_picker' \
      $'Clear the als working folder\tclear_als' \
      $'Back\tback') || rc=$?
    (( rc == 2 )) && return 0
    if [[ -z $opt ]]; then
      is_tty && continue
      return 0
    fi
    case "$opt" in
      hide_converted)
        [[ $HIDE_BWPROJECT_CONVERTED == true ]] && HIDE_BWPROJECT_CONVERTED=false || HIDE_BWPROJECT_CONVERTED=true
        save_prefs
        ;;
      open_als_ydotool)
        [[ ${OPEN_ALS_WITH_YDOTOOL:-true} == true ]] && OPEN_ALS_WITH_YDOTOOL=false || OPEN_ALS_WITH_YDOTOOL=true
        save_prefs
        ;;
      ableton_version) select_ableton_version || true ;;
      working_dir) change_working_directory ;;
      switch_file_picker) switch_file_picker ;;
      clear_als) clear_als_folder ;;
      back) return 0 ;;
      *) return 0 ;;
    esac
  done
}

refresh_connected() {
  if $DEMO; then connected=true; else detect_move && connected=true || connected=false; fi
}

main_menu() {
  local opt rc connected dot manager_label
  while true; do
    rc=0
    refresh_connected
    dot="🔴"; $connected && dot="🟢"
    manager_label="Open the Move Manager & convert"

    opt=$(ui_select --plain --timeout "$MAIN_MENU_IDLE_TIMEOUT" "mosquito Move Manager — $(move_host) $dot" \
      $'Refresh connection status\trefresh' \
      $'Set the Move address\taddress' \
      "$manager_label"$'\tmanager' \
      $'Convert a Move set\tconvert' \
      $'Settings\tsettings' \
      $'Close\tquit' ) || rc=$?
    if (( rc == 2 )); then ok "bye (input closed)"; return 0; fi
    if (( rc == 3 )); then info "main menu idle for ${MAIN_MENU_IDLE_TIMEOUT}s — exiting"; ok "bye (idle timeout)"; return 0; fi
    if [[ -z $opt ]]; then
      if is_tty; then
        continue
      fi
      if ui_confirm "Quit mosquito Move Manager?"; then
        ok "bye"
        return 0
      fi
      continue
    fi
    case "$opt" in
      address) menu_address || true ;;
      manager)
        if $connected; then
          open_manager_and_convert || true
        else
          warn "Move not connected — change address or plug in USB."
          notify "Move" "Not connected — change address or plug in USB" normal "$ICON_BLOCKED" --persist
        fi ;;
      convert) convert_flow || true ;;
      refresh) ok "connection status refreshed: $([[ $connected == true ]] && echo connected || echo not connected) — will show on the next redraw" ;;
      settings) menu_settings || true ;;
      quit)
        ui_confirm "Close the menu?" || { ok "kept open"; continue; }
        ok "bye"
        return 0 ;;
      *) ok "bye (unexpected)"; return 0 ;;
    esac
    if $BITWIG_OPENED; then
      ok "Bitwig is open — leaving it to you, not reopening the menu"
      return 0
    fi
  done
}

enforce_single_instance() {
  local p comm field match
  while IFS= read -r p; do
    [[ -n $p && $p != "$$" ]] || continue
    comm=$(ps -p "$p" -o comm= 2>/dev/null)
    [[ $comm == bash ]] || continue
    [[ -r /proc/$p/cmdline ]] || continue
    match=false
    while IFS= read -r -d '' field; do
      if [[ $field == "$TUI_BIN" ]]; then match=true; break; fi
    done < "/proc/$p/cmdline"
    $match || continue
    kill "$p" 2>/dev/null && info "stopped a previous TUI instance (pid $p)"
  done < <(pgrep -f -- 'mosquito-move-manager-tui' 2>/dev/null)
}

main() {
  local OPT_ADDRESS="" OPT_ROUTE=""

  while (($#)); do
    case "$1" in
      --help|-h)     usage; exit 0 ;;
      --version)     echo "mosquito-move-manager v0.4.0"; exit 0 ;;
      --demo)        DEMO=true ;;
      --skip-manager) SKIP_MANAGER=true ;;
      --no-bitwig)   DO_BITWIG=false ;;
      --midi)        DO_MIDI=true ;;
      --pick-file)   FORCE_PICK=true ;;
      --address)     OPT_ADDRESS="${2:-}"; shift ;;
      status)        load_prefs; resolve_projects_dir; print_status; exit 0 ;;
      *)             err "Unknown option: $1"; usage >&2; exit 1 ;;
    esac
    shift
  done

  if $DEMO && [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    warn "demo mode — no real changes"
  fi

  load_prefs
  migrate_projects_dir_name
  ensure_projects_dir
  ensure_folders

  if $DEMO; then
    msg "demo: simulating the menu flow — 'Open Move Manager' then 'Convert'"
    open_manager_and_convert
    convert_flow
    msg "demo session finished"
    return 0
  fi

  if [[ -n $OPT_ADDRESS && $OPT_ADDRESS != "${MOVE_ADDRESS:-}" ]]; then
    phase_address
  fi

  if $DO_MIDI || [[ $DO_BITWIG == false ]] || $FORCE_PICK; then
    convert_flow || true
    return 0
  fi

  enforce_single_instance

  ui_ready_or_die
  main_menu
}

[[ -n ${MOSQUITO_MOVE_MANAGER_LIB_ONLY:-} ]] || main "$@"