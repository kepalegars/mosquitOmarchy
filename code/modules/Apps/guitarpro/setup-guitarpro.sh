#!/usr/bin/env bash

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/wine-menu.bash"  # wine-menu: drop the shortcuts Wine republishes for this prefix
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo: GUI password prompt, never a blind sudo hang
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PFX="$HOME/.wine-guitarpro8"
GP_EXE="$PFX/drive_c/Program Files/Arobas Music/Guitar Pro 8/GuitarPro.exe"
ICON_SRC_SVG="$SCRIPT_DIR/guitar-pro.svg"
ICON_SRC_PNG="$SCRIPT_DIR/icon.png"
ICON_SRC=""
[[ -f $ICON_SRC_SVG ]] && ICON_SRC="$ICON_SRC_SVG"
[[ -z $ICON_SRC && -f $ICON_SRC_PNG ]] && ICON_SRC="$ICON_SRC_PNG"
ICON_NAME="guitarpro"
ICON_DST="$HOME/.local/share/icons/hicolor/256x256/apps/$ICON_NAME.png"
ICON_SIZE=256
DESKTOP_DST="$HOME/.local/share/applications/guitarpro.desktop"
LAUNCHER="$HOME/.local/bin/guitarpro"
EXE_NAME="guitar-pro-8-setup.exe"

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*"; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }
hr(){ printf '%.0s─' {1..70}; echo; }

WINE_GE_ROOT="${WINE_GE_ROOT:-/usr}"
WINE_GE="${WINE_GE:-/usr/bin/wine}"
if [[ ! -x "$WINE_GE" ]] || [[ ! -x /usr/bin/wineserver ]]; then
  err "wine-staging not found: $WINE_GE / /usr/bin/wineserver"
  exit 1
fi
ge(){ WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all "$WINE_GE" "$@"; }
ge_wt(){ WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all \
         WINE="$WINE_GE" WINESERVER=/usr/bin/wineserver winetricks "$@"; }

YES=0 STATUS=0 DPI=""
while (( $# )); do a="$1"; case "$a" in
  -y|--yes) YES=1 ;;
  --status) STATUS=1 ;;
  --dpi)
    shift; DPI="${1:-}"
    [[ "$DPI" =~ ^[0-9]+$ ]] && (( DPI >= 96 && DPI <= 192 )) || { echo "Invalid --dpi value: $DPI (96..192)" >&2; exit 1; }
    ;;
  -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
  *) echo "Unknown option: $a" >&2; exit 1 ;;
esac; shift; done

ask(){
  local q="$1" def="${2:-y}" r
  if ((YES)); then
    [[ $def = y ]] && { ok "(auto) $q -> yes (default)"; return 0; }
    warn "(auto) $q -> no (default)"
    return 1
  fi
  read -rp "$q [$([ $def = y ] && echo Y/n || echo y/N)] " r
  r="${r:-$def}"; [[ $r =~ ^[oOyY] ]]
}

pkg_has(){ pacman -Q "$1" &>/dev/null; }

LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mosquitOmarchy/guitarpro"
LOG_TIMEOUT_WINE=1800
LOG_TIMEOUT_INSTALL=3600

run_quiet(){
  local name="$1" tmo="$2" label="$3"; shift 3
  local log="$LOG_DIR/$name.log" t0=$SECONDS rc=0
  mkdir -p "$LOG_DIR"
  if [[ -n ${WINETRICKS_VERBOSE:-} ]]; then
    "$@"; return $?
  fi
  printf '  %s… ' "$label"
  if timeout "$tmo" "$@" >"$log" 2>&1; then rc=0; else rc=$?; fi
  local secs=$(( SECONDS - t0 ))
  if (( rc == 0 )); then
    printf '\r\033[K  %s✓ %s — %ss\033[0m\n' "$G" "$label" "$secs"
  elif (( rc == 124 )); then
    printf '\r\033[K  %s✗ %s — timed out after %ss\033[0m\n' "$R" "$label" "$tmo"
    warn "Last lines of $log:"; tail -n 5 "$log" | sed 's/^/    /' >&2
  else
    printf '\r\033[K  %s✗ %s — failed (rc=%s, %ss)\033[0m\n' "$R" "$label" "$rc" "$secs"
    warn "Last lines of $log:"; tail -n 5 "$log" | sed 's/^/    /' >&2
  fi
  return $rc
}

