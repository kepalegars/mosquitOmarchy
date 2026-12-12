#!/usr/bin/env bash

PRESETS_DIR="$MOVE_DIR/Presets"

find_wine_drive_c() {
  local p="$1" rest
  [[ -n $p ]] || return 1
  rest="${p%%/drive_c/*}"
  if [[ $rest != "$p" && -d "$rest/drive_c" ]]; then
    printf '%s\n' "$rest/drive_c"
    return 0
  fi
  return 1
}

adg_preset_search_root() {
  if [[ -n ${LEARNED_ABLETON_EXE:-} ]]; then
    find_wine_drive_c "$LEARNED_ABLETON_EXE" && return 0
  fi
  if [[ -d "$HOME/.wine-ableton/drive_c" ]]; then
    printf '%s\n' "$HOME/.wine-ableton/drive_c"
    return 0
  fi
  printf '%s\n' ""
}

adg_presets_default_dir() {
  local root drive
  root="$(adg_preset_search_root)" || root=""
  if [[ -n $root ]]; then
    local d
    for d in \
      "$root"/[Uu]sers/*/Documents/Ableton/User\ Library/Presets/Instruments/Drum\ Rack \
      "$root"/[Uu]sers/*/Documents/Ableton/User\ Library/Presets/Instruments \
      "$root"/[Uu]sers/*/Documents/Ableton/User\ Library/Presets \
      "$root"/[Uu]sers/*/Documents/Ableton/User\ Library; do
      if [[ -d $d ]]; then
        printf '%s\n' "$d"
        return 0
      fi
    done
  fi
  for d in \
    "$HOME/Documents/Ableton/User Library/Presets/Instruments/Drum Rack" \
    "$HOME/Documents/Ableton/User Library/Presets/Instruments" \
    "$HOME/Documents/Ableton/User Library/Presets" \
    "$HOME/Documents/Ableton/User Library"; do
    if [[ -d $d ]]; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  printf '%s\n' "$HOME"
}

convert_adg_presets() {
  local bin root out
  bin="${CONVERT_ADG_BIN:-}"
  if [[ -z $bin || ! -f $bin ]] && [[ -f "$(dirname "${BASH_SOURCE[0]}")/convert-adg-to-move" ]]; then
    bin="$(dirname "${BASH_SOURCE[0]}")/convert-adg-to-move"
  fi
  [[ -n $bin && -f $bin ]] || bin="$BIN_DIR/convert-adg-to-move"
  root="$(adg_preset_search_root)"
  out="${PRESETS_DIR}"
  mkdir -p "$out"
  local -a args=()
  [[ -n $root ]] && args+=(--search-root "$root")
  "$bin" "${args[@]}" -o "$out" "$@"
}

pick_adg_file() {
  local title="$1" dir chosen=""
  dir="$(adg_presets_default_dir)"
  if [[ $(current_file_picker) == superfile ]] && command -v spf >/dev/null 2>&1; then
    chosen=$(pick_file_via_superfile "$title") || chosen=""
    [[ -n $chosen && -f $chosen ]] || return 1
    printf '%s\n' "$chosen"
    return 0
  fi
  if command -v zenity >/dev/null 2>&1; then
    chosen=$(zenity --file-selection --title="$title" \
      --filename="$dir/" \
      --file-filter="Ableton Live presets | *.adg" 2>/dev/null || true)
  fi
  if [[ -z $chosen ]]; then
    chosen=$(ui_input "$title — full path to the .adg file") || chosen=""
  fi
  [[ -n $chosen && -f $chosen ]] || return 1
  printf '%s\n' "$chosen"
}


convert_bwpreset_bin() {
  local module_dir bin
  module_dir="$(dirname "${BASH_SOURCE[0]}")"
  bin="${CONVERT_BWPRESET_BIN:-}"
  if [[ -z $bin || ! -f $bin ]] && [[ -f "$module_dir/bwpreset-converter/convert_bw_kit.py" ]]; then
    bin="$module_dir/bwpreset-converter/convert_bw_kit.py"
  fi
  [[ -n $bin && -f $bin ]] || bin="$BIN_DIR/bwpreset-converter/convert_bw_kit.py"
  printf '%s\n' "$bin"
}

