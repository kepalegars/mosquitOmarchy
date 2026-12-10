#!/usr/bin/env bash
# =============================================================================
# webapp-browser.bash — the ONE rule for "which browser do mosquito web apps
# use?", shared by mosquitomarchy-webapp-browser (the launchers call it) and
# mosquitomarchy-actions (the Extras picker reads/writes the choice).
#
# Order:
#   1. the choice saved in ~/.config/mosquitomarchy/webapp-browser (.desktop id)
#   2. Omarchy's rule: the default browser when it is Chromium-based
#   3. Chrome, then Chromium
# Only Chromium-based browsers run web apps, so a non-Chromium default
# (Zen/Firefox) is skipped rather than used.
# =============================================================================

mq_webapp_browser_config(){
  printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomarchy/webapp-browser"
}

# The browser families Omarchy's own omarchy-launch-webapp accepts.
mq_webapp_is_chromium(){
  case "${1:-}" in
    chromium*|google-chrome*|brave*|microsoft-edge*|opera*|vivaldi*|helium*) return 0 ;;
    *) return 1 ;;
  esac
}

# Sets MQ_WEBAPP_EXEC to the binary an installed .desktop entry launches.
# Returns 1 (and empties it) when the entry is not installed or its command
# does not resolve — a stale entry must never become a launch.
mq_webapp_desktop_exec(){
  local desktop="${1:-}" dir entry line
  MQ_WEBAPP_EXEC=""
  [[ -n $desktop ]] || return 1
  IFS=: read -ra _mq_wb_dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for dir in "${_mq_wb_dirs[@]}"; do
    entry="$dir/applications/$desktop"
    [[ -f $entry ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line%$'\r'}
      [[ $line == Exec=* ]] || continue
      MQ_WEBAPP_EXEC=${line#Exec=}
      MQ_WEBAPP_EXEC=${MQ_WEBAPP_EXEC%% *}
      break
    done <"$entry"
    break
  done
  [[ -n $MQ_WEBAPP_EXEC ]] && command -v "$MQ_WEBAPP_EXEC" >/dev/null 2>&1
}

# Prints the .desktop id the web apps launch with (empty when none is installed).
mq_webapp_browser_desktop(){
  local d="" conf
  conf="$(mq_webapp_browser_config)"
  [[ -r $conf ]] && d="$(head -n1 "$conf" 2>/dev/null | tr -d '[:space:]')"
  if [[ -n $d ]] && mq_webapp_is_chromium "$d" && mq_webapp_desktop_exec "$d"; then
    printf '%s\n' "$d"
    return 0
  fi
  d=""
  if command -v omarchy-cmd-default-browser >/dev/null 2>&1; then
    d="$(omarchy-cmd-default-browser 2>/dev/null || true)"
  fi
  if [[ -n $d ]] && mq_webapp_is_chromium "$d" && mq_webapp_desktop_exec "$d"; then
    printf '%s\n' "$d"
    return 0
  fi
  d=google-chrome.desktop
  mq_webapp_desktop_exec "$d" || { d=chromium.desktop; mq_webapp_desktop_exec "$d" || d=""; }
  printf '%s\n' "$d"
}

# Prints the binary path the web apps launch with (empty when none is installed).
# Always an absolute path: .desktop Exec= is usually a bare command name
# ("chromium"), and a launcher testing `-x` on that name would silently fall
# back to Chrome.
mq_webapp_browser(){
  local d
  d="$(mq_webapp_browser_desktop)"
  [[ -n $d ]] || return 1
  mq_webapp_desktop_exec "$d" || return 1
  command -v "$MQ_WEBAPP_EXEC" 2>/dev/null || return 1
}

# One installed Chromium-based browser per launchable binary, "id<TAB>label".
# Omarchy supports these prefixes (see omarchy-launch-webapp); Chrome usually
# ships both google-chrome.desktop and com.google.Chrome.desktop, so a second
# entry launching the same binary is listed once (hidden twins are skipped).
mq_webapp_browser_desktops(){
  local dir entry base line name
  local -A seen=()
  IFS=: read -ra _mq_wb_dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for dir in "${_mq_wb_dirs[@]}"; do
    for entry in "$dir/applications"/*.desktop; do
      [[ -f $entry ]] || continue
      base=${entry##*/}
      mq_webapp_is_chromium "$base" || continue
      grep -q '^NoDisplay=true' "$entry" 2>/dev/null && continue
      mq_webapp_desktop_exec "$base" || continue
      [[ -n ${seen[$MQ_WEBAPP_EXEC]:-} ]] && continue
      seen[$MQ_WEBAPP_EXEC]=1
      name=""
      while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        [[ $line == Name=* ]] && { name=${line#Name=}; break; }
      done <"$entry"
      printf '%s\t%s\n' "$base" "${name:-$base}"
    done
  done
}