verb_installed(){
  local verb="$1"
  ge_wt -q list-installed 2>/dev/null | tr ' ' '\n' | grep -qx "$verb"
}

INSTALLER_PATH=""
resolve_installer(){
  if [[ -f "$INSTALLER_PATH" ]]; then return 0; fi
  local choice manual=""
  ((YES)) && { err "File not found: $INSTALLER_PATH"; return 1; }
  while [[ ! -f "$INSTALLER_PATH" ]]; do
    hr; msg "No Guitar Pro installer in $SCRIPT_DIR/ ($EXE_NAME)"
    echo
    echo "   1) Rescan          (I just copied it into the folder)"
    echo "   2) Type a path     (installer elsewhere on the disk)"
    echo "   3) Cancel          (come back later)"
    echo
    if ! read -rp "  Choice [1-3] : " choice; then err "Input closed — installation cancelled."; return 1; fi
    case "$choice" in
      1) [[ -f "$SCRIPT_DIR/$EXE_NAME" ]] && { INSTALLER_PATH="$SCRIPT_DIR/$EXE_NAME"; ok "Installer found: $EXE_NAME"; }
         ;;
      2) read -rp "  Full installer path : " manual
         [[ -f "$manual" ]] && { INSTALLER_PATH="$manual"; ok "Installer retained: $manual"; }
         ;;
      3) err "Stopped — drop $EXE_NAME in $SCRIPT_DIR/ then relaunch."; return 1 ;;
      *) warn "Invalid choice ($choice)." ;;
    esac
  done
}

check_manual_installer(){
  if [[ -f "$SCRIPT_DIR/$EXE_NAME" ]]; then
    ok "Installer present: $EXE_NAME"
    return 0
  fi
  hr
  warn "Missing manual download — $EXE_NAME is not in $SCRIPT_DIR/"
  warn "  Expected file: $EXE_NAME"
  warn "  → download Guitar Pro 8 from Arobas Music and drop the .exe here:"
  warn "    $SCRIPT_DIR/"
  hr
  return 1
}

do_status(){
  hr; msg "Guitar Pro 8 state"
if [[ -d "$PFX/drive_c" ]]; then ok "Wine prefix : $PFX"
else warn "Wine prefix : missing"; fi
ok "Wine: $("$WINE_GE" --version 2>/dev/null || echo '?')"
  if [[ -f "$GP_EXE" ]]; then ok "GuitarPro.exe : $GP_EXE"
  else warn "GuitarPro.exe : not found (installation not finished ?)"; fi
  if [[ -x "$LAUNCHER" ]]; then ok "Launcher : $LAUNCHER"
  else warn "Launcher : missing"; fi
  if [[ -f "$DESKTOP_DST" ]]; then ok "Menu shortcut : $DESKTOP_DST"
  else warn "Menu shortcut : missing"; fi
  if [[ -f "$ICON_DST" ]]; then ok "Icon installed : $ICON_DST"
  else warn "Icon missing : $ICON_DST (menu entry shows a generic icon)"; fi
  if [[ -f "$SCRIPT_DIR/$EXE_NAME" ]]; then ok "Installer : present"
  else warn "Installer missing : put $EXE_NAME in $SCRIPT_DIR"; fi
  if [[ -d "$PATCH_DIR" ]] && [[ -n "$(find "$PATCH_DIR" -maxdepth 1 -type f ! -name '.*' 2>/dev/null | head -1)" ]]
  then ok "Patch : present (split files)"
  else warn "Patch : not provided (skip)"; fi
  local leftover="" f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    if rg -qi 'guitar|arobas' "$f" 2>/dev/null; then leftover+="$f"$'\n'; fi
  done < <(find "$HOME/.local/share/applications/wine/Programs" -type f -name '*.desktop' 2>/dev/null || true)
  if [[ -n $leftover ]]; then
    warn "Wine duplicate(s) still in the menu:"
    printf '    %s' "$leftover" >&2
    warn "  → they are removed at the end of the install; to clean now:"
    warn "    rm -rf \"$HOME/.local/share/applications/wine/Programs/Arobas Music\""
  else
    ok "Menu duplicates : none"
  fi
  hr
}

