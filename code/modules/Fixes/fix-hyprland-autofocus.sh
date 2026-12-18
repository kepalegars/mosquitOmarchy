#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/gui-run.bash"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/marker-strip.bash"
set -euo pipefail

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m !\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m ✗\033[0m %s\n' "$*" >&2; }

HYPR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.lua"
BEGIN='-- >>> mosquito-no-autofocus >>>'
END='-- <<< mosquito-no-autofocus <<<'

[[ -f $HYPR ]] || { err "Hyprland config not found: $HYPR"; exit 1; }

status() {
  info "Hyprland auto-focus fix — status"
  printf '    config : %s\n' "$HYPR"
  if grep -qF -- "$BEGIN" "$HYPR"; then
    printf '    block  : installed\n'
  else
    printf '    block  : absent\n'
  fi
  if command -v hyprctl >/dev/null 2>&1; then
    printf '    %-34s %s\n' cursor:no_warps \
      "$(hyprctl getoption cursor:no_warps 2>/dev/null | head -n1)"
  fi
}

apply() {
  local tmp
  tmp="$(mktemp "$HYPR.XXXXXX")" || return 1
  cp -- "$HYPR" "$tmp" || { rm -f "$tmp"; return 1; }
  if ! marker_strip "$tmp" "$BEGIN" "$END"; then
    rm -f "$tmp"
    err "Could not safely edit $HYPR — markers are inconsistent; file left unchanged."
    return 1
  fi
  cat >>"$tmp" <<'EOF'

-- >>> mosquito-no-autofocus >>> native focus, no pointer warp
-- Hyprland decides focus as usual (new window, activation, pointer-follow).
-- Only the pointer jumping to the middle of a window on focus change is
-- disabled. Remove with: fix-hyprland-autofocus.sh --remove
hl.config({
  cursor = { no_warps = true },
})
-- <<< mosquito-no-autofocus <<<
EOF
  if command -v luac >/dev/null 2>&1; then
    if ! luac -p "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      err "hyprland.lua would not be valid Lua — block not applied, file left unchanged."
      return 1
    fi
  fi
  chmod --reference="$HYPR" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$HYPR"
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null 2>&1 || true
    local errors
    errors="$(hyprctl configerrors 2>/dev/null || true)"
    [[ -z $errors ]] || warn "Hyprland reported config errors: $errors"
  fi
  ok "Native focus kept, pointer warps disabled. Reloaded Hyprland."
}

remove() {
  if ! grep -qF -- "$BEGIN" "$HYPR"; then
    ok "Nothing to remove — the auto-focus fix is not installed."
    return 0
  fi
  local tmp
  tmp="$(mktemp "$HYPR.XXXXXX")" || return 1
  cp -- "$HYPR" "$tmp" || { rm -f "$tmp"; return 1; }
  if ! marker_strip "$tmp" "$BEGIN" "$END"; then
    rm -f "$tmp"
    err "Could not safely edit $HYPR — markers are inconsistent; file left unchanged."
    return 1
  fi
  if command -v luac >/dev/null 2>&1; then
    if ! luac -p "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      err "hyprland.lua would not be valid Lua — block not removed, file left unchanged."
      return 1
    fi
  fi
  chmod --reference="$HYPR" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$HYPR"
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  ok "Pointer warps restored (previous Hyprland behaviour)."
}

case "${1:-apply}" in
  apply|--apply) apply ;;
  --status)      status ;;
  --remove|--uninstall) remove ;;
  -h|--help)     sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) err "Unknown option: $1 (apply --status --remove)"; exit 1 ;;
esac
