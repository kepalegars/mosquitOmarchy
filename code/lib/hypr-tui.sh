#!/usr/bin/env bash

MQ_TUI_COLS="${MQ_TUI_COLS:-121}"   # ANSI Shadow wordmark = the widest TUI line

MQ_TUI_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$MQ_TUI_LIB_DIR/marker-strip.bash"

mq_tui_file(){ printf '%s' "${HYPRLAND_CONFIG:-$HOME/.config/hypr/hyprland.lua}"; }

mq_tui_width(){
  local cols="${1:-$MQ_TUI_COLS}"
  local foot="${XDG_CONFIG_HOME:-$HOME/.config}/foot/foot.ini"
  local pt=9 padx=14 dpi=96 scale=1 v
  if [[ -f $foot ]]; then
    v="$(sed -n 's/^font=.*size=\([0-9.]*\).*/\1/p' "$foot" | tail -1)"; [[ -n $v ]] && pt=$v
    v="$(sed -n 's/^pad=\([0-9]*\)x.*/\1/p' "$foot" | tail -1)";         [[ -n $v ]] && padx=$v
    v="$(sed -n 's/^dpi=\([0-9.]*\).*/\1/p' "$foot" | tail -1)";         [[ -n $v ]] && dpi=$v
  fi
  if command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    v="$(hyprctl monitors -j 2>/dev/null | jq -r '[.[] | select(.focused)][0].scale // 1' 2>/dev/null)"
    [[ -n $v && $v != null ]] && scale=$v
  fi
  awk -v c="$cols" -v pt="$pt" -v pad="$padx" -v dpi="$dpi" -v s="$scale" 'BEGIN {
    cell = int(pt * dpi / 72 * 0.6 * s + 0.5) / s
    w = (c + 2) * cell + 2 * pad         # grid + one margin column each side + pad
    printf "%d", int((w + 9) / 10) * 10
  }'
}

mq_tui_rule(){
  local app="$1" w
  w="$(mq_tui_width "${2:-}")"
  printf 'o.window("%s", {\n  float = true,\n  center = true,\n  size = { %s, "%s * monitor_h / monitor_w" },\n})\n' \
    "$app" "$w" "$w"
}

mq_tui_remove(){
  local mark="$1" f guard=0
  f="$(mq_tui_file)"
  [[ -f $f ]] || return 0
  while grep -qF -- "-- >>> ${mark} >>>" "$f"; do
    sed -i "\|^-- >>> ${mark} <<<|s|.*|-- <<< ${mark} <<<|" "$f"
    marker_strip "$f" "-- >>> ${mark} >>>" "-- <<< ${mark} <<<" || break
    ((++guard > 10)) && break
  done
  if grep -qF -- "-- >>> ${mark} >>>" "$f"; then
    printf 'hypr-tui: %s is still present in %s — refusing to claim success\n' "$mark" "$f" >&2
    return 1
  fi
}

mq_tui_verify(){
  command -v hyprctl >/dev/null 2>&1 || return 0
  hyprctl reload >/dev/null 2>&1 || true
  local errs
  errs="$(hyprctl configerrors -j 2>/dev/null | tr -d '\n')"
  if [[ -n $errs && $errs != "[]" && $errs != '[""]' ]]; then
    printf 'Hyprland config errors after uninstall: %s\n' "$errs" >&2
    return 1
  fi
  return 0
}

mq_tui_status(){
  local mark="$1" f
  f="$(mq_tui_file)"
  [[ -f $f ]] && grep -qF -- "-- >>> ${mark} >>>" "$f" && echo installed || echo missing
}

mq_tui_install(){
  local app="$1" mark="$2" f
  f="$(mq_tui_file)"
  [[ -f $f ]] || { echo "no hyprland config at $f" >&2; return 1; }
  mq_tui_remove "$mark"
  {
    printf -- '-- >>> %s >>> one size for every mosquito TUI: width from the\n' "$mark"
    printf -- '-- column grid at the screen DPI, height from the monitor ratio.\n'
    mq_tui_rule "$app" "${3:-}"
    printf -- '-- <<< %s <<<\n' "$mark"
  } >> "$f"
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  echo "TUI float rule installed for $app"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -uo pipefail
  case "${1:-}" in
    width)   mq_tui_width "${2:-}" ;;
    rule)    mq_tui_rule "${2:?app id required}" "${3:-}" ;;
    install) mq_tui_install "${2:?app id required}" "${3:?marker required}" "${4:-}" ;;
    remove)  mq_tui_remove "${2:?marker required}" ;;
    status)  mq_tui_status "${2:?marker required}" ;;
    verify)  mq_tui_verify ;;
    *) echo "Usage: $0 width|rule|install|remove|status ..." >&2; exit 2 ;;
  esac
fi