PATCH_DIR="$SCRIPT_DIR/PATCH"
PATCH_SCRIPT="$PATCH_DIR/patch-guitarpro"
apply_optional_patch(){
  hr; msg "Guitar Pro patch (optional)"
  if [[ ! -x "$PATCH_SCRIPT" ]]; then
    warn "Patch tool not found — patch step ignored."
    return 0
  fi
  if [[ -n ${MOSQUITOMARCHY_TUI:-} ]]; then
    ok "Patch available — press p in the TUI to apply it."
    return 0
  fi
  if bash "$PATCH_SCRIPT" --check 2>/dev/null | grep -q 'fully applied'; then
    ok "The patch is already applied."
    if ((YES == 0)) && ask "Remove the patch (restore the original .stock files) ?" n; then
      bash "$PATCH_SCRIPT" --revert || { err "Unpatch returned an error."; return 1; }
    else
      ok "Patch kept."
    fi
    return 0
  fi
  if ((YES)) || ask "Patch detected, patch now ?" y; then
    bash "$PATCH_SCRIPT" || { err "patch-guitarpro returned an error."; return 1; }
  else
    warn "Patch not run — run it manually:  bash \"$PATCH_SCRIPT\""
  fi
  return 0
}

step_hypr_tile(){
  local hypr="$HOME/.config/hypr/hyprland.lua"
  [[ -f $hypr ]] || { warn "hyprland config missing: $hypr — tile rule not applied."; return 0; }
  sed -i '/-- >>> guitarpro-tiling >>>/,/-- <<< guitarpro-tiling <<</d' "$hypr"
  cat >> "$hypr" <<'EOF'
-- >>> guitarpro-tiling >>> tile Guitar Pro 8 (overrides the generic .exe float: later rules win).
o.window({ class = "^guitarpro\\.exe$" }, { float = false, tile = true })
o.window({ class = "^guitarpro\\.exe$" }, { focus_on_activate = false })
-- <<< guitarpro-tiling <<<
EOF
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  ok "Hyprland tile rule written (applies to newly opened windows)"

  HYPRLAND_CONFIG="$hypr" bash "$SCRIPT_DIR/../../../lib/hypr-dialogs.sh" install "guitarpro.exe" >/dev/null 2>&1 \
    && ok "dialog float rules applied (main window stays tiled)" \
    || warn "dialog float rules could not be applied"
}