convert_bwpresets() {
  local bin template
  bin="$(convert_bwpreset_bin)"
  if [[ -z $bin || ! -f $bin ]]; then
    err "Bitwig preset converter not found (looked next to the module and in $BIN_DIR/bwpreset-converter)."
    return 1
  fi
  template="$(dirname "$bin")/template_blocks.pkl"
  mkdir -p "$PRESETS_DIR"
  local -a args=(--working-dir "$MOVE_DIR" -o "$PRESETS_DIR")
  [[ -f $template ]] && args+=(--template "$template")
  python3 "$bin" "${args[@]}" "$@"
}

pick_bwpreset_file() {
  local title="$1" dir chosen=""
  dir="$(adg_presets_default_dir)"
  if [[ $(current_file_picker) == superfile ]] && command -v spf >/dev/null 2>&1; then
    chosen=$(pick_file_via_superfile "$title") || chosen=""
    [[ -n $chosen && -f $chosen ]] || return 1
    printf '%s\n' "$chosen"
    return 0
  fi
  if command -v zenity >/dev/null 2>&1; then
    chosen=$(zenity --file-selection --title="$title" \
      --filename="$dir/" \
      --file-filter="Bitwig presets | *.bwpreset" 2>/dev/null || true)
  fi
  if [[ -z $chosen ]]; then
    chosen=$(ui_input "$title — full path to the .bwpreset file") || chosen=""
  fi
  [[ -n $chosen && -f $chosen ]] || return 1
  printf '%s\n' "$chosen"
}

SCHWUNG_MANAGER_ID="schwung-manager"
SCHWUNG_MANAGER_NAME="Schwung Manager"
SCHWUNG_WEBAPP_LAUNCHER="$BIN_DIR/schwung-manager-webapp"
SCHWUNG_BASE_URL="https://raw.githubusercontent.com/charlesvestal/schwung/main"

schwung_url() {
  printf 'http://%s:7700\n' "$(move_host)"
}

schwung_http_code() {
  curl -s --max-time 4 -o /dev/null -w '%{http_code}' "$(schwung_url)/" 2>/dev/null || true
}

