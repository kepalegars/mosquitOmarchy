#!/usr/bin/env bash
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/marker-strip.bash"

HYPR_DIALOG_MARK="-- >>> mosquito-dialogs"

HYPR_DIALOG_WORDS=(
  save "save as" open import export print options preferences settings
  properties rename confirm
  error warning choose choosefolder browse select "select folder" "select file"
  "select device" "select destination" progress "please wait" "are you sure"
  question information alert dialog
)

hypr_dialogs_file(){ printf '%s' "${HYPRLAND_CONFIG:-$HOME/.config/hypr/hyprland.lua}"; }

hypr_dialogs_regex(){
  local w first=1
  for w in "${HYPR_DIALOG_WORDS[@]}"; do
    if ((first)); then printf '^'; first=0; else printf '|^'; fi
    printf '%s\\b' "$w"
  done
}

lua_escape(){ printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

hypr_dialog_rule(){ # <class-lua-regex> <title-lua-regex> -> one Lua line
  printf 'o.window({ class = "%s", title = "%s" }, { float = true, no_initial_focus = true, move = { "cursor_x-(window_w*0.5)", "cursor_y-(window_h*0.5)" } })' \
    "$(lua_escape "$1")" "$(lua_escape "$2")"
}

hypr_dialogs_install(){
  local app="$1" f rx
  f="$(hypr_dialogs_file)"
  [[ -f $f ]] || { echo "no hyprland config at $f" >&2; return 1; }
  hypr_dialogs_remove "$app" >/dev/null 2>&1 || true
  rx="$(hypr_dialogs_regex)"
  cat >> "$f" <<EOF
-- >>> mosquito-dialogs-$app >>> float $app's dialog windows (titles) at the
-- pointer, no initial focus; the main window is left to its own tiling rule.
-- Matching the known dialog titles is the only signal Hyprland has for an
-- XWayland dialog: it shares its main window's class. See code/lib/
-- hypr-dialogs.sh for the full rationale and the word list.
$(hypr_dialog_rule "^(?i)${app}.*\$" "^(?i)(${rx})")
-- <<< mosquito-dialogs-$app <<<
EOF
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  echo "dialog rules installed for $app"
}

hypr_app_windows_install(){
  local app="$1" cls="$2" main="${3:-}" f rx
  f="$(hypr_dialogs_file)"
  [[ -f $f ]] || { echo "no hyprland config at $f" >&2; return 1; }
  hypr_dialogs_remove "$app" >/dev/null 2>&1 || true
  if [[ -n $main ]]; then
    cat >> "$f" <<EOF
-- >>> mosquito-dialogs-$app >>> $app: ONLY the main window tiles; every other
-- window the app opens (compose, message, address book…) floats. The class-wide
-- float is first and the main window's tile last because later rules win.
-- See code/lib/hypr-dialogs.sh for the rationale.
o.window({ class = "$(lua_escape "$cls")" }, { float = true })
o.window({ class = "$(lua_escape "$cls")", initial_title = "$(lua_escape "$main")" }, { float = false, tile = true })
-- <<< mosquito-dialogs-$app <<<
EOF
  else
    rx="$(hypr_dialogs_regex)"
    cat >> "$f" <<EOF
-- >>> mosquito-dialogs-$app >>> $app: main window TILED, dialogs/menus float
-- at the pointer without stealing focus (the Zoom-recipe fix, applied to this
-- app alone). See code/lib/hypr-dialogs.sh for the rationale + word list.
o.window({ class = "$(lua_escape "$cls")" }, { float = false, tile = true })
$(hypr_dialog_rule "${cls}" "^(?i)(${rx})")
-- <<< mosquito-dialogs-$app <<<
EOF
  fi
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  echo "window rules installed for $app"
}

hypr_float_install(){
  local app="$1" cls="$2" f
  f="$(hypr_dialogs_file)"
  [[ -f $f ]] || { echo "no hyprland config at $f" >&2; return 1; }
  hypr_dialogs_remove "$app" >/dev/null 2>&1 || true
  cat >> "$f" <<EOF
-- >>> mosquito-dialogs-$app >>> $app: every window floats, centered at ~80%
-- of the screen (monitor-relative size, so it follows resolution and ratio);
-- nothing tiles. Same shape as the KeePassXC rule.
o.window({ class = "$(lua_escape "$cls")" }, { float = true, center = true, size = { "monitor_w*0.78", "monitor_h*0.83" } })
-- <<< mosquito-dialogs-$app <<<
EOF
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  echo "float rule installed for $app"
}

hypr_dialogs_remove(){
  local app="$1" f
  f="$(hypr_dialogs_file)"
  [[ -f $f ]] || return 0
  marker_strip "$f" "${HYPR_DIALOG_MARK}-${app} >>>" "-- <<< mosquito-dialogs-${app} <<<"
}

hypr_dialogs_status(){
  local app="$1" f
  f="$(hypr_dialogs_file)"
  if [[ -f $f ]] && grep -q "^${HYPR_DIALOG_MARK}-${app} >>>" "$f"; then
    echo "installed"
  else
    echo "missing"
  fi
}

case "${1:-}" in
  install|remove|status) "hypr_dialogs_${1}" "${2:?app id required}" ;;
  appwin)               hypr_app_windows_install "${2:?app id required}" "${3:?class regex required}" "${4:-}" ;;
  float)                hypr_float_install "${2:?app id required}" "${3:?class regex required}" ;;
esac