step_file_explorer(){
  local wrapper="$HOME/.local/bin/gp-open-folder"
  cat > "$wrapper" <<'WRAPEOF'
#!/bin/bash
# gp-open-folder — open a Windows path from the Guitar Pro prefix in Nautilus.
# Called by the prefix's directory-open association (via start.exe /unix):
# $1 is a Windows path (Z:\... or C:\...), converted with winepath.
export WINEPREFIX="$HOME/.wine-guitarpro8"
export WINE="$WINE_GE"
unix="$(/usr/bin/winepath -u "$1" 2>/dev/null || true)"
[[ -n $unix ]] || unix="$HOME"
exec /usr/bin/nautilus "$unix" >/dev/null 2>&1
WRAPEOF
  chmod +x "$wrapper"
  ok "file-explorer wrapper: $wrapper"
  local assoc='C:\windows\system32\start.exe /unix '"$HOME"'/.local/bin/gp-open-folder "%1"'
  local hive key missing=0
  for hive in "HKEY_CURRENT_USER\\Software\\Classes" "HKEY_CLASSES_ROOT"; do
    for key in "directory\\shell\\open\\command" "Folder\\shell\\open\\command"; do
      if ge reg query "$hive\\$key" 2>/dev/null | grep -q "gp-open-folder"; then
        continue
      fi
      if ge reg add "$hive\\$key" /ve /d "$assoc" /f >/dev/null 2>&1; then
        ok "association set: $hive\\$key"
      else
        warn "registry write failed: $hive\\$key"; missing=1
      fi
    done
  done
  local got=0
  for hive in "HKEY_CURRENT_USER\\Software\\Classes" "HKEY_CLASSES_ROOT"; do
    for key in "directory\\shell\\open\\command" "Folder\\shell\\open\\command"; do
      ge reg query "$hive\\$key" 2>/dev/null | grep -q "gp-open-folder" && got=$((got+1))
    done
  done
  (( missing == 0 && got == 4 )) && ok "directory-open associations point at Nautilus (4/4 verified)" || \
    warn "associations partially applied ($got/4) — folder requests may still fail"
}

step_fonts(){
  local dpi="$DPI"
  if [[ -z "$dpi" ]]; then
    local scale
    scale="$(hyprctl monitors -j 2>/dev/null | python3 -c 'import json,sys
try:
    print(json.load(sys.stdin)[0].get("scale",1))
except Exception:
    print(1)' 2>/dev/null || echo 1)"
    dpi=96
    msg "Font & DPI hardening — Hyprland scale=$scale → LogPixels=$dpi (native; Hyprland scales XWayland)"
  else
    msg "Font & DPI hardening — forced LogPixels=$dpi"
  fi

  local reg_ok=1
  ge reg add 'HKCU\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d "$dpi" /f >/dev/null 2>&1 || reg_ok=0
  ge reg add 'HKCU\Control Panel\Desktop' /v FontSmoothing /t REG_SZ /d 2 /f >/dev/null 2>&1 || reg_ok=0
  ge reg add 'HKCU\Control Panel\Desktop' /v FontSmoothingType /t REG_DWORD /d 2 /f >/dev/null 2>&1 || reg_ok=0
  ge reg add 'HKCU\Control Panel\Desktop' /v FontSmoothingGamma /t REG_DWORD /d 1000 /f >/dev/null 2>&1 || reg_ok=0
  if (( reg_ok )); then
    ok "DPI=$dpi and font smoothing written to the prefix registry"
  else
    warn "Some wine reg add calls failed — Guitar Pro may still render wrongly"
  fi

  if ask "Install the extra Windows fonts (winetricks allfonts, fixes missing glyphs)?" n; then
    if verb_installed allfonts; then
      ok "allfonts already installed in this prefix — skipped"
    elif run_quiet allfonts 1800 "allfonts (~17 font packages)" \
         env WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all \
              WINE="$WINE_GE" WINESERVER=/usr/bin/wineserver \
              winetricks -q allfonts; then
      ok "allfonts installed"
    else
      warn "winetricks allfonts failed or timed out — continue anyway"
    fi
  fi
}

step_codecs(){
  local failed=""
  for verb in mf quartz lavfilters; do
    if verb_installed "$verb"; then
      ok "$verb already installed in this prefix -- skipped"
      continue
    fi
    if run_quiet "$verb" 900 "$verb (winetricks, wine-staging)" \
         env WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all \
              WINE="$WINE_GE" WINESERVER=/usr/bin/wineserver \
              winetricks -q "$verb"; then
      ok "$verb installed"
    else
      failed="$verb $failed"
    fi
  done
  [[ -z "$failed" ]] && ok "Audio codecs ready (mf + quartz + LAV Filters)" \
    || warn "Codec installs failed:$failed -- audio import may still freeze (logs: $LOG_DIR)"
  return 0
}