schwung_status_json() {
  local reachable=false installed=false version=""
  if detect_move; then
    reachable=true
    local code; code="$(schwung_http_code)"
    if [[ $code =~ ^[23] ]]; then
      installed=true
      local page
      page=$(curl -sL --max-time 4 "$(schwung_url)/" 2>/dev/null || true)
      version=$(printf '%s' "$page" | grep -oiE 'schwung[^0-9]{0,12}v?[0-9]+\.[0-9]+\.[0-9]+' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    fi
  fi
  jq -nc --argjson reachable "$reachable" --argjson installed "$installed" \
    --arg version "$version" \
    '{reachable:$reachable, installed:$installed, version:$version}'
}

schwung_latest_version() {
  curl -fsSL --max-time 6 "${SCHWUNG_BASE_URL}/release.json" 2>/dev/null \
    | jq -r '.version // empty' 2>/dev/null \
    || true
}

schwung_run_installer() {
  local title="$1" target_script="$2"
  local script
  if [[ $target_script == http* ]]; then
    script="$(mktemp)"
    if ! curl -fsSL --max-time 30 "$target_script" -o "$script" 2>/dev/null; then
      rm -f "$script"
      err "could not download Schwung script ($target_script)"
      return 1
    fi
  else
    script="$target_script"
  fi
  local cmd
  cmd="bash $(printf '%q' "$script")"
  if command -v foot >/dev/null 2>&1; then
    foot --app-id=org.omarchy.schwung-install -e bash -c "$cmd"
  elif command -v xterm >/dev/null 2>&1; then
    xterm -e bash -c "$cmd"
  else
    err "no terminal emulator found (foot/xterm) to run the Schwung installer in."
    [[ $target_script == http* ]] && rm -f "$script"
    return 1
  fi
  [[ $target_script == http* ]] && rm -f "$script"
  return 0
}

ensure_schwung_webapp() {
  local desktop home_dir url exec_line
  desktop="$HOME/.local/share/applications/${SCHWUNG_MANAGER_ID}.desktop"
  home_dir="${XDG_CACHE_HOME:-$HOME/.cache}/${SCHWUNG_MANAGER_ID}"
  url="$(schwung_url)"
  if [[ -x $SCHWUNG_WEBAPP_LAUNCHER ]]; then
    exec_line="Exec=$SCHWUNG_WEBAPP_LAUNCHER"
  else
    exec_line="Exec=omarchy-launch-webapp \"$url\""
  fi
  if [[ -f $desktop ]]; then
    local current
    current=$(grep -oP 'Exec=.*?"\K[^"]+' "$desktop" 2>/dev/null || true)
    if [[ -n $current && $current != "$SCHWUNG_WEBAPP_LAUNCHER" ]]; then
      sed -i "s|^Exec=.*|$exec_line|" "$desktop"
    fi
    return 0
  fi
  mkdir -p "$HOME/.local/share/applications"
  cat > "$desktop" <<DESKTOP
[Desktop Entry]
Version=1.0
Name=$SCHWUNG_MANAGER_NAME
Comment=$SCHWUNG_MANAGER_NAME
$exec_line
Terminal=false
Type=Application
Icon=audio-x-generic
StartupNotify=true
Categories=AudioVideo;Audio;
DESKTOP
  chmod +x "$desktop"
}

open_schwung_manager() {
  ensure_schwung_webapp
  info "opening Schwung Manager → $(schwung_url)"
  if [[ -x $SCHWUNG_WEBAPP_LAUNCHER ]]; then
    "$SCHWUNG_WEBAPP_LAUNCHER" >/dev/null 2>&1 &
  elif command -v omarchy-launch-webapp >/dev/null 2>&1; then
    omarchy-launch-webapp "$(schwung_url)" >/dev/null 2>&1 &
  else
    xdg-open "$(schwung_url)" >/dev/null 2>&1 &
  fi
}

schwung_manager_running() {
  local profile="${XDG_CACHE_HOME:-$HOME/.cache}/${SCHWUNG_MANAGER_ID}"
  pgrep -f -- "--user-data-dir=$profile" >/dev/null 2>&1
}

close_schwung_manager_now() {
  local profile="${XDG_CACHE_HOME:-$HOME/.cache}/${SCHWUNG_MANAGER_ID}"
  pkill -f -- "--user-data-dir=$profile" >/dev/null 2>&1 || true
}

MOVE_BITWIG_DIR="$HOME/.local/share/mosquito-move-manager/move-bitwig"
BITWIG_CONTROLLERS_ROOT="$HOME/Bitwig Studio/Controller Scripts"
BITWIG_CONTROLLERS_DIR="$BITWIG_CONTROLLERS_ROOT/Ableton/Move"
BITWIG_CONTROLLERS_VENDOR_DIR="$BITWIG_CONTROLLERS_ROOT/Ableton"
BITWIG_NATIVE_DIR="$BITWIG_CONTROLLERS_ROOT/Ableton Move"
BITWIG_NATIVE_SCRIPT="$BITWIG_NATIVE_DIR/AbletonMove.control.js"
NATIVE_BITWIG_DIR="$HOME/.local/share/mosquito-move-manager/native-bitwig"
NATIVE_BITWIG_SCRIPT="$NATIVE_BITWIG_DIR/AbletonMove.control.js"
MOVE_BITWIG_SSH_HOST="ableton@move.local"
MOVE_BITWIG_REMOTE_DIR="/data/UserData/schwung/modules/overtake/move-bitwig"

bitwig_move_controllers_dir() {
  printf '%s\n' "$BITWIG_CONTROLLERS_DIR"
}

bitwig_move_status_json() {
  local bitwig=false controllers=false native=false schwung=false ondevice="unknown" bitwig_bin=""
  bitwig_bin="$(command -v "${BITWIG_BIN:-bitwig-studio}" 2>/dev/null || true)"
  [[ -n $bitwig_bin ]] && bitwig=true
  if [[ -f "$(bitwig_move_controllers_dir)/Move.control.js" ]]; then
    controllers=true
  fi
  [[ -f $BITWIG_NATIVE_SCRIPT ]] && native=true
  if detect_move && [[ $(schwung_http_code) =~ ^[23] ]]; then
    schwung=true
    local out
    if out=$(timeout 8 ssh -o BatchMode=yes -o ConnectTimeout=5 \
      "$MOVE_BITWIG_SSH_HOST" \
      "test -d $(printf '%q' "$MOVE_BITWIG_REMOTE_DIR") && echo yes" 2>/dev/null); then
      [[ $out == yes ]] && ondevice="yes" || ondevice="no"
    else
      ondevice="unknown"
    fi
  fi
  jq -nc --argjson bitwig "$bitwig" --argjson controllers "$controllers" \
    --argjson native "$native" --argjson schwung "$schwung" \
    --arg ondevice "$ondevice" --arg bitwig_bin "$bitwig_bin" \
    '{bitwig:$bitwig, bitwig_bin:$bitwig_bin, controllers:$controllers, native:$native, schwung:$schwung, onDevice:$ondevice}'
}

bitwig_move_install() {
  local cdir mbdir
  cdir="$(bitwig_move_controllers_dir)"
  mbdir="$MOVE_BITWIG_DIR"
  if [[ ! -d $mbdir ]]; then
    err "move-bitwig sources not deployed ($mbdir) — re-run the setup script."
    return 1
  fi
  bitwig_move_remove_native
  mkdir -p "$cdir"
  cp -f "$mbdir"/Controller\ Scripts/* "$cdir"/ 2>/dev/null || {
    err "could not copy controller scripts into $cdir"; return 1; }
  ok "controller scripts deployed to $cdir (restart Bitwig so the Ableton vendor appears)"
  local cmd
  cmd="cd $(printf '%q' "$mbdir") && bash scripts/build.sh && bash scripts/install.sh"
  if command -v foot >/dev/null 2>&1; then
    foot --app-id=org.omarchy.move-bitwig-install -e bash -c "$cmd"
  elif command -v xterm >/dev/null 2>&1; then
    xterm -e bash -c "$cmd"
  else
    err "no terminal emulator found (foot/xterm) to run move-bitwig install.sh in."
    return 1
  fi
  return 0
}

bitwig_move_uninstall() {
  local cdir
  cdir="$(bitwig_move_controllers_dir)"
  if [[ -d $cdir ]]; then
    rm -rf "$cdir" 2>/dev/null || true
  fi
  rmdir "$BITWIG_CONTROLLERS_VENDOR_DIR" 2>/dev/null || true
  ok "controller scripts removed from $cdir"
}

bitwig_move_remove_native() {
  rm -f "$BITWIG_NATIVE_SCRIPT" 2>/dev/null || true
  rmdir "$BITWIG_NATIVE_DIR" 2>/dev/null || true
}

bitwig_move_native_install() {
  local src="$NATIVE_BITWIG_SCRIPT"
  if [[ ! -f $src ]]; then
    err "native Bitwig script not deployed ($src) — re-run the setup script."
    return 1
  fi
  bitwig_move_uninstall >/dev/null 2>&1 || true
  mkdir -p "$BITWIG_NATIVE_DIR"
  cp -f "$src" "$BITWIG_NATIVE_SCRIPT" 2>/dev/null || {
    err "could not copy the native script into $BITWIG_NATIVE_DIR"; return 1; }
  ok "native controller deployed to $BITWIG_NATIVE_SCRIPT (restart Bitwig so it appears)"
}

bitwig_move_native_uninstall() {
  if [[ -f $BITWIG_NATIVE_SCRIPT ]]; then
    rm -f "$BITWIG_NATIVE_SCRIPT" 2>/dev/null || true
  fi
  rmdir "$BITWIG_NATIVE_DIR" 2>/dev/null || true
  ok "native controller removed from $BITWIG_NATIVE_DIR"
}

bitwig_move_uninstall_module() {
  local mbdir target
  mbdir="$MOVE_BITWIG_DIR"
  if [[ -x $mbdir/scripts/uninstall.sh ]]; then
    target="cd $(printf '%q' "$mbdir") && bash scripts/uninstall.sh"
  else
    target="ssh $(printf '%q' "$MOVE_BITWIG_SSH_HOST") 'rm -rf $(printf '%q' "$MOVE_BITWIG_REMOTE_DIR")'"
  fi
  info "removing the Move module from the device (needs ssh to the Move)…"
  if command -v foot >/dev/null 2>&1; then
    foot --app-id=org.omarchy.move-bitwig-uninstall -e bash -c "$target"
  elif command -v xterm >/dev/null 2>&1; then
    xterm -e bash -c "$target"
  else
    err "no terminal emulator found (foot/xterm) to run the module uninstall in."
    return 1
  fi
  return 0
}

open_bitwig_now() {
  local bin
  bin="$(command -v "${BITWIG_BIN:-bitwig-studio}" 2>/dev/null || true)"
  if [[ -z $bin ]]; then
    err "Bitwig Studio not found."
    return 1
  fi
  info "launching Bitwig Studio"
  setsid "$bin" </dev/null >/dev/null 2>&1 3>&- &
  disown 2>/dev/null || true
  ok "Bitwig Studio opened ($!)"
}