dedupe_menu_entries(){
  msg "Menu cleanup — removing the Wine-generated entries for Guitar Pro"
  local line n=0
  while IFS= read -r line; do
    n=$((n + 1)); ok "Removed: ${line#removed }"
  done < <(mosquitomarchy_wine_menu_remove 'guitar|arobas')
  mosquitomarchy_wine_menu_sweep
  (( n == 0 )) && ok "No Wine-generated shortcut left (all clean)."
  if [[ -e "$HOME/.local/share/applications/wine/Programs/Arobas Music" ]]; then
    warn "Arobas Music tree still present under applications/wine/Programs"
  else
    ok "Menu is clean: only the 'Guitar Pro 8' entry remains."
  fi
}

cleanup_desktop_shortcuts(){
  local removed=0 f
  shopt -s nullglob
  for f in "$PFX"/drive_c/users/*/Desktop/*[Gg]uitar* \
           "$PFX"/drive_c/users/*/Desktop/*[Aa]robas* \
           "$PFX/drive_c/users/Public/Desktop"/*[Gg]uitar* \
           "$PFX/drive_c/users/Public/Desktop"/*[Aa]robas* \
           "$HOME"/Desktop/*[Gg]uitar* \
           "$HOME"/Desktop/*[Aa]robas*; do
    [[ -e $f ]] || continue
    rm -f -- "$f" && removed=$((removed + 1))
  done
  shopt -u nullglob
  (( removed )) && ok "Desktop shortcut(s) removed: $removed" || ok "No desktop shortcut leftovers"
}

kill_spawned_guitarpro(){
  ge taskkill /F /IM GuitarPro.exe >/dev/null 2>&1 || true
}

do_install(){
  hr; msg "Guitar Pro 8 installation"

  INSTALLER_PATH="$SCRIPT_DIR/$EXE_NAME"
  resolve_installer || return 1
  local exe_path="$INSTALLER_PATH"
  ok "Installer: $(du -h "$exe_path" | cut -f1) ($exe_path)"

  msg "Checking the dependencies"
  local missing=()
  for p in wine winetricks; do
    command -v "$p" >/dev/null 2>&1 || missing+=("$p")
  done
  if ((${#missing[@]})); then
    local pkgs=()
    for p in "${missing[@]}"; do
      case "$p" in
        wine) pkgs+=(wine-staging) ;;
        winetricks) pkgs+=(winetricks) ;;
      esac
    done
    if ((YES)) || ask "Install missing dependencies (${pkgs[*]}) now ?" y; then
      msg "Installing: ${pkgs[*]} (mq_sudo pacman -S --needed)"
      if mq_sudo pacman -S --needed --noconfirm "${pkgs[@]}" 2>&1; then
        ok "Dependencies installed: ${pkgs[*]}"
      else
        err "Could not install: ${pkgs[*]} (run: sudo pacman -S --needed ${pkgs[*]})"
        return 1
      fi
    else
      err "Missing dependencies: ${missing[*]}"
      err "Install them: sudo pacman -S --needed wine-staging winetricks"
      return 1
    fi
  fi
  ok "wine $(wine --version 2>/dev/null || echo '?') / winetricks present"

  if ! grep -A5 '^\[multilib\]' /etc/pacman.conf 2>/dev/null | grep -q '^Server'; then
    warn "[multilib] repo inactive — some 32-bit font packages could be missing."
  fi

  if [[ -d "$PFX/drive_c" ]]; then
    warn "Prefix $PFX already exists."
    if ! ask "Recreate the prefix (overwrites the existing one) ?" n; then
      ok "Keeping the existing prefix"
    else
      rm -rf "$PFX"
    fi
  fi

  if [[ ! -d "$PFX/drive_c" ]]; then
    msg "Creating the wine prefix (win64, Windows 7)..."
    WINEDLLOVERRIDES="mscoree=d;mshtml=d" WINEARCH=win64 WINEPREFIX="$PFX" \
      WINE="$WINE_GE" WINESERVER=/usr/bin/wineserver \
      wineboot --init >/dev/null 2>&1 || true
    ok "Prefix created"
  fi

  msg "Windows fonts (winetricks corefonts)"
  if verb_installed corefonts; then
    ok "corefonts already installed in this prefix — skipped (log: $LOG_DIR/corefonts.log)"
  else
    if run_quiet corefonts 1800 "corefonts" \
         env WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all \
              WINE="$WINE_GE" WINESERVER=/usr/bin/wineserver \
              winetricks -q corefonts; then
      ok "corefonts installed"
    else
      warn "winetricks corefonts failed or timed out — Guitar Pro may still work"
    fi
  fi

  step_fonts

  hr
  mkdir -p "$LOG_DIR"
  local skip_installer=0
  if [[ -f "$GP_EXE" ]]; then
    if ask "Guitar Pro 8 is already installed ($GP_EXE) — run the Windows installer again ?" n; then
      :
    else
      skip_installer=1
    fi
  fi
  if (( skip_installer )); then
    ok "Keeping the existing installation — installer step skipped."
  elif ((YES)); then
    msg "Running the Guitar Pro 8 installer silently (/VERYSILENT)"
    local -a inno_flags=(
      /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCANCEL /CLOSEAPPLICATIONS
      "/DIR=C:\\Program Files\\Arobas Music\\Guitar Pro 8"
    )
    if run_quiet installer "$LOG_TIMEOUT_INSTALL" "Guitar Pro installer (silent)" \
         env WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all \
         "$WINE_GE" "$exe_path" "${inno_flags[@]}"; then
      ok "Silent installer finished"
    else
      err "Silent installer failed (see $LOG_DIR/installer.log)"
      return 1
    fi
    kill_spawned_guitarpro
    cleanup_desktop_shortcuts
    if [[ ! -f "$GP_EXE" ]]; then
      err "GuitarPro.exe not found after the installation."
      err "Expected path: $GP_EXE"
      return 1
    fi
    ok "GuitarPro.exe found"
  else
    msg "Launching the Guitar Pro 8 installer"
    echo "  → A Wine window will open. Follow the installation steps."
    echo "  → Install to the default path (change nothing)."
    echo "  → Uncheck 'Launch Guitar Pro' on the last page if offered."
    echo "  → You can close this window once the installer is finished."
    echo "  → Installer output is written to $LOG_DIR/installer.log"
    echo
    ( WINEARCH=win64 WINEPREFIX="$PFX" WINEDEBUG=-all "$WINE_GE" "$exe_path" \
        >"$LOG_DIR/installer.log" 2>&1 || true ) &
    local wine_pid=$!

    echo "  Waiting for the installer to finish…"
    wait "$wine_pid" 2>/dev/null || true
    echo

    kill_spawned_guitarpro
    cleanup_desktop_shortcuts
    if [[ ! -f "$GP_EXE" ]]; then
      err "GuitarPro.exe not found after the installation."
      err "Check that the installer finished correctly."
      err "Expected path: $GP_EXE"
      exit 1
    fi
    ok "GuitarPro.exe found"
  fi

apply_optional_patch

step_codecs

  msg "PipeWire/Wine audio configuration..."
  local audio_env="$PFX/.guitarpro-audio-env"
  cat > "$audio_env" <<'ENVEOF'
# Audio environment for Guitar Pro 8 (sourced by the launcher)
# wine-staging 11.x PipeWire backend — active by default with pipewire
export WINE_PIPEWIRE=1
# Audio latency (ms) — increase if crackling during playback
export WINE_PIPEWIRE_LATENCY=48
ENVEOF
  ok "audio-environment file created"

  msg "Creating the launcher"
  cat > "$LAUNCHER" <<LAUNCHEOF
#!/usr/bin/env bash
# Guitar Pro 8 — launcher
# Generated by setup-guitarpro.sh

PFX="$PFX"
GP_EXE="$GP_EXE"

# Load the audio environment if present
[[ -f "\$PFX/.guitarpro-audio-env" ]] && source "\$PFX/.guitarpro-audio-env"

# Launch Guitar Pro 8.
# WINEARCH/WINEPREFIX are EXPORTED, not passed as a prefix to exec: an
# environment assignment only applies to a simple command, and \`exec\` is a
# special builtin that takes a command word — so \`exec WINEARCH=win64 ...\`
# looks for a program literally named "WINEARCH=win64" and dies with
# "exec: WINEARCH=win64: not found". That is what made the menu entry do
# nothing at all: the install was fine, the launcher could never run.
export WINEARCH=win64
export WINEPREFIX="\$PFX"
exec "$WINE_GE" "\$GP_EXE" "\$@"
LAUNCHEOF
  chmod +x "$LAUNCHER"
  ok "Launcher: $LAUNCHER"

  msg "Creating the menu shortcut"
  mkdir -p "$(dirname "$DESKTOP_DST")"
  if [[ -n $ICON_SRC ]]; then
    mkdir -p "$(dirname "$ICON_DST")"
    if [[ $ICON_SRC == *.svg ]]; then
      if command -v rsvg-convert >/dev/null 2>&1; then
        rsvg-convert -w "$ICON_SIZE" -h "$ICON_SIZE" "$ICON_SRC" -o "$ICON_DST" \
          && ok "Icon rendered from $(basename "$ICON_SRC") to $ICON_DST" \
          || warn "Could not rasterise $ICON_SRC"
      elif command -v magick >/dev/null 2>&1; then
        magick -background none "$ICON_SRC" -resize "${ICON_SIZE}x${ICON_SIZE}" "$ICON_DST" \
          && ok "Icon rendered from $(basename "$ICON_SRC") to $ICON_DST" \
          || warn "Could not rasterise $ICON_SRC"
      elif command -v convert >/dev/null 2>&1; then
        convert -background none "$ICON_SRC" -resize "${ICON_SIZE}x${ICON_SIZE}" "$ICON_DST" \
          && ok "Icon rendered from $(basename "$ICON_SRC") to $ICON_DST" \
          || warn "Could not rasterise $ICON_SRC"
      else
        warn "No SVG rasteriser (rsvg-convert / magick / convert) — icon not installed"
      fi
    else
      install -m 0644 "$ICON_SRC" "$ICON_DST"
      ok "Icon installed: $ICON_DST"
    fi
    [[ -f $ICON_DST ]] && command -v gtk-update-icon-cache >/dev/null 2>&1 \
      && gtk-update-icon-cache -f -t ~/.local/share/icons/hicolor >/dev/null 2>&1 || true
  else
    warn "Icon source missing ($ICON_SRC_SVG) — the menu entry will show a generic icon"
  fi
  cat > "$DESKTOP_DST" <<DESKEOF
[Desktop Entry]
Type=Application
Name=Guitar Pro 8
Comment=Score and tablature editor
Exec=$LAUNCHER
Icon=$ICON_NAME
Terminal=false
Categories=AudioVideo;Music;
MimeType=application/x-guitarpro;audio/x-gp3;audio/x-gp4;audio/x-gp5;audio/x-gp;
Keywords=guitar;tab;tablature;partition;music;
DESKEOF
  ok "Shortcut: $DESKTOP_DST"

  step_hypr_tile

  step_file_explorer

  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$(dirname "$DESKTOP_DST")" 2>/dev/null || true
  fi

  dedupe_menu_entries

  hr
  msg "Installation finished!"
  echo " • Launch from the ' Guitar Pro 8 ' menu or directly: guitarpro"
  echo " • The dedicated wine prefix: $PFX"
  echo " • To uninstall: ./uninstall-guitarpro.sh"
  hr
}

main(){
  if ((STATUS)); then do_status; exit 0; fi
  if ! check_manual_installer; then
    if ((YES)) || [[ ! -t 0 ]]; then
      err "Aborting: place $EXE_NAME in $SCRIPT_DIR/ (see above) and relaunch."
      exit 1
    fi
  fi
  do_install
}

main "$@"
